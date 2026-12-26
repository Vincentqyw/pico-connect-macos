import Foundation
import CoreGraphics
import CoreMedia
import CoreVideo
import ScreenCaptureKit

/// Wire packet format for desktop video frames matching `PackageConfig.packetType`.
public enum VideoPacketFormat: Sendable {
    /// `kDynamicExtension = 4` (modern PICO Connect / PICO Space Pro / PICO 4 Ultra).
    case dynamicExtension
    /// `kDynamic = 3` (60-byte header).
    case dynamicModern
    /// `kDynamic = 3` (48-byte legacy Connect 10.6 header).
    case dynamicLegacy
}

/// Captures a macOS physical or virtual display (plus optional system audio) via ScreenCaptureKit,
/// encodes frames with `VideoToolboxEncoder`, and wraps them in `PicoDynamicHeader` packets.
public final class ScreenCaptureStreamer: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    public let displayID: CGDirectDisplayID
    public let displayIDString: String

    private var stream: SCStream?
    private var encoder: VideoToolboxEncoder?
    private let audioPacketizer = AudioPCMStreamer()
    private let captureQueue = DispatchQueue(label: "com.pico.connect.screencapture", qos: .userInteractive)
    private let audioQueue = DispatchQueue(label: "com.pico.connect.audiocapture", qos: .userInteractive)
    private let stateLock = NSLock()

    private var videoChannel: UInt8
    private var audioChannel: UInt8?
    private var frameCounter: UInt32 = 0
    private var capturedFrames: UInt64 = 0
    private var lastStatsTime = Date()
    private var statsCaptured: UInt64 = 0
    private var statsEncoded: UInt64 = 0
    private var statsSent: UInt64 = 0
    private var statsDropped: UInt64 = 0
    private var statsKeyframes: UInt64 = 0
    private var statsBytes: UInt64 = 0
    private var packetFormat: VideoPacketFormat
    private var isRunning = false

    public var onVideoPacket: ((UInt8, Data) -> Bool)?
    public var onAudioPacket: ((UInt8, Data) -> Void)?
    public var onLog: ((String) -> Void)?

    public init(
        displayID: CGDirectDisplayID,
        displayIDString: String,
        videoChannel: UInt8,
        audioChannel: UInt8? = nil,
        packetFormat: VideoPacketFormat = .dynamicExtension
    ) {
        self.displayID = displayID
        self.displayIDString = displayIDString
        self.videoChannel = videoChannel
        self.audioChannel = audioChannel
        self.packetFormat = packetFormat
        super.init()

        audioPacketizer.onPCMFrame = { [weak self] pcmFrame in
            guard let self else { return }
            self.stateLock.lock()
            let ch = self.audioChannel
            self.stateLock.unlock()
            if let ch {
                self.onAudioPacket?(ch, pcmFrame)
            }
        }
    }

    public func retargetChannels(videoChannel: UInt8? = nil, audioChannel: UInt8? = nil) {
        var videoChanged = false
        stateLock.lock()
        if let v = videoChannel, self.videoChannel != v {
            self.videoChannel = v
            videoChanged = true
        }
        if let a = audioChannel { self.audioChannel = a }
        stateLock.unlock()
        if videoChanged {
            requestKeyframe()
        }
    }

    public func requestKeyframe() {
        encoder?.requestKeyframe()
    }

    public func updateEncoding(fps: Int? = nil, bitrateKbps: Int? = nil) {
        encoder?.updateParameters(fps: fps, bitrateKbps: bitrateKbps)
    }

    public func start(
        width: Int,
        height: Int,
        fps: Int = 60,
        bitrateKbps: Int = 60_000,
        codec: VideoCodecType = .hevc,
        captureAudio: Bool = true
    ) async throws {
        let shareable = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let targetDisplay = shareable.displays.first(where: { $0.displayID == displayID }) ?? shareable.displays.first else {
            throw NSError(domain: "ScreenCaptureStreamer", code: -1, userInfo: [
                NSLocalizedDescriptionKey: "Target display \(displayID) not found in SCShareableContent"
            ])
        }

        let targetW = width > 0 ? width : targetDisplay.width
        let targetH = height > 0 ? height : targetDisplay.height
        let enc = try VideoToolboxEncoder(
            width: targetW,
            height: targetH,
            codec: codec,
            fps: fps,
            bitrateKbps: bitrateKbps
        )
        enc.onLog = { [weak self] msg in
            self?.onLog?(msg)
        }
        enc.onEncodedFrame = { [weak self] frame in
            self?.emitVideoFrame(frame)
        }
        self.encoder = enc

        let filter = SCContentFilter(display: targetDisplay, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.width = enc.width
        config.height = enc.height
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(15, fps)))
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        config.queueDepth = 3
        config.showsCursor = true
        if captureAudio {
            config.capturesAudio = true
            config.sampleRate = AudioPCMStreamer.sampleRate
            config.channelCount = AudioPCMStreamer.channelCount
        }

        let scStream = SCStream(filter: filter, configuration: config, delegate: self)
        try scStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: captureQueue)
        if captureAudio {
            try scStream.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
        }
        try await scStream.startCapture()

        stateLock.withLock {
            self.stream = scStream
            self.isRunning = true
            self.lastStatsTime = Date()
        }
    }

    public func stop() async {
        let activeStream: SCStream? = stateLock.withLock {
            let s = self.stream
            self.stream = nil
            self.isRunning = false
            return s
        }

        if let activeStream {
            try? await activeStream.stopCapture()
        }
        encoder?.invalidate()
        encoder = nil
        audioPacketizer.reset()
    }

    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard CMSampleBufferIsValid(sampleBuffer) else { return }
        switch type {
        case .screen:
            // Ignore idle/blank/suspended status notifications from ScreenCaptureKit
            if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
               let statusRaw = attachments.first?[.status] as? Int,
               let status = SCFrameStatus(rawValue: statusRaw),
               status != .complete {
                return
            }
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            let isFirst: Bool = stateLock.withLock {
                capturedFrames &+= 1
                statsCaptured &+= 1
                return capturedFrames == 1
            }
            if isFirst {
                let w = CVPixelBufferGetWidth(pixelBuffer)
                let h = CVPixelBufferGetHeight(pixelBuffer)
                onLog?("ScreenCaptureKit delivered first frame for display \(displayIDString) (\(w)x\(h))")
            }
            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            encoder?.encode(pixelBuffer: pixelBuffer, pts: pts)
        case .audio:
            audioPacketizer.process(sampleBuffer: sampleBuffer)
        default:
            break
        }
    }

    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        stateLock.lock()
        isRunning = false
        stateLock.unlock()
        onLog?("ScreenCaptureKit stream stopped with error: \(error.localizedDescription)")
    }

    private func emitVideoFrame(_ frame: EncodedVideoFrame) {
        stateLock.lock()
        let ch = videoChannel
        frameCounter &+= 1
        let idx = frameCounter
        let fmt = packetFormat
        stateLock.unlock()

        let nowSec = Date().timeIntervalSince1970
        let nowNs = Int64(nowSec * 1_000_000_000.0)
        let nowMs = Int64(nowSec * 1_000.0)

        let packet: Data
        switch fmt {
        case .dynamicExtension:
            packet = PicoDynamicHeader.encodeDesktopDynamicExtension(
                frameIndex: idx,
                timestampNs: nowNs,
                timestampMs: nowMs,
                encodeDurationMs: Int64(frame.encodeDurationUs / 1_000),
                payload: frame.annexBData
            )
        case .dynamicLegacy:
            let header = PicoDynamicHeader(
                frameIndex: idx,
                timestampNs: nowNs,
                statEncodeStart: 1,
                statEncodeFinish: frame.encodeDurationUs,
                statPresentCost: 1
            )
            packet = header.encodeLegacy(payload: frame.annexBData)
        case .dynamicModern:
            let header = PicoDynamicHeader(
                frameIndex: idx,
                timestampNs: nowNs,
                statEncodeStart: 1,
                statEncodeFinish: frame.encodeDurationUs,
                statPresentCost: 1
            )
            packet = header.encodeModern(payload: frame.annexBData)
        }

        if idx == 1 {
            onLog?("Transmitted first encoded video frame #\(idx) on ch \(ch) (format=\(fmt), keyframe=\(frame.isKeyframe), annexB=\(frame.annexBData.count)B, pkt=\(packet.count)B)")
        }
        let sent = onVideoPacket?(ch, packet) ?? false

        var statsLog: String?
        let now = Date()
        stateLock.lock()
        statsEncoded &+= 1
        if sent {
            statsSent &+= 1
            statsBytes &+= UInt64(packet.count)
        } else {
            statsDropped &+= 1
        }
        if frame.isKeyframe {
            statsKeyframes &+= 1
        }
        let elapsed = now.timeIntervalSince(lastStatsTime)
        if elapsed >= 5.0 {
            let fps = Double(statsSent) / elapsed
            let kbps = Int((Double(statsBytes) * 8.0 / 1000.0) / elapsed)
            statsLog = String(
                format: "[Stream %@ ch=%u] %.1f fps | cap=%llu enc=%llu sent=%llu drop=%llu kf=%llu | %d kbps",
                displayIDString, ch, fps, statsCaptured, statsEncoded, statsSent, statsDropped, statsKeyframes, kbps
            )
            lastStatsTime = now
            statsCaptured = 0
            statsEncoded = 0
            statsSent = 0
            statsDropped = 0
            statsKeyframes = 0
            statsBytes = 0
        }
        stateLock.unlock()

        if let statsLog {
            onLog?(statsLog)
        }
    }
}
