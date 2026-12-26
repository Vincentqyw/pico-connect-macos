import Foundation
import Network

/// Bounded lossy video queue with stale-frame purging (`120ms`) and IDR keyframe resync,
/// matching `pico-connect-linux/src/transport/tcp.rs`.
public final class BoundedVideoQueue: @unchecked Sendable {
    public static let maxPackets = 8
    public static let maxBytes = 16 * 1024 * 1024
    public static let staleAgeSeconds: TimeInterval = 0.120

    private struct Entry {
        let packet: TransportPacket
        let enqueuedAt: Date
    }

    private let lock = NSLock()
    private var items: [Entry] = []
    private var totalBytes = 0

    public init() {}

    public var isEmpty: Bool {
        lock.lock()
        defer { lock.unlock() }
        return items.isEmpty
    }

    @discardableResult
    public func push(_ packet: TransportPacket) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if items.count >= Self.maxPackets || totalBytes + packet.payload.count > Self.maxBytes {
            if let first = items.first, Date().timeIntervalSince(first.enqueuedAt) > Self.staleAgeSeconds {
                items.removeAll()
                totalBytes = 0
            } else {
                return false
            }
        }
        totalBytes += packet.payload.count
        items.append(Entry(packet: packet, enqueuedAt: Date()))
        return true
    }

    public func pop() -> (packet: TransportPacket, age: TimeInterval)? {
        lock.lock()
        defer { lock.unlock() }
        guard !items.isEmpty else { return nil }
        let entry = items.removeFirst()
        totalBytes = max(0, totalBytes - entry.packet.payload.count)
        return (entry.packet, Date().timeIntervalSince(entry.enqueuedAt))
    }

    @discardableResult
    public func purgeAll() -> (droppedPackets: Int, droppedBytes: Int) {
        lock.lock()
        defer { lock.unlock() }
        let count = items.count
        let bytes = totalBytes
        items.removeAll()
        totalBytes = 0
        return (count, bytes)
    }

    @discardableResult
    public func purgeIfStale(maxAge: TimeInterval = staleAgeSeconds) -> (droppedPackets: Int, droppedBytes: Int) {
        lock.lock()
        defer { lock.unlock() }
        guard let first = items.first, Date().timeIntervalSince(first.enqueuedAt) > maxAge else {
            return (0, 0)
        }
        let count = items.count
        let bytes = totalBytes
        items.removeAll()
        totalBytes = 0
        return (count, bytes)
    }
}

/// Transport abstraction implemented by `PeerConnection` (TCP/Network.framework)
/// and `InMemoryPeerTransport` (for deterministic in-process protocol testing).
public protocol PeerTransport: AnyObject, Sendable {
    var peerDescription: String { get }
    var onPacket: ((TransportPacket) -> Void)? { get set }
    var onDisconnect: ((Error?) -> Void)? { get set }
    var onKeyframeResyncRequested: (() -> Void)? { get set }
    func sendControl(channel: UInt8, payload: Data)
    @discardableResult func trySendAudio(channel: UInt8, payload: Data) -> Bool
    @discardableResult func trySendVideo(channel: UInt8, payload: Data) -> Bool
    func close(error: Error?)
}

/// Deterministic paired in-memory transport using the exact same `PacketFraming` wire codec
/// as TCP, allowing full end-to-end `PeerSession` handshake testing without network sockets.
public final class InMemoryPeerTransport: PeerTransport, @unchecked Sendable {
    public let peerDescription: String
    public var onPacket: ((TransportPacket) -> Void)?
    public var onDisconnect: ((Error?) -> Void)?
    public var onKeyframeResyncRequested: (() -> Void)?

    private weak var peer: InMemoryPeerTransport?
    private let queue = DispatchQueue(label: "com.pico.connect.inmemory.\(UUID().uuidString)")
    private let decoder = PacketDecoder()

    private init(peerDescription: String) {
        self.peerDescription = peerDescription
    }

    public static func makePair() -> (server: InMemoryPeerTransport, client: InMemoryPeerTransport) {
        let s = InMemoryPeerTransport(peerDescription: "inmemory-client")
        let c = InMemoryPeerTransport(peerDescription: "inmemory-server")
        s.peer = c
        c.peer = s
        return (s, c)
    }

    public func sendControl(channel: UInt8, payload: Data) {
        deliver(channel: channel, payload: payload)
    }

    @discardableResult
    public func trySendAudio(channel: UInt8, payload: Data) -> Bool {
        deliver(channel: channel, payload: payload)
        return true
    }

    @discardableResult
    public func trySendVideo(channel: UInt8, payload: Data) -> Bool {
        deliver(channel: channel, payload: payload)
        return true
    }

    public func close(error: Error? = nil) {
        onDisconnect?(error)
    }

