import Foundation
import Network
import TaskPulseCore
import TaskPulseKit

extension WireSnapshot {
    /// The LAN view of a Mac snapshot: same count, waiting flags and timestamps as `TaskPulse --snapshot`,
    /// but the working directory is reduced to its last component, the home folder in titles and
    /// activity text is written as "~", and process ids and controls are left out.
    package init(_ snapshot: Snapshot, macName: String, serverTime: TimeInterval, home: String = NSHomeDirectory()) {
        func scrub(_ text: String) -> String {
            home.count > 1 ? text.replacingOccurrences(of: home, with: "~") : text
        }
        let tasks = snapshot.tasks.map { row in
            WireTask(id: row.threadId, agent: row.agent.rawValue, title: scrub(row.title), source: row.source,
                     hosting: row.hosting.rawValue, cwd: row.cwd.isEmpty ? "" : URL(fileURLWithPath: row.cwd).lastPathComponent,
                     activity: scrub(row.activity), waiting: row.waiting, startedAt: row.startedAt,
                     lastEventAt: row.lastEventAt, orphanReasons: row.orphanReasons.map(scrub))
        }
        // Same counting as the menu bar: reopened turns (004) are listed but not counted.
        self.init(macName: macName, count: snapshot.count, waitingCount: snapshot.countedTasks.filter(\.waiting).count,
                  tasks: tasks, sessionsReadable: snapshot.sessionsReadable, serverTime: serverTime)
    }
}

