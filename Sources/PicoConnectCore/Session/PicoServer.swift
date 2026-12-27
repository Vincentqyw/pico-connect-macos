import Foundation

/// Top-level coordinator running TCP listener, UDP broadcast discovery, Bonjour/mDNS discovery,
/// virtual display lifecycle, automatic HMD dialing, and active `PeerSession` instances.
public final class PicoServer: @unchecked Sendable {
    public let config: ServerConfig
    public let displayManager: DisplayManager
    public var autoDialDiscovered: Bool = true

    private let listener: PicoTCPListener
    private let udpDiscovery: UDPBroadcastDiscovery
    private let bonjourDiscovery: BonjourDiscovery
    private let lock = NSLock()
    private var sessions: [ObjectIdentifier: PeerSession] = [:]
    private var discoveredPeers: [String: DiscoveredPeer] = [:]
    private var dialedEndpoints: Set<String> = []
    private var isRunning = false

    public var onLog: ((String) -> Void)?
    public var onPeerDiscovered: ((DiscoveredPeer) -> Void)?
    public var onSessionStatusChanged: ((PeerSessionStatus) -> Void)?

    public init(config: ServerConfig = ServerConfig(), displayManager: DisplayManager = DisplayManager()) {
        self.config = config
        self.displayManager = displayManager
        self.listener = PicoTCPListener(port: config.tcpPort)
        self.udpDiscovery = UDPBroadcastDiscovery(serviceID: config.serviceID, tcpPort: config.tcpPort)
        self.bonjourDiscovery = BonjourDiscovery(serviceID: config.serviceID, tcpPort: config.tcpPort)
    }

    public func start() throws {
        lock.lock()
        guard !isRunning else {
            lock.unlock()
            return
        }
        isRunning = true
        lock.unlock()

        if config.createVirtualDisplayOnStart {
            if let vd = displayManager.addVirtualDisplay(
                width: config.virtualDisplayWidth,
                height: config.virtualDisplayHeight,
                refreshRate: Double(config.fps)
            ) {
                log("Created startup virtual display: \(vd.name) (\(vd.pixelWidth)x\(vd.pixelHeight))")
            } else {
                log("Virtual display creation unavailable on this macOS environment")
            }
        }

        listener.onReady = { [weak self] port in
            self?.log("Listening on TCP port \(port) (service_id=\(self?.config.serviceID ?? ""))")
        }
        listener.onAccept = { [weak self] peer in
            self?.log("Accepted incoming TCP connection from \(peer.peerDescription)")
            self?.attachSession(for: peer, initiateHandshake: false, endpointKey: nil)
        }
        try listener.start()

        udpDiscovery.onPeerDiscovered = { [weak self] peer in
            self?.handleDiscoveredPeer(peer)
        }
        udpDiscovery.start()

        bonjourDiscovery.onPeerDiscovered = { [weak self] peer in
            self?.handleDiscoveredPeer(peer)
        }
        bonjourDiscovery.start()
    }

    public func stop() {
        lock.lock()
        guard isRunning else {
            lock.unlock()
            return
        }
        isRunning = false
        let activeSessions = Array(sessions.values)
        sessions.removeAll()
        dialedEndpoints.removeAll()
        lock.unlock()

        udpDiscovery.stop()
        bonjourDiscovery.stop()
        listener.stop()
        for session in activeSessions {
            session.stop()
        }
        displayManager.removeAllVirtualDisplays()
        log("Server stopped")
    }

    public func connect(to host: String, port: UInt16 = TransportConstants.defaultTCPPort) {
        let key = "\(host):\(port)"
        lock.lock()
        dialedEndpoints.insert(key)
        lock.unlock()
        dialPeer(host: host, port: port, endpointKey: key)
    }

    public func updateGestureSettings(mode: PointerGestureMode, sensitivity: Double, naturalScroll: Bool) {
        lock.lock()
        let activeSessions = Array(sessions.values)
        lock.unlock()
        for session in activeSessions {
            session.updateGestureSettings(mode: mode, sensitivity: sensitivity, naturalScroll: naturalScroll)
        }
    }

    private func handleDiscoveredPeer(_ peer: DiscoveredPeer) {
        let endpointKey = "\(peer.host):\(peer.port)"
        lock.lock()
        let prev = discoveredPeers[peer.id]
        let isNew = prev?.host != peer.host || prev?.port != peer.port
        discoveredPeers[peer.id] = peer
        let shouldDial = autoDialDiscovered && isRunning && dialedEndpoints.insert(endpointKey).inserted
        lock.unlock()

        if isNew {
            log("Discovered PICO HMD via \(peer.source): \(peer.id) at \(endpointKey)")
            onPeerDiscovered?(peer)
        }

        if shouldDial {
            dialPeer(host: peer.host, port: peer.port, endpointKey: endpointKey)
        }
    }

    private func dialPeer(host: String, port: UInt16, endpointKey: String) {
        log("Dialing PICO HMD at \(endpointKey) (PRC1=\(config.protocolFlavor.usesPRC1))...")
        let peer = PicoTCPListener.dial(host: host, port: port, enablePRC1: config.protocolFlavor.usesPRC1)
        attachSession(for: peer, initiateHandshake: true, endpointKey: endpointKey)
    }

    private func attachSession(for peer: PeerConnection, initiateHandshake: Bool, endpointKey: String?) {
        let session = PeerSession(
            config: config,
            connection: peer,
            displayManager: displayManager
        )
        let id = ObjectIdentifier(session)
        session.onLog = { [weak self] msg in self?.onLog?(msg) }
        session.onStatusChanged = { [weak self] st in self?.onSessionStatusChanged?(st) }
        session.onEnded = { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.sessions.removeValue(forKey: id)
            self.lock.unlock()
            if let key = endpointKey {
                // Brief 3s cooldown before allowing automatic redial on next discovery broadcast
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3.0) { [weak self] in
                    guard let self else { return }
                    self.lock.lock()
                    self.dialedEndpoints.remove(key)
                    self.lock.unlock()
                }
            }
        }

        lock.lock()
        sessions[id] = session
        lock.unlock()

        if !initiateHandshake {
            peer.start()
        }
        session.start(initiateHandshake: initiateHandshake)
    }

    private func log(_ message: String) {
        onLog?("[Server] \(message)")
    }
}
