import SwiftUI
import PicoConnectCore

@MainActor
final class MenuBarController: ObservableObject {
    @Published var isRunning = false
    @Published var config: ServerConfig
    @Published var displays: [MacDisplayDescriptor] = []
    @Published var discoveredPeers: [DiscoveredPeer] = []
    @Published var connectedHeadset: String?
    @Published var logs: [String] = []

    private let displayManager = DisplayManager()
    private var server: PicoServer?

    init() {
        self.config = ServerConfig.load()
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
            appendLog("Server listening on TCP \(config.tcpPort)")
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

    private func appendLog(_ line: String) {
        logs.append(line)
        if logs.count > 100 {
            logs.removeFirst(logs.count - 100)
        }
    }
}

@main
struct PicoConnectMenuBarApp: App {
    @StateObject private var controller = MenuBarController()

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
                }

                Divider()

                Picker("Codec", selection: $controller.config.codec) {
                    Text("H.265 (HEVC)").tag(VideoCodecType.hevc)
                    Text("H.264 (AVC)").tag(VideoCodecType.avc)
                }
                .pickerStyle(.segmented)

                HStack {
                    Text("FPS: \(controller.config.fps)")
                    Spacer()
                    Picker("", selection: $controller.config.fps) {
                        Text("60").tag(60)
                        Text("72").tag(72)
                        Text("90").tag(90)
                    }
                    .labelsHidden()
                    .frame(width: 90)
                }

                Toggle("Clipboard Sync", isOn: $controller.config.enableClipboardSync)
                Toggle("System Audio (48kHz PCM)", isOn: $controller.config.enableAudioStreaming)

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

                Divider()

                HStack {
                    Button("Remove Virtual Displays") {
                        controller.removeAllVirtualDisplays()
                    }
                    Spacer()
                    Button("Quit") {
                        controller.stopServer()
                        NSApplication.shared.terminate(nil)
                    }
                }
            }
            .padding(12)
            .frame(width: 310)
        }
        .menuBarExtraStyle(.window)
    }
}