    private func deliver(channel: UInt8, payload: Data) {
        guard let wire = try? PacketFraming.encode(channel: channel, payload: payload),
              let remote = peer else { return }
        remote.queue.async {
            remote.decoder.push(wire)
            while let pkt = try? remote.decoder.decodeNext() {
                if pkt.channel == TransportConstants.channelReconnectHello { continue }
                remote.onPacket?(pkt)
            }
        }
    }
}

/// Priority-queued TCP peer connection built on Apple `Network.framework` (`NWConnection`)
/// with `TCP_NODELAY`, `PRC1` reconnect-hello support, and strict control/audio priority over video.
public final class PeerConnection: PeerTransport, @unchecked Sendable {
    public let peerDescription: String
    public let isUSB: Bool

    private let connection: NWConnection
    private let queue: DispatchQueue
    private let decoder = PacketDecoder()
    private let videoQueue = BoundedVideoQueue()
    private let ctrlLock = NSLock()
    private var ctrlQueue: [TransportPacket] = []
    private var isReady = false
    private var isSending = false
    private var isClosed = false

    public var onPacket: ((TransportPacket) -> Void)?
    public var onDisconnect: ((Error?) -> Void)?
    public var onKeyframeResyncRequested: (() -> Void)?

    public init(connection: NWConnection, peerDescription: String, isUSB: Bool = false) {
        self.connection = connection
        self.peerDescription = peerDescription
        self.isUSB = isUSB
        self.queue = DispatchQueue(label: "com.pico.connect.peer.\(UUID().uuidString)", qos: .userInteractive)
    }

    public func start(sendPRC1Token: UInt64? = nil) {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                let beginDrain = {
                    self.ctrlLock.lock()
                    self.isReady = true
                    let shouldKick = !self.isClosed && !self.isSending && !self.ctrlQueue.isEmpty
                    if shouldKick { self.isSending = true }
                    self.ctrlLock.unlock()
                    if shouldKick {
                        self.drainNext()
                    }
                }
                if let token = sendPRC1Token {
                    // Always send 17-byte PRC1 hello BEFORE draining any queued Channel 0 RPCs!
                    let hello = PacketFraming.encodeReconnectHello(token: token)
                    self.connection.send(content: hello, completion: .contentProcessed { [weak self] err in
                        guard let self else { return }
                        if let err {
                            self.close(error: err)
                            return
                        }
                        beginDrain()
                    })
                } else {
                    beginDrain()
                }
                self.receiveLoop()
            case .failed(let error):
                self.close(error: error)
            case .cancelled:
                self.close(error: nil)
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    /// High-priority control/RPC send.
    public func sendControl(channel: UInt8, payload: Data) {
        ctrlLock.lock()
        guard !isClosed else {
            ctrlLock.unlock()
            return
        }
        ctrlQueue.append(TransportPacket(channel: channel, payload: payload))
        let shouldKick = isReady && !isSending
        if shouldKick { isSending = true }
        ctrlLock.unlock()
        if shouldKick {
            queue.async { [weak self] in self?.drainNext() }
        }
    }

    /// Audio send reserving control-queue headroom so audio bursts never stall RPC/KeepAlive.
    @discardableResult
    public func trySendAudio(channel: UInt8, payload: Data) -> Bool {
        ctrlLock.lock()
        guard !isClosed, ctrlQueue.count < 32 else {
            ctrlLock.unlock()
            return false
        }
        ctrlQueue.append(TransportPacket(channel: channel, payload: payload))
        let shouldKick = isReady && !isSending
        if shouldKick { isSending = true }
        ctrlLock.unlock()
        if shouldKick {
            queue.async { [weak self] in self?.drainNext() }
        }
        return true
    }

    /// Lossy bounded video frame send (drops stale frames under Wi-Fi congestion).
    @discardableResult
    public func trySendVideo(channel: UInt8, payload: Data) -> Bool {
        let ok = videoQueue.push(TransportPacket(channel: channel, payload: payload))
        // Always ensure the drain loop is running (even when push returned false because queue was full)
        ctrlLock.lock()
        let shouldKick = isReady && !isClosed && !isSending
        if shouldKick { isSending = true }
        ctrlLock.unlock()
        if shouldKick {
            queue.async { [weak self] in self?.drainNext() }
        }
        return ok
    }

    public func dropQueuedVideo() {
        _ = videoQueue.purgeAll()
    }

    public func close(error: Error? = nil) {
        ctrlLock.lock()
        if isClosed {
            ctrlLock.unlock()
            return
        }
        isClosed = true
        ctrlQueue.removeAll()
        ctrlLock.unlock()
        _ = videoQueue.purgeAll()
        connection.cancel()
        onDisconnect?(error)
    }

    private func drainNext() {
        // 1. Always prioritize control/RPC/audio packets
        var nextPacket: TransportPacket?
        ctrlLock.lock()
        if isClosed {
            isSending = false
            ctrlLock.unlock()
            return
        }
        if !ctrlQueue.isEmpty {
            nextPacket = ctrlQueue.removeFirst()
        }
        ctrlLock.unlock()

        // 2. Otherwise pull from bounded video queue, purging stale frames
        if nextPacket == nil {
            let purged = videoQueue.purgeIfStale()
            if purged.droppedPackets > 0 {
                onKeyframeResyncRequested?()
            }
            if let popped = videoQueue.pop() {
                if popped.age > BoundedVideoQueue.staleAgeSeconds {
                    _ = videoQueue.purgeAll()
                    onKeyframeResyncRequested?()
                    queue.async { [weak self] in self?.drainNext() }
                    return
                }
                nextPacket = popped.packet
            }
        }

        guard let packet = nextPacket else {
            // Re-check both queues under ctrlLock before clearing isSending to prevent
            // a race where trySendVideo/sendControl enqueues right before isSending = false.
            var shouldContinue = false
            ctrlLock.lock()
            if !isClosed && (!ctrlQueue.isEmpty || !videoQueue.isEmpty) {
                shouldContinue = true
            } else {
                isSending = false
            }
            ctrlLock.unlock()
            if shouldContinue {
                queue.async { [weak self] in self?.drainNext() }
            }
            return
        }

        guard let wire = try? PacketFraming.encode(channel: packet.channel, payload: packet.payload) else {
            queue.async { [weak self] in self?.drainNext() }
            return
        }

        connection.send(content: wire, completion: .contentProcessed { [weak self] err in
            guard let self else { return }
            if let err {
                self.close(error: err)
                return
            }
            self.drainNext()
        })
    }

    private func receiveLoop() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.decoder.push(data)
                do {
                    while let packet = try self.decoder.decodeNext() {
                        if packet.channel == TransportConstants.channelReconnectHello {
                            // PRC1 reconnect hello consumed cleanly
                            continue
                        }
                        self.onPacket?(packet)
                    }
                } catch {
                    self.close(error: error)
                    return
                }
            }
            if let error {
                self.close(error: error)
                return
            }
            if isComplete {
                self.close(error: nil)
                return
            }
            self.receiveLoop()
        }
    }
}

