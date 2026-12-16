#if !os(watchOS)
import Foundation
import Network
import Observation

/// A TaskPulse Mac found on the local network.
public struct DiscoveredMac: Identifiable, Hashable, @unchecked Sendable {
    /// The Mac's stable server id from the TXT record, or the service name if absent.
    public let id: String
    public let name: String
    public let version: Int?
    public let endpoint: NWEndpoint

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id && lhs.endpoint == rhs.endpoint }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// Browses `_taskpulse._tcp` with Bonjour. iOS shows the Local Network permission prompt the
/// first time this starts; the app's Info.plist must list the service in NSBonjourServices.
/// Not available on watchOS, where ordinary apps cannot browse; the watch gets the address from the phone.
@Observable @MainActor
public final class MacBrowser {
    public private(set) var macs: [DiscoveredMac] = []
    /// Set when browsing failed, e.g. the user denied local network access.
    public private(set) var problem: String?
    /// Changes to the current browse, independent of SwiftUI coalescing view updates.
    @ObservationIgnored public var onChange: (@MainActor () -> Void)?
    @ObservationIgnored private var browser: NWBrowser?

    public init() {}

    public func start() {
        guard browser == nil else { return }
        let params = NWParameters()
        params.includePeerToPeer = false
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: PulseProtocol.serviceType, domain: nil), using: params)
        browser.browseResultsChangedHandler = { [weak self, weak browser] results, _ in
            let found = results.compactMap(Self.mac(from:)).sorted { $0.name < $1.name }
            Task { @MainActor [weak self, weak browser] in
                guard let self, let browser, self.browser === browser else { return }
                let changed = self.macs != found
                self.macs = found
                if changed { self.onChange?() }
            }
        }
        browser.stateUpdateHandler = { [weak self, weak browser] state in
            let message: String?
            switch state {
            case .failed(let error): message = "无法搜索局域网：\(error.localizedDescription)"
            case .waiting(let error): message = Self.describe(error)
            default: message = nil
            }
            Task { @MainActor [weak self, weak browser] in
                guard let self, let browser, self.browser === browser else { return }
                self.problem = message
            }
        }
        self.browser = browser
        browser.start(queue: .main)
    }

    public func stop() {
        let previous = browser
        browser = nil
        previous?.cancel()
        macs = []
        problem = nil
    }

    nonisolated static func mac(from result: NWBrowser.Result) -> DiscoveredMac? {
        guard case .service(let serviceName, _, _, _) = result.endpoint else { return nil }
        var txt: [String: String] = [:]
        if case .bonjour(let record) = result.metadata { txt = record.dictionary }
        return DiscoveredMac(id: txt[PulseProtocol.TXT.id] ?? serviceName,
                             name: txt[PulseProtocol.TXT.name] ?? serviceName,
                             version: txt[PulseProtocol.TXT.version].flatMap(Int.init),
                             endpoint: result.endpoint)
    }

    nonisolated static func describe(_ error: NWError) -> String {
        if case .dns(let code) = error, code == -65570 { // kDNSServiceErr_PolicyDenied
            return "没有本地网络权限：请到「设置 › 隐私与安全性 › 本地网络」打开 TaskPulse"
        }
        return "正在等待网络：\(error.localizedDescription)"
    }

    /// Resolves a Bonjour endpoint to a numeric host and port that URLSession (and the watch) can use.
    /// Prefers IPv4 because IPv6 link-local addresses carry an interface zone that is meaningless on another device.
    public nonisolated static func resolve(_ endpoint: NWEndpoint, timeout: TimeInterval = 5) async throws -> (host: String, port: Int) {
        do { return try await resolve(endpoint, ipv4Only: true, timeout: timeout) } catch {
            return try await resolve(endpoint, ipv4Only: false, timeout: timeout)
        }
    }

    private nonisolated static func resolve(_ endpoint: NWEndpoint, ipv4Only: Bool, timeout: TimeInterval) async throws -> (host: String, port: Int) {
        let params = NWParameters.tcp
        if ipv4Only, let ip = params.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options { ip.version = .v4 }
        let connection = NWConnection(to: endpoint, using: params)
        let queue = DispatchQueue(label: "local.taskpulse.resolve")
        return try await withCheckedThrowingContinuation { continuation in
            let once = ResolveOnce(connection: connection, continuation: continuation)
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if case .hostPort(let host, let port)? = connection.currentPath?.remoteEndpoint {
                        once.finish(.success((hostString(host), Int(port.rawValue))))
                    } else {
                        once.finish(.failure(PulseError.unreachable("no address")))
                    }
                case .failed(let error), .waiting(let error):
                    once.finish(.failure(PulseError.unreachable(error.localizedDescription)))
                default: break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { once.finish(.failure(PulseError.unreachable("timeout"))) }
        }
    }

    public nonisolated static func hostString(_ host: NWEndpoint.Host) -> String {
        switch host {
        // An IPv4 zone is meaningless in a URL and on another device.
        case .ipv4(let address): return "\(address)".split(separator: "%").first.map(String.init) ?? "\(address)"
        case .ipv6(let address): return "\(address)"
        case .name(let name, _): return name
        @unknown default: return "\(host)"
        }
    }
}
/// Resumes a resolve continuation exactly once. Touched only on the resolve queue.
private final class ResolveOnce: @unchecked Sendable {
    private let connection: NWConnection
    private var continuation: CheckedContinuation<(host: String, port: Int), Error>?
    init(connection: NWConnection, continuation: CheckedContinuation<(host: String, port: Int), Error>) {
        self.connection = connection
        self.continuation = continuation
    }
    func finish(_ result: Result<(host: String, port: Int), Error>) {
        guard let continuation else { return }
        self.continuation = nil
        connection.cancel()
        continuation.resume(with: result)
    }
}
#endif
