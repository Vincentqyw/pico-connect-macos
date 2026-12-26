import Foundation

/// PICO Connect video dynamic packet headers (`kDynamic = 3` and `kDynamicExtension = 4`).
/// Matches `pico-connect-linux/src/media/dynamic_packet.rs` byte-for-byte.
public struct PicoDynamicHeader: Equatable, Sendable {
    public static let modernSize = 60
    public static let legacySize = 48

    public var frameIndex: UInt32
    public var orientation: (Float, Float, Float, Float) // x, y, z, w (LE f32)
    public var position: (Float, Float, Float)           // x, y, z (LE f32)
    public var gazeX: Float
    public var gazeY: Float
    public var timestampNs: Int64
    public var statEncodeStart: UInt32
    public var statEncodeFinish: UInt32
    public var statPresentCost: UInt32

    public init(
        frameIndex: UInt32,
        orientation: (Float, Float, Float, Float) = (0, 0, 0, 1),
        position: (Float, Float, Float) = (0, 0, 0),
        gazeX: Float = 0,
        gazeY: Float = 0,
        timestampNs: Int64 = 0,
        statEncodeStart: UInt32 = 1,
        statEncodeFinish: UInt32 = 1,
        statPresentCost: UInt32 = 1
    ) {
        self.frameIndex = frameIndex
        self.orientation = orientation
        self.position = position
        self.gazeX = gazeX
        self.gazeY = gazeY
        self.timestampNs = timestampNs
        self.statEncodeStart = statEncodeStart
        self.statEncodeFinish = statEncodeFinish
        self.statPresentCost = statPresentCost
    }

    public static func == (lhs: PicoDynamicHeader, rhs: PicoDynamicHeader) -> Bool {
        lhs.frameIndex == rhs.frameIndex
            && lhs.orientation.0 == rhs.orientation.0
            && lhs.orientation.1 == rhs.orientation.1
            && lhs.orientation.2 == rhs.orientation.2
            && lhs.orientation.3 == rhs.orientation.3
            && lhs.position.0 == rhs.position.0
            && lhs.position.1 == rhs.position.1
            && lhs.position.2 == rhs.position.2
            && lhs.gazeX == rhs.gazeX
            && lhs.gazeY == rhs.gazeY
            && lhs.timestampNs == rhs.timestampNs
            && lhs.statEncodeStart == rhs.statEncodeStart
            && lhs.statEncodeFinish == rhs.statEncodeFinish
            && lhs.statPresentCost == rhs.statPresentCost
    }

    /// Encode Modern 60-byte `PicoDynamicHeader` + Annex-B bitstream.
    public func encodeModern(payload: Data) -> Data {
        var out = Data(capacity: Self.modernSize + payload.count)
        appendBE32(&out, frameIndex)
        appendLEFloat(&out, orientation.0)
        appendLEFloat(&out, orientation.1)
        appendLEFloat(&out, orientation.2)
        appendLEFloat(&out, orientation.3)
        appendLEFloat(&out, position.0)
        appendLEFloat(&out, position.1)
        appendLEFloat(&out, position.2)
        appendLEFloat(&out, gazeX)
        appendLEFloat(&out, gazeY)
        appendBE64(&out, UInt64(bitPattern: timestampNs))
        appendBE32(&out, statEncodeStart)
        appendBE32(&out, statEncodeFinish)
        appendBE32(&out, statPresentCost)
        out.append(payload)
        return out
    }

    /// Encode Legacy Connect 10.6 48-byte `Pico4Dynamic` header + Annex-B bitstream.
    public func encodeLegacy(payload: Data) -> Data {
        var out = Data(capacity: Self.legacySize + payload.count)
        appendBE32(&out, frameIndex)
        appendLEFloat(&out, orientation.0)
        appendLEFloat(&out, orientation.1)
        appendLEFloat(&out, orientation.2)
        appendLEFloat(&out, orientation.3)
        appendLEFloat(&out, position.0)
        appendLEFloat(&out, position.1)
        appendLEFloat(&out, position.2)
        appendBE64(&out, UInt64(bitPattern: timestampNs))
        appendBE32(&out, max(1, statEncodeStart))
        appendBE32(&out, max(1, statEncodeFinish))
        out.append(payload)
        return out
    }

    /// Encode `PICODynamicExtensionPacket` (`kDynamicExtension = 4`):
    /// `[frame_index: be32][ext_count: u8][ext_type: be16, ext_len: be32, ext_data]... [payload]`
    public static func encodeDynamicExtension(
        frameIndex: UInt32,
        extensions: [(type: UInt16, data: Data)] = [],
        payload: Data
    ) -> Data {
        let extSize = extensions.reduce(0) { $0 + 6 + $1.data.count }
        var out = Data(capacity: 5 + extSize + payload.count)
        appendBE32(&out, frameIndex)
        out.append(UInt8(min(extensions.count, 255)))
        for ext in extensions.prefix(255) {
            appendBE16(&out, ext.type)
            appendBE32(&out, UInt32(ext.data.count))
            out.append(ext.data)
        }
        out.append(payload)
        return out
    }

    /// Encode desktop `PICODynamicExtensionPacket` (`kDynamicExtension = 4`) matching
    /// `pico-connect-linux/src/desktop/capture.rs::package_desktop_au`:
    /// - `ext_type = 2` (`TimeStatics`, 24 bytes: 3x be64 ns)
    /// - `ext_type = 3` (`CodecInfo`, 16 bytes: 2x be64 ms)
    public static func encodeDesktopDynamicExtension(
        frameIndex: UInt32,
        timestampNs: Int64,
        timestampMs: Int64,
        encodeDurationMs: Int64 = 0,
        payload: Data
    ) -> Data {
        var timeStatics = Data(capacity: 24)
        appendBE64(&timeStatics, UInt64(bitPattern: timestampNs))
        appendBE64(&timeStatics, UInt64(bitPattern: timestampNs))
        appendBE64(&timeStatics, 0)

        var codecInfo = Data(capacity: 16)
        let startMs = timestampMs &- max(0, encodeDurationMs)
        appendBE64(&codecInfo, UInt64(bitPattern: startMs))
        appendBE64(&codecInfo, UInt64(bitPattern: timestampMs))

        return encodeDynamicExtension(
            frameIndex: frameIndex,
            extensions: [
                (type: 2, data: timeStatics),
                (type: 3, data: codecInfo),
            ],
            payload: payload
        )
    }

    /// Reverse keyframe feedback packet sent by HMD on the video channel (`[0xBD, 0x01]`).
    public static let keyframeRequestBytes = Data([0xBD, 0x01])

    public static func isKeyframeRequest(_ data: Data) -> Bool {
        data.count == 2 && data[data.startIndex] == 0xBD && data[data.startIndex + 1] == 0x01
    }
}

@inline(__always)
private func appendBE16(_ data: inout Data, _ value: UInt16) {
    var be = value.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

@inline(__always)
private func appendBE32(_ data: inout Data, _ value: UInt32) {
    var be = value.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

@inline(__always)
private func appendBE64(_ data: inout Data, _ value: UInt64) {
    var be = value.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

@inline(__always)
private func appendLEFloat(_ data: inout Data, _ value: Float) {
    var le = value.bitPattern.littleEndian
    withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
}
