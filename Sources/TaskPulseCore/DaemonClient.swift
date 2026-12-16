import CryptoKit
import Darwin
import Foundation

private enum SocketError: Error { case unavailable, timeout, invalid, server(String) }

/// One JSON-RPC session on the daemon's control socket, after initialize/initialized.
private struct Session {
    let ws: UnixWebSocket
    private var nextID = 0

    init(path: String, seconds: Double) throws {
        ws = try UnixWebSocket(path: path, seconds: seconds)
        _ = try call("initialize", ["clientInfo": ["name": "taskpulse", "version": "1"],
                                    "capabilities": ["experimentalApi": true]])
        try ws.sendJSON(["jsonrpc": "2.0", "method": "initialized"])
    }

    mutating func call(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
        nextID += 1
        try ws.sendJSON(["jsonrpc": "2.0", "id": nextID, "method": method, "params": params])
        while true {
            let message = try ws.readJSON()
            guard message["id"] as? Int == nextID else { continue }
            if let error = message["error"] as? [String: Any] {
                throw SocketError.server(error["message"] as? String ?? "未知错误")
            }
            guard let result = message["result"] as? [String: Any] else { throw SocketError.invalid }
            return result
        }
    }

    /// `type` of the thread status, plus active flags.
    mutating func status(of id: String) throws -> (type: String, flags: [String]) {
        let response = try call("thread/read", ["threadId": id, "includeTurns": false])
        guard let thread = response["thread"] as? [String: Any],
              let status = thread["status"] as? [String: Any],
              let type = status["type"] as? String else { throw SocketError.invalid }
        if type == "active" {
            guard let flags = status["activeFlags"] as? [String] else { throw SocketError.invalid }
            return (type, flags)
        }
        return (type, [])
    }
}

/// Reads terminal thread status from the app-server daemon. Read-only, except `stop`, which is
/// sent only after the user explicitly picks interrupt/terminate on that task (004).
public struct DaemonClient {
    /// Whole-session deadline for one `status` poll (seconds).
    public static let defaultStatusTimeout: Double = 1
    /// Whole-session deadline for one `stop` request, including the wait for the turn to end (seconds).
    public static let defaultStopTimeout: Double = 6

    public let path: String
    public let statusTimeout: Double
    public let stopTimeout: Double

    public init(path: String, statusTimeout: Double = DaemonClient.defaultStatusTimeout,
                stopTimeout: Double = DaemonClient.defaultStopTimeout) {
        self.path = path
        self.statusTimeout = statusTimeout
        self.stopTimeout = stopTimeout
    }

    /// Message shown when the daemon does not confirm a stop in time, e.g. "守护进程 6 秒内未确认停止".
    public static func stopTimeoutMessage(seconds: Double) -> String {
        let text = seconds == seconds.rounded() && abs(seconds) < 1e9 ? String(Int(seconds)) : String(seconds)
        return "守护进程 \(text) 秒内未确认停止"
    }

    public func status(for locked: Set<String>) -> DaemonStatus {
        guard !locked.isEmpty else { return .unused }
        do {
            var session = try Session(path: path, seconds: statusTimeout)
            var ids = Set<String>()
            var page: [String: Any] = [:]
            repeat {
                let loaded = try session.call("thread/loaded/list", page)
                guard let data = loaded["data"] as? [String] else { throw SocketError.invalid }
                ids.formUnion(data)
                page = (loaded["nextCursor"] as? String).map { ["cursor": $0] } ?? [:]
            } while !page.isEmpty

            var approvals = Set<String>()
            var userInput = Set<String>()
            for id in ids.intersection(locked) {
                let flags = try session.status(of: id).flags
                if flags.contains("waitingOnApproval") { approvals.insert(id) }
                if flags.contains("waitingOnUserInput") { userInput.insert(id) }
            }
            try session.ws.checkDeadline()
            return DaemonStatus(connected: true, approvals: approvals, userInput: userInput)
        } catch { return DaemonStatus(connected: false) }
    }

