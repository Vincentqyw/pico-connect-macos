import Foundation

/// Audio routing mode while streaming desktop to a PICO headset.
public enum AudioOutputMode: String, Codable, CaseIterable, Sendable {
    /// Stream audio to PICO headset and automatically mute Mac output speakers while streaming.
    case headset = "headset"
    /// Stream audio to PICO headset while keeping Mac speakers playing.
    case both = "both"
    /// Do not stream audio to PICO headset; keep playback on Mac speakers/headphones only.
    case mac = "mac"

    public var streamsToHeadset: Bool {
        self != .mac
    }

    public var mutesMacOutput: Bool {
        self == .headset
    }

    public var picoConfigOutputValue: String {
        switch self {
        case .headset: return "hmd"
        case .both: return "both"
        case .mac: return "pc"
        }
    }
}

/// Bare-hand and pointer interaction mode for controlling macOS from the PICO headset.
public enum PointerGestureMode: String, Codable, CaseIterable, Sendable {
    /// Indirect air-trackpad mode (recommended for bare hands):
    /// hover does not jump the cursor; pinch-and-slide moves the Mac cursor relatively with
    /// smooth acceleration, quick pinch = left click, double-pinch & drag = left drag,
    /// long pinch = right click.
    case trackpad = "trackpad"
    /// Direct / raycast mode with bare-hand anti-jitter smoothing and early pinch-slop lock.
    case direct = "direct"
}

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
    public var audioOutputMode: AudioOutputMode
    /// Advertised to the headset as `game.handTracking`, matching the official app
    /// and pico-connect-linux. This only advertises support: PICO Space Pro still
    /// does not forward hand-pointer or hand-joint data during desktop streaming.
    public var enableHandTracking: Bool
    public var pointerGestureMode: PointerGestureMode
    public var trackpadSensitivity: Double
    public var naturalScroll: Bool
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
        audioOutputMode: AudioOutputMode = .headset,
        enableHandTracking: Bool = true,
        pointerGestureMode: PointerGestureMode = .direct,
        trackpadSensitivity: Double = 1.5,
        naturalScroll: Bool = true,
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
        self.audioOutputMode = enableAudioStreaming ? audioOutputMode : .mac
        self.enableHandTracking = enableHandTracking
        self.pointerGestureMode = pointerGestureMode
        self.trackpadSensitivity = min(max(0.5, trackpadSensitivity), 3.0)
        self.naturalScroll = naturalScroll
        self.enablePCH = enablePCH
        self.autoAcceptConnections = autoAcceptConnections
        self.createVirtualDisplayOnStart = createVirtualDisplayOnStart
        self.virtualDisplayWidth = virtualDisplayWidth
        self.virtualDisplayHeight = virtualDisplayHeight
    }

    private enum CodingKeys: String, CodingKey {
        case hostName, serviceID, tcpPort, codec, fps, bitrateKbps, unlockHighBitrate
        case protocolFlavor, enableClipboardSync, enableAudioStreaming, audioOutputMode
        case enableHandTracking, pointerGestureMode, trackpadSensitivity, naturalScroll
        case enablePCH, autoAcceptConnections, createVirtualDisplayOnStart
        case virtualDisplayWidth, virtualDisplayHeight
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = ServerConfig()
        self.hostName = try c.decodeIfPresent(String.self, forKey: .hostName) ?? defaults.hostName
        self.serviceID = try c.decodeIfPresent(String.self, forKey: .serviceID) ?? defaults.serviceID
        self.tcpPort = try c.decodeIfPresent(UInt16.self, forKey: .tcpPort) ?? defaults.tcpPort
        self.codec = try c.decodeIfPresent(VideoCodecType.self, forKey: .codec) ?? defaults.codec
        self.fps = try c.decodeIfPresent(Int.self, forKey: .fps) ?? defaults.fps
        self.bitrateKbps = try c.decodeIfPresent(Int.self, forKey: .bitrateKbps) ?? defaults.bitrateKbps
        self.unlockHighBitrate = try c.decodeIfPresent(Bool.self, forKey: .unlockHighBitrate) ?? defaults.unlockHighBitrate
        self.protocolFlavor = try c.decodeIfPresent(ProtocolFlavor.self, forKey: .protocolFlavor) ?? defaults.protocolFlavor
        self.enableClipboardSync = try c.decodeIfPresent(Bool.self, forKey: .enableClipboardSync) ?? defaults.enableClipboardSync
        let decodedAudioEnabled = try c.decodeIfPresent(Bool.self, forKey: .enableAudioStreaming) ?? defaults.enableAudioStreaming
        self.enableAudioStreaming = decodedAudioEnabled
        self.audioOutputMode = try c.decodeIfPresent(AudioOutputMode.self, forKey: .audioOutputMode)
            ?? (decodedAudioEnabled ? .headset : .mac)
        self.enableHandTracking = try c.decodeIfPresent(Bool.self, forKey: .enableHandTracking) ?? defaults.enableHandTracking
        self.pointerGestureMode = try c.decodeIfPresent(PointerGestureMode.self, forKey: .pointerGestureMode) ?? defaults.pointerGestureMode
        let decodedSens = try c.decodeIfPresent(Double.self, forKey: .trackpadSensitivity) ?? defaults.trackpadSensitivity
        self.trackpadSensitivity = min(max(0.5, decodedSens), 3.0)
        self.naturalScroll = try c.decodeIfPresent(Bool.self, forKey: .naturalScroll) ?? defaults.naturalScroll
        self.enablePCH = try c.decodeIfPresent(Bool.self, forKey: .enablePCH) ?? defaults.enablePCH
        self.autoAcceptConnections = try c.decodeIfPresent(Bool.self, forKey: .autoAcceptConnections) ?? defaults.autoAcceptConnections
        self.createVirtualDisplayOnStart = try c.decodeIfPresent(Bool.self, forKey: .createVirtualDisplayOnStart) ?? defaults.createVirtualDisplayOnStart
        self.virtualDisplayWidth = try c.decodeIfPresent(Int.self, forKey: .virtualDisplayWidth) ?? defaults.virtualDisplayWidth
        self.virtualDisplayHeight = try c.decodeIfPresent(Int.self, forKey: .virtualDisplayHeight) ?? defaults.virtualDisplayHeight
    }

    public var shouldStreamAudioToHeadset: Bool {
        enableAudioStreaming && audioOutputMode.streamsToHeadset
    }

    public var shouldMuteMacWhileStreaming: Bool {
        shouldStreamAudioToHeadset && audioOutputMode.mutesMacOutput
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
