import Foundation
import Network

/// Native macOS Bonjour / mDNS advertisement & browsing for `_picoxrss2._tcp.`.
public final class BonjourDiscovery: NSObject, NetServiceDelegate, NetServiceBrowserDelegate, @unchecked Sendable {
    public static let serviceType = "_picoxrss2._tcp."
    public static let domain = "local."

    private let serviceID: String
    private let tcpPort: UInt16
    private var publishedService: NetService?
    private var browser: NetServiceBrowser?
    private var resolvingServices: [NetService] = []

    public var onPeerDiscovered: ((DiscoveredPeer) -> Void)?

    public init(serviceID: String, tcpPort: UInt16 = TransportConstants.defaultTCPPort) {
        self.serviceID = serviceID
        self.tcpPort = tcpPort
        super.init()
    }

    public func start() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let svc = NetService(
                domain: Self.domain,
                type: Self.serviceType,
                name: self.serviceID,
                port: Int32(self.tcpPort)
            )
            svc.delegate = self
            svc.publish()
            self.publishedService = svc

            let browser = NetServiceBrowser()
            browser.delegate = self
            browser.searchForServices(ofType: Self.serviceType, inDomain: Self.domain)
            self.browser = browser
        }
    }

    public func stop() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.publishedService?.stop()
            self.publishedService = nil
            self.browser?.stop()
            self.browser = nil
            self.resolvingServices.removeAll()
        }
    }

    public func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        guard service.name != serviceID, !service.name.hasPrefix("xre_") else { return }
        service.delegate = self
        resolvingServices.append(service)
        service.resolve(withTimeout: 5.0)
    }

    public func netServiceDidResolveAddress(_ sender: NetService) {
        defer { resolvingServices.removeAll { $0 === sender } }
        guard let addresses = sender.addresses else { return }
        for addrData in addresses {
            if let host = extractIPv4(from: addrData) {
                let port = sender.port > 0 ? UInt16(sender.port) : TransportConstants.defaultTCPPort
                onPeerDiscovered?(DiscoveredPeer(id: sender.name, host: host, port: port, source: "bonjour"))
                return
            }
        }
    }

    private func extractIPv4(from data: Data) -> String? {
        data.withUnsafeBytes { rawBuf -> String? in
            guard let base = rawBuf.baseAddress else { return nil }
            let sa = base.assumingMemoryBound(to: sockaddr.self)
            guard sa.pointee.sa_family == sa_family_t(AF_INET) else { return nil }
            let sin = base.assumingMemoryBound(to: sockaddr_in.self)
            var addr = sin.pointee.sin_addr
            var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            inet_ntop(AF_INET, &addr, &buf, socklen_t(INET_ADDRSTRLEN))
            return String(cString: buf)
        }
    }
}