    /// Separate opt-in request. The task collector never waits for an account refresh.
    package func quota() -> ProviderQuota? {
        do {
            var session = try Session(path: path, seconds: statusTimeout)
            let limits = try session.call("account/rateLimits/read", [:])
            return QuotaParser.daemon(limits, now: Date().timeIntervalSince1970)
        } catch { return nil }
    }

    /// Stops one turn: `turn/interrupt`, and with `cleanBackground` also `thread/backgroundTerminals/clean`
    /// (commands the thread left running). The daemon and other threads are untouched.
    /// Returns nil on success, otherwise a reason for the user.
    public func stop(threadId: String, turnId: String, cleanBackground: Bool) -> String? {
        do {
            var session = try Session(path: path, seconds: stopTimeout)
            guard try session.status(of: threadId).type == "active" else { return "守护进程里这项任务已不在运行" }
            _ = try session.call("turn/interrupt", ["threadId": threadId, "turnId": turnId])
            if cleanBackground {
                do { _ = try session.call("thread/backgroundTerminals/clean", ["threadId": threadId]) }
                catch SocketError.server(let message) { return "已中断本轮，但清理后台命令失败：\(message)" }
            }
            while try session.status(of: threadId).type == "active" {
                try session.ws.checkDeadline()
                usleep(200_000)
            }
            return nil
        } catch SocketError.server(let message) {
            return "守护进程拒绝：\(message)"
        } catch SocketError.timeout {
            return DaemonClient.stopTimeoutMessage(seconds: stopTimeout)
        } catch {
            return "连不上终端守护进程"
        }
    }
}

private final class UnixWebSocket {
    private let fd: Int32
    private let deadline: UInt64
    private var buffer = [UInt8]()
    private var position = 0

