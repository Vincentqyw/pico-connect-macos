import SwiftUI
import AppKit
import ApplicationServices
import PicoConnectCore

@MainActor
final class MenuBarController: ObservableObject {
    @Published var isRunning = false
    @Published var config: ServerConfig
    @Published var displays: [MacDisplayDescriptor] = []
    @Published var discoveredPeers: [DiscoveredPeer] = []
    @Published var connectedHeadset: String?
    @Published var hasAccessibility = InputInjector.hasAccessibilityPermission
    @Published var hasScreenRecording = CGPreflightScreenCaptureAccess()
    @Published var logs: [String] = []

    private let displayManager = DisplayManager()
    private var server: PicoServer?
    private static let timestampFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    /// Persistent, timestamped log so field reports do not depend on keeping the
    /// menu bar popover open. Kept next to the official app's logs but in its own file.
    private var logFileURL: URL {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/PICO Connect", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("pico-connect-macos.log")
    }

    init() {
        self.config = ServerConfig.load()
        rotateLogIfNeeded()
        refreshDisplays()
        appendLog("PICO Connect macOS starting (gesture=\(config.pointerGestureMode.rawValue), handTracking=\(config.enableHandTracking), AX=\(InputInjector.hasAccessibilityPermission), screen=\(CGPreflightScreenCaptureAccess()))")
        // A menu-bar daemon should serve immediately after launch. The user can
        // still stop it from the popover to change capture settings.
        DispatchQueue.main.async { [weak self] in
            self?.startServer()
        }
    }

    func refreshStatus() {
        hasAccessibility = InputInjector.hasAccessibilityPermission
        hasScreenRecording = CGPreflightScreenCaptureAccess()
        refreshDisplays()
    }

    func refreshDisplays() {
        displays = displayManager.listDisplays()
    }

    func toggleServer() {
        if isRunning {
            stopServer()
        } else {
            startServer()
        }
    }

    func startServer() {
        guard !isRunning else { return }
        hasAccessibility = InputInjector.hasAccessibilityPermission
        hasScreenRecording = CGPreflightScreenCaptureAccess()
        let srv = PicoServer(config: config, displayManager: displayManager)
        srv.onLog = { [weak self] msg in
            Task { @MainActor in
                self?.appendLog(msg)
            }
        }
        srv.onPeerDiscovered = { [weak self] peer in
            Task { @MainActor in
                if self?.discoveredPeers.contains(peer) == false {
                    self?.discoveredPeers.append(peer)
                }
            }
        }
        srv.onSessionStatusChanged = { [weak self] status in
            Task { @MainActor in
                self?.connectedHeadset = status.isConnected ? "\(status.headsetName) (\(status.headsetModel.rawValue))" : nil
            }
        }
        do {
            try srv.start()
            self.server = srv
            self.isRunning = true
            try? config.save()
            appendLog("Server listening on TCP \(config.tcpPort) as \"\(config.hostName)\"")
        } catch {
            appendLog("Start failed: \(error.localizedDescription)")
        }
    }

    func stopServer() {
        server?.stop()
        server = nil
        isRunning = false
        connectedHeadset = nil
        refreshDisplays()
    }

    func addVirtualDisplay() {
        if let vd = displayManager.addVirtualDisplay(
            width: config.virtualDisplayWidth,
            height: config.virtualDisplayHeight,
            refreshRate: Double(config.fps)
        ) {
            appendLog("Added virtual display \(vd.name)")
            refreshDisplays()
        } else {
            appendLog("Virtual display creation failed")
        }
    }

    func removeAllVirtualDisplays() {
        displayManager.removeAllVirtualDisplays()
        refreshDisplays()
        appendLog("Removed all virtual displays")
    }

    func connectToPeer(_ peer: DiscoveredPeer) {
        server?.connect(to: peer.host, port: peer.port)
    }

