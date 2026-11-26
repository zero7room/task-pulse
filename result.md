# 编码结果

## Agent 总结

代码改完了，但**一项验证都没跑**。这个环境里每条 Bash 命令都返回退出码 126，连 `echo ok` 也是，关掉沙箱后结果一样。所以 `make check`、`make lint` 没有运行，代码也没编译过；测试补强要求的「先确认新用例在改动前失败」也没做到。退出码和检查总数只能以执行机的记录为准。

## 改了什么、为什么

1. **`Sources/TaskPulseCore/DaemonClient.swift`（新文件）**：把 `DaemonClient`、`Session`、`UnixWebSocket` 从 TaskPulse 移到这里，协议、方法名和只读语义不变。
   - `DaemonClient`、`status`、`stop` 和 init 改为 `public`。
   - 新增 `statusTimeout`、`stopTimeout` 两个参数，默认取 `defaultStatusTimeout = 1`、`defaultStopTimeout = 6`。
   - 新增 `stopTimeoutMessage(seconds:)`，超时文案按注入的秒数生成：6 秒写「守护进程 6 秒内未确认停止」，0.3 秒写「守护进程 0.3 秒内未确认停止」。
   - **另修了一个 bug**：原来 `ready()` 在 `poll` 到时返回 0 时抛出的是「不可用」而不是「超时」。结果是守护进程连上后不回应时，`stop` 报的是「连不上终端守护进程」，而不是超时文案。现在改为回到循环开头重新判断截止时间，这种情况会正确抛出超时。用户看到的效果是：这种情况下文案变得更准确，其余行为不变。
2. **`Sources/TaskPulse/DaemonClient.swift`**：只留一段说明注释，没有删除。原因是 `scripts/check-workflow.py` 会按文件名编译它，而 scripts/ 不在本单范围内。
3. **`Collector.swift`、`TaskControl.swift`**：没有改。`DaemonClient(path:)` 靠默认参数照常编译，`TASKPULSE_DAEMON_SOCK` 也不变。
4. **`Sources/taskpulse-check/DaemonChecks.swift`（新文件）**：`FakeDaemon` 在 `/tmp/tpd-xxxxxxxx.sock` 上监听，用后台线程处理一个连接，用完关闭并删除 socket 文件，不连本机真实守护进程。注入的超时是 0.3 秒；两项正常应答的对照用 2 秒，避免机器繁忙时误报。共新增 11 项检查：
   - 守护进程默认超时仍为 status 1 秒、stop 6 秒，stop 超时文案为「守护进程 6 秒内未确认停止」
   - 冒充的守护进程正常应答时，status 已连接并读出等你确认（对照组，证明冒充的守护进程本身能正常工作）
   - 守护进程接受连接但不回应时，status 在注入超时的 3 倍内返回未连接
   - 握手回应 200 而不是 101 时，status 在注入超时的 3 倍内返回未连接
   - 握手回应 101 但 Sec-WebSocket-Accept 不符时，status 在注入超时的 3 倍内返回未连接
   - socket 路径不存在时，status 在注入超时的 3 倍内返回未连接
   - initialize 成功后 thread/read 不回应时，status 在注入超时的 3 倍内返回未连接
   - 冒充的守护进程确认停止时，stop 返回成功
   - initialize 成功后 thread/read 不回应时，stop 按注入秒数返回「守护进程 0.3 秒内未确认停止」
   - socket 路径不存在时，stop 返回「连不上终端守护进程」
   - 超时得到的未连接状态交给 TaskSummary 后计数不变，没有行处于等待
5. **`main.swift`**：在末尾追加一行 `try checkDaemon()`。
6. **004 design.md「进展」**：追加一行，写明日期、改动和新增 11 项。因为没跑过，这一行写的是「make check 预计 375 项（364 + 11），结果以执行机为准」，没有写成已通过。

README 没有改：用户看到的行为只变了上面那句更准确的超时文案。

## 设计决定

- **旧文件留空壳**：直接删掉 `Sources/TaskPulse/DaemonClient.swift` 会让 `check-workflow.py` 编译失败，所以只保留注释。以后如果允许改 scripts/，可以从探针的文件列表里去掉它，再删掉这个文件。
- **用 public 而不是 package**：探针虽然传了 `-package-name`，但 public 不依赖这一点，更稳妥。
- **修 poll 返回 0 的问题**：不修的话，「thread/read 不回应时 stop 返回超时文案」这条验收标准过不了，所以这是必要的最小改动。它稍微超出了「原样移动」，已在「进展」里写明。
- **为什么加两个对照组**：没有对照组的话，冒充的守护进程哪怕写坏了，「返回未连接」的检查也会全部通过。
- **未决问题**：
  - 如果编译失败，最可能出问题的地方是 `DaemonChecks.swift` 里 Sendable 相关的诊断，以及 `recv(&buf, buf.count)` 的独占访问写法（Core 原代码也是这么写的）。
  - 如果执行机实测的总数不是 375，需要把「进展」那一行改成实际数字，并删掉「以执行机记录为准」。
  - 计时检查只要求「小于注入超时的 3 倍」，没有要求「不少于注入超时」，所以不能证明确实是等到超时才返回的。stop 那项靠超时文案间接证明了这一点。

## 基线

main · 4a3feb78aeb1fa0b374b317ddff1704ff5496a0d

## 代码分支与提交

auto-harness/62bafc5eeddac2955ac161b5020ee637-code · fbbe613fb807becff7cc0324a71c5d46ac67b924

https://github.com/zero7room/task-pulse/compare/4a3feb78aeb1fa0b374b317ddff1704ff5496a0d...fbbe613fb807becff7cc0324a71c5d46ac67b924

## diffstat

```
 Sources/TaskPulse/DaemonClient.swift       | 261 +--------------------------
 Sources/TaskPulseCore/DaemonClient.swift   | 279 +++++++++++++++++++++++++++++
 Sources/taskpulse-check/DaemonChecks.swift | 230 ++++++++++++++++++++++++
 Sources/taskpulse-check/main.swift         |   1 +
 docs/todo/004_task_management/design.md    |   1 +
 5 files changed, 514 insertions(+), 258 deletions(-)

```

## diff

