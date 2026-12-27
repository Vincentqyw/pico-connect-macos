import Foundation
import PicoConnectCore

func printUsage() {
    print("""
    pico-connect-macos — Native macOS PICO Connect streaming server (v20.6.7 / 10.6.x compatible)

    USAGE:
      pico-connect-macos [OPTIONS]

    OPTIONS:
      --port <PORT>            TCP listening port (default: 56137)
      --name <HOST_NAME>       Advertised Mac name shown on the PICO headset
      --codec <h265|h264>      Hardware VideoToolbox codec (default: h265)
      --fps <INT>              Target frame rate (default: 60)
      --bitrate <KBPS>         Target bitrate in kbps (default: 60000)
      --unlock-bitrate         Allow Wi-Fi bitrates up to 300000 kbps
      --protocol <auto|modern20|legacy10>
                               Protocol dialect (default: auto)
      --connect <HOST[:PORT]>  Actively dial a PICO headset IP
      --virtual-display        Create a virtual display on startup (1920x1080)
      --no-clipboard           Disable bidirectional clipboard sync
      --audio-output <headset|both|mac>
                               Audio routing: headset (mute Mac, default), both, or mac
      --no-audio               Shortcut for --audio-output mac
      --gesture-mode <trackpad|direct>
                               Bare-hand control: direct ray (Linux-compatible, default) or trackpad
      --trackpad-sensitivity <FLOAT>
                               Indirect trackpad cursor speed multiplier (0.5-3.0, default: 1.5)
      --no-hand-tracking       Disable advertised hand-tracking support (default: enabled)
      --list-displays          List detected macOS displays and exit
      -h, --help               Show this help message
    """)
}

var config = ServerConfig.load()
var connectTarget: String?
var listDisplaysOnly = false

let args = Array(CommandLine.arguments.dropFirst())
var i = 0
while i < args.count {
    let arg = args[i]
    switch arg {
    case "-h", "--help":
        printUsage()
        exit(0)
    case "--list-displays":
        listDisplaysOnly = true
    case "--port":
        i += 1
        if i < args.count, let p = UInt16(args[i]) { config.tcpPort = p }
    case "--name":
        i += 1
        if i < args.count { config.hostName = args[i] }
    case "--codec":
        i += 1
        if i < args.count, let c = VideoCodecType(rawValue: args[i].lowercased()) { config.codec = c }
    case "--fps":
        i += 1
        if i < args.count, let f = Int(args[i]) { config.fps = max(15, min(120, f)) }
    case "--bitrate":
        i += 1
        if i < args.count, let b = Int(args[i]) { config.bitrateKbps = b }
    case "--unlock-bitrate":
        config.unlockHighBitrate = true
    case "--protocol":
        i += 1
        if i < args.count, let pf = ProtocolFlavor(rawValue: args[i].lowercased()) { config.protocolFlavor = pf }
    case "--connect":
        i += 1
        if i < args.count { connectTarget = args[i] }
    case "--virtual-display":
        config.createVirtualDisplayOnStart = true
    case "--no-clipboard":
        config.enableClipboardSync = false
    case "--audio-output":
        i += 1
        if i < args.count, let mode = AudioOutputMode(rawValue: args[i].lowercased()) {
            config.audioOutputMode = mode
            config.enableAudioStreaming = mode.streamsToHeadset
        }
    case "--no-audio":
        config.audioOutputMode = .mac
        config.enableAudioStreaming = false
    case "--gesture-mode":
        i += 1
        if i < args.count, let mode = PointerGestureMode(rawValue: args[i].lowercased()) {
            config.pointerGestureMode = mode
        }
    case "--trackpad-sensitivity":
        i += 1
        if i < args.count, let sens = Double(args[i]) {
            config.trackpadSensitivity = min(max(0.5, sens), 3.0)
        }
    case "--no-hand-tracking":
        config.enableHandTracking = false
    default:
        fputs("Unknown option: \(arg)\n", stderr)
        printUsage()
        exit(2)
    }
    i += 1
}

let displayManager = DisplayManager()

if listDisplaysOnly {
    let displays = displayManager.listDisplays()
    print("Detected macOS Displays (\(displays.count)) | CGVirtualDisplay supported: \(VirtualDisplayManager.isSupported)")
    for d in displays {
        let tag = d.isPrimary ? " [Primary]" : (d.isVirtual ? " [Virtual]" : "")
        print("  - ID=\(d.displayIDString) \"\(d.name)\"\(tag) \(d.pixelWidth)x\(d.pixelHeight) @ \(Int(d.refreshRate))Hz (scale \(String(format: "%.1f", d.scale))x, origin \(Int(d.bounds.origin.x)),\(Int(d.bounds.origin.y)))")
    }
    exit(0)
}

if !InputInjector.hasAccessibilityPermission {
    print("[Warning] Accessibility permission is not granted. Remote mouse/keyboard control requires enabling this binary in System Settings > Privacy & Security > Accessibility.")
}

let server = PicoServer(config: config, displayManager: displayManager)
server.onLog = { line in
    print(line)
    fflush(stdout)
}

do {
    try server.start()
    print("pico-connect-macos started on port \(config.tcpPort) as \"\(config.hostName)\" (codec=\(config.codec.rawValue), \(config.fps)fps, \(config.clampedBitrateKbps)kbps, audio=\(config.audioOutputMode.rawValue), gesture=\(config.pointerGestureMode.rawValue))")
    if let target = connectTarget {
        let parts = target.split(separator: ":")
        let host = String(parts[0])
        let port = parts.count > 1 ? (UInt16(parts[1]) ?? TransportConstants.defaultTCPPort) : TransportConstants.defaultTCPPort
        server.connect(to: host, port: port)
    }
} catch {
    fputs("Failed to start server: \(error.localizedDescription)\n", stderr)
    exit(1)
}

let shutdown: () -> Void = {
    print("\nShutting down pico-connect-macos...")
    server.stop()
    exit(0)
}

let sigInt = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
signal(SIGINT, SIG_IGN)
sigInt.setEventHandler(handler: shutdown)
sigInt.resume()

let sigTerm = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
signal(SIGTERM, SIG_IGN)
sigTerm.setEventHandler(handler: shutdown)
sigTerm.resume()

RunLoop.main.run()
