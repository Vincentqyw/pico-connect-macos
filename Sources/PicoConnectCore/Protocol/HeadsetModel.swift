import Foundation

/// PICO headset model identification and capabilities (ported from `pico-connect-linux/src/headset.rs`).
public enum HeadsetModel: String, CaseIterable, Codable, Sendable {
    case pico4Ultra = "PICO 4 Ultra"
    case pico4Pro = "PICO 4 Pro"
    case pico4 = "PICO 4"
    case picoNeo3 = "PICO Neo 3"
    case picoSpacePro = "PICO Space Pro"
    case unknown = "PICO Headset"

    public static func identify(productName: String, deviceName: String) -> HeadsetModel {
        let combined = "\(productName) \(deviceName)".lowercased()
        // Codenames reported in DeviceInfo.device_name (see pico-connect-linux/src/headset.rs):
        // swan = Space Pro (B3110), sparrow = PICO 4 Ultra (A9210), phoenix = PICO 4, hawk = PICO 4 Pro.
        if combined.contains("swan") || combined.contains("b3110") || combined.contains("space pro") {
            return .picoSpacePro
        }
        if combined.contains("ultra") || combined.contains("a9210") || combined.contains("sparrow") {
            return .pico4Ultra
        }
        if combined.contains("space") {
            return .picoSpacePro
        }
        if combined.contains("pico 4 pro") || combined.contains("a8150") || combined.contains("hawk") {
            return .pico4Pro
        }
        if combined.contains("pico 4") || combined.contains("a8110") || combined.contains("phoenix") {
            return .pico4
        }
        if combined.contains("neo 3") || combined.contains("neo3") || combined.contains("a7h10") {
            return .picoNeo3
        }
        return .unknown
    }

    public var maxDesktopDisplays: Int {
        switch self {
        case .pico4Ultra, .picoSpacePro: return 3
        case .pico4Pro, .pico4: return 3
        case .picoNeo3: return 1
        case .unknown: return 3
        }
    }

    public var supportsHEVC: Bool { true }
}

/// Wire protocol dialect: Modern (PICO Connect 20.6.x) vs Legacy (PICO Connect 10.6.x).
public enum ProtocolFlavor: String, Codable, Sendable, CaseIterable {
    case auto
    case modern20
    case legacy10

    public var appVersionName: String {
        switch self {
        case .legacy10: return "10.6.7"
        case .auto, .modern20: return "20.6.7.8"
        }
    }

    public var usesPRC1: Bool {
        switch self {
        case .legacy10: return false
        case .auto, .modern20: return true
        }
    }

    public var usesLegacy48ByteVideoHeader: Bool {
        self == .legacy10
    }
}
