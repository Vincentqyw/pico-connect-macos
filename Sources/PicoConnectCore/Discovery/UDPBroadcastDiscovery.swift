import Foundation
import Darwin

/// Discovered PICO HMD peer on the local network.
public struct DiscoveredPeer: Equatable, Hashable, Sendable {
    public let id: String
    public let host: String
    public let port: UInt16
    public let source: String // "udp" or "bonjour"

    public init(id: String, host: String, port: UInt16, source: String) {
        self.id = id
        self.host = host
        self.port = port
        self.source = source
    }
}

/// PICO Connect UDP broadcast discovery matching `pico-connect-linux/src/discovery/broadcast.rs`.
/// - Ports: `61375`, `61537`, `61735`
/// - Password: `"PicoStreamingServiceDiscoveryBroadcast000"`
/// - Broadcasts every 2 seconds and listens for HMD announcements (ignoring self & `xre_*`).
public final class UDPBroadcastDiscovery: @unchecked Sendable {
    public static let broadcastPorts: [UInt16] = [61375, 61537, 61735]
    public static let discoveryPassword = "PicoStreamingServiceDiscoveryBroadcast000"

    private let serviceID: String
    private let tcpPort: UInt16
    private let queue = DispatchQueue(label: "com.pico.connect.discovery.udp", qos: .utility)
    private var sockets: [Int32] = []
    private var readSources: [DispatchSourceRead] = []
    private var broadcastTimer: DispatchSourceTimer?
    private var isRunning = false

    public var onPeerDiscovered: ((DiscoveredPeer) -> Void)?

    public init(serviceID: String, tcpPort: UInt16 = TransportConstants.defaultTCPPort) {
        self.serviceID = serviceID
        self.tcpPort = tcpPort
    }

    public func start() {
        queue.async { [weak self] in
            guard let self, !self.isRunning else { return }
            self.isRunning = true

            for port in Self.broadcastPorts {
                if let fd = self.openUDPSocket(bindPort: port) {
                    self.sockets.append(fd)
                    let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: self.queue)
                    source.setEventHandler { [weak self] in
                        self?.handleReadable(fd: fd)
                    }
                    source.setCancelHandler {
                        Darwin.close(fd)
                    }
                    source.resume()
                    self.readSources.append(source)
                }
            }

            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now(), repeating: .seconds(2))
            timer.setEventHandler { [weak self] in
                self?.sendBroadcastAnnouncement()
            }
            timer.resume()
            self.broadcastTimer = timer
        }
    }

    public func stop() {
        queue.async { [weak self] in
            guard let self, self.isRunning else { return }
            self.isRunning = false
            self.broadcastTimer?.cancel()
            self.broadcastTimer = nil
            for src in self.readSources {
                src.cancel()
            }
            self.readSources.removeAll()
            self.sockets.removeAll()
        }
    }

    private func openUDPSocket(bindPort: UInt16) -> Int32? {
        let fd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return nil }

        var one: Int32 = 1
        Darwin.setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        Darwin.setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &one, socklen_t(MemoryLayout<Int32>.size))
        Darwin.setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &one, socklen_t(MemoryLayout<Int32>.size))

        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = bindPort.bigEndian
        addr.sin_addr = in_addr(s_addr: INADDR_ANY)

        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if rc != 0 {
            Darwin.close(fd)
            return nil
        }
        return fd
    }

    private func directedBroadcastAddresses() -> [in_addr] {
        var results: [in_addr] = []
        var seen: Set<UInt32> = []
        var ifap: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&ifap) == 0, let first = ifap {
            defer { freeifaddrs(first) }
            var cur: UnsafeMutablePointer<ifaddrs>? = first
            while let ifa = cur {
                let flags = Int32(ifa.pointee.ifa_flags)
                let isUp = (flags & IFF_UP) != 0
                let isLoopback = (flags & IFF_LOOPBACK) != 0
                let hasBcast = (flags & IFF_BROADCAST) != 0
                if isUp, !isLoopback, hasBcast,
                   let sa = ifa.pointee.ifa_addr, sa.pointee.sa_family == sa_family_t(AF_INET),
                   let dst = ifa.pointee.ifa_dstaddr, dst.pointee.sa_family == sa_family_t(AF_INET) {
                    let bcastAddr = dst.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                    if bcastAddr.s_addr != 0, seen.insert(bcastAddr.s_addr).inserted {
                        results.append(bcastAddr)
                    }
                }
                cur = ifa.pointee.ifa_next
            }
        }
        if seen.insert(INADDR_BROADCAST).inserted {
            results.append(in_addr(s_addr: INADDR_BROADCAST))
        }
        return results
    }

    private func sendBroadcastAnnouncement() {
        guard let sendFD = sockets.first else { return }
        let msg = BroadcastMessage(
            password: Self.discoveryPassword,
            id: serviceID,
            port: UInt32(tcpPort)
        )
        let payload = msg.encode()
        let targets = directedBroadcastAddresses()

        for bcastAddr in targets {
            for port in Self.broadcastPorts {
                var dest = sockaddr_in()
                dest.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                dest.sin_family = sa_family_t(AF_INET)
                dest.sin_port = port.bigEndian
                dest.sin_addr = bcastAddr

                payload.withUnsafeBytes { rawBuf in
                    guard let base = rawBuf.baseAddress else { return }
                    withUnsafePointer(to: &dest) {
                        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                            _ = Darwin.sendto(sendFD, base, payload.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                        }
                    }
                }
            }
        }
    }

    private func handleReadable(fd: Int32) {
        var buf = [UInt8](repeating: 0, count: 2048)
        var senderAddr = sockaddr_in()
        var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)

        let n = withUnsafeMutablePointer(to: &senderAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.recvfrom(fd, &buf, buf.count, 0, sa, &addrLen)
            }
        }
        guard n > 0 else { return }
        let data = Data(buf[0..<n])
        guard let msg = try? BroadcastMessage.decode(from: data) else { return }
        guard msg.password == Self.discoveryPassword else { return }
        // Ignore our own announcements and other PC servers (`xre_*`)
        guard !msg.id.isEmpty, msg.id != serviceID, !msg.id.hasPrefix("xre_") else { return }

        var ipBuf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        var inAddr = senderAddr.sin_addr
        inet_ntop(AF_INET, &inAddr, &ipBuf, socklen_t(INET_ADDRSTRLEN))
        let host = String(cString: ipBuf)
        let port = UInt16(clamping: msg.port == 0 ? UInt32(TransportConstants.defaultTCPPort) : msg.port)

        onPeerDiscovered?(DiscoveredPeer(id: msg.id, host: host, port: port, source: "udp"))
    }
}