    func applyGestureSettings() {
        server?.updateGestureSettings(
            mode: config.pointerGestureMode,
            sensitivity: config.trackpadSensitivity,
            naturalScroll: config.naturalScroll
        )
        try? config.save()
    }

    func requestAccessibilityPermission() {
        let key = "AXTrustedCheckOptionPrompt" as CFString
        let options = [key: kCFBooleanTrue!] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        openSystemSettings("Privacy_Accessibility")
        hasAccessibility = InputInjector.hasAccessibilityPermission
    }

    func requestScreenRecordingPermission() {
        _ = CGRequestScreenCaptureAccess()
        openSystemSettings("Privacy_ScreenCapture")
        hasScreenRecording = CGPreflightScreenCaptureAccess()
    }

    func openSystemSettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    private func appendLog(_ line: String) {
        logs.append(line)
        if logs.count > 100 {
            logs.removeFirst(logs.count - 100)
        }
        let stamped = "\(Self.timestampFormatter.string(from: Date())) \(line)\n"
        let url = logFileURL
        if let data = stamped.data(using: .utf8) {
            if FileManager.default.fileExists(atPath: url.path),
               let handle = try? FileHandle(forWritingTo: url) {
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
                try? handle.close()
            } else {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    private func rotateLogIfNeeded() {
        let url = logFileURL
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? NSNumber,
              size.intValue > 5 * 1024 * 1024 else { return }
        let old = url.deletingLastPathComponent().appendingPathComponent("pico-connect-macos.log.old")
        try? FileManager.default.removeItem(at: old)
        try? FileManager.default.moveItem(at: url, to: old)
    }

}

@main
struct PicoConnectMenuBarApp: App {
    @StateObject private var controller = MenuBarController()
    @State private var showLogs = false

    var body: some Scene {
        MenuBarExtra("PICO Connect", systemImage: controller.isRunning ? "visionpro.fill" : "visionpro") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Circle()
                        .fill(controller.isRunning ? Color.green : Color.gray)
                        .frame(width: 8, height: 8)
                    Text(controller.isRunning ? "Running (Port \(controller.config.tcpPort))" : "Stopped")
                        .font(.headline)
                    Spacer()
                    Button(controller.isRunning ? "Stop" : "Start") {
                        controller.toggleServer()
                    }
                    .buttonStyle(.borderedProminent)
                }

                if let hmd = controller.connectedHeadset {
                    Text("Connected: \(hmd)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if hmd.contains("Space Pro") {
                        Text("PICO Space Pro does not send bare-hand pointer data while desktop streaming. Use controllers or a mouse/keyboard.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if !controller.hasScreenRecording {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text("Screen Recording required for streaming")
                            .font(.caption)
                        Spacer()
                        Button("Grant") {
                            controller.requestScreenRecordingPermission()
                        }
                        .font(.caption)
                    }
                }

                if !controller.hasAccessibility {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text("Accessibility required for remote control")
                            .font(.caption)
                        Spacer()
                        Button("Grant") {
                            controller.requestAccessibilityPermission()
                        }
                        .font(.caption)
                    }
                }

                Divider()

                HStack {
                    Text("Name")
                        .font(.subheadline)
                    TextField("Host Name", text: $controller.config.hostName)
                        .textFieldStyle(.roundedBorder)
                        .disabled(controller.isRunning)
                }

                Picker("Codec", selection: $controller.config.codec) {
                    Text("H.265 (HEVC)").tag(VideoCodecType.hevc)
                    Text("H.264 (AVC)").tag(VideoCodecType.avc)
                }
                .pickerStyle(.segmented)
                .disabled(controller.isRunning)

                HStack {
                    Text("FPS")
                    Spacer()
                    Picker("", selection: $controller.config.fps) {
                        Text("60").tag(60)
                        Text("72").tag(72)
                        Text("90").tag(90)
                    }
                    .labelsHidden()
                    .frame(width: 80)
                    .disabled(controller.isRunning)

                    Text("Bitrate")
                    Picker("", selection: $controller.config.bitrateKbps) {
                        Text("20M").tag(20_000)
                        Text("30M").tag(30_000)
                        Text("60M").tag(60_000)
                        Text("100M").tag(100_000)
                    }
                    .labelsHidden()
                    .frame(width: 85)
                    .disabled(controller.isRunning)
                }

                Toggle("Clipboard Sync", isOn: $controller.config.enableClipboardSync)

                VStack(alignment: .leading, spacing: 4) {
                    Picker("Audio", selection: $controller.config.audioOutputMode) {
                        Text("Headset Only").tag(AudioOutputMode.headset)
                        Text("Both").tag(AudioOutputMode.both)
                        Text("Mac Only").tag(AudioOutputMode.mac)
                    }
                    .pickerStyle(.segmented)
                    .disabled(controller.isRunning)
                    .onChange(of: controller.config.audioOutputMode) { _, newMode in
                        controller.config.enableAudioStreaming = newMode.streamsToHeadset
                    }

                    if controller.config.audioOutputMode == .headset {
                        Text("Auto-mutes Mac speakers while streaming; restores on disconnect.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Picker("Gesture", selection: $controller.config.pointerGestureMode) {
                        Text("Indirect Trackpad").tag(PointerGestureMode.trackpad)
                        Text("Direct Ray").tag(PointerGestureMode.direct)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: controller.config.pointerGestureMode) { _, _ in
                        controller.applyGestureSettings()
                    }

                    if controller.config.pointerGestureMode == .trackpad {
                        HStack(spacing: 6) {
                            Text("Speed")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Slider(value: $controller.config.trackpadSensitivity, in: 0.6...3.0, step: 0.1)
                                .controlSize(.small)
                                .onChange(of: controller.config.trackpadSensitivity) { _, _ in
                                    controller.applyGestureSettings()
                                }
                            Text(String(format: "%.1fx", controller.config.trackpadSensitivity))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 28, alignment: .trailing)
                        }
                        Text("Experimental air trackpad: pinch+slide moves cursor; tap=click, double-pinch+drag=drag, 2-finger=scroll/zoom/right-click.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("Linux-compatible absolute pointer; tap/pinch=click, hold=right click, pinch+move=drag. Bare-hand input needs the headset to forward pointer events (Space Pro does not in desktop streaming).")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Divider()

                HStack {
                    Text("Displays (\(controller.displays.count))")
                        .font(.subheadline.bold())
                    Spacer()
                    Button("+ Virtual 1080p") {
                        controller.addVirtualDisplay()
                    }
                    .disabled(!VirtualDisplayManager.isSupported)
                }

                ForEach(controller.displays, id: \.displayIDString) { d in
                    HStack {
                        Image(systemName: d.isVirtual ? "rectangle.dashed" : "display")
                        Text("\(d.name) (\(d.pixelWidth)x\(d.pixelHeight))")
                            .font(.caption)
                    }
                }

                if !controller.discoveredPeers.isEmpty {
                    Divider()
                    Text("Discovered Headsets")
                        .font(.subheadline.bold())
                    ForEach(controller.discoveredPeers, id: \.id) { peer in
                        Button("Connect \(peer.id) (\(peer.host))") {
                            controller.connectToPeer(peer)
                        }
                    }
                }

                DisclosureGroup("Logs (\(controller.logs.count))", isExpanded: $showLogs) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(controller.logs.suffix(25).enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    .frame(maxHeight: 120)
                }
                .font(.caption)

                Divider()

                HStack {
                    Button("Screen Permission") {
                        controller.openSystemSettings("Privacy_ScreenCapture")
                    }
                    .font(.caption)
                    Spacer()
                    Button("Quit") {
                        controller.stopServer()
                        NSApplication.shared.terminate(nil)
                    }
                }
            }
            .padding(12)
            .frame(width: 340)
            .onAppear {
                controller.refreshStatus()
            }
        }
        .menuBarExtraStyle(.window)
    }
}
