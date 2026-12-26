import Foundation
import CoreGraphics
import CoreMedia
import CoreVideo
import ScreenCaptureKit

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
    private var useLegacyHeader: Bool
    private var isRunning = false

    public var onVideoPacket: ((UInt8, Data) -> Void)?
    public var onAudioPacket: ((UInt8, Data) -> Void)?

    public init(
        displayID: CGDirectDisplayID,
        displayIDString: String,
        videoChannel: UInt8,
        audioChannel: UInt8? = nil,
        useLegacyHeader: Bool = false
    ) {
        self.displayID = displayID
        self.displayIDString = displayIDString
        self.videoChannel = videoChannel
        self.audioChannel = audioChannel
        self.useLegacyHeader = useLegacyHeader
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
        stateLock.lock()
        if let v = videoChannel { self.videoChannel = v }
        if let a = audioChannel { self.audioChannel = a }
        stateLock.unlock()
        requestKeyframe()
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
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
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
    }

    private func emitVideoFrame(_ frame: EncodedVideoFrame) {
        stateLock.lock()
        let ch = videoChannel
        frameCounter &+= 1
        let idx = frameCounter
        let legacy = useLegacyHeader
        stateLock.unlock()

        let header = PicoDynamicHeader(
            frameIndex: idx,
            timestampNs: frame.presentationTimestampNs,
            statEncodeStart: 1,
            statEncodeFinish: frame.encodeDurationUs,
            statPresentCost: 1
        )
        let packet = legacy
            ? header.encodeLegacy(payload: frame.annexBData)
            : header.encodeModern(payload: frame.annexBData)
        onVideoPacket?(ch, packet)
    }
}