    init(path: String, seconds: Double) throws {
        deadline = DispatchTime.now().uptimeNanoseconds + UInt64(max(0, seconds) * 1_000_000_000)
        var address = sockaddr_un()
        let pathBytes = Array(path.utf8) + [0]
        guard pathBytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { throw SocketError.invalid }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: pathBytes) }

        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw SocketError.unavailable }
        // All stored properties are initialized. deinit also closes fd on a throwing init.
        var yes: Int32 = 1
        guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout.size(ofValue: yes))) == 0,
              fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw SocketError.unavailable }
        let length = socklen_t(address.sun_len)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, length) }
        }
        if result != 0 {
            guard errno == EINPROGRESS else { throw SocketError.unavailable }
            try ready(Int16(POLLOUT))
            var error: Int32 = 0
            var size = socklen_t(MemoryLayout.size(ofValue: error))
            guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &size) == 0, error == 0 else { throw SocketError.unavailable }
        }
        try upgrade()
    }

    deinit { if fd >= 0 { close(fd) } }

    func checkDeadline() throws {
        guard DispatchTime.now().uptimeNanoseconds < deadline else { throw SocketError.timeout }
    }

    private func ready(_ event: Int16) throws {
        var entry = pollfd(fd: fd, events: event, revents: 0)
        while true {
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < deadline else { throw SocketError.timeout }
            let ms = Int32((deadline - now + 999_999) / 1_000_000)
            let result = poll(&entry, 1, ms)
            // EINTR, or poll returned at its timeout: re-check the deadline above so a silent
            // peer reports `timeout` rather than `unavailable`.
            if (result < 0 && errno == EINTR) || result == 0 { continue }
            guard result > 0, entry.revents & event != 0 else { throw SocketError.unavailable }
            return
        }
    }

    private func write(_ bytes: [UInt8]) throws {
        try bytes.withUnsafeBytes { data in
            var sent = 0
            while sent < data.count {
                try ready(Int16(POLLOUT))
                let n = Darwin.send(fd, data.baseAddress! + sent, data.count - sent, 0)
                if n < 0 && (errno == EINTR || errno == EAGAIN) { continue }
                guard n > 0 else { throw SocketError.unavailable }
                sent += n
            }
        }
    }

    private func take(_ count: Int) throws -> ArraySlice<UInt8> {
        try checkDeadline()
        while buffer.count - position < count {
            if position > 0 { buffer.removeFirst(position); position = 0 }
            try ready(Int16(POLLIN))
            var block = [UInt8](repeating: 0, count: 32 * 1024)
            let n = recv(fd, &block, block.count, 0)
            if n < 0 && (errno == EINTR || errno == EAGAIN) { continue }
            guard n > 0 else { throw SocketError.unavailable }
            buffer.append(contentsOf: block.prefix(n))
        }
        defer { position += count }
        return buffer[position..<position + count]
    }

    private func upgrade() throws {
        let key = Data((0..<16).map { _ in UInt8.random(in: .min ... .max) }).base64EncodedString()
        let request = ["GET / HTTP/1.1", "Host: localhost", "Upgrade: websocket", "Connection: Upgrade",
                       "Sec-WebSocket-Key: \(key)", "Sec-WebSocket-Version: 13", "", ""].joined(separator: "\r\n")
        try write(Array(request.utf8))
        var header = [UInt8]()
        while !header.suffix(4).elementsEqual([13, 10, 13, 10]) {
            guard header.count < 16384 else { throw SocketError.invalid }
            header.append(contentsOf: try take(1))
        }
        let lines = String(decoding: header, as: UTF8.self).components(separatedBy: "\r\n")
        let digest = Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))
        let expected = Data(digest).base64EncodedString()
        guard lines.first?.split(separator: " ").dropFirst().first == "101",
              lines.dropFirst().contains(where: { line in
                  let pair = line.split(separator: ":", maxSplits: 1)
                  return pair.count == 2 && pair[0].lowercased() == "sec-websocket-accept" &&
                      pair[1].trimmingCharacters(in: .whitespaces) == expected
              }) else { throw SocketError.invalid }
    }

    func sendJSON(_ object: [String: Any]) throws {
        try sendFrame(opcode: 1, payload: Array(JSONSerialization.data(withJSONObject: object)))
    }

    private func sendFrame(opcode: UInt8, payload: [UInt8]) throws {
        let size = payload.count
        var frame: [UInt8] = [0x80 | opcode]
        if size < 126 { frame.append(0x80 | UInt8(size)) }
        else {
            let count = size <= 65535 ? 2 : 8
            frame.append(count == 2 ? 0xfe : 0xff)
            for i in (0..<count).reversed() { frame.append(UInt8(truncatingIfNeeded: size >> (8 * i))) }
        }
        let mask = (0..<4).map { _ in UInt8.random(in: .min ... .max) }
        frame.append(contentsOf: mask)
        frame.append(contentsOf: payload.enumerated().map { $0.element ^ mask[$0.offset % 4] })
        try write(frame)
    }

    func readJSON() throws -> [String: Any] {
        var message = Data()
        var continuing = false
        let maxBytes = 32 * 1024 * 1024
        while true {
            let header = Array(try take(2))
            guard header[0] & 0x70 == 0, header[1] & 0x80 == 0 else { throw SocketError.invalid }
            let final = header[0] & 0x80 != 0
            let opcode = header[0] & 0x0f
            var length = UInt64(header[1])
            if length >= 126 {
                length = try take(length == 126 ? 2 : 8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
            }
            guard length <= UInt64(maxBytes - message.count) else { throw SocketError.invalid }
            if opcode >= 8 && (!final || length > 125) { throw SocketError.invalid }
            let bytes = try take(Int(length))
            switch opcode {
            case 9: try sendFrame(opcode: 10, payload: Array(bytes)); continue
            case 10: continue
            case 1 where !continuing, 0 where continuing:
                message.append(contentsOf: bytes)
                continuing = !final
                if final {
                    guard let object = try JSONSerialization.jsonObject(with: message) as? [String: Any]
                    else { throw SocketError.invalid }
                    return object
                }
            default: throw SocketError.invalid
            }
        }
    }
}
