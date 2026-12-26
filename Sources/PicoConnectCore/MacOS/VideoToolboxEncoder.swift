import Foundation
import CoreMedia
import CoreVideo
import VideoToolbox

public enum VideoCodecType: String, Codable, Sendable, CaseIterable {
    case hevc = "h265"
    case avc = "h264"

    public var cmCodecType: CMVideoCodecType {
        switch self {
        case .hevc: return kCMVideoCodecType_HEVC
        case .avc: return kCMVideoCodecType_H264
        }
    }
}

public struct EncodedVideoFrame: Sendable {
    public let annexBData: Data
    public let isKeyframe: Bool
    public let presentationTimestampNs: Int64
    public let encodeDurationUs: UInt32
}

/// Low-latency hardware H.265 (HEVC) / H.264 (AVC) encoder backed by Apple VideoToolbox.
/// Outputs Annex-B byte streams (`00 00 00 01`) with inline VPS/SPS/PPS ahead of every IDR keyframe,
/// ready for direct wrapping in `PicoDynamicHeader`.
public final class VideoToolboxEncoder: @unchecked Sendable {
    public let width: Int
    public let height: Int
    public let codec: VideoCodecType
    public private(set) var fps: Int
    public private(set) var bitrateKbps: Int

    private var session: VTCompressionSession?
    private let lock = NSLock()
    private var forceNextKeyframe = true
    private var encodeStartByPTS: [Int64: UInt64] = [:]
    private var errorLogCount = 0

    public var onEncodedFrame: ((EncodedVideoFrame) -> Void)?
    public var onLog: ((String) -> Void)?

    public init(width: Int, height: Int, codec: VideoCodecType = .hevc, fps: Int = 60, bitrateKbps: Int = 60_000) throws {
        self.width = max(64, width & ~1)
        self.height = max(64, height & ~1)
        self.codec = codec
        self.fps = max(15, fps)
        self.bitrateKbps = max(1_000, bitrateKbps)
        try createSession()
    }

    deinit {
        invalidate()
    }

    private func createSession() throws {
        let encoderSpec: [CFString: Any] = [
            kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder: true,
            kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: false,
        ]
        var newSession: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            width: Int32(width),
            height: Int32(height),
            codecType: codec.cmCodecType,
            encoderSpecification: encoderSpec as CFDictionary,
            imageBufferAttributes: nil,
            compressedDataAllocator: nil,
            outputCallback: nil,
            refcon: nil,
            compressionSessionOut: &newSession
        )
        guard status == noErr, let s = newSession else {
            throw NSError(domain: "VideoToolboxEncoder", code: Int(status), userInfo: [
                NSLocalizedDescriptionKey: "VTCompressionSessionCreate failed with OSStatus \(status)"
            ])
        }

