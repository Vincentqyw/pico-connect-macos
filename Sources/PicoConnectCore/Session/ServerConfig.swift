import Foundation

/// Configuration for the PICO Connect macOS server, persisted as JSON.
public struct ServerConfig: Codable, Equatable, Sendable {
    public static let defaultWifiBitrateKbps = 60_000
    public static let maxUnlockedWifiBitrateKbps = 300_000
    public static let defaultUSBBitrateKbps = 20_000

    public var hostName: String
    public var serviceID: String
    public var tcpPort: UInt16
    public var codec: VideoCodecType
    public var fps: Int
    public var bitrateKbps: Int
    public var unlockHighBitrate: Bool
    public var protocolFlavor: ProtocolFlavor
    public var enableClipboardSync: Bool
    public var enableAudioStreaming: Bool
    public var enablePCH: Bool
    public var autoAcceptConnections: Bool
    public var createVirtualDisplayOnStart: Bool
    public var virtualDisplayWidth: Int
    public var virtualDisplayHeight: Int

    public init(
        hostName: String = Host.current().localizedName ?? ProcessInfo.processInfo.hostName,
        serviceID: String = ServerConfig.generateServiceID(),
        tcpPort: UInt16 = TransportConstants.defaultTCPPort,
        codec: VideoCodecType = .hevc,
        fps: Int = 60,
        bitrateKbps: Int = ServerConfig.defaultWifiBitrateKbps,
        unlockHighBitrate: Bool = false,
        protocolFlavor: ProtocolFlavor = .auto,
        enableClipboardSync: Bool = true,
        enableAudioStreaming: Bool = true,
        enablePCH: Bool = false,
        autoAcceptConnections: Bool = true,
        createVirtualDisplayOnStart: Bool = false,
        virtualDisplayWidth: Int = 1920,
        virtualDisplayHeight: Int = 1080
    ) {
        self.hostName = hostName
        self.serviceID = serviceID
        self.tcpPort = tcpPort
        self.codec = codec
        self.fps = fps
        self.bitrateKbps = bitrateKbps
        self.unlockHighBitrate = unlockHighBitrate
        self.protocolFlavor = protocolFlavor
        self.enableClipboardSync = enableClipboardSync
        self.enableAudioStreaming = enableAudioStreaming
        self.enablePCH = enablePCH
        self.autoAcceptConnections = autoAcceptConnections
        self.createVirtualDisplayOnStart = createVirtualDisplayOnStart
        self.virtualDisplayWidth = virtualDisplayWidth
        self.virtualDisplayHeight = virtualDisplayHeight
    }

    public var effectiveMaxBitrateKbps: Int {
        unlockHighBitrate ? Self.maxUnlockedWifiBitrateKbps : Self.defaultWifiBitrateKbps
    }

    public var clampedBitrateKbps: Int {
        min(max(2_000, bitrateKbps), effectiveMaxBitrateKbps)
    }

    public static func generateServiceID() -> String {
        let hex = String(format: "%08x", UInt32.random(in: 0...UInt32.max))
        return "xre_\(hex)"
    }

    public static var defaultConfigURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport.appendingPathComponent("pico-connect-macos/config.json")
    }

    public static func load(from url: URL = defaultConfigURL) -> ServerConfig {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(ServerConfig.self, from: data) else {
            return ServerConfig()
        }
        return decoded
    }

    public func save(to url: URL = defaultConfigURL) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(self)
        try data.write(to: url, options: .atomic)
    }
}
