import CryptoKit
import Darwin
import Foundation
import TaskPulseCore

/// Stands in for the app-server daemon on a private Unix socket under /tmp (short enough for
/// sun_path). Serves exactly one connection on a background thread; never touches the real daemon.
private final class FakeDaemon: @unchecked Sendable {
    enum Mode {
        /// Accepts the connection and never writes anything.
        case silent
        /// Answers the upgrade with 200 instead of 101.
        case wrongStatus
        /// Answers 101 with a Sec-WebSocket-Accept that does not match the key.
        case wrongAccept
        /// Completes initialize and thread/loaded/list, then never answers thread/read.
        case silentRead
        /// Answers everything: the first thread/read is active and waiting on approval, later ones idle.
        case answer
    }

    let path: String
    private let threadId: String
    private let listener: Int32

    init(_ mode: Mode, threadId: String) throws {
        path = "/tmp/tpd-\(UUID().uuidString.prefix(8)).sock"
        self.threadId = threadId
        listener = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listener >= 0 else { throw FixtureError.invalid("socket") }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let bytes = Array(path.utf8) + [0]
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        let fd = listener
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0, listen(fd, 1) == 0 else { close(fd); throw FixtureError.invalid("bind \(path)") }
        Thread.detachNewThread { [self] in serve(mode) }
    }

    /// Stops listening and removes the socket file.
    func finish() {
        close(listener)
        unlink(path)
    }

