import Foundation
import TaskPulseCore
import TaskPulseKit
import TaskPulseLAN

struct CheckTimeout: Error {}

final class ResultBox<T>: @unchecked Sendable {
    var result: Result<T, Error>?
}

/// Runs async work off the main thread and waits for it.
func waitFor<T>(_ seconds: TimeInterval = 6, _ operation: @escaping @Sendable () async throws -> T) throws -> T {
    let box = ResultBox<T>()
    let done = DispatchSemaphore(value: 0)
    Task.detached {
        do { box.result = .success(try await operation()) } catch { box.result = .failure(error) }
        done.signal()
    }
    guard done.wait(timeout: .now() + seconds) == .success, let result = box.result else { throw CheckTimeout() }
    return try result.get()
}

func failure<T>(_ operation: @escaping @Sendable () async throws -> T) -> PulseError? {
    do {
        _ = try waitFor(6, operation)
        return nil
    } catch let error as PulseError {
        return error
    } catch {
        return .unreachable("\(error)")
    }
}

func sampleSnapshot(waiting: Bool = true, extraTask: Bool = false) -> Snapshot {
    var claude = TaskRow(threadId: "t1", turnId: "u1", title: "修复 /Users/me/billing 的导入", hosting: .daemon, source: "终端",
                         approvalReadable: true, lastEventAt: 995, cwd: "/Users/me/billing",
                         activity: "等你确认：运行 cat /Users/me/billing/a.txt", waiting: waiting, startedAt: 900, elapsedSeconds: 100)
    claude.agent = .claude
    claude.pid = 4242
    claude.orphanReasons = ["终端窗口已关闭"]
    claude.controls = [.interrupt]
    var tasks = [claude]
    if extraTask {
        tasks.append(TaskRow(threadId: "t2", turnId: "u2", title: "检查导出结果", hosting: .client, source: "客户端",
                             approvalReadable: false, lastEventAt: 990, cwd: "/Users/me/teaching-design",
                             activity: "正在运行测试：make check", waiting: false, startedAt: 950, elapsedSeconds: 50))
    }
    return Snapshot(tasks: tasks, interrupted: [], sessionsReadable: true, daemon: "已连接", collectMs: 1)
}

func scratchDefaults() -> (UserDefaults, String) {
    let suite = "local.taskpulse.check.\(UUID().uuidString)"
    return (UserDefaults(suiteName: suite)!, suite)
}

func checkPairingAuthority() {
    let (defaults, suite) = scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let auth = PairingAuthority(defaults: defaults)
    let code = auth.code
    check("配对码是 6 位数字并写入偏好设置", code.count == 6 && code.allSatisfy(\.isNumber)
          && defaults.string(forKey: PairingAuthority.codeKey) == code)
    check("重启后沿用同一配对码", PairingAuthority(defaults: defaults).code == code)
    let wrong = code == "000000" ? "000001" : "000000"
    check("错误配对码被拒", auth.pair(code: wrong, now: 100) == .invalid)
    check("格式不对的配对码也算失败", auth.pair(code: "12a456", now: 101) == .invalid && auth.pair(code: code + "0", now: 101) == .invalid)
    guard case .paired(let token) = auth.pair(code: code, now: 102) else { return check("正确配对码换取 token", false) }
    check("正确配对码换取 43 位随机 token", token.count == 43)
    check("带 Bearer token 通过", auth.authorize("Bearer \(token)"))
    check("无 token、错 token、缺 Bearer 前缀都被拒",
          !auth.authorize(nil) && !auth.authorize("Bearer nope") && !auth.authorize(token) && !auth.authorize("Bearer "))
    check("只存 token 的摘要，不存原文", !(defaults.stringArray(forKey: PairingAuthority.tokensKey) ?? []).contains(token))
    check("重启后已配对设备仍有效", PairingAuthority(defaults: defaults).authorize("Bearer \(token)"))
    _ = auth.pair(code: wrong, now: 103)
    _ = auth.pair(code: wrong, now: 104)
    check("一分钟内第 5 次错误后进入限速，正确码也不再比对", auth.pair(code: code, now: 110) == .rateLimited(retryAfter: 50))
    check("限速期间错误码不再累计", auth.pair(code: wrong, now: 120) == .rateLimited(retryAfter: 40))
    if case .paired = auth.pair(code: code, now: 165) { check("窗口过去后可以再配对", true) } else { check("窗口过去后可以再配对", false) }
    let next = auth.reset()
    check("重置换新码并吊销所有 token", next != code && next.count == 6 && !auth.authorize("Bearer \(token)")
          && auth.pairedCount == 0 && PairingAuthority(defaults: defaults).code == next)
}

