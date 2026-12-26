import Foundation

/// PICO Connect multiplexed TCP packet framing:
/// `[channel: u8][payload_len: be32][payload]`
///
/// Exact constants matching `pico-connect-linux/src/transport/framing.rs`:
/// - `MAX_PACKET_LEN = 0x0200_0000` (32 MiB)
/// - `CHANNEL_RPC_MAIN = 0`
/// - `CHANNEL_RECONNECT_HELLO = 0xFE`
/// - 17-byte `PRC1` Reconnect Hello: `[0xFE][0, 0, 0, 12]["PRC1"][session_token: be64]`
public enum TransportConstants {
    public static let defaultTCPPort: UInt16 = 56137
    public static let maxPacketLength: UInt32 = 0x0200_0000 // 32 MiB
    public static let channelRPCMain: UInt8 = 0
    public static let channelReconnectHello: UInt8 = 0xFE
    public static let reconnectMagic = Data("PRC1".utf8)
    public static let reconnectFrameLength = 17
}

public struct TransportPacket: Equatable, Sendable {
    public var channel: UInt8
    public var payload: Data

    public init(channel: UInt8, payload: Data) {
        self.channel = channel
        self.payload = payload
    }
}

public enum FramingError: Error, LocalizedError, Equatable {
    case payloadTooLarge(Int)
    case invalidReconnectHello

    public var errorDescription: String? {
        switch self {
        case .payloadTooLarge(let n):
            return "Packet payload length \(n) exceeds 32 MiB limit"
        case .invalidReconnectHello:
            return "Invalid 17-byte PRC1 reconnect hello"
        }
    }
}

public enum PacketFraming {
    public static func encode(channel: UInt8, payload: Data) throws -> Data {
        guard payload.count <= Int(TransportConstants.maxPacketLength) else {
            throw FramingError.payloadTooLarge(payload.count)
        }
        var out = Data(capacity: 5 + payload.count)
        out.append(channel)
        var beLen = UInt32(payload.count).bigEndian
        withUnsafeBytes(of: &beLen) { out.append(contentsOf: $0) }
        out.append(payload)
        return out
    }

    public static func encodeReconnectHello(token: UInt64) -> Data {
        var payload = Data(capacity: 12)
        payload.append(TransportConstants.reconnectMagic)
        var beTok = token.bigEndian
        withUnsafeBytes(of: &beTok) { payload.append(contentsOf: $0) }
        // 5-byte header + 12-byte payload = 17 bytes
        return (try? encode(channel: TransportConstants.channelReconnectHello, payload: payload)) ?? Data()
    }

    /// Parses the 12-byte payload of a `0xFE` `PRC1` reconnect hello packet.
    public static func parseReconnectHelloPayload(_ payload: Data) throws -> UInt64 {
        guard payload.count == 12 else {
            throw FramingError.invalidReconnectHello
        }
        let magic = payload.prefix(4)
        guard magic == TransportConstants.reconnectMagic else {
            throw FramingError.invalidReconnectHello
        }
        var token: UInt64 = 0
        for i in 0..<8 {
            token = (token << 8) | UInt64(payload[payload.startIndex + 4 + i])
        }
        return token
    }

    /// Parses a complete 17-byte `PRC1` reconnect hello frame.
    public static func parseReconnectHelloFrame(_ frame: Data) throws -> UInt64 {
        guard frame.count == TransportConstants.reconnectFrameLength,
              frame[frame.startIndex] == TransportConstants.channelReconnectHello else {
            throw FramingError.invalidReconnectHello
        }
        let len = (UInt32(frame[frame.startIndex + 1]) << 24)
            | (UInt32(frame[frame.startIndex + 2]) << 16)
            | (UInt32(frame[frame.startIndex + 3]) << 8)
            | UInt32(frame[frame.startIndex + 4])
        guard len == 12 else {
            throw FramingError.invalidReconnectHello
        }
        return try parseReconnectHelloPayload(Data(frame.dropFirst(5)))
    }
}

/// Incremental streaming decoder for `[channel: u8][payload_len: be32][payload]`.
public final class PacketDecoder {
    private var buffer = Data()

    public init() {}

    public func push(_ chunk: Data) {
        buffer.append(chunk)
    }

    public func decodeNext() throws -> TransportPacket? {
        guard buffer.count >= 5 else { return nil }
        let start = buffer.startIndex
        let channel = buffer[start]
        let payloadLen = (UInt32(buffer[start + 1]) << 24)
            | (UInt32(buffer[start + 2]) << 16)
            | (UInt32(buffer[start + 3]) << 8)
            | UInt32(buffer[start + 4])
        if payloadLen > TransportConstants.maxPacketLength {
            throw FramingError.payloadTooLarge(Int(payloadLen))
        }
        let total = 5 + Int(payloadLen)
        guard buffer.count >= total else { return nil }
        let payload = Data(buffer[(start + 5)..<(start + total)])
        buffer.removeFirst(total)
        return TransportPacket(channel: channel, payload: payload)
    }
}
