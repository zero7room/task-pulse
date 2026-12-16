import Foundation
import TaskPulseCore

/// Synthetic writer locks and local files only. Exercise the main-session notification path.
func checkCodexNotificationGaps(_ scratch: URL) throws {
    enum Lock { case held, fileOnly, released }
    let fm = FileManager.default
    let home = scratch.appendingPathComponent("codex-notification-gaps")
    let root = home.appendingPathComponent("sessions")
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    let main = root.appendingPathComponent("rollout-private-a.jsonl")
    let alternate = root.appendingPathComponent("rollout-private-a-part.jsonl")
    let peer = root.appendingPathComponent("rollout-b.jsonl")
    let id = "private-a", now = 1_700_000_000.0
    func log(_ thread: String, turn: String? = "one", child: Bool = false) -> Data {
        let source = child ? "subagent" : "user"
        var text = #"{"type":"session_meta","payload":{"id":"\#(thread)","cwd":"/test","thread_source":"\#(source)"}}"# + "\n"
        if let turn {
            text += #"{"type":"event_msg","payload":{"type":"task_started","started_at":1699999000,"turn_id":"\#(turn)"}}"# + "\n"
            text += #"{"type":"response_item","timestamp":1699999000,"payload":{"type":"function_call","name":"request_user_input","arguments":"{}","call_id":"x"}}"# + "\n"
        }
        return Data(text.utf8)
    }
    let complete = Data((#"{"type":"event_msg","payload":{"type":"task_complete","turn_id":"one"}}"# + "\n").utf8)
    let aborted = Data((#"{"type":"event_msg","payload":{"type":"turn_aborted","turn_id":"one"}}"# + "\n").utf8)
    let more = Data("{}\n".utf8)
    func deny(_ file: URL, _ denied: Bool) throws {
        try fm.setAttributes([.posixPermissions: denied ? 0o000 : 0o600], ofItemAtPath: file.path)
    }
    var cache = CodexSessions(home: home), summary = TaskSummary(), tracker = NotificationTracker()
    var management = TaskManagement()
    var last: Snapshot?
    var view = Snapshot(tasks: [], interrupted: [], sessionsReadable: true, daemon: "", collectMs: 0)
    let owner = LockOwner(pid: 7, executable: "/test/codex", isExec: true)
    @discardableResult
    func poll(_ lock: Lock = .held, at offset: Double = 0, pair: Bool = false, enabled: Bool = true) throws -> [String] {
        let time = now + offset
        var open = ["b": [peer]]
        if lock != .released { open[id] = pair ? [main, alternate] : [main] }
        let states = try cache.poll(open: open, now: Date(timeIntervalSince1970: time),
                                    subagentOnly: lock == .fileOnly ? [id] : [])
        var owners = ["b": owner]
        if lock == .held || (lock == .fileOnly && states[id]?.meta.isSubagent == true) { owners[id] = owner }
        let losses = cache.lostAt
        let visible = states.filter { cache.gaps[$0.key] == nil && (owners[$0.key] != nil || losses[$0.key] != nil) }
        let list = summary.collect(states: visible, owners: owners, daemon: .unused, titles: [id: "A"],
                                   now: time, lostAt: losses)
        cache.retain(Set(open.keys).subtracting(losses.keys).union(list.interrupted.map(\.threadId)).union(cache.gaps.keys))
        let tasks = management.annotate(list.tasks, facts: [:], now: time)
        view = Snapshot(tasks: tasks, interrupted: list.interrupted, sessionsReadable: true,
                        daemon: "", collectMs: 0, codexGaps: cache.gaps)
        guard last != view else { return [] }
        last = view
        return tracker.update(view.mainSessions, waitingEnabled: enabled, orphanEnabled: enabled,
                              completedEnabled: enabled, interruptedEnabled: enabled).map(\.identifier)
    }
    func start(idle: Bool = false) throws {
        cache = CodexSessions(home: home)
        summary = TaskSummary()
        management = TaskManagement()
        tracker = NotificationTracker()
        last = nil
        if fm.fileExists(atPath: main.path) { try deny(main, false) }
        try log(id, turn: idle ? nil : "one").write(to: main, options: .atomic)
        try log("b").write(to: peer, options: .atomic)
        try poll()
    }
    let finished = "completed." + id, lost = "interrupted." + id
    try start()
    try deny(main, true)
    try append(complete, to: peer)
    let hidden = try poll()
    let gap = view.mainSessions
    check("Codex 单条拒读仅保留本机通知依据，无行、无终端入口，不阻止同批健康线程结束",
          try hidden == ["completed.b"] && gap.count == 0 && gap.tasks.isEmpty && gap.interrupted.isEmpty
          && gap.codexGaps[id] == .pending && cache.transcriptURL(for: id) == nil
          && !String(decoding: JSONEncoder().encode(gap), as: UTF8.self).contains(id))
    try deny(main, false)
    let restored = try poll()
    try append(complete, to: main)
    check("Codex 同轮恢复不重复等待或遗忘，真实结束仅报一次",
          try restored.isEmpty && poll() == [finished] && poll().isEmpty)
    try start()
    try Data("{".utf8).write(to: main, options: .atomic)
    let malformed = try poll()
    try log(id, turn: "two").write(to: main, options: .atomic)
    check("Codex 首行损坏后核实新轮，上一轮完成一次", try malformed.isEmpty && poll() == [finished])
    try start()
    try deny(main, true)
    try poll()
    try deny(main, false)
    try append(complete, to: main)
    let muted = try poll(enabled: false)
    try append(complete, to: peer)
    check("Codex 恢复时会话仍不在列表，关闭通知后不补发，只报其他线程的真实结束",
          try muted.isEmpty && poll() == ["completed.b"])
    for end in [complete, aborted] {
        try start()
        try deny(main, true)
        let unavailable = try poll()
        try deny(main, false)
        try append(end, to: main)
        check("Codex 持锁拒读后，失锁同刻排空\(end == complete ? "完成" : "取消")标记",
              try unavailable.isEmpty && poll(.released) == [finished] && view.interrupted.isEmpty)
    }
    try start()
    try append(complete, to: main)
    try deny(main, true)
    let blind = try poll(.released)
    try deny(main, false)
    check("Codex 首次失锁排空失败不报中断，可在期限内补读完整结束",
          try blind.isEmpty && poll(.released, at: 599) == [finished])
    try start()
    try deny(main, true)
    let release = try poll(.released)
    try deny(main, false)
    try append(more, to: main)
    check("Codex 延迟排空确认中断，临时打开文件不续期，首次失锁满十分钟清退",
          try release.isEmpty && poll(.released, at: 5) == [lost] && view.interrupted.first?.interruptedAt == now
          && poll(.fileOnly, at: 599.999).isEmpty && view.interrupted.count == 1
          && poll(.released, at: 600).isEmpty && view.interrupted.isEmpty && cache.readerCount == 1)
    try start()
    try deny(main, true)
    let pending = try poll(.released)
    check("Codex 无法核实的失锁记录到期静默清理，不补发完成",
          try pending.isEmpty && poll(.released, at: 600).isEmpty && cache.readerCount == 1
          && poll(.released, at: 601).isEmpty && cache.gaps.isEmpty)
    try start()
    try append(complete, to: main)
    let fileOnly = try poll(.fileOnly)
    try log(id, child: true).write(to: main, options: .atomic)
    check("Codex 仅剩文件时先排空结束，之后允许同 ID 子代理，不入主通知",
          try fileOnly == [finished] && poll(.fileOnly).isEmpty
          && view.tasks.contains { $0.threadId == id && $0.isSubagent } && view.mainSessions.count == 1)
    try start(idle: true)
    try log(id, child: true).write(to: main, options: .atomic)
    check("Codex 已核实空头不压制同 ID 临时打开的子代理",
          try poll(.fileOnly).isEmpty && view.tasks.contains { $0.threadId == id && $0.isSubagent })
    try start(idle: true)
    try deny(main, true)
    check("Codex 空闲记录在失锁拒读后不继续保留读取器",
          try poll(.released).isEmpty && cache.readerCount == 1 && cache.gaps.isEmpty)
    for delete in [false, true] {
        try start()
        try log(id, turn: "two").write(to: alternate, options: .atomic)
        try deny(main, true)
        try deny(alternate, true)
        let denied = try poll(pair: true)
        try deny(main, false)
        try deny(alternate, false)
        if delete { try fm.removeItem(at: main) } else { try append(more, to: main) }
        check("Codex 多段同时失读，原路径\(delete ? "删除" : "有新增行")不足以判断结束或中断",
              try denied.isEmpty && poll(.released).isEmpty && view.interrupted.isEmpty
              && poll(.released, at: 600).isEmpty && cache.readerCount == 1)
    }
    try start()
    try fm.removeItem(at: main)
    check("Codex 唯一可信文件明确删除，按原规则结束", try poll(.released) == [finished] && cache.readerCount == 1)

    // Keep the inode unchanged. Growth after a sampled reset is not an append.
    func overwrite(_ data: Data) throws {
        let file = try FileHandle(forWritingTo: main)
        defer { try? file.close() }
        try file.truncate(atOffset: 0)
        try file.write(contentsOf: data)
    }
    let foreign = log("private-z") + log("private-z", turn: "two")
    for (reason, contents, unreadable) in [("清空", "", false), ("半行", "{", false),
                                          ("坏首行", "{\n", false), ("截短后拒读", "{", true)] {
        try start()
        try overwrite(Data(contents.utf8))
        if unreadable { try deny(main, true) }
        let gap = try poll()
        let before = cache.bytesRead
        if unreadable { try deny(main, false) }
        try overwrite(foreign)
        let release = try poll(.released)
        let skipped = cache.bytesRead == before && view.interrupted.isEmpty && cache.gaps[id] == .pending
        try poll()
        check("Codex 同文件\(reason)后改写为其他线程，失锁不读旧尾，重获锁不发布错误任务",
              gap.isEmpty && release.isEmpty && skipped && !view.tasks.contains { $0.threadId == id }
              && cache.transcriptURL(for: id) == nil)
    }
    try start()
    try deny(main, true)
    try poll(.released)
    try deny(main, false)
    try overwrite(Data("{".utf8))
    try deny(main, true)
    try poll(.released)
    let before = cache.bytesRead
    try deny(main, false)
    try overwrite(log(id, turn: "two") + more)
    let unseen = try poll(.released)
    check("Codex 连续失锁拒读时观测到截短，重获锁才核实同文件新轮次",
          try unseen.isEmpty && cache.bytesRead == before && poll() == [finished]
          && view.tasks.contains { $0.threadId == id && $0.turnId == "two" })
    try start()
    try deny(main, true)
    try poll(.released)
    try deny(main, false)
    try overwrite(foreign)
    let retry = try poll(.released)
    let noInterruption = view.interrupted.isEmpty
    try poll()
    check("Codex 延迟尾读不能单凭新轮次判定原线程中断，重新持锁复核首行",
          retry.isEmpty && noInterruption && !view.tasks.contains { $0.threadId == id })
    try start()
    try append(complete.dropLast(), to: main)
    try poll()
    try deny(main, true)
    try poll()
    try deny(main, false)
    try append(Data([10]), to: main)
    check("Codex 单纯权限变化不抹掉可信半行，失锁仍能排空完整结束",
          try poll(.released) == [finished] && view.interrupted.isEmpty)
}