/// Read-only HTTP/1.1 + Server-Sent Events service for iPhone and Apple Watch on the same LAN,
/// advertised with Bonjour. Network.framework only. All state lives on one serial queue.
package final class LANServer: @unchecked Sendable {
    package struct Configuration {
        package var name: String
        /// Preferred port; nil listens on any free port. A taken preferred port falls back to any.
        package var port: UInt16?
        package var advertise: Bool
        /// Bind 127.0.0.1 only (checks).
        package var loopbackOnly: Bool
        package var heartbeat: TimeInterval
        package var home: String

        package init(name: String, port: UInt16? = PulseProtocol.defaultPort, advertise: Bool = true,
                     loopbackOnly: Bool = false, heartbeat: TimeInterval = 10, home: String = NSHomeDirectory()) {
            self.name = name
            self.port = port
            self.advertise = advertise
            self.loopbackOnly = loopbackOnly
            self.heartbeat = heartbeat
            self.home = home
        }
    }

    package enum State: Equatable {
        case stopped
        case starting
        case ready(port: UInt16)
        case failed(String)
    }

    package enum Route: Equatable {
        case response(HTTPResponse)
        case stream
    }

    package static let serverIdKey = "lanServerId"
    static let maxConnections = 32
    static let maxStreams = 8
    static let requestTimeout: TimeInterval = 10

    package let serverId: String
    /// Called on the main queue whenever the listener state changes.
    package var onState: ((State) -> Void)?

    private let config: Configuration
    private let queue = DispatchQueue(label: "local.taskpulse.lan", qos: .utility)
    private let authority: PairingAuthority
    private var listener: NWListener?
    private var state = State.stopped
    private var latest: Snapshot?
    private var open: [ObjectIdentifier: NWConnection] = [:]
    private var streams: [ObjectIdentifier: NWConnection] = [:]
    private var heartbeat: DispatchSourceTimer?
    /// Injectable clock for the rate limiter.
    package var clock: () -> TimeInterval = { Date().timeIntervalSince1970 }

    package init(configuration: Configuration, defaults: UserDefaults) {
        config = configuration
        authority = PairingAuthority(defaults: defaults)
        if let id = defaults.string(forKey: Self.serverIdKey) {
            serverId = id
        } else {
            serverId = UUID().uuidString.lowercased()
            defaults.set(serverId, forKey: Self.serverIdKey)
        }
    }

    // MARK: Public surface (any thread except the server queue)

    package var currentState: State { queue.sync { state } }
    package var pairingCode: String { queue.sync { authority.code } }
    package var pairedCount: Int { queue.sync { authority.pairedCount } }

    /// New code; every paired device must pair again. Open streams close at once.
    @discardableResult
    package func resetPairing() -> String {
        queue.sync {
            let code = authority.reset()
            for connection in streams.values { connection.cancel() }
            streams.removeAll()
            return code
        }
    }

    package func update(_ snapshot: Snapshot?) {
        queue.async { [self] in
            guard latest != snapshot else { return }
            latest = snapshot
            broadcast()
        }
    }

    /// Routes a request without the network, for checks.
    package func handle(_ request: HTTPRequest, peer: String?) -> Route {
        queue.sync { route(request, peer: peer) }
    }

    package func start() {
        queue.async { [self] in
            guard listener == nil else { return }
            let preferred = config.port.flatMap { NWEndpoint.Port(rawValue: $0) }
            listen(on: preferred ?? .any, fallback: preferred != nil)
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + config.heartbeat, repeating: config.heartbeat, leeway: .seconds(1))
            timer.setEventHandler { [weak self] in self?.send(Data(": ping\n\n".utf8)) }
            timer.resume()
            heartbeat = timer
        }
    }

    package func stop() {
        queue.sync {
            heartbeat?.cancel()
            heartbeat = nil
            listener?.cancel()
            listener = nil
            for connection in open.values { connection.cancel() }
            open.removeAll()
            streams.removeAll()
            setState(.stopped)
        }
    }

    // MARK: Listener

    private func listen(on port: NWEndpoint.Port, fallback: Bool) {
        setState(.starting)
        let params = NWParameters.tcp
        params.includePeerToPeer = false
        params.allowLocalEndpointReuse = true
        let next: NWListener
        do {
            if config.loopbackOnly {
                params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: port)
                next = try NWListener(using: params)
            } else {
                next = try NWListener(using: params, on: port)
            }
        } catch {
            if fallback { return listen(on: .any, fallback: false) }
            return setState(.failed(error.localizedDescription))
        }
        if config.advertise {
            let txt = NWTXTRecord([PulseProtocol.TXT.version: "\(PulseProtocol.version)",
                                   PulseProtocol.TXT.name: config.name,
                                   PulseProtocol.TXT.id: serverId])
            next.service = NWListener.Service(name: config.name, type: PulseProtocol.serviceType, domain: nil, txtRecord: txt)
        }
        next.stateUpdateHandler = { [weak self, weak next] state in
            guard let self, let next, self.listener === next else { return }
            switch state {
            case .ready:
                self.setState(.ready(port: next.port?.rawValue ?? 0))
            case .failed(let error):
                next.cancel()
                self.listener = nil
                if fallback { self.listen(on: .any, fallback: false) } else { self.setState(.failed(error.localizedDescription)) }
            default:
                break
            }
        }
        next.newConnectionHandler = { [weak self] in self?.accept($0) }
        listener = next
        next.start(queue: queue)
    }

    private func setState(_ next: State) {
        guard state != next else { return }
        state = next
        let callback = onState
        DispatchQueue.main.async { callback?(next) }
    }

    // MARK: Connections

    private func accept(_ connection: NWConnection) {
        guard case .hostPort(let host, _) = connection.endpoint, LocalNetwork.isLocal(host),
              open.count < Self.maxConnections else {
            connection.cancel()
            return
        }
        let key = ObjectIdentifier(connection)
        open[key] = connection
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection else { return }
            switch state {
            case .failed, .cancelled: self.drop(connection)
            default: break
            }
        }
        connection.start(queue: queue)
        read(connection, buffer: Data())
        queue.asyncAfter(deadline: .now() + Self.requestTimeout) { [weak self, weak connection] in
            guard let self, let connection, self.open[key] === connection, self.streams[key] == nil else { return }
            connection.cancel()
        }
    }

    private func drop(_ connection: NWConnection) {
        let key = ObjectIdentifier(connection)
        if open[key] === connection { open[key] = nil }
        if streams[key] === connection { streams[key] = nil }
    }

    private func read(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            switch HTTPParser.parse(buffer) {
            case .incomplete:
                if isComplete || error != nil { connection.cancel() } else { self.read(connection, buffer: buffer) }
            case .invalid(let status):
                self.reply(connection, Self.error(status, "bad_request", "请求格式不对"))
            case .complete(let request):
                switch self.route(request, peer: LocalNetwork.describe(connection.endpoint)) {
                case .response(let response): self.reply(connection, response)
                case .stream: self.beginStream(connection)
                }
            }
        }
    }

    private func reply(_ connection: NWConnection, _ response: HTTPResponse) {
        connection.send(content: response.serialized, contentContext: .finalMessage, isComplete: true,
                        completion: .contentProcessed { _ in connection.cancel() })
    }

    private func beginStream(_ connection: NWConnection) {
        guard streams.count < Self.maxStreams else {
            return reply(connection, Self.error(503, "busy", "同时连接的设备太多"))
        }
        streams[ObjectIdentifier(connection)] = connection
        var head = HTTPResponse.streamHead
        if let event = event() { head += event }
        connection.send(content: head, completion: .contentProcessed { _ in })
        // The client never sends more; any byte or EOF means it went away.
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { _, _, _, _ in connection.cancel() }
    }

    private func event() -> Data? {
        guard let latest else { return nil }
        let wire = WireSnapshot(latest, macName: config.name, serverTime: clock(), home: config.home)
        guard let json = try? HTTPResponse.encoder.encode(wire) else { return nil }
        return Data("event: snapshot\ndata: ".utf8) + json + Data("\n\n".utf8)
    }

    private func broadcast() {
        guard !streams.isEmpty, let event = event() else { return }
        send(event)
    }

    private func send(_ data: Data) {
        for connection in streams.values {
            connection.send(content: data, completion: .contentProcessed { error in
                if error != nil { connection.cancel() }
            })
        }
    }

    // MARK: Routing

    private func route(_ request: HTTPRequest, peer: String?) -> Route {
        guard let peer, LocalNetwork.isLocal(peer) else {
            return .response(Self.error(403, "forbidden", "只接受局域网内的连接"))
        }
        let methods = [PulseProtocol.infoPath: "GET", PulseProtocol.pairPath: "POST",
                       PulseProtocol.snapshotPath: "GET", PulseProtocol.streamPath: "GET"]
        guard let allowed = methods[request.path] else {
            return .response(Self.error(404, "not_found", "没有这个接口"))
        }
        guard request.method == allowed else {
            return .response(Self.error(405, "method_not_allowed", "接口只读", extra: [("Allow", allowed)]))
        }
        switch request.path {
        case PulseProtocol.infoPath:
            return .response(.json(200, ServerInfo(name: config.name, id: serverId)))
        case PulseProtocol.pairPath:
            guard let body = try? JSONDecoder().decode(PairRequest.self, from: request.body) else {
                return .response(Self.error(400, "bad_request", "需要 {\"code\": \"123456\"}"))
            }
            switch authority.pair(code: body.code, now: clock()) {
            case .paired(let token):
                return .response(.json(200, PairResponse(token: token, serverId: serverId, name: config.name)))
            case .invalid:
                return .response(Self.error(401, "pairing_code_invalid", "配对码不对"))
            case .rateLimited(let seconds):
                return .response(Self.error(429, "rate_limited", "尝试太多次，请稍后再试", retryAfter: seconds,
                                            extra: [("Retry-After", "\(seconds)")]))
            }
        default:
            guard authority.authorize(request.headers["authorization"]) else {
                return .response(Self.error(401, "unauthorized", "需要先配对", extra: [("WWW-Authenticate", "Bearer")]))
            }
            if request.path == PulseProtocol.streamPath { return .stream }
            guard let latest else { return .response(Self.error(503, "not_ready", "正在读取会话记录")) }
            return .response(.json(200, WireSnapshot(latest, macName: config.name, serverTime: clock(), home: config.home)))
        }
    }

    static func error(_ status: Int, _ code: String, _ message: String, retryAfter: Int? = nil,
                      extra: [(String, String)] = []) -> HTTPResponse {
        .json(status, ErrorBody(error: code, message: message, retryAfter: retryAfter), extra: extra)
    }
}