        // Low-latency streaming configuration (zero B-frames, real-time, 2s GOP)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: NSNumber(value: fps * 2))
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, value: NSNumber(value: 2.0))
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: NSNumber(value: fps))

        if codec == .hevc {
            VTSessionSetProperty(s, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_HEVC_Main_AutoLevel)
        } else {
            VTSessionSetProperty(s, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_H264_High_AutoLevel)
        }

        applyBitrate(session: s, kbps: bitrateKbps)
        VTCompressionSessionPrepareToEncodeFrames(s)
        self.session = s
    }

    private func applyBitrate(session: VTCompressionSession, kbps: Int) {
        let bps = kbps * 1000
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: NSNumber(value: bps))
        // Peak rate cap (1.25x average per second) to prevent Wi-Fi burst stalls
        let bytesPerSec = Double(bps) * 1.25 / 8.0
        let limits: [NSNumber] = [NSNumber(value: bytesPerSec), NSNumber(value: 1.0)]
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_DataRateLimits, value: limits as CFArray)
    }

    public func updateParameters(fps: Int? = nil, bitrateKbps: Int? = nil) {
        lock.lock()
        defer { lock.unlock() }
        guard let session else { return }
        if let newFps = fps, newFps > 0 {
            self.fps = newFps
            VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: NSNumber(value: newFps))
            VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: NSNumber(value: newFps * 2))
        }
        if let newBitrate = bitrateKbps, newBitrate > 0 {
            self.bitrateKbps = newBitrate
            applyBitrate(session: session, kbps: newBitrate)
        }
    }

    public func requestKeyframe() {
        lock.lock()
        forceNextKeyframe = true
        lock.unlock()
    }

    public func encode(pixelBuffer: CVPixelBuffer, pts: CMTime) {
        lock.lock()
        guard let session else {
            lock.unlock()
            return
        }
        let shouldForceIDR = forceNextKeyframe
        forceNextKeyframe = false
        let ptsNs = Int64(CMTimeGetSeconds(pts) * 1_000_000_000.0)
        if encodeStartByPTS.count > 120 {
            encodeStartByPTS.removeAll(keepingCapacity: true)
        }
        encodeStartByPTS[ptsNs] = DispatchTime.now().uptimeNanoseconds
        lock.unlock()

        var frameProps: [CFString: Any] = [:]
        if shouldForceIDR {
            frameProps[kVTEncodeFrameOptionKey_ForceKeyFrame] = kCFBooleanTrue
        }

        let duration = CMTime(value: 1, timescale: CMTimeScale(max(1, fps)))
        let submitStatus = VTCompressionSessionEncodeFrame(
            session,
            imageBuffer: pixelBuffer,
            presentationTimeStamp: pts,
            duration: duration,
            frameProperties: frameProps.isEmpty ? nil : frameProps as CFDictionary,
            infoFlagsOut: nil
        ) { [weak self] status, _, sampleBuffer in
            guard let self else { return }
            if status != noErr {
                self.logError("VideoToolbox callback error: OSStatus \(status)")
                return
            }
            guard let sampleBuffer else { return }
            self.handleEncodedSample(sampleBuffer)
        }
        if submitStatus != noErr {
            logError("VTCompressionSessionEncodeFrame failed: OSStatus \(submitStatus)")
        }
    }

    private func logError(_ message: String) {
        lock.lock()
        errorLogCount += 1
        let shouldLog = errorLogCount <= 5 || errorLogCount % 60 == 0
        lock.unlock()
        if shouldLog {
            onLog?(message)
        }
    }

    public func invalidate() {
        lock.lock()
        let s = session
        session = nil
        encodeStartByPTS.removeAll()
        lock.unlock()
        if let s {
            VTCompressionSessionCompleteFrames(s, untilPresentationTimeStamp: .invalid)
            VTCompressionSessionInvalidate(s)
        }
    }

    private func handleEncodedSample(_ sampleBuffer: CMSampleBuffer) {
        guard CMSampleBufferDataIsReady(sampleBuffer),
              let dataBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else {
            return
        }

        let isKeyframe = Self.isSampleKeyframe(sampleBuffer)
        var annexB = Data()
        let startCode = Data([0x00, 0x00, 0x00, 0x01])

        // Prepend VPS/SPS/PPS before every IDR keyframe
        if isKeyframe, let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer) {
            if codec == .hevc {
                var paramCount = 0
                CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(
                    formatDesc, parameterSetIndex: 0, parameterSetPointerOut: nil,
                    parameterSetSizeOut: nil, parameterSetCountOut: &paramCount, nalUnitHeaderLengthOut: nil
                )
                for idx in 0..<paramCount {
                    var ptr: UnsafePointer<UInt8>?
                    var len = 0
                    if CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(
                        formatDesc, parameterSetIndex: idx, parameterSetPointerOut: &ptr,
                        parameterSetSizeOut: &len, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil
                    ) == noErr, let ptr, len > 0 {
                        annexB.append(startCode)
                        annexB.append(ptr, count: len)
                    }
                }
            } else {
                var paramCount = 0
                CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                    formatDesc, parameterSetIndex: 0, parameterSetPointerOut: nil,
                    parameterSetSizeOut: nil, parameterSetCountOut: &paramCount, nalUnitHeaderLengthOut: nil
                )
                for idx in 0..<paramCount {
                    var ptr: UnsafePointer<UInt8>?
                    var len = 0
                    if CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                        formatDesc, parameterSetIndex: idx, parameterSetPointerOut: &ptr,
                        parameterSetSizeOut: &len, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil
                    ) == noErr, let ptr, len > 0 {
                        annexB.append(startCode)
                        annexB.append(ptr, count: len)
                    }
                }
            }
        }

        // Convert AVCC/HVCC 4-byte length-prefixed NALUs to Annex-B start codes
        var totalLength = 0
        var rawPtr: UnsafeMutablePointer<Int8>?
        guard CMBlockBufferGetDataPointer(
            dataBuffer, atOffset: 0, lengthAtOffsetOut: nil,
            totalLengthOut: &totalLength, dataPointerOut: &rawPtr
        ) == kCMBlockBufferNoErr, let rawPtr else {
            return
        }

        var offset = 0
        while offset + 4 <= totalLength {
            var naluLenBE: UInt32 = 0
            memcpy(&naluLenBE, rawPtr.advanced(by: offset), 4)
            let naluLen = Int(UInt32(bigEndian: naluLenBE))
            offset += 4
            guard naluLen > 0, offset + naluLen <= totalLength else { break }
            let u8Ptr = UnsafeRawPointer(rawPtr.advanced(by: offset)).assumingMemoryBound(to: UInt8.self)
            // Skip Access Unit Delimiters (H.265 NAL type 35, H.264 NAL type 9):
            // PICO headsets inspect the first NAL to detect keyframes and drop frames with leading AUDs.
            let firstByte = u8Ptr.pointee
            let isAUD = (codec == .hevc && ((firstByte >> 1) & 0x3F) == 35)
                || (codec == .avc && (firstByte & 0x1F) == 9)
            if !isAUD {
                annexB.append(startCode)
                annexB.append(u8Ptr, count: naluLen)
            }
            offset += naluLen
        }

        guard !annexB.isEmpty else { return }

        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let ptsNs = Int64(CMTimeGetSeconds(pts) * 1_000_000_000.0)
        let nowNs = DispatchTime.now().uptimeNanoseconds

        lock.lock()
        let startNs = encodeStartByPTS.removeValue(forKey: ptsNs)
        lock.unlock()

        let durationUs: UInt32 = startNs.map { UInt32(min(UInt64(UInt32.max), (nowNs &- $0) / 1_000)) } ?? 1

        onEncodedFrame?(
            EncodedVideoFrame(
                annexBData: annexB,
                isKeyframe: isKeyframe,
                presentationTimestampNs: ptsNs,
                encodeDurationUs: max(1, durationUs)
            )
        )
    }

    private static func isSampleKeyframe(_ sampleBuffer: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[CFString: Any]],
              let first = attachments.first else {
            return true
        }
        let notSync = (first[kCMSampleAttachmentKey_NotSync] as? Bool) ?? false
        return !notSync
    }
}