    static func token(for key: String) -> String {
        Data(Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))).base64EncodedString()
    }

    private func serve(_ mode: Mode) {
        let client = accept(listener, nil, nil)
        guard client >= 0 else { return }
        defer { close(client) }
        var yes: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        if mode != .silent, let key = handshake(client) {
            switch mode {
            case .wrongStatus:
                reply(client, "HTTP/1.1 200 OK\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                      + "Sec-WebSocket-Accept: \(FakeDaemon.token(for: key))\r\n\r\n")
            case .wrongAccept:
                reply(client, "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                      + "Sec-WebSocket-Accept: \(FakeDaemon.token(for: key + "x"))\r\n\r\n")
            default:
                reply(client, "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                      + "Sec-WebSocket-Accept: \(FakeDaemon.token(for: key))\r\n\r\n")
                rpc(client, mode)
            }
        }
        // Hold the connection open until the client gives up and closes it.
        var sink = [UInt8](repeating: 0, count: 4096)
        while recv(client, &sink, sink.count, 0) > 0 {}
    }

    private func handshake(_ fd: Int32) -> String? {
        var header = [UInt8]()
        var byte: UInt8 = 0
        while !header.suffix(4).elementsEqual([13, 10, 13, 10]) {
            guard header.count < 16384, recv(fd, &byte, 1, 0) == 1 else { return nil }
            header.append(byte)
        }
        for line in String(decoding: header, as: UTF8.self).components(separatedBy: "\r\n") {
            let pair = line.split(separator: ":", maxSplits: 1)
            if pair.count == 2 && pair[0].lowercased() == "sec-websocket-key" {
                return pair[1].trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    private func rpc(_ fd: Int32, _ mode: Mode) {
        var reads = 0
        while let message = readFrame(fd) {
            guard let id = message["id"], let method = message["method"] as? String else { continue }
            let result: [String: Any]
            switch method {
            case "account/rateLimits/read":
                result = ["rateLimitsByLimitId": [
                    "codex": ["primary": ["usedPercent": 16, "windowDurationMins": 300, "resetsAt": 1900000000]],
                    "other": ["limitName": "Other", "secondary": ["usedPercent": 81, "windowDurationMins": 10080]]
                ], "rateLimits": ["primary": ["usedPercent": 16]]]
            case "thread/loaded/list":
                result = ["data": [threadId]]
            case "thread/read":
                if mode == .silentRead { continue }
                reads += 1
                let status: [String: Any] = reads == 1 ? ["type": "active", "activeFlags": ["waitingOnApproval"]]
                                                       : ["type": "idle"]
                result = ["thread": ["status": status]]
            default:
                result = [:]
            }
            let response: [String: Any] = ["jsonrpc": "2.0", "id": id, "result": result]
            guard let data = try? JSONSerialization.data(withJSONObject: response) else { return }
            writeFrame(fd, Array(data))
        }
    }

    private func readExactly(_ fd: Int32, _ count: Int) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: count)
        var got = 0
        while got < count {
            let n = bytes.withUnsafeMutableBytes { recv(fd, $0.baseAddress! + got, count - got, 0) }
            guard n > 0 else { return nil }
            got += n
        }
        return bytes
    }

    /// One client frame (masked), decoded as a JSON object; an empty object for non-JSON payloads.
    private func readFrame(_ fd: Int32) -> [String: Any]? {
        guard let head = readExactly(fd, 2) else { return nil }
        var length = Int(head[1] & 0x7f)
        if length >= 126 {
            guard let extended = readExactly(fd, length == 126 ? 2 : 8) else { return nil }
            length = extended.reduce(0) { ($0 << 8) | Int($1) }
        }
        let mask = head[1] & 0x80 != 0 ? readExactly(fd, 4) : [0, 0, 0, 0]
        guard let mask, let payload = readExactly(fd, length) else { return nil }
        let data = Data(payload.enumerated().map { $0.element ^ mask[$0.offset % 4] })
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    /// One unmasked server text frame; payloads stay under 64 KiB here.
    private func writeFrame(_ fd: Int32, _ payload: [UInt8]) {
        var frame: [UInt8] = [0x81]
        if payload.count < 126 { frame.append(UInt8(payload.count)) }
        else { frame += [126, UInt8(truncatingIfNeeded: payload.count >> 8), UInt8(truncatingIfNeeded: payload.count)] }
        reply(fd, frame + payload)
    }

    private func reply(_ fd: Int32, _ text: String) { reply(fd, Array(text.utf8)) }

    private func reply(_ fd: Int32, _ bytes: [UInt8]) {
        var sent = 0
        while sent < bytes.count {
            let n = bytes.withUnsafeBytes { Darwin.send(fd, $0.baseAddress! + sent, bytes.count - sent, 0) }
            guard n > 0 else { return }
            sent += n
        }
    }
}

func checkDaemon() throws {
    let interactive = try read(fixtures.appendingPathComponent("daemon.jsonl"))
    let id = interactive.meta.id
    let timeout = 0.3
    let missing = "/tmp/tpd-\(UUID().uuidString.prefix(8))-missing.sock"
    do {
        let fake = try FakeDaemon(.answer, threadId: id)
        defer { fake.finish() }
        let quota = DaemonClient(path: fake.path).quota()
        check("独立查询 Codex 守护进程，多个额度桶不与兼容字段重复计入",
              quota?.source == .daemon && quota?.windows.map(\.label) == ["5 小时", "Other · 7 天"] &&
              quota?.windows.map(\.used) == [16, 81] && quota?.windows.first?.reset == 1900000000)
        check("守护进程不可用时不返回虚构用量", DaemonClient(path: missing).quota() == nil)
    }

    func timed<T>(_ body: () -> T) -> (T, Double) {
        let start = DispatchTime.now().uptimeNanoseconds
        let value = body()
        return (value, Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9)
    }
    // nil mode: no daemon at all, the socket path does not exist.
    func status(_ mode: FakeDaemon.Mode?, seconds: Double) throws -> (DaemonStatus, Double) {
        let fake = try mode.map { try FakeDaemon($0, threadId: id) }
        defer { fake?.finish() }
        let client = DaemonClient(path: fake?.path ?? missing, statusTimeout: seconds, stopTimeout: seconds)
        return timed { client.status(for: [id]) }
    }
    func stop(_ mode: FakeDaemon.Mode?, seconds: Double) throws -> (String?, Double) {
        let fake = try mode.map { try FakeDaemon($0, threadId: id) }
        defer { fake?.finish() }
        let client = DaemonClient(path: fake?.path ?? missing, statusTimeout: seconds, stopTimeout: seconds)
        return timed { client.stop(threadId: id, turnId: "turn", cleanBackground: true) }
    }

    let defaults = DaemonClient(path: missing)
    check("守护进程默认超时仍为 status 1 秒、stop 6 秒，stop 超时文案为「守护进程 6 秒内未确认停止」",
          defaults.statusTimeout == 1 && defaults.stopTimeout == 6
          && DaemonClient.stopTimeoutMessage(seconds: defaults.stopTimeout) == "守护进程 6 秒内未确认停止")

    // Positive control: the fake speaks the protocol well enough for a real answer.
    let (answered, _) = try status(.answer, seconds: 2)
    check("冒充的守护进程正常应答时，status 已连接并读出等你确认", answered.connected && answered.approvals == [id])

    let (silent, silentTime) = try status(.silent, seconds: timeout)
    check("守护进程接受连接但不回应时，status 在注入超时的 3 倍内返回未连接",
          !silent.connected && silentTime < 3 * timeout)
    let (wrongStatus, wrongStatusTime) = try status(.wrongStatus, seconds: timeout)
    check("握手回应 200 而不是 101 时，status 在注入超时的 3 倍内返回未连接",
          !wrongStatus.connected && wrongStatusTime < 3 * timeout)
    let (wrongAccept, wrongAcceptTime) = try status(.wrongAccept, seconds: timeout)
    check("握手回应 101 但 Sec-WebSocket-Accept 不符时，status 在注入超时的 3 倍内返回未连接",
          !wrongAccept.connected && wrongAcceptTime < 3 * timeout)
    let (absent, absentTime) = try status(nil, seconds: timeout)
    check("socket 路径不存在时，status 在注入超时的 3 倍内返回未连接", !absent.connected && absentTime < 3 * timeout)
    let (silentRead, silentReadTime) = try status(.silentRead, seconds: timeout)
    check("initialize 成功后 thread/read 不回应时，status 在注入超时的 3 倍内返回未连接",
          !silentRead.connected && silentReadTime < 3 * timeout)

    let (stopped, _) = try stop(.answer, seconds: 2)
    check("冒充的守护进程确认停止时，stop 返回成功", stopped == nil)
    let (stalled, stalledTime) = try stop(.silentRead, seconds: timeout)
    check("initialize 成功后 thread/read 不回应时，stop 按注入秒数返回「守护进程 0.3 秒内未确认停止」",
          stalled == "守护进程 0.3 秒内未确认停止" && stalledTime < 3 * timeout)
    let (unreachable, _) = try stop(nil, seconds: timeout)
    check("socket 路径不存在时，stop 返回「连不上终端守护进程」", unreachable == "连不上终端守护进程")

    let owner = LockOwner(pid: 105, executable: "/test/app-server-daemon/releases/v/bin/codex", arguments: [])
    func rows(_ daemon: DaemonStatus) -> TaskList {
        var summary = TaskSummary()
        return summary.collect(states: [id: interactive], owners: [id: owner], daemon: daemon, titles: [:], now: 205)
    }
    let online = rows(answered)
    let offline = [silent, wrongStatus, wrongAccept, absent, silentRead].map(rows)
    check("超时得到的未连接状态交给 TaskSummary 后计数不变，没有行处于等待",
          online.count == 1 && online.tasks.first?.waiting == true
          && offline.allSatisfy { $0.count == online.count && $0.tasks.allSatisfy { !$0.waiting } })
}