func checkLocalNetwork() {
    let local = ["127.0.0.1", "10.1.2.3", "172.16.0.1", "172.31.255.255", "192.168.31.68", "169.254.10.1",
                 "::1", "fe80::1", "fd12:3456::1", "::ffff:192.168.1.3"]
    let remote = ["8.8.8.8", "172.32.0.1", "172.15.0.1", "100.64.0.1", "192.169.0.1", "2001:db8::1", "::ffff:8.8.8.8", "example.com"]
    check("局域网与本机地址放行", local.allSatisfy(LocalNetwork.isLocal))
    check("公网、CGNAT 和主机名拒绝", remote.allSatisfy { !LocalNetwork.isLocal($0) })
}

func checkHTTPParser() {
    let get = Data("GET /v1/snapshot?x=1 HTTP/1.1\r\nHost: m\r\nAuthorization: Bearer abc\r\n\r\n".utf8)
    check("解析 GET：去掉查询串，头名小写", HTTPParser.parse(get) == .complete(HTTPRequest(
        method: "GET", path: "/v1/snapshot", headers: ["host": "m", "authorization": "Bearer abc"])))
    check("头没收完时等待", HTTPParser.parse(get.prefix(20)) == .incomplete)
    let post = Data("POST /v1/pair HTTP/1.1\r\nContent-Length: 17\r\n\r\n{\"code\":\"1234".utf8)
    check("正文没收完时等待", HTTPParser.parse(post) == .incomplete)
    check("正文收齐后解析", HTTPParser.parse(post + Data("56\"}".utf8)) == .complete(HTTPRequest(
        method: "POST", path: "/v1/pair", headers: ["content-length": "17"], body: Data("{\"code\":\"123456\"}".utf8))))
    check("超长头、超大正文、分块传输、乱码请求行被拒",
          HTTPParser.parse(Data(repeating: 65, count: HTTPParser.maxHead + 1)) == .invalid(431)
          && HTTPParser.parse(Data("POST /v1/pair HTTP/1.1\r\nContent-Length: 99999\r\n\r\n".utf8)) == .invalid(413)
          && HTTPParser.parse(Data("POST /v1/pair HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n".utf8)) == .invalid(411)
          && HTTPParser.parse(Data("HELLO\r\n\r\n".utf8)) == .invalid(400))
}

func checkWireMapping() throws {
    let wire = WireSnapshot(sampleSnapshot(extraTask: true), macName: "工作室", serverTime: 1000, home: "/Users/me")
    check("局域网快照与本机同口径：计数、等待数、起点", wire.count == 2 && wire.waitingCount == 1
          && wire.tasks.map(\.startedAt) == [900, 950] && wire.tasks.map(\.lastEventAt) == [995, 990])
    check("cwd 只给目录名", wire.tasks.map(\.cwd) == ["billing", "teaching-design"])
    check("标题和活动里的家目录写成 ~", wire.tasks[0].title == "修复 ~/billing 的导入"
          && wire.tasks[0].activity == "等你确认：运行 cat ~/billing/a.txt")
    check("带上 agent 与可能被遗忘的原因", wire.tasks[0].agent == "claude" && wire.tasks[0].orphanReasons == ["终端窗口已关闭"]
          && wire.tasks[1].agent == "codex")
    let unreadable = WireSnapshot(Snapshot(tasks: [], interrupted: [], sessionsReadable: false, daemon: "未使用", collectMs: 0),
                                  macName: "m", serverTime: 1)
    let unreadableJSON = String(decoding: try HTTPResponse.encoder.encode(unreadable), as: UTF8.self)
    check("会话不可读时 count 为 null", unreadable.count == nil && unreadableJSON.contains("\"count\":null"))
}

