import Foundation

/// Minimal, zero-dependency Protobuf binary wire format encoder/decoder (proto2 & proto3).
/// Supports varint (0), 64-bit fixed (1), length-delimited (2), and 32-bit fixed (5).
public enum ProtoWireError: Error, LocalizedError, Equatable {
    case truncated
    case invalidVarint
    case invalidWireType(UInt8)
    case invalidUTF8

    public var errorDescription: String? {
        switch self {
        case .truncated: return "Protobuf buffer truncated"
        case .invalidVarint: return "Invalid protobuf varint"
        case .invalidWireType(let wt): return "Unsupported protobuf wire type \(wt)"
        case .invalidUTF8: return "Invalid UTF-8 string in protobuf"
        }
    }
}

public enum ProtoWireType: UInt8 {
    case varint = 0
    case fixed64 = 1
    case lengthDelimited = 2
    case fixed32 = 5
}

public struct ProtoWriter {
    public private(set) var data = Data()

    public init() {}

    public mutating func writeVarint(_ value: UInt64) {
        var v = value
        while v >= 0x80 {
            data.append(UInt8((v & 0x7F) | 0x80))
            v >>= 7
        }
        data.append(UInt8(v))
    }

    public mutating func writeTag(field: UInt32, wireType: ProtoWireType) {
        writeVarint(UInt64((field << 3) | UInt32(wireType.rawValue)))
    }

    public mutating func writeInt32(field: UInt32, _ value: Int32, omitDefault: Bool = true) {
        if omitDefault && value == 0 { return }
        writeTag(field: field, wireType: .varint)
        writeVarint(UInt64(bitPattern: Int64(value)))
    }

    public mutating func writeInt64(field: UInt32, _ value: Int64, omitDefault: Bool = true) {
        if omitDefault && value == 0 { return }
        writeTag(field: field, wireType: .varint)
        writeVarint(UInt64(bitPattern: value))
    }

    public mutating func writeUInt32(field: UInt32, _ value: UInt32, omitDefault: Bool = true) {
        if omitDefault && value == 0 { return }
        writeTag(field: field, wireType: .varint)
        writeVarint(UInt64(value))
    }

    public mutating func writeUInt64(field: UInt32, _ value: UInt64, omitDefault: Bool = true) {
        if omitDefault && value == 0 { return }
        writeTag(field: field, wireType: .varint)
        writeVarint(value)
    }

    public mutating func writeBool(field: UInt32, _ value: Bool, omitDefault: Bool = true) {
        if omitDefault && !value { return }
        writeTag(field: field, wireType: .varint)
        writeVarint(value ? 1 : 0)
    }

    public mutating func writeFloat(field: UInt32, _ value: Float, omitDefault: Bool = true) {
        if omitDefault && value == 0 { return }
        writeTag(field: field, wireType: .fixed32)
        var bits = value.bitPattern.littleEndian
        withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
    }

    public mutating func writeDouble(field: UInt32, _ value: Double, omitDefault: Bool = true) {
        if omitDefault && value == 0 { return }
        writeTag(field: field, wireType: .fixed64)
        var bits = value.bitPattern.littleEndian
        withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
    }

    public mutating func writeString(field: UInt32, _ value: String, omitDefault: Bool = true) {
        if omitDefault && value.isEmpty { return }
        let bytes = Data(value.utf8)
        writeBytes(field: field, bytes, omitDefault: false)
    }

    public mutating func writeBytes(field: UInt32, _ value: Data, omitDefault: Bool = true) {
        if omitDefault && value.isEmpty { return }
        writeTag(field: field, wireType: .lengthDelimited)
        writeVarint(UInt64(value.count))
        data.append(value)
    }

    public mutating func writeMessage<M: ProtoMessage>(field: UInt32, _ message: M?) {
        guard let message else { return }
        let encoded = message.encode()
        writeBytes(field: field, encoded, omitDefault: false)
    }
}

public struct ProtoReader {
    private let bytes: [UInt8]
    private var offset: Int = 0

    public init(_ data: Data) {
        self.bytes = [UInt8](data)
    }

    public var isAtEnd: Bool {
        offset >= bytes.count
    }

    public mutating func readVarint() throws -> UInt64 {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while offset < bytes.count {
            let b = bytes[offset]
            offset += 1
            result |= UInt64(b & 0x7F) << shift
            if (b & 0x80) == 0 {
                return result
            }
            shift += 7
            if shift >= 64 {
                throw ProtoWireError.invalidVarint
            }
        }
        throw ProtoWireError.truncated
    }

    public mutating func readTag() throws -> (field: UInt32, wireType: ProtoWireType)? {
        if isAtEnd { return nil }
        let raw = try readVarint()
        let field = UInt32(raw >> 3)
        let wtRaw = UInt8(raw & 0x07)
        guard let wt = ProtoWireType(rawValue: wtRaw) else {
            throw ProtoWireError.invalidWireType(wtRaw)
        }
        return (field, wt)
    }

    public mutating func readInt32() throws -> Int32 {
        Int32(truncatingIfNeeded: try readVarint())
    }

    public mutating func readInt64() throws -> Int64 {
        Int64(bitPattern: try readVarint())
    }

    public mutating func readUInt32() throws -> UInt32 {
        UInt32(truncatingIfNeeded: try readVarint())
    }

    public mutating func readUInt64() throws -> UInt64 {
        try readVarint()
    }

    public mutating func readBool() throws -> Bool {
        try readVarint() != 0
    }

    public mutating func readFixed32() throws -> UInt32 {
        guard offset + 4 <= bytes.count else { throw ProtoWireError.truncated }
        let v = UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
        offset += 4
        return v
    }

    public mutating func readFixed64() throws -> UInt64 {
        guard offset + 8 <= bytes.count else { throw ProtoWireError.truncated }
        var v: UInt64 = 0
        for i in 0..<8 {
            v |= UInt64(bytes[offset + i]) << (UInt64(i) * 8)
        }
        offset += 8
        return v
    }

    public mutating func readFloat() throws -> Float {
        Float(bitPattern: try readFixed32())
    }

    public mutating func readDouble() throws -> Double {
        Double(bitPattern: try readFixed64())
    }

    public mutating func readBytes() throws -> Data {
        let len = Int(try readVarint())
        guard len >= 0, offset + len <= bytes.count else {
            throw ProtoWireError.truncated
        }
        let slice = Data(bytes[offset..<(offset + len)])
        offset += len
        return slice
    }

    public mutating func readString() throws -> String {
        let data = try readBytes()
        guard let s = String(data: data, encoding: .utf8) else {
            throw ProtoWireError.invalidUTF8
        }
        return s
    }

    public mutating func skip(wireType: ProtoWireType) throws {
        switch wireType {
        case .varint:
            _ = try readVarint()
        case .fixed64:
            _ = try readFixed64()
        case .lengthDelimited:
            _ = try readBytes()
        case .fixed32:
            _ = try readFixed32()
        }
    }
}

public protocol ProtoMessage: Equatable, Sendable {
    init()
    func encode() -> Data
    static func decode(from data: Data) throws -> Self
}