```diff
diff --git a/Sources/TaskPulse/DaemonClient.swift b/Sources/TaskPulse/DaemonClient.swift
index 4933548..8e354f6 100644
--- a/Sources/TaskPulse/DaemonClient.swift
+++ b/Sources/TaskPulse/DaemonClient.swift
@@ -1,258 +1,3 @@
-import CryptoKit
-import Darwin
-import Foundation
-import TaskPulseCore
-
-private enum SocketError: Error { case unavailable, timeout, invalid, server(String) }
-
-/// One JSON-RPC session on the daemon's control socket, after initialize/initialized.
-private struct Session {
-    let ws: UnixWebSocket
-    private var nextID = 0
-
-    init(path: String, seconds: Double) throws {
-        ws = try UnixWebSocket(path: path, seconds: seconds)
-        _ = try call("initialize", ["clientInfo": ["name": "taskpulse", "version": "1"],
-                                    "capabilities": ["experimentalApi": true]])
-        try ws.sendJSON(["jsonrpc": "2.0", "method": "initialized"])
-    }
-
-    mutating func call(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
-        nextID += 1
-        try ws.sendJSON(["jsonrpc": "2.0", "id": nextID, "method": method, "params": params])
-        while true {
-            let message = try ws.readJSON()
-            guard message["id"] as? Int == nextID else { continue }
-            if let error = message["error"] as? [String: Any] {
-                throw SocketError.server(error["message"] as? String ?? "未知错误")
-            }
-            guard let result = message["result"] as? [String: Any] else { throw SocketError.invalid }
-            return result
-        }
-    }
-
-    /// `type` of the thread status, plus active flags.
-    mutating func status(of id: String) throws -> (type: String, flags: [String]) {
-        let response = try call("thread/read", ["threadId": id, "includeTurns": false])
-        guard let thread = response["thread"] as? [String: Any],
-              let status = thread["status"] as? [String: Any],
-              let type = status["type"] as? String else { throw SocketError.invalid }
-        if type == "active" {
-            guard let flags = status["activeFlags"] as? [String] else { throw SocketError.invalid }
-            return (type, flags)
-        }
-        return (type, [])
-    }
-}
-
-/// Reads terminal thread status from the app-server daemon. Read-only, except `stop`, which is
-/// sent only after the user explicitly picks interrupt/terminate on that task (004).
-struct DaemonClient {
-    let path: String
-
-    func status(for locked: Set<String>) -> DaemonStatus {
-        guard !locked.isEmpty else { return .unused }
-        do {
-            var session = try Session(path: path, seconds: 1)
-            var ids = Set<String>()
-            var page: [String: Any] = [:]
-            repeat {
-                let loaded = try session.call("thread/loaded/list", page)
-                guard let data = loaded["data"] as? [String] else { throw SocketError.invalid }
-                ids.formUnion(data)
-                page = (loaded["nextCursor"] as? String).map { ["cursor": $0] } ?? [:]
-            } while !page.isEmpty
-
-            var approvals = Set<String>()
-            var userInput = Set<String>()
-            for id in ids.intersection(locked) {
-                let flags = try session.status(of: id).flags
-                if flags.contains("waitingOnApproval") { approvals.insert(id) }
-                if flags.contains("waitingOnUserInput") { userInput.insert(id) }
-            }
-            try session.ws.checkDeadline()
-            return DaemonStatus(connected: true, approvals: approvals, userInput: userInput)
-        } catch { return DaemonStatus(connected: false) }
-    }
-
-    /// Stops one turn: `turn/interrupt`, and with `cleanBackground` also `thread/backgroundTerminals/clean`
-    /// (commands the thread left running). The daemon and other threads are untouched.
-    /// Returns nil on success, otherwise a reason for the user.
-    func stop(threadId: String, turnId: String, cleanBackground: Bool) -> String? {
-        do {
-            var session = try Session(path: path, seconds: 6)
-            guard try session.status(of: threadId).type == "active" else { return "守护进程里这项任务已不在运行" }
-            _ = try session.call("turn/interrupt", ["threadId": threadId, "turnId": turnId])
-            if cleanBackground {
-                do { _ = try session.call("thread/backgroundTerminals/clean", ["threadId": threadId]) }
-                catch SocketError.server(let message) { return "已中断本轮，但清理后台命令失败：\(message)" }
-            }
-            while try session.status(of: threadId).type == "active" {
-                try session.ws.checkDeadline()
-                usleep(200_000)
-            }
-            return nil
-        } catch SocketError.server(let message) {
-            return "守护进程拒绝：\(message)"
-        } catch SocketError.timeout {
-            return "守护进程 6 秒内未确认停止"
-        } catch {
-            return "连不上终端守护进程"
-        }
-    }
-}
-
-private final class UnixWebSocket {
-    private let fd: Int32
-    private let deadline: UInt64
-    private var buffer = [UInt8]()
-    private var position = 0
-
-    init(path: String, seconds: Double) throws {
-        deadline = DispatchTime.now().uptimeNanoseconds + UInt64(seconds * 1_000_000_000)
-        var address = sockaddr_un()
-        let pathBytes = Array(path.utf8) + [0]
-        guard pathBytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { throw SocketError.invalid }
-        address.sun_family = sa_family_t(AF_UNIX)
-        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
-        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: pathBytes) }
-
-        fd = socket(AF_UNIX, SOCK_STREAM, 0)
-        guard fd >= 0 else { throw SocketError.unavailable }
-        // All stored properties are initialized. deinit also closes fd on a throwing init.
-        var yes: Int32 = 1
-        guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout.size(ofValue: yes))) == 0,
-              fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw SocketError.unavailable }
-        let length = socklen_t(address.sun_len)
-        let result = withUnsafePointer(to: &address) {
-            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, length) }
-        }
-        if result != 0 {
-            guard errno == EINPROGRESS else { throw SocketError.unavailable }
-            try ready(Int16(POLLOUT))
-            var error: Int32 = 0
-            var size = socklen_t(MemoryLayout.size(ofValue: error))
-            guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &size) == 0, error == 0 else { throw SocketError.unavailable }
-        }
-        try upgrade()
-    }
-
-    deinit { if fd >= 0 { close(fd) } }
-
-    func checkDeadline() throws {
-        guard DispatchTime.now().uptimeNanoseconds < deadline else { throw SocketError.timeout }
-    }
-
-    private func ready(_ event: Int16) throws {
-        var entry = pollfd(fd: fd, events: event, revents: 0)
-        while true {
-            let now = DispatchTime.now().uptimeNanoseconds
-            guard now < deadline else { throw SocketError.timeout }
-            let ms = Int32((deadline - now + 999_999) / 1_000_000)
-            let result = poll(&entry, 1, ms)
-            if result < 0 && errno == EINTR { continue }
-            guard result > 0, entry.revents & event != 0 else { throw SocketError.unavailable }
-            return
-        }
-    }
-
-    private func write(_ bytes: [UInt8]) throws {
-        try bytes.withUnsafeBytes { data in
-            var sent = 0
-            while sent < data.count {
-                try ready(Int16(POLLOUT))
-                let n = Darwin.send(fd, data.baseAddress! + sent, data.count - sent, 0)
-                if n < 0 && (errno == EINTR || errno == EAGAIN) { continue }
-                guard n > 0 else { throw SocketError.unavailable }
-                sent += n
-            }
-        }
-    }
-
-    private func take(_ count: Int) throws -> ArraySlice<UInt8> {
-        try checkDeadline()
-        while buffer.count - position < count {
-            if position > 0 { buffer.removeFirst(position); position = 0 }
-            try ready(Int16(POLLIN))
-            var block = [UInt8](repeating: 0, count: 32 * 1024)
-            let n = recv(fd, &block, block.count, 0)
-            if n < 0 && (errno == EINTR || errno == EAGAIN) { continue }
-            guard n > 0 else { throw SocketError.unavailable }
-            buffer.append(contentsOf: block.prefix(n))
-        }
-        defer { position += count }
-        return buffer[position..<position + count]
-    }
-
-    private func upgrade() throws {
-        let key = Data((0..<16).map { _ in UInt8.random(in: .min ... .max) }).base64EncodedString()
-        let request = ["GET / HTTP/1.1", "Host: localhost", "Upgrade: websocket", "Connection: Upgrade",
-                       "Sec-WebSocket-Key: \(key)", "Sec-WebSocket-Version: 13", "", ""].joined(separator: "\r\n")
-        try write(Array(request.utf8))
-        var header = [UInt8]()
-        while !header.suffix(4).elementsEqual([13, 10, 13, 10]) {
-            guard header.count < 16384 else { throw SocketError.invalid }
-            header.append(contentsOf: try take(1))
-        }
-        let lines = String(decoding: header, as: UTF8.self).components(separatedBy: "\r\n")
-        let digest = Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))
-        let expected = Data(digest).base64EncodedString()
-        guard lines.first?.split(separator: " ").dropFirst().first == "101",
-              lines.dropFirst().contains(where: { line in
-                  let pair = line.split(separator: ":", maxSplits: 1)
-                  return pair.count == 2 && pair[0].lowercased() == "sec-websocket-accept" &&
-                      pair[1].trimmingCharacters(in: .whitespaces) == expected
-              }) else { throw SocketError.invalid }
-    }
-
-    func sendJSON(_ object: [String: Any]) throws {
-        try sendFrame(opcode: 1, payload: Array(JSONSerialization.data(withJSONObject: object)))
-    }
-
-    private func sendFrame(opcode: UInt8, payload: [UInt8]) throws {
-        let size = payload.count
-        var frame: [UInt8] = [0x80 | opcode]
-        if size < 126 { frame.append(0x80 | UInt8(size)) }
-        else {
-            let count = size <= 65535 ? 2 : 8
-            frame.append(count == 2 ? 0xfe : 0xff)
-            for i in (0..<count).reversed() { frame.append(UInt8(truncatingIfNeeded: size >> (8 * i))) }
-        }
-        let mask = (0..<4).map { _ in UInt8.random(in: .min ... .max) }
-        frame.append(contentsOf: mask)
-        frame.append(contentsOf: payload.enumerated().map { $0.element ^ mask[$0.offset % 4] })
-        try write(frame)
-    }
-
-    func readJSON() throws -> [String: Any] {
-        var message = Data()
-        var continuing = false
-        let maxBytes = 32 * 1024 * 1024
-        while true {
-            let header = Array(try take(2))
-            guard header[0] & 0x70 == 0, header[1] & 0x80 == 0 else { throw SocketError.invalid }
-            let final = header[0] & 0x80 != 0
-            let opcode = header[0] & 0x0f
-            var length = UInt64(header[1])
-            if length >= 126 {
-                length = try take(length == 126 ? 2 : 8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
-            }
-            guard length <= UInt64(maxBytes - message.count) else { throw SocketError.invalid }
-            if opcode >= 8 && (!final || length > 125) { throw SocketError.invalid }
-            let bytes = try take(Int(length))
-            switch opcode {
-            case 9: try sendFrame(opcode: 10, payload: Array(bytes)); continue
-            case 10: continue
-            case 1 where !continuing, 0 where continuing:
-                message.append(contentsOf: bytes)
-                continuing = !final
-                if final {
-                    guard let object = try JSONSerialization.jsonObject(with: message) as? [String: Any]
-                    else { throw SocketError.invalid }
-                    return object
-                }
-            default: throw SocketError.invalid
-            }
-        }
-    }
-}
+// DaemonClient now lives in TaskPulseCore (Sources/TaskPulseCore/DaemonClient.swift) so that
+// taskpulse-check can drive it against a fake daemon with short, injected timeouts.
+// This file is kept because scripts/check-workflow.py compiles it by name with Collector.swift.
diff --git a/Sources/TaskPulseCore/DaemonClient.swift b/Sources/TaskPulseCore/DaemonClient.swift
new file mode 100644
index 0000000..0b696ac
--- /dev/null
+++ b/Sources/TaskPulseCore/DaemonClient.swift
@@ -0,0 +1,279 @@
+import CryptoKit
+import Darwin
+import Foundation
+
+private enum SocketError: Error { case unavailable, timeout, invalid, server(String) }
+
+/// One JSON-RPC session on the daemon's control socket, after initialize/initialized.
+private struct Session {
+    let ws: UnixWebSocket
+    private var nextID = 0
+
+    init(path: String, seconds: Double) throws {
+        ws = try UnixWebSocket(path: path, seconds: seconds)
+        _ = try call("initialize", ["clientInfo": ["name": "taskpulse", "version": "1"],
+                                    "capabilities": ["experimentalApi": true]])
+        try ws.sendJSON(["jsonrpc": "2.0", "method": "initialized"])
+    }
+
+    mutating func call(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
+        nextID += 1
+        try ws.sendJSON(["jsonrpc": "2.0", "id": nextID, "method": method, "params": params])
+        while true {
+            let message = try ws.readJSON()
+            guard message["id"] as? Int == nextID else { continue }
+            if let error = message["error"] as? [String: Any] {
+                throw SocketError.server(error["message"] as? String ?? "未知错误")
+            }
+            guard let result = message["result"] as? [String: Any] else { throw SocketError.invalid }
+            return result
+        }
+    }
+
+    /// `type` of the thread status, plus active flags.
+    mutating func status(of id: String) throws -> (type: String, flags: [String]) {
+        let response = try call("thread/read", ["threadId": id, "includeTurns": false])
+        guard let thread = response["thread"] as? [String: Any],
+              let status = thread["status"] as? [String: Any],
+              let type = status["type"] as? String else { throw SocketError.invalid }
+        if type == "active" {
+            guard let flags = status["activeFlags"] as? [String] else { throw SocketError.invalid }
+            return (type, flags)
+        }
+        return (type, [])
+    }
+}
+
+/// Reads terminal thread status from the app-server daemon. Read-only, except `stop`, which is
+/// sent only after the user explicitly picks interrupt/terminate on that task (004).
+public struct DaemonClient {
+    /// Whole-session deadline for one `status` poll (seconds).
+    public static let defaultStatusTimeout: Double = 1
+    /// Whole-session deadline for one `stop` request, including the wait for the turn to end (seconds).
+    public static let defaultStopTimeout: Double = 6
+
+    public let path: String
+    public let statusTimeout: Double
+    public let stopTimeout: Double
+
+    public init(path: String, statusTimeout: Double = DaemonClient.defaultStatusTimeout,
+                stopTimeout: Double = DaemonClient.defaultStopTimeout) {
+        self.path = path
+        self.statusTimeout = statusTimeout
+        self.stopTimeout = stopTimeout
+    }
+
+    /// Message shown when the daemon does not confirm a stop in time, e.g. "守护进程 6 秒内未确认停止".
+    public static func stopTimeoutMessage(seconds: Double) -> String {
+        let text = seconds == seconds.rounded() && abs(seconds) < 1e9 ? String(Int(seconds)) : String(seconds)
+        return "守护进程 \(text) 秒内未确认停止"
+    }
+
+    public func status(for locked: Set<String>) -> DaemonStatus {
+        guard !locked.isEmpty else { return .unused }
+        do {
+            var session = try Session(path: path, seconds: statusTimeout)
+            var ids = Set<String>()
+            var page: [String: Any] = [:]
+            repeat {
+                let loaded = try session.call("thread/loaded/list", page)
+                guard let data = loaded["data"] as? [String] else { throw SocketError.invalid }
+                ids.formUnion(data)
+                page = (loaded["nextCursor"] as? String).map { ["cursor": $0] } ?? [:]
+            } while !page.isEmpty
+
+            var approvals = Set<String>()
+            var userInput = Set<String>()
+            for id in ids.intersection(locked) {
+                let flags = try session.status(of: id).flags
+                if flags.contains("waitingOnApproval") { approvals.insert(id) }
+                if flags.contains("waitingOnUserInput") { userInput.insert(id) }
+            }
+            try session.ws.checkDeadline()
+            return DaemonStatus(connected: true, approvals: approvals, userInput: userInput)
+        } catch { return DaemonStatus(connected: false) }
+    }
+
+    /// Stops one turn: `turn/interrupt`, and with `cleanBackground` also `thread/backgroundTerminals/clean`
+    /// (commands the thread left running). The daemon and other threads are untouched.
+    /// Returns nil on success, otherwise a reason for the user.
+    public func stop(threadId: String, turnId: String, cleanBackground: Bool) -> String? {
+        do {
+            var session = try Session(path: path, seconds: stopTimeout)
+            guard try session.status(of: threadId).type == "active" else { return "守护进程里这项任务已不在运行" }
+            _ = try session.call("turn/interrupt", ["threadId": threadId, "turnId": turnId])
+            if cleanBackground {
+                do { _ = try session.call("thread/backgroundTerminals/clean", ["threadId": threadId]) }
+                catch SocketError.server(let message) { return "已中断本轮，但清理后台命令失败：\(message)" }
+            }
+            while try session.status(of: threadId).type == "active" {
+                try session.ws.checkDeadline()
+                usleep(200_000)
+            }
+            return nil
+        } catch SocketError.server(let message) {
+            return "守护进程拒绝：\(message)"
+        } catch SocketError.timeout {
+            return DaemonClient.stopTimeoutMessage(seconds: stopTimeout)
+        } catch {
+            return "连不上终端守护进程"
+        }
+    }
+}
+
+private final class UnixWebSocket {
+    private let fd: Int32
+    private let deadline: UInt64
+    private var buffer = [UInt8]()
+    private var position = 0
+
+    init(path: String, seconds: Double) throws {
+        deadline = DispatchTime.now().uptimeNanoseconds + UInt64(max(0, seconds) * 1_000_000_000)
+        var address = sockaddr_un()
+        let pathBytes = Array(path.utf8) + [0]
+        guard pathBytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { throw SocketError.invalid }
+        address.sun_family = sa_family_t(AF_UNIX)
+        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
+        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: pathBytes) }
+
+        fd = socket(AF_UNIX, SOCK_STREAM, 0)
+        guard fd >= 0 else { throw SocketError.unavailable }
+        // All stored properties are initialized. deinit also closes fd on a throwing init.
+        var yes: Int32 = 1
+        guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout.size(ofValue: yes))) == 0,
+              fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw SocketError.unavailable }
+        let length = socklen_t(address.sun_len)
+        let result = withUnsafePointer(to: &address) {
+            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, length) }
+        }
+        if result != 0 {
+            guard errno == EINPROGRESS else { throw SocketError.unavailable }
+            try ready(Int16(POLLOUT))
+            var error: Int32 = 0
+            var size = socklen_t(MemoryLayout.size(ofValue: error))
+            guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &size) == 0, error == 0 else { throw SocketError.unavailable }
+        }
+        try upgrade()
+    }
+
+    deinit { if fd >= 0 { close(fd) } }
+
+    func checkDeadline() throws {
+        guard DispatchTime.now().uptimeNanoseconds < deadline else { throw SocketError.timeout }
+    }
+
+    private func ready(_ event: Int16) throws {
+        var entry = pollfd(fd: fd, events: event, revents: 0)
+        while true {
+            let now = DispatchTime.now().uptimeNanoseconds
+            guard now < deadline else { throw SocketError.timeout }
+            let ms = Int32((deadline - now + 999_999) / 1_000_000)
+            let result = poll(&entry, 1, ms)
+            // EINTR, or poll returned at its timeout: re-check the deadline above so a silent
+            // peer reports `timeout` rather than `unavailable`.
+            if (result < 0 && errno == EINTR) || result == 0 { continue }
+            guard result > 0, entry.revents & event != 0 else { throw SocketError.unavailable }
+            return
+        }
+    }
+
+    private func write(_ bytes: [UInt8]) throws {
+        try bytes.withUnsafeBytes { data in
+            var sent = 0
+            while sent < data.count {
+                try ready(Int16(POLLOUT))
+                let n = Darwin.send(fd, data.baseAddress! + sent, data.count - sent, 0)
+                if n < 0 && (errno == EINTR || errno == EAGAIN) { continue }
+                guard n > 0 else { throw SocketError.unavailable }
+                sent += n
+            }
+        }
+    }
+
+    private func take(_ count: Int) throws -> ArraySlice<UInt8> {
+        try checkDeadline()
+        while buffer.count - position < count {
+            if position > 0 { buffer.removeFirst(position); position = 0 }
+            try ready(Int16(POLLIN))
+            var block = [UInt8](repeating: 0, count: 32 * 1024)
+            let n = recv(fd, &block, block.count, 0)
+            if n < 0 && (errno == EINTR || errno == EAGAIN) { continue }
+            guard n > 0 else { throw SocketError.unavailable }
+            buffer.append(contentsOf: block.prefix(n))
+        }
+        defer { position += count }
+        return buffer[position..<position + count]
+    }
+
+    private func upgrade() throws {
+        let key = Data((0..<16).map { _ in UInt8.random(in: .min ... .max) }).base64EncodedString()
+        let request = ["GET / HTTP/1.1", "Host: localhost", "Upgrade: websocket", "Connection: Upgrade",
+                       "Sec-WebSocket-Key: \(key)", "Sec-WebSocket-Version: 13", "", ""].joined(separator: "\r\n")
+        try write(Array(request.utf8))
+        var header = [UInt8]()
+        while !header.suffix(4).elementsEqual([13, 10, 13, 10]) {
+            guard header.count < 16384 else { throw SocketError.invalid }
+            header.append(contentsOf: try take(1))
+        }
+        let lines = String(decoding: header, as: UTF8.self).components(separatedBy: "\r\n")
+        let digest = Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))
+        let expected = Data(digest).base64EncodedString()
+        guard lines.first?.split(separator: " ").dropFirst().first == "101",
+              lines.dropFirst().contains(where: { line in
+                  let pair = line.split(separator: ":", maxSplits: 1)
+                  return pair.count == 2 && pair[0].lowercased() == "sec-websocket-accept" &&
+                      pair[1].trimmingCharacters(in: .whitespaces) == expected
+              }) else { throw SocketError.invalid }
+    }
+
+    func sendJSON(_ object: [String: Any]) throws {
+        try sendFrame(opcode: 1, payload: Array(JSONSerialization.data(withJSONObject: object)))
+    }
+
+    private func sendFrame(opcode: UInt8, payload: [UInt8]) throws {
+        let size = payload.count
+        var frame: [UInt8] = [0x80 | opcode]
+        if size < 126 { frame.append(0x80 | UInt8(size)) }
+        else {
+            let count = size <= 65535 ? 2 : 8
+            frame.append(count == 2 ? 0xfe : 0xff)
+            for i in (0..<count).reversed() { frame.append(UInt8(truncatingIfNeeded: size >> (8 * i))) }
+        }
+        let mask = (0..<4).map { _ in UInt8.random(in: .min ... .max) }
+        frame.append(contentsOf: mask)
+        frame.append(contentsOf: payload.enumerated().map { $0.element ^ mask[$0.offset % 4] })
+        try write(frame)
+    }
+
+    func readJSON() throws -> [String: Any] {
+        var message = Data()
+        var continuing = false
+        let maxBytes = 32 * 1024 * 1024
+        while true {
+            let header = Array(try take(2))
+            guard header[0] & 0x70 == 0, header[1] & 0x80 == 0 else { throw SocketError.invalid }
+            let final = header[0] & 0x80 != 0
+            let opcode = header[0] & 0x0f
+            var length = UInt64(header[1])
+            if length >= 126 {
+                length = try take(length == 126 ? 2 : 8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
+            }
+            guard length <= UInt64(maxBytes - message.count) else { throw SocketError.invalid }
+            if opcode >= 8 && (!final || length > 125) { throw SocketError.invalid }
+            let bytes = try take(Int(length))
+            switch opcode {
+            case 9: try sendFrame(opcode: 10, payload: Array(bytes)); continue
+            case 10: continue
+            case 1 where !continuing, 0 where continuing:
+                message.append(contentsOf: bytes)
+                continuing = !final
+                if final {
+                    guard let object = try JSONSerialization.jsonObject(with: message) as? [String: Any]
+                    else { throw SocketError.invalid }
+                    return object
+                }
+            default: throw SocketError.invalid
+            }
+        }
+    }
+}
diff --git a/Sources/taskpulse-check/DaemonChecks.swift b/Sources/taskpulse-check/DaemonChecks.swift
new file mode 100644
index 0000000..8a9adfe
--- /dev/null
+++ b/Sources/taskpulse-check/DaemonChecks.swift
@@ -0,0 +1,230 @@
+import CryptoKit
+import Darwin
+import Foundation
+import TaskPulseCore
+
+/// Stands in for the app-server daemon on a private Unix socket under /tmp (short enough for
+/// sun_path). Serves exactly one connection on a background thread; never touches the real daemon.
+private final class FakeDaemon: @unchecked Sendable {
+    enum Mode {
+        /// Accepts the connection and never writes anything.
+        case silent
+        /// Answers the upgrade with 200 instead of 101.
+        case wrongStatus
+        /// Answers 101 with a Sec-WebSocket-Accept that does not match the key.
+        case wrongAccept
+        /// Completes initialize and thread/loaded/list, then never answers thread/read.
+        case silentRead
+        /// Answers everything: the first thread/read is active and waiting on approval, later ones idle.
+        case answer
+    }
+
+    let path: String
+    private let threadId: String
+    private let listener: Int32
+
+    init(_ mode: Mode, threadId: String) throws {
+        path = "/tmp/tpd-\(UUID().uuidString.prefix(8)).sock"
+        self.threadId = threadId
+        listener = socket(AF_UNIX, SOCK_STREAM, 0)
+        guard listener >= 0 else { throw FixtureError.invalid("socket") }
+        var address = sockaddr_un()
+        address.sun_family = sa_family_t(AF_UNIX)
+        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
+        let bytes = Array(path.utf8) + [0]
+        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
+        let fd = listener
+        let bound = withUnsafePointer(to: &address) {
+            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
+        }
+        guard bound == 0, listen(fd, 1) == 0 else { close(fd); throw FixtureError.invalid("bind \(path)") }
+        Thread.detachNewThread { [self] in serve(mode) }
+    }
+
+    /// Stops listening and removes the socket file.
+    func finish() {
+        close(listener)
+        unlink(path)
+    }
+
+    static func token(for key: String) -> String {
+        Data(Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))).base64EncodedString()
+    }
+
+    private func serve(_ mode: Mode) {
+        let client = accept(listener, nil, nil)
+        guard client >= 0 else { return }
+        defer { close(client) }
+        var yes: Int32 = 1
+        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
+        if mode != .silent, let key = handshake(client) {
+            switch mode {
+            case .wrongStatus:
+                reply(client, "HTTP/1.1 200 OK\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
+                      + "Sec-WebSocket-Accept: \(FakeDaemon.token(for: key))\r\n\r\n")
+            case .wrongAccept:
+                reply(client, "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
+                      + "Sec-WebSocket-Accept: \(FakeDaemon.token(for: key + "x"))\r\n\r\n")
+            default:
+                reply(client, "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
+                      + "Sec-WebSocket-Accept: \(FakeDaemon.token(for: key))\r\n\r\n")
+                rpc(client, mode)
+            }
+        }
+        // Hold the connection open until the client gives up and closes it.
+        var sink = [UInt8](repeating: 0, count: 4096)
+        while recv(client, &sink, sink.count, 0) > 0 {}
+    }
+
+    private func handshake(_ fd: Int32) -> String? {
+        var header = [UInt8]()
+        var byte: UInt8 = 0
+        while !header.suffix(4).elementsEqual([13, 10, 13, 10]) {
+            guard header.count < 16384, recv(fd, &byte, 1, 0) == 1 else { return nil }
+            header.append(byte)
+        }
+        for line in String(decoding: header, as: UTF8.self).components(separatedBy: "\r\n") {
+            let pair = line.split(separator: ":", maxSplits: 1)
+            if pair.count == 2 && pair[0].lowercased() == "sec-websocket-key" {
+                return pair[1].trimmingCharacters(in: .whitespaces)
+            }
+        }
+        return nil
+    }
+
+    private func rpc(_ fd: Int32, _ mode: Mode) {
+        var reads = 0
+        while let message = readFrame(fd) {
+            guard let id = message["id"], let method = message["method"] as? String else { continue }
+            let result: [String: Any]
+            switch method {
+            case "thread/loaded/list":
+                result = ["data": [threadId]]
+            case "thread/read":
+                if mode == .silentRead { continue }
+                reads += 1
+                let status: [String: Any] = reads == 1 ? ["type": "active", "activeFlags": ["waitingOnApproval"]]
+                                                       : ["type": "idle"]
+                result = ["thread": ["status": status]]
+            default:
+                result = [:]
+            }
+            let response: [String: Any] = ["jsonrpc": "2.0", "id": id, "result": result]
+            guard let data = try? JSONSerialization.data(withJSONObject: response) else { return }
+            writeFrame(fd, Array(data))
+        }
+    }
+
+    private func readExactly(_ fd: Int32, _ count: Int) -> [UInt8]? {
+        var bytes = [UInt8](repeating: 0, count: count)
+        var got = 0
+        while got < count {
+            let n = bytes.withUnsafeMutableBytes { recv(fd, $0.baseAddress! + got, count - got, 0) }
+            guard n > 0 else { return nil }
+            got += n
+        }
+        return bytes
+    }
+
+    /// One client frame (masked), decoded as a JSON object; an empty object for non-JSON payloads.
+    private func readFrame(_ fd: Int32) -> [String: Any]? {
+        guard let head = readExactly(fd, 2) else { return nil }
+        var length = Int(head[1] & 0x7f)
+        if length >= 126 {
+            guard let extended = readExactly(fd, length == 126 ? 2 : 8) else { return nil }
+            length = extended.reduce(0) { ($0 << 8) | Int($1) }
+        }
+        let mask = head[1] & 0x80 != 0 ? readExactly(fd, 4) : [0, 0, 0, 0]
+        guard let mask, let payload = readExactly(fd, length) else { return nil }
+        let data = Data(payload.enumerated().map { $0.element ^ mask[$0.offset % 4] })
+        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
+    }
+
+    /// One unmasked server text frame; payloads stay under 64 KiB here.
+    private func writeFrame(_ fd: Int32, _ payload: [UInt8]) {
+        var frame: [UInt8] = [0x81]
+        if payload.count < 126 { frame.append(UInt8(payload.count)) }
+        else { frame += [126, UInt8(truncatingIfNeeded: payload.count >> 8), UInt8(truncatingIfNeeded: payload.count)] }
+        reply(fd, frame + payload)
+    }
+
+    private func reply(_ fd: Int32, _ text: String) { reply(fd, Array(text.utf8)) }
+
+    private func reply(_ fd: Int32, _ bytes: [UInt8]) {
+        var sent = 0
+        while sent < bytes.count {
+            let n = bytes.withUnsafeBytes { Darwin.send(fd, $0.baseAddress! + sent, bytes.count - sent, 0) }
+            guard n > 0 else { return }
+            sent += n
+        }
+    }
+}
+
+func checkDaemon() throws {
+    let interactive = try read(fixtures.appendingPathComponent("daemon.jsonl"))
+    let id = interactive.meta.id
+    let timeout = 0.3
+    let missing = "/tmp/tpd-\(UUID().uuidString.prefix(8))-missing.sock"
+
+    func timed<T>(_ body: () -> T) -> (T, Double) {
+        let start = DispatchTime.now().uptimeNanoseconds
+        let value = body()
+        return (value, Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9)
+    }
+    // nil mode: no daemon at all, the socket path does not exist.
+    func status(_ mode: FakeDaemon.Mode?, seconds: Double) throws -> (DaemonStatus, Double) {
+        let fake = try mode.map { try FakeDaemon($0, threadId: id) }
+        defer { fake?.finish() }
+        let client = DaemonClient(path: fake?.path ?? missing, statusTimeout: seconds, stopTimeout: seconds)
+        return timed { client.status(for: [id]) }
+    }
+    func stop(_ mode: FakeDaemon.Mode?, seconds: Double) throws -> (String?, Double) {
+        let fake = try mode.map { try FakeDaemon($0, threadId: id) }
+        defer { fake?.finish() }
+        let client = DaemonClient(path: fake?.path ?? missing, statusTimeout: seconds, stopTimeout: seconds)
+        return timed { client.stop(threadId: id, turnId: "turn", cleanBackground: true) }
+    }
+
+    let defaults = DaemonClient(path: missing)
+    check("守护进程默认超时仍为 status 1 秒、stop 6 秒，stop 超时文案为「守护进程 6 秒内未确认停止」",
+          defaults.statusTimeout == 1 && defaults.stopTimeout == 6
+          && DaemonClient.stopTimeoutMessage(seconds: defaults.stopTimeout) == "守护进程 6 秒内未确认停止")
+
+    // Positive control: the fake speaks the protocol well enough for a real answer.
+    let (answered, _) = try status(.answer, seconds: 2)
+    check("冒充的守护进程正常应答时，status 已连接并读出等你确认", answered.connected && answered.approvals == [id])
+
+    let (silent, silentTime) = try status(.silent, seconds: timeout)
+    check("守护进程接受连接但不回应时，status 在注入超时的 3 倍内返回未连接",
+          !silent.connected && silentTime < 3 * timeout)
+    let (wrongStatus, wrongStatusTime) = try status(.wrongStatus, seconds: timeout)
+    check("握手回应 200 而不是 101 时，status 在注入超时的 3 倍内返回未连接",
+          !wrongStatus.connected && wrongStatusTime < 3 * timeout)
+    let (wrongAccept, wrongAcceptTime) = try status(.wrongAccept, seconds: timeout)
+    check("握手回应 101 但 Sec-WebSocket-Accept 不符时，status 在注入超时的 3 倍内返回未连接",
+          !wrongAccept.connected && wrongAcceptTime < 3 * timeout)
+    let (absent, absentTime) = try status(nil, seconds: timeout)
+    check("socket 路径不存在时，status 在注入超时的 3 倍内返回未连接", !absent.connected && absentTime < 3 * timeout)
+    let (silentRead, silentReadTime) = try status(.silentRead, seconds: timeout)
+    check("initialize 成功后 thread/read 不回应时，status 在注入超时的 3 倍内返回未连接",
+          !silentRead.connected && silentReadTime < 3 * timeout)
+
+    let (stopped, _) = try stop(.answer, seconds: 2)
+    check("冒充的守护进程确认停止时，stop 返回成功", stopped == nil)
+    let (stalled, stalledTime) = try stop(.silentRead, seconds: timeout)
+    check("initialize 成功后 thread/read 不回应时，stop 按注入秒数返回「守护进程 0.3 秒内未确认停止」",
+          stalled == "守护进程 0.3 秒内未确认停止" && stalledTime < 3 * timeout)
+    let (unreachable, _) = try stop(nil, seconds: timeout)
+    check("socket 路径不存在时，stop 返回「连不上终端守护进程」", unreachable == "连不上终端守护进程")
+
+    let owner = LockOwner(pid: 105, executable: "/test/app-server-daemon/releases/v/bin/codex", arguments: [])
+    func rows(_ daemon: DaemonStatus) -> TaskList {
+        var summary = TaskSummary()
+        return summary.collect(states: [id: interactive], owners: [id: owner], daemon: daemon, titles: [:], now: 205)
+    }
+    let online = rows(answered)
+    let offline = [silent, wrongStatus, wrongAccept, absent, silentRead].map(rows)
+    check("超时得到的未连接状态交给 TaskSummary 后计数不变，没有行处于等待",
+          online.count == 1 && online.tasks.first?.waiting == true
+          && offline.allSatisfy { $0.count == online.count && $0.tasks.allSatisfy { !$0.waiting } })
+}
diff --git a/Sources/taskpulse-check/main.swift b/Sources/taskpulse-check/main.swift
index 45eaded..17da414 100644
--- a/Sources/taskpulse-check/main.swift
+++ b/Sources/taskpulse-check/main.swift
@@ -295,6 +295,7 @@ do {
     try checkSteps(scratch)
     try checkDesignDocs(scratch)
     try checkClaudeSteps(scratch)
+    try checkDaemon()
 } catch { print("FAIL 读取合成夹具（\(error)）"); failed += 1 }
 print("合计 \(passed) PASS，\(failed) FAIL")
 exit(failed == 0 ? 0 : 1)
diff --git a/docs/todo/004_task_management/design.md b/docs/todo/004_task_management/design.md
index 02e618e..af7d299 100644
--- a/docs/todo/004_task_management/design.md
+++ b/docs/todo/004_task_management/design.md
@@ -140,3 +140,4 @@ VERIFY refused: 任务信息已过期，请等面板刷新后再试
 - 2026-11-25　时长文字统一：Core 新增 `durationText(minutes:)`（不足 60 分钟写「N 分钟」，满 60 分钟写「X 小时 Y 分钟」，Y 为 0 时只写「X 小时」），「等你确认已 …」「…没有新记录」、001/003 的「…无新记录」和异常中断区的「…前」都改用它；阈值、计时口径与向下取整不变。`taskpulse-check` 新增 4 项，原「等你确认已 66 分钟」改为「等你确认已 1 小时 6 分钟」；`make lint` 通过，`make check` 253 项通过。
 - 2026-11-26　「已知不足」第一条改为不计数：Core 新增 `TaskManagement.reopenedReason`、`TaskManagement.isCounted` 与 `Snapshot.countedTasks`，`--snapshot` 的 `count`、菜单栏数字与无障碍文字、面板顶部数字和局域网 `count`/`waitingCount` 都不再计入带「本轮由已退出的进程发起…」原因的行，这一行仍留在任务列表里；判据（换 PID、托管进程晚于本轮 2 秒以上）与 10、30 分钟阈值不变。README「计数口径」改写并写明 TaskPulse 启动晚于接手时的局限，ReadmeChecks 对应断言随之更新。`ManagementChecks` 新增 6 项；`make lint` 通过，`make check` 312 项通过。
 - 2026-11-26　新增 `DesignDocChecks.swift`：扫描 `docs/todo/*/design.md` 的「已知不足」「后续（本期未做）」，每条须标「已解决」并用「」引用 `taskpulse-check` 中存在的检查名，或写「接受，不做」并给出理由；002、003、本文各 5 条补上处置，本节第一条原样保留。新增 7 项检查（真实文档 2 项、临时目录夹具 5 项）；`make lint` 通过，`make check` 364 项通过。
+- 2026-11-26　守护进程超时检查：`DaemonClient`（含 `Session`、`UnixWebSocket`）移入 `TaskPulseCore`，`status`、`stop` 的超时改为可注入参数，默认仍为 1 秒和 6 秒，`stop` 的超时文案按注入秒数生成（默认仍为「守护进程 6 秒内未确认停止」）；`poll` 到时返回 0 时改为按超时处理，此前这种情况下 `stop` 会误报「连不上终端守护进程」。`Sources/TaskPulse/DaemonClient.swift` 只留说明注释，供 `scripts/check-workflow.py` 按名编译。新增 `DaemonChecks.swift`，用 `/tmp` 下的临时 Unix socket 和后台线程冒充守护进程，覆盖接受连接但不回应、握手回应 200 或 accept 头不符、socket 路径不存在、initialize 成功后 `thread/read` 不回应，以及未连接状态交给 `TaskSummary` 后的计数与等待。新增 11 项检查；本轮工作环境无法执行命令，`make check`（预计 375 项）与 `make lint` 的结果以执行机记录为准。

```

## 技能

起步：std-coding、std-testing

执行中加载：无

## 执行机独立验证

["make", "check"] · 退出码 0

```
PASS Claude 两分钟无新记录时注明
PASS Claude 静默超过一小时按「小时 分钟」注明
PASS Claude 标题优先用 AI 标题
PASS Claude 标题优先用用户命名的会话名
PASS Claude 标题最优先 /rename 的自定义标题
PASS Claude procStart 按 UTC 解析
PASS Claude 单位数日期的 ps 补空格格式
PASS Claude 进程起始时间一致才算同一进程
PASS Claude 无 procStart 时进程须早于记录
PASS Claude 进程已退出（或 PID 被复用）但记录仍为 busy：不计数，进入异常中断区
PASS Claude 异常中断满十分钟移除
PASS Claude 记录消失后清除异常中断
PASS Claude 来源：print、桌面、VS Code、后台
PASS Claude 读不到对话记录时起点回退到状态变化时间
PASS Claude 对话目录名与 Claude Code 相同（UTF-16 单元替换）
PASS Claude 冷启动从尾部回找最后一轮及其之前最近的 AI 标题，正文里的同名标记不算
PASS Claude 增量读取只读新增字节
PASS 菜单栏数字是 Codex 与 Claude 之和
PASS 无障碍文字分列两种任务和等待
PASS Claude 行不触发 Codex 审批脚注
PASS Claude 会话目录不可读：Codex 照常计数，总数标问号并注明
PASS 快照每项带 agent，Claude 行带 pid
PASS Claude 转录末行写到一半（无换行、JSON 不完整）：不崩溃、不计入，只读新增的半行
PASS Claude 冷启动遇到末尾半行同样不计入
PASS Claude 半行补齐换行后下一轮解析出该行，只读补上的字节
PASS Claude 冷启动跳过非 UTF-8 行：本轮与状态同去掉坏行的对照夹具
PASS Claude 增量读到非 UTF-8 行：跳过坏行，前后正常行照常解析，任务数与对照相同
PASS Claude 超大单行（4 MiB）增量轮：不崩溃，只读新增字节且不超过 4 MiB + 64 KiB，后续行照常解析
INFO Claude 超大单行冷启动：9471457 字节
PASS Claude 超大单行冷启动：回找本轮读取不超过 10 MiB，后续行照常解析
PASS Claude 不可读对照：可读时本轮起点取自转录
PASS Claude 转录文件不可读：不崩溃，丢弃读取器，按会话记录口径回退起点
PASS Claude 会话目录（projects 下）不可读：不崩溃，不缓存读取器，Claude 仍可读
PASS Claude 会话记录文件不可读：不当成运行中，其他会话照常计数
PASS Claude sessions 目录不可读：不崩溃、标为不可读、不计 Claude 任务，Codex 计数不变
PASS Claude sessions 目录恢复可读后照常计数
PASS 配对码是 6 位数字并写入偏好设置
PASS 重启后沿用同一配对码
PASS 错误配对码被拒
PASS 格式不对的配对码也算失败
PASS 正确配对码换取 43 位随机 token
PASS 带 Bearer token 通过
PASS 无 token、错 token、缺 Bearer 前缀都被拒
PASS 只存 token 的摘要，不存原文
PASS 重启后已配对设备仍有效
PASS 一分钟内第 5 次错误后进入限速，正确码也不再比对
PASS 限速期间错误码不再累计
PASS 窗口过去后可以再配对
PASS 重置换新码并吊销所有 token
PASS 局域网与本机地址放行
PASS 公网、CGNAT 和主机名拒绝
PASS 解析 GET：去掉查询串，头名小写
PASS 头没收完时等待
PASS 正文没收完时等待
PASS 正文收齐后解析
PASS 超长头、超大正文、分块传输、乱码请求行被拒
PASS 局域网快照与本机同口径：计数、等待数、起点
PASS cwd 只给目录名
PASS 标题和活动里的家目录写成 ~
PASS 带上 agent 与可能被遗忘的原因
PASS 会话不可读时 count 为 null
PASS 公网来源一律 403
PASS 不提供写操作：对快照 POST 得 405，未知路径 404
PASS 配对请求缺正文 400
PASS 无 token 访问事件流 401
PASS 本机回环上启动局域网服务
PASS /v1/info 不需要 token，带服务器 id
PASS 无 token 取快照 401
PASS 伪造 token 取快照 401
PASS 错误配对码 401 pairing_code_invalid
PASS 正确配对码返回 token 与服务器 id
PASS 首轮采集前取快照 503
PASS 配对后取到快照
PASS 快照 JSON 字段齐全
PASS 快照不泄露完整路径、pid 和操作项
PASS 响应不缓存
PASS 事件流先推当前快照，变化后再推一次
PASS 一分钟内 5 次错误配对后限速 429，正确码也被挡
PASS 重置配对码后旧 token 失效
PASS README 计数口径分 Codex 与 Claude Code 两节，各写计入与不计入
PASS README 写明桌面端接手的残留轮次不计入数字、可在面板看到原因，以及 TaskPulse 启动晚于接手时的局限
PASS README 说明等你确认、2 分钟与 30 分钟无新记录的提示
PASS README 列出读不到审批或会话记录时的显示文案
PASS README 说明「等你确认」通知的时机、启动不通知和面板开关
PASS README 逐条解释孤岛原因并说明在面板中怎么查看
PASS README 说明中断与结束的条件、二次确认和安全规则
PASS README 说明手机配对、重置配对和关闭局域网的方法
PASS README 写明操作日志的文件位置
PASS README 不写费用和限额
PASS Codex rollout 冷启动回扫的读取计入字节计数
PASS Codex rollout 无变化时，一轮读取 0 字节
PASS Codex rollout 追加 N 字节后，这一轮读取恰好 N 字节
PASS Claude 会话记录无变化时，读取 0 字节
PASS Claude 会话记录追加 N 字节后，读取恰好 N 字节
PASS thread names 无变化时，读取 0 字节
PASS thread names 追加 N 字节后，读取恰好 N 字节
INFO Codex 50 MB 冷启动：尾部 3178882 字节 0.000674792 秒，开头 105973217 字节 0.125007375 秒
PASS Codex 50 MB rollout 冷启动，开始事件靠近尾部时读取不超过 4 MiB
PASS Codex 50 MB rollout 冷启动，开始事件靠近开头时读取不超过 104 MiB
PASS Codex 50 MB rollout 冷启动识别最后一轮的 turn id 和起点
PASS Codex 50 MB rollout 冷启动耗时低于阈值（尾部 2 秒，开头 20 秒）
INFO Claude 50 MB 冷启动：尾部 7341553 字节 0.001168792 秒，开头 105940672 字节 0.178390166 秒
PASS Claude 50 MB 会话记录冷启动，提问靠近尾部时读取不超过 8 MiB
PASS Claude 50 MB 会话记录冷启动，提问靠近开头时读取不超过 104 MiB
PASS Claude 50 MB 会话记录冷启动识别最后的提问和标题
PASS Claude 50 MB 会话记录冷启动耗时低于阈值（尾部 2 秒，开头 20 秒）
PASS 冷启动合成文件读完即删除
PASS 30 个 Codex 和 30 个 Claude 会话冷启动：Codex 30 项进行中，Claude 25 项进行中、5 项中断
INFO 60 个会话无变化的增量轮：0 字节 0.003301708 秒
PASS 60 个会话无变化的增量轮读取 0 字节，结果与冷启动相同
PASS 60 个会话无变化的增量轮耗时低于 0.25 秒
PASS Codex 缓存不超过会话数：读取器、目录文件、目录候选、标题、中断记录都不超过 30，日期目录不超过 14
PASS Claude 缓存不超过会话数：会话记录、对话读取器、中断记录都不超过 30
PASS 删除 10 个 Codex 会话后，对应的读取器和标题已清除
PASS 删除 10 个 Claude 会话后，对应的会话记录、对话读取器和中断记录已清除
PASS 删除 10 个会话后，两边各缓存元素数都不超过 20
PASS 删除后 Codex 15 项进行中、5 项仅失去锁的显示为中断，Claude 20 项进行中
PASS 缓存检查的合成文件用完即删除
PASS 线程从未等待变为等待时恰好发 1 条通知，文案为中文并含任务标题
PASS 持续等待的后续轮次不再通知，退出等待后再次进入时再发 1 条
PASS 启动第一轮已在等待的任务不通知，之后持续等待也不补发
PASS 第一轮没有任务时只建立基线，下一轮新出现的等待任务照常通知
PASS 开关关闭时任何轮次都不通知
PASS 关闭期间已在等待的任务，打开开关后不补发，之后重新进入等待才通知
PASS 通知开关默认开启，存为关闭后读出关闭，非布尔值按开启处理
PASS 消失的线程在下一轮从去重状态清除，状态元素数不超过本轮任务数
PASS 线程消失后再以等待状态出现时视为新进入，发 1 条
PASS 坏输入：空白标题用「未命名任务」，同一线程重复出现只发 1 条
PASS 同一轮 200 项同时进入等待各发 1 条，按任务顺序，标识互不相同
PASS 只有 bundle 标识不为空时才允许调用系统通知
PASS 检查程序没有 bundle 标识，不会触发系统通知
PASS 步骤按发生先后排列，每条带记录时间戳
PASS 步骤覆盖工具调用、命令、修改的文件、过程说明、结果摘要五类
PASS 同一句过程说明以事件和消息各写一次时只记一条
PASS 命令步骤记命令行，修改文件步骤记补丁里的路径，工具调用记工具名
PASS 结果摘要只取退出码和第一行内容，不含其余输出
PASS 调用结果到达并从 calls 删除后，对应的命令步骤仍在缓冲区中
PASS 命令、过程说明和结果摘要都截到固定字符上限并以「…」结尾
PASS 结果摘要不含完整输出
PASS 恰好达到上限的文本原样保留，不加省略号
PASS 结果字段格式不对时仍记一条结果步骤，写「无输出」，并结束该调用
PASS 步骤缓冲区容量是不超过 20 的常量
PASS 恰好 N 条时全部保留
PASS 超过 N 条时只保留最近 N 条，仍按先后排列
PASS 同一 id 的 task_started 重复出现时不清空
PASS task_started 的 id 变化时缓冲区清空
PASS 新轮次只含本轮步骤
PASS 本轮结束时缓冲区随轮次一并清空
PASS 结束后再开新轮次从空缓冲区开始
PASS docs/todo 各 design.md 的「已知不足」「后续（本期未做）」每条都已处置：已解决并引用存在的检查名，或接受，不做并写理由
PASS 处置检查读到 002、003、004 的待处置条目共 16 条以上，解析没有漏读
PASS 夹具：已解决引用存在的检查名（含删除线、嵌套「」）与接受，不做写了理由（含续行）时无违规，其他小节不扫描
PASS 夹具：缺少处置的条目判失败
PASS 夹具：已解决但引用的检查名不存在时判失败
PASS 夹具：已解决但没有用「」括起检查名时判失败
PASS 夹具：接受，不做后没有理由时判失败（只有标点、空白或在行尾）
PASS Claude 步骤按发生先后排列，每条带记录时间
PASS Claude 步骤覆盖工具调用、命令、修改的文件、过程说明、结果摘要五类
PASS Claude 命令记命令行，修改文件只记文件名，其他工具记工具名，过程说明并成一行
PASS Claude 结果摘要只取第一行，块列表形式的结果也能读出
PASS Claude 记录缺少 timestamp 时步骤时间取文件修改时间
PASS Claude 侧链记录不进入步骤
PASS Claude 接入步骤后活动文字与轮次不变
PASS Claude 步骤不进入快照 JSON
PASS Claude 工具返回后对应步骤仍在缓冲区，活动回落到过程说明
PASS Claude 超长命令、过程说明和结果摘要截到固定上限并以「…」结尾
PASS Claude 结果摘要不含完整输出
PASS Claude 恰好达到上限的文本原样保留，不加省略号
PASS Claude 结果内容格式不对时记一条「无输出」，并结束该工具
PASS Claude 恰好 capacity 条时全部保留
PASS Claude 超过 capacity 条时只保留最近 capacity 条，仍按先后排列
PASS Claude 同一轮次 id 重复出现时不清空
PASS Claude 轮次 id 变化时缓冲区清空
PASS Claude 新轮次只含本轮步骤
PASS Claude 本轮结束时缓冲区随轮次一并清空，结束后不再追加
PASS Claude 本轮结束后新轮次从空缓冲区开始
PASS 守护进程默认超时仍为 status 1 秒、stop 6 秒，stop 超时文案为「守护进程 6 秒内未确认停止」
PASS 冒充的守护进程正常应答时，status 已连接并读出等你确认
PASS 守护进程接受连接但不回应时，status 在注入超时的 3 倍内返回未连接
PASS 握手回应 200 而不是 101 时，status 在注入超时的 3 倍内返回未连接
PASS 握手回应 101 但 Sec-WebSocket-Accept 不符时，status 在注入超时的 3 倍内返回未连接
PASS socket 路径不存在时，status 在注入超时的 3 倍内返回未连接
PASS initialize 成功后 thread/read 不回应时，status 在注入超时的 3 倍内返回未连接
PASS 冒充的守护进程确认停止时，stop 返回成功
PASS initialize 成功后 thread/read 不回应时，stop 按注入秒数返回「守护进程 0.3 秒内未确认停止」
PASS socket 路径不存在时，stop 返回「连不上终端守护进程」
PASS 超时得到的未连接状态交给 TaskSummary 后计数不变，没有行处于等待
合计 408 PASS，0 FAIL
python3 scripts/check-workflow.py
PASS 非 codex 同进程第二轮跳过 proc_pidpath
PASS PID 相同且仅启动微秒不同也重新识别
PASS PID 相同且启动秒不同重新识别
PASS 进程消失后负缓存已清除
PASS 同 PID 同启动时间的 shell exec 成 codex 后可被识别并继续扫描
PASS 持锁进程打开的旧分段优先于最近目录的同 id 更新文件，首行 id 错配不计
PASS 打开的候选首行不匹配时回退到目录候选
PASS 仅有锁的临时线程不计；有记录的线程仍能通过目录回退
PASS 存在守护进程持锁且连接失败仍计数并提示
PASS 无守护进程持锁时快照标未使用，监听套接字未收到连接
PASS install 演练只替换目标目录下的同名应用，未实际安装
```

["make", "lint"] · 退出码 0

```
swift build -Xswiftc -warnings-as-errors
[0/1] Planning build
Building for debugging...
[0/7] Write swift-version--1AB21518FC5DEDBE.txt
[2/30] Compiling TaskPulseCore ThreadState.swift
[3/31] Compiling TaskPulseCore LockOwner.swift
[4/31] Compiling TaskPulseCore Notifications.swift
[5/31] Emitting module TaskPulseCore
[6/31] Compiling TaskPulseKit Pairing.swift
[7/31] Compiling TaskPulseKit Feed.swift
[8/31] Compiling TaskPulseKit Display.swift
[9/31] Compiling TaskPulseKit Client.swift
[10/31] Compiling TaskPulseKit Discovery.swift
[11/31] Compiling TaskPulseCore Snapshot.swift
[12/31] Compiling TaskPulseCore Steps.swift
[13/31] Emitting module TaskPulseKit
[14/31] Compiling TaskPulseKit Protocol.swift
[15/31] Compiling TaskPulseCore ToolCall.swift
[16/31] Compiling TaskPulseCore PanelModel.swift
[17/31] Compiling TaskPulseCore RolloutCatalog.swift
[18/31] Compiling TaskPulseCore RolloutEvent.swift
[19/31] Compiling TaskPulseCore SessionCaches.swift
[20/31] Compiling TaskPulseCore TaskSummary.swift
[21/31] Compiling TaskPulseCore TaskManagement.swift
[22/31] Compiling TaskPulseCore DisplayText.swift
[23/31] Compiling TaskPulseCore JSONLines.swift
[24/31] Compiling TaskPulseCore ClaudeSession.swift
[25/31] Compiling TaskPulseCore DaemonClient.swift
[26/36] Compiling TaskPulseLAN PairingAuthority.swift
[27/36] Compiling TaskPulseLAN LocalNetwork.swift
[28/36] Emitting module TaskPulseLAN
[29/36] Compiling TaskPulseLAN HTTP.swift
[30/36] Compiling TaskPulseLAN LANServer.swift
[31/67] Compiling TaskPulse ClaudeCollector.swift
[32/67] Compiling TaskPulse Collector.swift
[33/68] Compiling TaskPulse PanelPreview.swift
[34/68] Compiling TaskPulse PulseStrip.swift
[35/68] Emitting module TaskPulse
[36/68] Compiling taskpulse_check PerfChecks.swift
[37/69] Compiling TaskPulse WaitingNotifier.swift
[38/69] Compiling TaskPulse RolloutCatalog.swift
[39/69] Compiling TaskPulse TaskControl.swift
[40/69] Compiling TaskPulse TaskPulseApp.swift
[41/69] Compiling TaskPulse PanelInteraction.swift
[42/69] Compiling TaskPulse PanelActions.swift
[43/69] Compiling TaskPulse PanelView.swift
[44/69] Compiling TaskPulse NotificationFooter.swift
[45/69] Compiling TaskPulse PairingFooter.swift
[46/69] Compiling TaskPulse DaemonClient.swift
[47/69] Compiling TaskPulse LANService.swift
[48/69] Compiling TaskPulse Launcher.swift
[49/69] Compiling TaskPulse LockScanner.swift
[50/69] Compiling taskpulse_check ReviewChecks.swift
[51/69] Compiling taskpulse_check StepChecks.swift
[52/69] Compiling taskpulse_check ManagementChecks.swift
[53/69] Compiling taskpulse_check NotificationChecks.swift
[54/69] Compiling taskpulse_check ReadmeChecks.swift
[57/69] Compiling taskpulse_check LANChecks.swift
[58/69] Emitting module taskpulse_check
[61/69] Compiling taskpulse_check main.swift
[61/68] Linking taskpulse-check
[62/68] Applying taskpulse-check
[64/68] Compiling TaskPulse TaskRowView.swift
[65/68] Compiling TaskPulse Theme.swift
[65/67] Linking TaskPulse
[66/67] Applying TaskPulse
Build complete! (5.17s)
swift build --package-path Apple/TaskPulseKit -Xswiftc -warnings-as-errors
[0/1] Planning build
Building for debugging...
[0/4] Write swift-version--1AB21518FC5DEDBE.txt
[2/11] Compiling TaskPulseKit Feed.swift
[3/11] Compiling TaskPulseKit Pairing.swift
[4/11] Compiling TaskPulseKit Protocol.swift
[5/11] Compiling TaskPulseKit Display.swift
[6/11] Emitting module TaskPulseKit
[7/11] Compiling TaskPulseKit Client.swift
[8/11] Compiling TaskPulseKit Discovery.swift
[9/13] Emitting module taskpulsekit_check
[10/13] Compiling taskpulsekit_check main.swift
[10/12] Linking taskpulsekit-check
[11/12] Applying taskpulsekit-check
Build complete! (1.25s)
```