func checkRoutes() {
    let (defaults, suite) = scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let server = LANServer(configuration: .init(name: "m", port: nil, advertise: false, loopbackOnly: true), defaults: defaults)
    func status(_ request: HTTPRequest, peer: String? = "192.168.1.9") -> Int {
        if case .response(let r) = server.handle(request, peer: peer) { return r.status }
        return 200
    }
    check("公网来源一律 403", status(HTTPRequest(method: "GET", path: "/v1/info"), peer: "8.8.8.8") == 403
          && status(HTTPRequest(method: "GET", path: "/v1/info"), peer: nil) == 403)
    check("不提供写操作：对快照 POST 得 405，未知路径 404",
          status(HTTPRequest(method: "POST", path: "/v1/snapshot")) == 405
          && status(HTTPRequest(method: "DELETE", path: "/v1/pair")) == 405
          && status(HTTPRequest(method: "GET", path: "/v1/tasks/t1/interrupt")) == 404)
    check("配对请求缺正文 400", status(HTTPRequest(method: "POST", path: "/v1/pair", body: Data("x".utf8))) == 400)
    check("无 token 访问事件流 401", status(HTTPRequest(method: "GET", path: "/v1/stream")) == 401)
}

/// A real listener on 127.0.0.1 and the real iPhone/watch client from TaskPulseKit.
func checkServer() throws {
    let (defaults, suite) = scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let server = LANServer(configuration: .init(name: "检查用 Mac", port: nil, advertise: false, loopbackOnly: true,
                                                heartbeat: 0.5, home: "/Users/me"), defaults: defaults)
    server.start()
    defer { server.stop() }
    let deadline = Date() + 5
    var port: UInt16 = 0
    while Date() < deadline {
        if case .ready(let p) = server.currentState { port = p; break }
        Thread.sleep(forTimeInterval: 0.02)
    }
    guard port > 0, let base = PulseAddress.baseURL(host: "127.0.0.1", port: Int(port)) else {
        return check("本机回环上启动局域网服务", false)
    }
    check("本机回环上启动局域网服务", true)
    let anonymous = PulseClient(baseURL: base)
    let info = try waitFor { try await anonymous.info() }
    check("/v1/info 不需要 token，带服务器 id", info == ServerInfo(name: "检查用 Mac", id: server.serverId))
    check("无 token 取快照 401", failure { try await anonymous.snapshot() } == .unauthorized)
    check("伪造 token 取快照 401", failure { try await PulseClient(baseURL: base, token: "forged").snapshot() } == .unauthorized)
    let code = server.pairingCode
    let wrong = code == "000000" ? "000001" : "000000"
    check("错误配对码 401 pairing_code_invalid", failure { try await anonymous.pair(code: wrong, device: "检查") } == .invalidCode)
    let paired = try waitFor { try await anonymous.pair(code: code, device: "检查") }
    check("正确配对码返回 token 与服务器 id", paired.serverId == server.serverId && paired.name == "检查用 Mac")
    let client = PulseClient(baseURL: base, token: paired.token)
    check("首轮采集前取快照 503", failure { try await client.snapshot() } == .notReady)
    server.update(sampleSnapshot())
    let snap = try waitFor { try await client.snapshot() }
    check("配对后取到快照", snap.count == 1 && snap.waitingCount == 1 && snap.tasks.first?.cwd == "billing"
          && abs(snap.serverTime - Date().timeIntervalSince1970) < 5)

    // Raw body: field names and nothing that leaks.
    var raw = URLRequest(url: base.appendingPathComponent("v1/snapshot"))
    raw.setValue("Bearer \(paired.token)", forHTTPHeaderField: "Authorization")
    let request = raw
    let (body, response) = try waitFor { try await URLSession.shared.data(for: request) }
    let json = (try JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
    let task = (json["tasks"] as? [[String: Any]])?.first ?? [:]
    let text = String(decoding: body, as: UTF8.self)
    check("快照 JSON 字段齐全", ["count", "tasks", "sessionsReadable", "serverTime", "waitingCount", "macName", "version"]
          .allSatisfy { json[$0] != nil }
          && ["id", "title", "source", "hosting", "cwd", "activity", "waiting", "startedAt", "lastEventAt", "agent", "orphanReasons"]
          .allSatisfy { task[$0] != nil })
    check("快照不泄露完整路径、pid 和操作项", !text.contains("/Users/me") && !text.contains("4242")
          && !text.contains("pid") && !text.contains("controls") && !text.contains("interrupt"))
    check("响应不缓存", (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Cache-Control") == "no-store")

    // Event stream: first event at once, the next when the Mac snapshot changes.
    let events = try waitFor(8) { () -> [WireSnapshot] in
        var iterator = client.stream().makeAsyncIterator()
        guard let first = try await iterator.next() else { return [] }
        server.update(sampleSnapshot(waiting: false, extraTask: true))
        guard let second = try await iterator.next() else { return [first] }
        return [first, second]
    }
    check("事件流先推当前快照，变化后再推一次", events.map(\.count) == [1, 2] && events.map(\.waitingCount) == [1, 0])

    for _ in 0..<4 { _ = failure { try await anonymous.pair(code: wrong, device: nil) } }
    check("一分钟内 5 次错误配对后限速 429，正确码也被挡", {
        if case .rateLimited(let s)? = failure({ try await anonymous.pair(code: code, device: nil) }) { return s > 0 && s <= 60 }
        return false
    }())
    server.resetPairing()
    check("重置配对码后旧 token 失效", failure { try await client.snapshot() } == .unauthorized)
}

/// Bonjour advertising and discovery through TaskPulseKit's browser, as the iPhone does it.
@MainActor func checkBonjour() throws {
    let (defaults, suite) = scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let name = "TaskPulse 检查 \(Int.random(in: 1000...9999))"
    let server = LANServer(configuration: .init(name: name, port: nil, advertise: true), defaults: defaults)
    server.start()
    defer { server.stop() }
    let browser = MacBrowser()
    browser.start()
    defer { browser.stop() }
    let deadline = Date() + 10
    var found: DiscoveredMac?
    while Date() < deadline, found == nil {
        RunLoop.main.run(until: Date() + 0.1)
        found = browser.macs.first { $0.id == server.serverId }
    }
    guard let found else { return check("Bonjour 发现 _taskpulse._tcp（\(browser.problem ?? "超时")）", false) }
    check("Bonjour 发现 _taskpulse._tcp，TXT 带名称、版本和 id", found.name == name && found.version == PulseProtocol.version)
    let (host, port) = try waitFor(8) { try await MacBrowser.resolve(found.endpoint) }
    guard let base = PulseAddress.baseURL(host: host, port: port) else { return check("解析出地址", false) }
    let info = try waitFor { try await PulseClient(baseURL: base).info() }
    print("     解析到 \(base.absoluteString)")
    check("按解析出的局域网地址访问到同一台 Mac", info.id == server.serverId)
    let token = try waitFor { try await PulseClient(baseURL: base).pair(code: server.pairingCode, device: "检查").token }
    check("经局域网地址配对并取快照（未采集时 503）",
          failure { try await PulseClient(baseURL: base, token: token).snapshot() } == .notReady)
}
