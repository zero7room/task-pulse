import Foundation

/// Constants of the read-only TaskPulse LAN protocol, version 1.
public enum PulseProtocol {
    public static let version = 1
    /// Bonjour service type advertised by the Mac.
    public static let serviceType = "_taskpulse._tcp"
    /// Preferred listening port. The Mac falls back to any free port; Bonjour carries the real one.
    public static let defaultPort: UInt16 = 47821
    public static let infoPath = "/v1/info"
    public static let pairPath = "/v1/pair"
    public static let snapshotPath = "/v1/snapshot"
    public static let streamPath = "/v1/stream"
    /// TXT record keys.
    public enum TXT {
        public static let version = "v"
        public static let name = "name"
        public static let id = "id"
    }
}

/// One running agent turn as the Mac reports it. `cwd` is only the directory name.
/// No process ids and no controls: the protocol is read-only.
public struct WireTask: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    /// Agent identifier. Older Macs omit it; it then reads as "codex".
    public let agent: String
    public let title: String
    public let source: String
    /// "client", "daemon", "terminal" or "exec".
    public let hosting: String
    public let cwd: String
    public let activity: String
    public let waiting: Bool
    /// Seconds since 1970 on the Mac clock.
    public let startedAt: Double
    public let lastEventAt: Double
    /// Why the Mac thinks this task may have been forgotten; empty when healthy.
    public let orphanReasons: [String]

    public init(id: String, agent: String = "codex", title: String, source: String, hosting: String, cwd: String,
                activity: String, waiting: Bool, startedAt: Double, lastEventAt: Double, orphanReasons: [String] = []) {
        self.id = id
        self.agent = agent
        self.orphanReasons = orphanReasons
        self.title = title
        self.source = source
        self.hosting = hosting
        self.cwd = cwd
        self.activity = activity
        self.waiting = waiting
        self.startedAt = startedAt
        self.lastEventAt = lastEventAt
    }

    enum CodingKeys: String, CodingKey {
        case id, agent, title, source, hosting, cwd, activity, waiting, startedAt, lastEventAt, orphanReasons
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        agent = try c.decodeIfPresent(String.self, forKey: .agent) ?? "codex"
        title = try c.decode(String.self, forKey: .title)
        source = try c.decode(String.self, forKey: .source)
        hosting = try c.decode(String.self, forKey: .hosting)
        cwd = try c.decode(String.self, forKey: .cwd)
        activity = try c.decode(String.self, forKey: .activity)
        waiting = try c.decode(Bool.self, forKey: .waiting)
        startedAt = try c.decode(Double.self, forKey: .startedAt)
        lastEventAt = try c.decode(Double.self, forKey: .lastEventAt)
        orphanReasons = try c.decodeIfPresent([String].self, forKey: .orphanReasons) ?? []
    }

    public var agentName: String { agent == "agy" ? "Antigravity" : agent.capitalized }

    /// Where the user has to go back to when this task waits.
    public var returnHint: String {
        hosting == "client" ? "回到 Mac 上的 \(agentName) 客户端回应后继续" : "回到 Mac 的终端窗口确认后继续"
    }
}

/// `GET /v1/snapshot` body and each `/v1/stream` event.
public struct WireSnapshot: Codable, Equatable, Sendable {
    public let version: Int
    public let macName: String
    /// Nil when the Mac cannot read its session records; the count is then unknown, not zero.
    public let count: Int?
    public let waitingCount: Int
    public let tasks: [WireTask]
    public let sessionsReadable: Bool
    /// Mac clock when the body was written, seconds since 1970. Clients use it to cancel clock skew.
    public let serverTime: Double

    public init(version: Int = PulseProtocol.version, macName: String, count: Int?, waitingCount: Int,
                tasks: [WireTask], sessionsReadable: Bool, serverTime: Double) {
        self.version = version
        self.macName = macName
        self.count = count
        self.waitingCount = waitingCount
        self.tasks = tasks
        self.sessionsReadable = sessionsReadable
        self.serverTime = serverTime
    }

    enum CodingKeys: String, CodingKey { case version, macName, count, waitingCount, tasks, sessionsReadable, serverTime }

    // Encode `count` explicitly so an unknown count travels as null rather than disappearing.
    public func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(version, forKey: .version)
        try fields.encode(macName, forKey: .macName)
        try fields.encode(count, forKey: .count)
        try fields.encode(waitingCount, forKey: .waitingCount)
        try fields.encode(tasks, forKey: .tasks)
        try fields.encode(sessionsReadable, forKey: .sessionsReadable)
        try fields.encode(serverTime, forKey: .serverTime)
    }

    /// Waiting tasks first, then by start time. The Mac already sends this order; clients re-sort defensively.
    public var orderedTasks: [WireTask] {
        tasks.sorted {
            if $0.waiting != $1.waiting { return $0.waiting }
            return ($0.startedAt, $0.id) < ($1.startedAt, $1.id)
        }
    }

    /// Same content regardless of when it was sampled.
    public func sameContent(as other: WireSnapshot) -> Bool {
        macName == other.macName && count == other.count && waitingCount == other.waitingCount
            && tasks == other.tasks && sessionsReadable == other.sessionsReadable
    }
}

/// `GET /v1/info`: needs no token, lets a client confirm it reached a TaskPulse Mac.
public struct ServerInfo: Codable, Equatable, Sendable {
    public let version: Int
    public let name: String
    public let id: String
    public init(version: Int = PulseProtocol.version, name: String, id: String) {
        self.version = version
        self.name = name
        self.id = id
    }
}

/// `POST /v1/pair` request body.
public struct PairRequest: Codable, Equatable, Sendable {
    public let code: String
    /// Shown nowhere yet; kept for a future paired-devices list on the Mac.
    public let device: String?
    public init(code: String, device: String?) {
        self.code = code
        self.device = device
    }
}

/// `POST /v1/pair` success body.
public struct PairResponse: Codable, Equatable, Sendable {
    public let token: String
    public let serverId: String
    public let name: String
    public init(token: String, serverId: String, name: String) {
        self.token = token
        self.serverId = serverId
        self.name = name
    }
}

/// Body of every non-2xx response.
public struct ErrorBody: Codable, Equatable, Sendable {
    /// Machine-readable: "unauthorized", "pairing_code_invalid", "rate_limited", "not_ready",
    /// "forbidden", "not_found", "method_not_allowed", "bad_request".
    public let error: String
    public let message: String
    public let retryAfter: Int?
    public init(error: String, message: String, retryAfter: Int? = nil) {
        self.error = error
        self.message = message
        self.retryAfter = retryAfter
    }
}
