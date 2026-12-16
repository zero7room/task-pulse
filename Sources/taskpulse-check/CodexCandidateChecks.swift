import Foundation
import TaskPulseCore

/// Exercise the collector's candidate ordering with simulated open paths, never live locks.
func checkCodexCandidates(_ scratch: URL) throws {
    let fm = FileManager.default
    let home = scratch.appendingPathComponent("codex-candidates")
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let date = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: now)
    let day = String(format: "%04d/%02d/%02d", date.year!, date.month!, date.day!)
    let direct = home.appendingPathComponent("sessions/2001/02/03/rollout-abc_part.jsonl")
    let other = home.appendingPathComponent("sessions/\(day)/rollout-abc_old.jsonl")
    let peer = home.appendingPathComponent("sessions/rollout-peer.jsonl")
    for url in [direct, other] {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    }
    func header(_ id: String) -> String {
        #"{"type":"session_meta","payload":{"id":"\#(id)","cwd":"/demo","thread_source":"user"}}"# + "\n"
    }
    func startLine(_ turn: String, _ start: Int) -> String {
        #"{"type":"event_msg","payload":{"type":"task_started","turn_id":"\#(turn)","started_at":\#(start)}}"# + "\n"
    }
    func task(_ turn: String, _ start: Int, id: String = "abc") -> String {
        header(id) + startLine(turn, start)
    }
    func write(_ url: URL, _ text: String, modified: TimeInterval = 0) throws {
        try Data(text.utf8).write(to: url, options: .atomic)
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(modified)], ofItemAtPath: url.path)
    }
    var cache = CodexSessions(home: home)
    func poll(_ urls: [URL]) throws -> ThreadState? {
        let states = try cache.poll(open: ["abc": urls, "peer": [peer]], now: now)
        guard states["peer"]?.turn?.id == "P" else { throw FixtureError.invalid("其他持锁任务被遗漏") }
        return states["abc"]
    }
    func hidden(_ urls: [URL]) throws -> Bool {
        try poll(urls) == nil && cache.transcriptURL(for: "abc") == nil
    }

    try write(peer, task("P", 100, id: "peer"))
    try write(direct, task("A", 100))
    try write(other, task("B", 101), modified: 100)
    let first = try poll([direct])
    let before = cache.bytesRead
    check("持锁者打开的分段优先于目录中的同名新文件，静置不重读",
          try first?.turn?.id == "A" && poll([direct])?.turn?.id == "A" && cache.bytesRead == before)
    try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: direct.path)
    defer { try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: direct.path) }
    check("已打开路径拒读时，不用仅出现在目录的同线程记录替代", try hidden([direct]))
    try write(other, task("old", 90), modified: 100)
    let pair = [direct, other]
    check("拒读期间旧轮次的修改时间更晚也不获得任务或终端入口", try hidden(pair) && hidden(pair))
    try write(other, task("old", 100), modified: -100)
    check("不能凭同秒异轮次替代拒读中的已知轮次", try hidden(pair))
    try write(other, task("A", 101), modified: -100)
    check("不能凭同轮次异起点替代拒读中的已知轮次", try hidden(pair))
    try write(other, task("A", 100), modified: -100)
    check("持锁者打开了同轮同起点的另一分段时仍可核验任务",
          try poll(pair)?.turn?.id == "A" && cache.transcriptURL(for: "abc") == other)
    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: direct.path)
    _ = try poll([direct])
    let third = direct.deletingLastPathComponent().appendingPathComponent("rollout-abc_third.jsonl")
    let triple = [direct, other, third]
    try write(third, "{\n", modified: 200)
    try write(other, task("old", 90), modified: 100)
    check("第三条优先路径损坏时，不能用旧段遮住已核实的健康原路径", try poll(triple)?.turn?.id == "A")
    try write(direct, "{\n")
    try write(third, task("old", 90), modified: 200)
    try write(other, task("B", 101), modified: -100)
    check("原路径首行损坏时，跳过修改时间更晚的旧段，持续采用可信后继",
          try poll(triple)?.turn?.id == "B" && poll(triple)?.turn?.id == "B")
    let finish = #"{"type":"event_msg","payload":{"type":"task_complete","turn_id":"B"}}"# + "\n"
    try write(third, task("B", 101), modified: -200)
    try append(Data(finish.utf8), to: other)
    check("交接后的当前分段完成时，其他同轮旧副本不得重新发布任务",
          try poll(triple)?.turn == nil && cache.transcriptURL(for: "abc") == other && poll(triple)?.turn == nil)
    try write(other, header("abc"))
    try write(direct, task("A", 100), modified: -100)
    check("读到同线程完整首行但暂无轮次，不穿透到旧分段",
          try poll(pair)?.turn == nil && cache.transcriptURL(for: "abc") == other)
    let done = #"{"type":"event_msg","payload":{"type":"task_complete","turn_id":"A"}}"# + "\n"
    try write(direct, task("A", 100) + done)
    try write(other, task("A", 100), modified: -100)
    let ended = try poll(pair)
    try write(direct, "{")
    check("已结束的可信分段首行随后不完整，其他分段不能复活已结束的轮次",
          try ended?.meta.id == "abc" && ended?.turn == nil && hidden(pair) && hidden(pair))
    try write(direct, task("B", 101))
    _ = try poll([direct])
    check("原路径已撤出时，唯一的健康直连不受历史起点限制", try poll([other])?.turn?.id == "A")
    try write(direct, task("stray", 200, id: "different"))
    check("已打开路径首行明确为其他线程时仍可通过目录找到任务", try poll([direct])?.turn?.id == "A")
    check("只有锁没有直接路径时，仍可通过目录找到任务", try poll([])?.turn?.id == "A")
    try write(direct, task("B", 101))
    try write(other, task("A", 100), modified: 100)
    check("两条健康的直接路径仍按修改时间排序", try poll(pair)?.turn?.id == "A")
    try fm.removeItem(at: direct)
    check("持锁者报告的唯一路径已删除时，不把旧目录分段发布成任务", try hidden([direct]))

    cache = CodexSessions(home: home)
    try write(direct, "{")
    check("冷启动直接路径只有半行时，不降级到同名旧目录分段", try hidden([direct]))
    let newest = other.deletingLastPathComponent().appendingPathComponent("rollout-abc_new.jsonl")
    try write(newest, "{\n", modified: 200)
    check("目录检索中优先分段损坏时，不把更旧分段当作当前轮次", try hidden([]))
    try write(newest, task("stray", 200, id: "different"), modified: 200)
    check("目录优先分段确认属于其他线程时，可以继续检索", try poll([])?.turn?.id == "A")

    // The previous path breaks. The two other direct paths disagree about whether
    // a turn is over. The higher priority, verified idle file wins on every poll.
    func prefersIdle(_ idle: String, over active: String, modified: TimeInterval = 100,
                     afterHandoff: Bool = false) throws -> Bool {
        cache = CodexSessions(home: home)
        try write(direct, task("A", 100))
        guard try poll([direct])?.turn?.id == "A" else { return false }
        try write(direct, "{\n")
        try write(other, active, modified: -200)
        if afterHandoff {
            guard try poll(pair)?.turn?.id == "B" else { return false }
        }
        try write(third, idle, modified: modified)
        for _ in 0..<3 {
            guard let state = try poll(triple), state.turn == nil, cache.transcriptURL(for: "abc") == third else { return false }
        }
        return true
    }
    let a = task("A", 100), b = task("B", 101)
    check("原路径损坏时，优先分段已结束的同轮不从旧副本复活", try prefersIdle(a + done, over: a))
    check("原路径损坏时，同线程优先分段仅有完整首行也不穿透", try prefersIdle(header("abc"), over: a))
    check("更晚轮次也不能用未结束副本覆盖优先分段的结束记录", try prefersIdle(b + finish, over: b))
    check("损坏路径排在最前时，随后核实的同线程已结束分段仍生效", try prefersIdle(a + done, over: a, modified: -100))
    check("接替路径仍显示活动时，优先分段的同轮结束仍生效", try prefersIdle(b + finish, over: b, afterHandoff: true))

    cache = CodexSessions(home: home)
    try write(other, a)
    _ = try poll([other])
    try write(other, "{\n")
    try write(newest, a, modified: -200)
    let idleFile = other.deletingLastPathComponent().appendingPathComponent("rollout-abc_idle.jsonl")
    try write(idleFile, a + done, modified: 100)
    check("仅有目录候选时，优先分段的空闲状态也应保留",
          try poll([])?.turn == nil && cache.transcriptURL(for: "abc") == idleFile)

    // The user confirms after one poll but before the next. Exercise only the read-only
    // turn check with synthetic owners, never the real process or control paths.
    cache = CodexSessions(home: home)
    try write(direct, a)
    guard let state = try poll([direct]) else { throw FixtureError.invalid("缺少待确认轮次") }
    func selected(exec: Bool) throws -> TaskRow {
        let owner = LockOwner(pid: 42, executable: "codex", isExec: exec)
        var summary = TaskSummary()
        guard let row = summary.collect(states: ["abc": state], owners: ["abc": owner],
                                        daemon: .unused, titles: [:], now: 120).tasks.first else {
            throw FixtureError.invalid("缺少待确认任务")
        }
        return row
    }
    let terminal = try selected(exec: false), exec = try selected(exec: true)
    func confirms(_ row: TaskRow, _ paths: [URL] = [direct]) -> Bool {
        cache.confirmsTurn(row, open: paths, now: now)
    }
    let initialBytes = cache.bytesRead
    let progress = #"{"type":"event_msg","payload":{"type":"user_message","message":"新标题"}}"# + "\n"
    try append(Data(progress.utf8), to: direct)
    check("两次采集之间同一轮次新增活动仍能确认", confirms(terminal) && confirms(exec))
    let duplicate = startLine("A", 111) + finish
    try append(Data(duplicate.utf8), to: direct)
    check("同轮重复开始和旧轮迟到结束不撤销确认", confirms(terminal) && confirms(exec))
    check("确认副本不推进正常采集或排空其他线程，下次仍只读增量", try cache.bytesRead == initialBytes
          && cache.readerIDs == ["abc", "peer"] && poll([direct])?.turn?.startedAt == 100
          && cache.bytesRead == initialBytes + UInt64((progress + duplicate).utf8.count) && confirms(terminal))
    try write(other, b, modified: 200)
    check("持锁者切到不同分段，旧记录仍存在也不能继续确认", !confirms(terminal, [other]) && confirms(terminal))
    try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: direct.path)
    check("当前分段拒读时不能用旧快照确认", !confirms(terminal))
    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: direct.path)
    try write(direct, a)
    _ = try poll([direct])
    try append(Data(done.utf8.dropLast(2)), to: direct)
    check("末行尚未写完时暂缓确认", !confirms(terminal))
    _ = try poll([direct])
    try append(Data(done.utf8.suffix(2)), to: direct)
    check("末行补全后原轮次已结束，即使持锁也拒绝确认", !confirms(terminal) && !confirms(exec))
    try append(Data(startLine("A", 100).utf8), to: direct)
    check("结束后复用同一编号和时间也不继承旧确认", !confirms(terminal))
    try append(Data(startLine("B", 111).utf8), to: direct)
    check("切换到新轮次后拒绝旧确认，采集仍能读到新轮次",
          try !confirms(terminal) && !confirms(exec) && poll([direct])?.turn?.id == "B")
    try write(direct, a)
    _ = try poll([direct])
    try fm.moveItem(at: direct, to: direct.appendingPathExtension("moved"))
    check("当前记录消失时不沿用之前的确认", !confirms(terminal))
}
