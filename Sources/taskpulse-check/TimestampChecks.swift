import Foundation
import TaskPulseCore

func checkTimestamps(_ dir: URL) throws {
    let past = Date.distantPast.timeIntervalSince1970, future = Date.distantFuture.timeIntervalSince1970
    let url = dir.appendingPathComponent("clock.jsonl")
    let header = Data(#"{"type":"session_meta","payload":{"id":"clock","cwd":"/tmp","thread_source":"user"}}"#.utf8) + [10]
    func start(_ id: String, _ at: Double, stamp: Double = 100) -> Data {
        Data(#"{"type":"event_msg","timestamp":\#(stamp),"payload":{"type":"task_started","turn_id":"\#(id)","started_at":\#(at)}}"#.utf8) + [10]
    }
    var reader = RolloutReader()
    try (header + start("bad", 1e30)).write(to: url)
    try reader.update(from: url)
    check("Codex 起点超出日期范围时不建立轮次", reader.state?.turn == nil)
    try append(start("good", 90.25, stamp: -1e30), to: url)
    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 95)], ofItemAtPath: url.path)
    try reader.update(from: url)
    guard let state = reader.state else { throw FixtureError.invalid("时间检查") }
    var summary = TaskSummary()
    let owner = LockOwner(pid: 103, executable: "/fixture/codex", isExec: true)
    let row = summary.collect(states: ["clock": state], owners: ["clock": owner], daemon: .unused,
                              titles: [:], now: 100).tasks.first
    check("Codex 坏时间戳回退文件时间，保留有效起点和小数秒", row?.turnId == "good"
          && row?.lastEventAt == 95 && row?.startedAt == 90.25 && row?.elapsedSeconds == 9)
    try append(start("late", future.nextUp) + start("early", past.nextDown), to: url)
    try reader.update(from: url)
    let cold = try read(url)
    check("Codex 冷启动和增量都跳过越界起点，不覆盖上个有效轮次",
          reader.state?.turn?.id == "good" && cold.turn?.id == "good")
    let end = Data(#"{"type":"event_msg","timestamp":1e30,"payload":{"type":"task_complete","turn_id":"good"}}"#.utf8) + [10]
    try append(end, to: url)
    try reader.update(from: url)
    check("Codex 结束事件的时间戳损坏仍能关闭本轮", try reader.state?.turn == nil && read(url).turn == nil)
    try append(start("next", past, stamp: future), to: url)
    try reader.update(from: url)
    check("Codex 坏记录后可重新开轮，时间边界包含两端",
          reader.state?.turn?.startedAt == past && reader.state?.turn?.lastEventAt == future)

    func record(_ start: Double, _ updated: Double? = nil, proc: String? = nil) -> ClaudeSessionRecord {
        ClaudeSessionRecord(pid: 101, sessionId: "a", cwd: "/tmp", startedAt: start, procStart: proc,
                            status: "busy", statusUpdatedAt: updated)
    }
    func rows(_ record: ClaudeSessionRecord, alive: Bool = true, now: Double = 110) -> TaskList {
        var summary = ClaudeSummary()
        return summary.collect([ClaudeSession(record: record, alive: alive, transcript: nil)], now: now)
    }
    let json = Data(#"{"pid":101,"sessionId":"a","cwd":"/tmp","startedAt":100000,"status":"busy","statusUpdatedAt":1e30}"#.utf8)
    guard let parsed = ClaudeSessionRecord.parse(json) else { throw FixtureError.invalid("Claude 时间检查") }
    let fallback = rows(parsed).tasks.first
    check("Claude 状态时间越界按缺省处理，保留活动行和异常中断",
          fallback?.startedAt == 100 && fallback?.elapsedSeconds == 10 && fallback?.turnId == "status-0"
          && rows(parsed, alive: false).interrupted.first?.turnId == "status-0")
    let fractional = rows(record(10, 100_500.75)).tasks.first
    check("Claude 状态时间保留毫秒精度，轮次标识截去毫秒以下部分",
          fractional?.startedAt == 100.50075 && fractional?.turnId == "status-100500" && fractional?.elapsedSeconds == 9)
    let invalid = [1e30, -1e30, (future * 1000).nextUp, (past * 1000).nextDown, .infinity, -.infinity, .nan]
    check("Claude 公开构造的坏起点不能确认 PID、制造任务或伪报中断", invalid.allSatisfy {
        let bad = record($0, $0)
        return !bad.isSameProcess(birth: 90) && rows(bad).tasks.isEmpty && rows(bad, alive: false).interrupted.isEmpty
    })
    let verified = record(1e30, proc: "Thu Jan  1 00:01:40 1970")
    check("Claude 已核实的进程时间可代替损坏的起点，PID 复用仍会被拒绝",
          verified.isSameProcess(birth: 100) && !verified.isSameProcess(birth: 103)
          && rows(verified).tasks.first?.startedAt == 100)
    check("Claude 毫秒日期边界包含两端，正常负时间差归零",
          rows(record(past * 1000)).tasks.first?.startedAt == past
          && rows(record(0, future * 1000)).tasks.first?.elapsedSeconds == 0)

    // Poll real scratch files so the record cache participates in failure and recovery.
    let home = dir.appendingPathComponent("clock-claude")
    let sessions = home.appendingPathComponent("sessions")
    try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
    try json.write(to: sessions.appendingPathComponent("101.json"))
    var cache = ClaudeSessions(home: home)
    var live = ClaudeSummary()
    func poll(_ start: Double) throws -> TaskList {
        let data = Data(#"{"pid":102,"sessionId":"b","cwd":"/tmp","startedAt":\#(start),"status":"busy"}"#.utf8)
        try data.write(to: sessions.appendingPathComponent("102.json"), options: .atomic)
        return live.collect(try cache.poll(now: 110, birth: { _ in 90 }), now: 110)
    }
    let before = try poll(100_000), damaged = try poll(1e30), recovered = try poll(101_000)
    check("Claude 单条起点损坏时不沿用旧活动，不影响相邻会话，修复后自动恢复",
          before.count == 2 && damaged.tasks.map(\.id) == ["a"] && damaged.interrupted.isEmpty
          && recovered.count == 2 && recovered.tasks.last?.startedAt == 101)
    try checkProcessStart(dir)

    check("耗时格式对无法转换的差值显示占位，长耗时不截断小时",
          elapsedText(startedAt: 0, now: .nan) == "—" && elapsedText(startedAt: 0, now: Double(Int.max)) == "—"
          && elapsedText(startedAt: .greatestFiniteMagnitude, now: -.greatestFiniteMagnitude) == "—"
          && elapsedText(startedAt: 1, now: 0) == "0:00"
          && elapsedText(startedAt: 0, now: 2_147_483_648 * 3600) == "2147483648:00:00")
    guard let row else { throw FixtureError.invalid("面板时间检查") }
    let panel = PanelRow(row, now: 1e30)
    check("面板无法计算时间差时不误报静默或遗忘", panel.quiet == nil && panel.lastEvent == nil
          && TaskManagement.orphanReasons(row, facts: nil, now: 1e30).isEmpty)
}

private func checkProcessStart(_ dir: URL) throws {
    let birth = 1_700_000_000.8
    let start = "Tue Nov 14 22:13:20 2023"
    check("Claude 进程时间支持 UTC 闰日和单日的空格补齐",
          ClaudeSessionRecord.parseProcStart("Thu Feb 29 23:59:59 2024") == 1_709_251_199
          && ClaudeSessionRecord.parseProcStart(" Mon Nov 2 01:02:03 2026  ") == 1_793_581_323)
    let invalid = [
        "Sun Nov  1 25:02:03 2026", "Sun Oct 33 01:02:03 2026", "Sat Feb 30 01:02:03 2026",
        "Wed Feb 29 00:00:00 2023", "Tue Nov 14 22:12:80 2023", "Tue Nov 14 22::13:20 2023",
        "Tue Nov 14 22:13:20:x 2023", "Tue Nov 14 22:13:20 99999", "Fri Dec 31 23:59:59 9999",
        "Mon Nov 14 22:13:20 2023", "Tue Nov 14 22:13:2 2023", "Tue Nov +1 22:13:20 2023", ""
    ]
    check("Claude 进程时间拒绝日历归一化、错误星期、越界年与不完整的时钟",
          invalid.allSatisfy { ClaudeSessionRecord.parseProcStart($0) == nil })
    check("Claude 显式损坏的进程时间不降级为记录起点核对", invalid.allSatisfy {
        let record = ClaudeSessionRecord(pid: 777, sessionId: "test", cwd: "/tmp", startedAt: 1_700_000_008_000,
                                         procStart: $0, status: "busy")
        return !record.isSameProcess(birth: birth)
    })

    let root = dir.appendingPathComponent("clock-identity")
    let url = root.appendingPathComponent("sessions/777.json")
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    var cache = ClaudeSessions(home: root)
    var summary = ClaudeSummary()
    func poll(_ raw: String?, born: Double = birth) throws -> TaskList {
        let field = raw.map { ",\"procStart\":\($0)" } ?? ""
        let data = Data(#"{"pid":777,"sessionId":"test","cwd":"/tmp","startedAt":1700000008000,"status":"busy"\#(field)}"#.utf8)
        try data.write(to: url, options: .atomic)
        return summary.collect(try cache.poll(now: birth + 60, birth: { _ in born }), now: birth + 60)
    }
    let valid = "\"\(start)\""
    check("Claude 已核对的进程保留操作与秒级容差，复用 PID 后不提供操作",
          try poll(valid, born: birth + 1).tasks.first.map(TaskManagement.controls) == [.terminate]
          && poll(valid, born: birth + 2).tasks.isEmpty)
    check("Claude 进程时间损坏不沿用旧的操作入口，也不误报异常中断", try ["1234", #""Tue Nov 14 22:12:80 2023""#].allSatisfy {
        let before = try poll(valid)
        let after = try poll($0)
        return before.count == 1 && after.count == 0 && after.interrupted.isEmpty
    })
    check("Claude 仅在缺失或空值时回退，仍核对进程启动先后",
          try poll(nil).count == 1 && poll("null").count == 1 && poll(nil, born: birth + 12).count == 0)
}
