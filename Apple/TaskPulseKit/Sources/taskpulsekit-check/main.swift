import Foundation
import TaskPulseKit

var passed = 0
var failed = 0
func check(_ name: String, _ condition: @autoclosure () throws -> Bool) {
    do {
        if try condition() { print("PASS \(name)"); passed += 1 }
        else { print("FAIL \(name)"); failed += 1 }
    } catch { print("FAIL \(name)（\(error)）"); failed += 1 }
}

// MARK: Wire models

let sample = """
{"version":1,"macName":"工作室 Mac","count":2,"waitingCount":1,"sessionsReadable":true,"serverTime":1000.5,
 "tasks":[
  {"id":"b","title":"检查导出结果","source":"客户端","hosting":"client","cwd":"billing","activity":"正在运行测试：make check","waiting":false,"startedAt":800,"lastEventAt":990},
  {"id":"a","agent":"claude","title":"修复导入失败","source":"终端","hosting":"daemon","cwd":"billing","activity":"等你确认：运行 touch probe.txt","waiting":true,"startedAt":900,"lastEventAt":995,"orphanReasons":["终端窗口已关闭"]}
 ]}
"""
let snapshot = try JSONDecoder().decode(WireSnapshot.self, from: Data(sample.utf8))
check("快照 JSON 解码出计数、等待数和服务器时间", snapshot.count == 2 && snapshot.waitingCount == 1 && snapshot.serverTime == 1000.5)
check("等待项置顶，其余按开始时间", snapshot.orderedTasks.map(\.id) == ["a", "b"])
let unknown = try JSONDecoder().decode(WireSnapshot.self, from: Data("""
{"version":1,"macName":"m","count":null,"waitingCount":0,"tasks":[],"sessionsReadable":false,"serverTime":1}
""".utf8))
check("会话不可读时计数为 null 而不是 0", unknown.count == nil && !unknown.sessionsReadable)
let reencoded = String(decoding: try JSONEncoder().encode(unknown), as: UTF8.self)
check("编码时保留 count: null", reencoded.contains("\"count\":null"))
check("内容比较忽略采样时间", snapshot.sameContent(as: WireSnapshot(macName: snapshot.macName, count: 2, waitingCount: 1,
                                                          tasks: snapshot.tasks, sessionsReadable: true, serverTime: 2000)))
check("缺省 agent 视为 Codex，旧版 Mac 不带 orphanReasons 也能解码",
      snapshot.tasks[0].agentName == "Codex" && snapshot.tasks[0].orphanReasons.isEmpty)
check("Claude 任务与可能被遗忘的原因", snapshot.tasks[1].agentName == "Claude" && snapshot.tasks[1].orphanReasons == ["终端窗口已关闭"])
check("等待项的回去提示区分客户端与终端", snapshot.tasks[0].returnHint.contains("客户端") && snapshot.tasks[1].returnHint.contains("终端"))

// MARK: Display

check("耗时与 Mac 面板同格式", ElapsedFormat.text(startedAt: 0, now: 68.9) == "1:08"
      && ElapsedFormat.text(startedAt: 0, now: 3725) == "1:02:05" && ElapsedFormat.text(startedAt: 10, now: 5) == "0:00")
check("最后更新时间的说法", ElapsedFormat.ago(2) == "刚刚" && ElapsedFormat.ago(42) == "42 秒前" && ElapsedFormat.ago(130) == "2 分钟前")
let clock = MacClock(serverTime: 1000, receivedAt: 997)
check("用服务器时间抵消手机与 Mac 的时钟差", clock.macNow(local: 1007) == 1010)
let extremeSample = sample.replacingOccurrences(of: "\"startedAt\":800", with: "\"startedAt\":-1e30")
    .replacingOccurrences(of: "\"serverTime\":1000.5", with: "\"serverTime\":1e30")
let extremeSnapshot = try JSONDecoder().decode(WireSnapshot.self, from: Data(extremeSample.utf8))
let extremeClock = MacClock(serverTime: extremeSnapshot.serverTime, receivedAt: 997)
check("异常任务开始时间不影响同一快照中的正常任务",
      extremeSnapshot.tasks.map { ElapsedFormat.text(startedAt: $0.startedAt, now: clock.macNow(local: 1007)) } == ["—", "1:50"])
check("服务器时间越界时不显示错误耗时",
      ElapsedFormat.text(startedAt: 900, now: extremeClock.macNow(local: 1007)) == "—")
