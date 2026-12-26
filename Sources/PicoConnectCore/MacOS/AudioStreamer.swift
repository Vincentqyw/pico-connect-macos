import Foundation
import CoreMedia
import AudioToolbox

/// Converts macOS ScreenCaptureKit audio `CMSampleBuffer` (typically Float32 non-interleaved/interleaved)
/// into PICO Connect's exact wire format:
/// - 48,000 Hz, 16-bit signed little-endian (`s16le`), 2 channels (stereo)
/// - 10 ms chunks = 480 frames * 2 channels * 2 bytes = `1920` bytes per packet.
public final class AudioPCMStreamer: @unchecked Sendable {
    public static let sampleRate: Int = 48_000
    public static let channelCount: Int = 2
    public static let frameBytes: Int = 1920 // 10ms @ 48kHz stereo s16le

    private let lock = NSLock()
    private var ringBuffer = Data()

    public var onPCMFrame: ((Data) -> Void)?

    public init() {}

    public func reset() {
        lock.lock()
        ringBuffer.removeAll()
        lock.unlock()
    }

    public func process(sampleBuffer: CMSampleBuffer) {
        guard let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc) else {
            return
        }
        let asbd = asbdPtr.pointee
        let numSamples = CMSampleBufferGetNumSamples(sampleBuffer)
        guard numSamples > 0 else { return }

        var blockBuffer: CMBlockBuffer?
        let bufferListSize = MemoryLayout<AudioBufferList>.size + MemoryLayout<AudioBuffer>.size
        let rawList = UnsafeMutableRawPointer.allocate(byteCount: bufferListSize, alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { rawList.deallocate() }
        let ablPtr = rawList.assumingMemoryBound(to: AudioBufferList.self)

        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: nil,
            bufferListOut: ablPtr,
            bufferListSize: bufferListSize,
            blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard status == noErr else { return }

        let buffers = UnsafeMutableAudioBufferListPointer(ablPtr)
        let isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
        let isNonInterleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0

        var pcmChunk = Data(capacity: numSamples * 4)

        if isFloat {
            if isNonInterleaved && buffers.count >= 2,
               let leftPtr = buffers[0].mData?.assumingMemoryBound(to: Float.self),
               let rightPtr = buffers[1].mData?.assumingMemoryBound(to: Float.self) {
                for i in 0..<numSamples {
                    appendInt16LE(&pcmChunk, floatToInt16(leftPtr[i]))
                    appendInt16LE(&pcmChunk, floatToInt16(rightPtr[i]))
                }
            } else if let firstPtr = buffers.first?.mData?.assumingMemoryBound(to: Float.self) {
                let ch = max(1, Int(asbd.mChannelsPerFrame))
                for i in 0..<numSamples {
                    let l = firstPtr[i * ch]
                    let r = ch > 1 ? firstPtr[i * ch + 1] : l
                    appendInt16LE(&pcmChunk, floatToInt16(l))
                    appendInt16LE(&pcmChunk, floatToInt16(r))
                }
            }
        } else if asbd.mBitsPerChannel == 16,
                  let firstPtr = buffers.first?.mData?.assumingMemoryBound(to: Int16.self) {
            let ch = max(1, Int(asbd.mChannelsPerFrame))
            for i in 0..<numSamples {
                let l = firstPtr[i * ch]
                let r = ch > 1 ? firstPtr[i * ch + 1] : l
                appendInt16LE(&pcmChunk, l)
                appendInt16LE(&pcmChunk, r)
            }
        }

        guard !pcmChunk.isEmpty else { return }

        var framesToEmit: [Data] = []
        lock.lock()
        ringBuffer.append(pcmChunk)
        while ringBuffer.count >= Self.frameBytes {
            framesToEmit.append(Data(ringBuffer.prefix(Self.frameBytes)))
            ringBuffer.removeFirst(Self.frameBytes)
        }
        lock.unlock()

        for frame in framesToEmit {
            onPCMFrame?(frame)
        }
    }

    @inline(__always)
    private func floatToInt16(_ sample: Float) -> Int16 {
        let clamped = max(-1.0, min(1.0, sample))
        return Int16(clamped * 32767.0)
    }

    @inline(__always)
    private func appendInt16LE(_ data: inout Data, _ value: Int16) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }
}