/// TCP server listening on port `56137` (configurable) using `NWListener` with `TCP_NODELAY`.
public final class PicoTCPListener: @unchecked Sendable {
    public let port: UInt16
    private let queue = DispatchQueue(label: "com.pico.connect.tcp.listener", qos: .userInitiated)
    private var listener: NWListener?

    public var onAccept: ((PeerConnection) -> Void)?
    public var onReady: ((UInt16) -> Void)?

    public init(port: UInt16 = TransportConstants.defaultTCPPort) {
        self.port = port
    }

    public func start() throws {
        let tcpOpts = NWProtocolTCP.Options()
        tcpOpts.noDelay = true
        tcpOpts.enableKeepalive = true
        tcpOpts.keepaliveIdle = 5
        tcpOpts.keepaliveInterval = 2
        tcpOpts.keepaliveCount = 3

        let params = NWParameters(tls: nil, tcp: tcpOpts)
        params.allowLocalEndpointReuse = true
        let nwPort = port == 0 ? NWEndpoint.Port.any : NWEndpoint.Port(rawValue: port)!
        let listener = try NWListener(using: params, on: nwPort)
        self.listener = listener

        listener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            if case .ready = state, let actualPort = listener.port?.rawValue {
                self.onReady?(actualPort)
            }
        }
        listener.newConnectionHandler = { [weak self] conn in
            guard let self else { return }
            let desc = "\(conn.endpoint)"
            let peer = PeerConnection(connection: conn, peerDescription: desc)
            self.onAccept?(peer)
        }
        listener.start(queue: queue)
    }

    public func stop() {
        listener?.cancel()
        listener = nil
    }

    /// Outbound TCP dial to a discovered PICO HMD.
    public static func dial(host: String, port: UInt16, enablePRC1: Bool = true) -> PeerConnection {
        let tcpOpts = NWProtocolTCP.Options()
        tcpOpts.noDelay = true
        tcpOpts.enableKeepalive = true
        tcpOpts.keepaliveIdle = 5
        tcpOpts.keepaliveInterval = 2
        tcpOpts.keepaliveCount = 3
        let params = NWParameters(tls: nil, tcp: tcpOpts)
        let endpoint = NWEndpoint.hostPort(
            host: NWEndpoint.Host(host),
            port: NWEndpoint.Port(rawValue: port) ?? NWEndpoint.Port(rawValue: TransportConstants.defaultTCPPort)!
        )
        let conn = NWConnection(to: endpoint, using: params)
        let peer = PeerConnection(connection: conn, peerDescription: "\(host):\(port)")
        let token: UInt64? = enablePRC1 ? max(1, UInt64.random(in: 1...UInt64.max)) : nil
        peer.start(sendPRC1Token: token)
        return peer
    }
}