let invalidIntervals: [TimeInterval] = [.nan, .infinity, -.infinity, Double(Int64.max), Double(Int64.min).nextDown]
check("无效或越界的时间差不可用，正常负时差仍归零", invalidIntervals.allSatisfy {
    ElapsedFormat.text(startedAt: 0, now: $0) == "—" && ElapsedFormat.ago($0) == "未知"
} && ElapsedFormat.ago(-0.5) == "刚刚")
check("有限时间相减溢出时隐藏耗时",
      ElapsedFormat.text(startedAt: -.greatestFiniteMagnitude, now: .greatestFiniteMagnitude) == "—")
check("长耗时的小时数不截断为 32 位",
      ElapsedFormat.text(startedAt: 0, now: (Double(Int32.max) + 1) * 3600) == "2147483648:00:00")
let waiting = ActivitySummary("等你确认：运行 touch probe.txt", waiting: true)
check("等待活动拆成请求运行加命令", waiting.verb == "请求运行" && waiting.detail == "touch probe.txt" && waiting.symbol == "hand.raised.fill")
let quiet = ActivitySummary("正在生成图像 · 3 分钟无新记录", waiting: false)
check("无新记录提示单独取出", quiet.verb == "生成图像" && quiet.stale == "3 分钟无新记录")
check("测试命令放等宽胶囊", ActivitySummary("正在运行测试：make check", waiting: false).monospaced)
check("来源图标", snapshot.tasks.map(\.sourceSymbol) == ["macwindow", "terminal"])

// MARK: Addresses

check("IPv4 地址拼 URL", PulseAddress.baseURL(host: "192.168.31.68", port: 47821)?.absoluteString == "http://192.168.31.68:47821")
check("IPv6 带区域的地址加方括号并转义 %", PulseAddress.baseURL(host: "fe80::1%en0", port: 80)?.absoluteString == "http://[fe80::1%25en0]:80")
check("端口越界拒绝", PulseAddress.baseURL(host: "10.0.0.2", port: 0) == nil)

// MARK: SSE

var parser = SSEParser()
let stream = ": ping\n\nevent: snapshot\ndata: {\"a\":1}\n\nevent: snapshot\r\ndata: line1\r\ndata: line2\r\n\r\ndata: plain\n\n"
let events = parser.feed(Array(stream.utf8))
check("SSE：心跳注释不产生事件，CRLF 与多行 data 合并",
      events == [.init(name: "snapshot", data: "{\"a\":1}"), .init(name: "snapshot", data: "line1\nline2"), .init(name: "message", data: "plain")])
var split = SSEParser()
let half = Array("event: snapshot\ndata: {}\n\n".utf8)
check("SSE：跨分片字节拼成完整事件", split.feed(half[..<10]).isEmpty && split.feed(half[10...]) == [.init(name: "snapshot", data: "{}")])

await checkFeed(snapshot)

// MARK: Watch payload

let mac = PairedMac(serverId: "s1", name: "工作室 Mac", host: "192.168.31.68", port: 47821, token: "t0k", pairedAt: Date(timeIntervalSince1970: 5))
let payload = WatchPayload(pairedMac: mac, snapshot: snapshot, receivedAt: Date(timeIntervalSince1970: 10), macOffline: false)
check("手表上下文往返编码", WatchPayload.decode(try payload.encoded()) == payload)
check("配对记录给出带 token 的客户端", mac.client?.token == "t0k" && mac.baseURL?.absoluteString == "http://192.168.31.68:47821")

// MARK: Keychain (macOS login keychain; skipped when unavailable, e.g. in a locked CI session)

// Writing with no login keychain makes macOS show a "keychain not found" dialog and wait for a
// click. That happens whenever HOME points at a scratch directory (sandboxed verification runs),
// so look for the keychain file first and never reach the Security call without one.
let home = ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()
let hasLoginKeychain = FileManager.default.fileExists(atPath: home + "/Library/Keychains/login.keychain-db")
let store = PairingStore(service: "local.taskpulse.check.\(UUID().uuidString)")
if hasLoginKeychain && store.save(mac) {
    var moved = mac
    moved.host = "192.168.31.70"
    check("钥匙串保存、更新与读取配对记录", store.load() == mac && store.save(moved) && store.load()?.host == "192.168.31.70")
    store.delete()
    check("删除配对后读不到", store.load() == nil)
} else {
    print("SKIP 钥匙串不可写，跳过配对记录存取")
}

print("\(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
