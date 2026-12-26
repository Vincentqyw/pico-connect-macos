import Foundation

/// Wire framing for `ps_rpc::Rpc` (Channel 0 and legacy EventServer channels).
///
/// Exact byte layout verified against `pico-connect-linux/src/rpc/wire.rs`:
/// - High nibble `b0 >> 4`:
///   - `1` (`0x10`): Raw `[0x10][payload]`
///   - `2` (`0x20`): Notify `[be16(0x2000 | (cmd_id & 0x0FFF))][body]`
///   - `3` (`0x30`): Request `[0x30][serialized ps_rpc.Request]`
///   - `4` (`0x40`): Response `[0x40][serialized ps_rpc.Response]`
public enum RpcWireError: Error, LocalizedError, Equatable {
    case empty
    case truncatedNotify
    case unknownKind(UInt8)

    public var errorDescription: String? {
        switch self {
        case .empty: return "Empty RPC packet"
        case .truncatedNotify: return "Notify packet shorter than 2 bytes"
        case .unknownKind(let k): return "Unknown RPC kind nibble \(k)"
        }
    }
}

public enum RpcPacket: Equatable, Sendable {
    case raw(Data)
    case notify(cmdID: UInt16, body: Data)
    case request(RpcRequest)
    case response(RpcResponse)

    public static func encodeRaw(_ payload: Data) -> Data {
        var out = Data(capacity: 1 + payload.count)
        out.append(0x10)
        out.append(payload)
        return out
    }

    public static func encodeNotify(cmdID: UInt16, body: Data) -> Data {
        let header: UInt16 = 0x2000 | (cmdID & 0x0FFF)
        var out = Data(capacity: 2 + body.count)
        out.append(UInt8((header >> 8) & 0xFF))
        out.append(UInt8(header & 0xFF))
        out.append(body)
        return out
    }

    public static func encodeRequest(_ req: RpcRequest) -> Data {
        let encoded = req.encode()
        var out = Data(capacity: 1 + encoded.count)
        out.append(0x30)
        out.append(encoded)
        return out
    }

    public static func encodeResponse(_ resp: RpcResponse) -> Data {
        let encoded = resp.encode()
        var out = Data(capacity: 1 + encoded.count)
        out.append(0x40)
        out.append(encoded)
        return out
    }

    public func encode() -> Data {
        switch self {
        case .raw(let payload): return Self.encodeRaw(payload)
        case .notify(let cmdID, let body): return Self.encodeNotify(cmdID: cmdID, body: body)
        case .request(let req): return Self.encodeRequest(req)
        case .response(let resp): return Self.encodeResponse(resp)
        }
    }

    public static func decode(_ data: Data) throws -> RpcPacket {
        guard let b0 = data.first else {
            throw RpcWireError.empty
        }
        let kind = b0 >> 4
        switch kind {
        case 1:
            return .raw(Data(data.dropFirst()))
        case 2:
            guard data.count >= 2 else { throw RpcWireError.truncatedNotify }
            let b1 = data[data.startIndex + 1]
            let header = (UInt16(b0) << 8) | UInt16(b1)
            let cmdID = header & 0x0FFF
            return .notify(cmdID: cmdID, body: Data(data.dropFirst(2)))
        case 3:
            let req = try RpcRequest.decode(from: Data(data.dropFirst()))
            return .request(req)
        case 4:
            let resp = try RpcResponse.decode(from: Data(data.dropFirst()))
            return .response(resp)
        default:
            throw RpcWireError.unknownKind(kind)
        }
    }
}

/// Channel 0 `ps_rpc` command IDs (`StreamingServiceExternal`).
public enum Channel0CmdID {
    public static let connectPeerService: Int32 = 101
    public static let disconnectPeerService: Int32 = 102
    public static let processServiceRequest: Int32 = 201
    public static let processServiceNotify: Int32 = 202
    public static let compatibleConnectPeerService: Int32 = 1001
    public static let compatibleCreateSession: Int32 = 2001
    public static let compatibleUpdateSessionState: Int32 = 2002
    public static let compatibleUpdateClientInfo: Int32 = 2003
    public static let compatibleProcessServiceEvent: Int32 = 2004
    public static let keepAlive: Int32 = 3001
    public static let clockSync: Int32 = 3002
}

/// Legacy `EventServer` command IDs.
public enum EventServerCmdID {
    public static let requestEvent: Int32 = 101
    public static let notifyEvent: Int32 = 201
}
