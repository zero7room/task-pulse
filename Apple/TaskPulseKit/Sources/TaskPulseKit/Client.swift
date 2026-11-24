import Foundation

public enum PulseError: Error, Equatable, Sendable {
    /// Token missing, wrong or revoked on the Mac: pair again.
    case unauthorized
    case invalidCode
    case rateLimited(retryAfter: Int)
    /// The Mac is up but has not finished its first collection.
    case notReady
    case forbidden
    case badResponse(Int)
    case unreachable(String)

    public var message: String {
        switch self {
        case .unauthorized: return "配对已失效，请在 Mac 面板查看新的配对码后重新配对"
        case .invalidCode: return "配对码不对，请对照 Mac 面板底部的 6 位数字"
        case .rateLimited(let s): return "尝试太多次，请 \(s) 秒后再试"
        case .notReady: return "Mac 正在读取会话记录"
        case .forbidden: return "Mac 只接受同一局域网内的连接"
        case .badResponse(let code): return "Mac 返回了意外的响应（\(code)）"
        case .unreachable: return "连不上这台 Mac"
        }
    }
}

/// Builds `http://host:port` for IPv4, IPv6 (bracketed, zone escaped) and host names.
public enum PulseAddress {
    public static func baseURL(host: String, port: Int) -> URL? {
        var h = host
        if h.contains(":") {
            // IPv6 literal. A zone such as %en0 must be written as %25en0 inside a URL.
            h = h.replacingOccurrences(of: "%25", with: "%").replacingOccurrences(of: "%", with: "%25")
            h = "[\(h)]"
        }
        guard (1...65535).contains(port) else { return nil }
        return URL(string: "http://\(h):\(port)")
    }
}

/// Stateless HTTP client for one Mac. Uses URLSession only, so it also runs on watchOS,
/// where Network.framework sockets are not available to ordinary apps.
public struct PulseClient: Sendable {
    public let baseURL: URL
    public let token: String?
    private let session: URLSession

    public init(baseURL: URL, token: String? = nil, session: URLSession = PulseClient.requestSession) {
        self.baseURL = baseURL
        self.token = token
        self.session = session
    }

    public static let requestSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 4
        config.timeoutIntervalForResource = 8
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        return URLSession(configuration: config)
    }()

    /// The Mac sends a heartbeat every 10 s, so 30 s without bytes means the stream is gone.
    public static let streamSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 7 * 24 * 3600
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        return URLSession(configuration: config)
    }()

    public func info() async throws -> ServerInfo {
        try await send(request(PulseProtocol.infoPath))
    }

    public func pair(code: String, device: String?) async throws -> PairResponse {
        var req = request(PulseProtocol.pairPath)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(PairRequest(code: code, device: device))
        return try await send(req)
    }

    public func snapshot() async throws -> WireSnapshot {
        try await send(request(PulseProtocol.snapshotPath))
    }

    /// Server-Sent Events: one snapshot on connect, then one per change on the Mac.
    public func stream(session: URLSession = PulseClient.streamSession) -> AsyncThrowingStream<WireSnapshot, Error> {
        let req = request(PulseProtocol.streamPath, accept: "text/event-stream")
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await session.bytes(for: req)
                    try Self.check(response, body: Data())
                    var parser = SSEParser()
                    for try await byte in bytes {
                        for event in parser.feed(byte) where event.name == "snapshot" {
                            continuation.yield(try JSONDecoder().decode(WireSnapshot.self, from: Data(event.data.utf8)))
                        }
                    }
                    continuation.finish(throwing: PulseError.unreachable("stream closed"))
                } catch let error as PulseError {
                    continuation.finish(throwing: error)
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: PulseError.unreachable(error.localizedDescription))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func request(_ path: String, accept: String = "application/json") -> URLRequest {
        var req = URLRequest(url: baseURL.appendingPathComponent(String(path.dropFirst())))
        req.setValue(accept, forHTTPHeaderField: "Accept")
        if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return req
    }

    private func send<T: Decodable>(_ req: URLRequest) async throws -> T {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw PulseError.unreachable(error.localizedDescription)
        }
        try Self.check(response, body: data)
        do { return try JSONDecoder().decode(T.self, from: data) } catch {
            throw PulseError.badResponse((response as? HTTPURLResponse)?.statusCode ?? 0)
        }
    }

    static func check(_ response: URLResponse, body: Data) throws {
        guard let http = response as? HTTPURLResponse else { throw PulseError.badResponse(0) }
        if (200..<300).contains(http.statusCode) { return }
        let error = try? JSONDecoder().decode(ErrorBody.self, from: body)
        switch (http.statusCode, error?.error) {
        case (_, "pairing_code_invalid"): throw PulseError.invalidCode
        case (429, _): throw PulseError.rateLimited(retryAfter: error?.retryAfter
                                                    ?? Int(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 60)
        case (401, _): throw PulseError.unauthorized
        case (403, _): throw PulseError.forbidden
        case (503, _): throw PulseError.notReady
        default: throw PulseError.badResponse(http.statusCode)
        }
    }
}

/// Minimal Server-Sent Events parser: `event:` and `data:` fields, events end at a blank line,
/// lines starting with ':' are comments (the Mac's heartbeat).
public struct SSEParser {
    public struct Event: Equatable, Sendable {
        public let name: String
        public let data: String
        public init(name: String, data: String) {
            self.name = name
            self.data = data
        }
    }
    private var line = [UInt8]()
    private var name = ""
    private var data = [String]()

    public init() {}

    public mutating func feed(_ byte: UInt8) -> [Event] {
        guard byte == 10 else {
            line.append(byte)
            return []
        }
        if line.last == 13 { line.removeLast() }
        let text = String(decoding: line, as: UTF8.self)
        line.removeAll(keepingCapacity: true)
        if text.isEmpty {
            defer { name = ""; data = [] }
            guard !data.isEmpty else { return [] }
            return [Event(name: name.isEmpty ? "message" : name, data: data.joined(separator: "\n"))]
        }
        if text.hasPrefix(":") { return [] }
        let field: Substring
        var value: Substring
        if let colon = text.firstIndex(of: ":") {
            field = text[..<colon]
            value = text[text.index(after: colon)...]
            if value.hasPrefix(" ") { value = value.dropFirst() }
        } else {
            field = Substring(text)
            value = ""
        }
        switch field {
        case "event": name = String(value)
        case "data": data.append(String(value))
        default: break
        }
        return []
    }

    public mutating func feed<S: Sequence>(_ bytes: S) -> [Event] where S.Element == UInt8 {
        bytes.flatMap { feed($0) }
    }
}
