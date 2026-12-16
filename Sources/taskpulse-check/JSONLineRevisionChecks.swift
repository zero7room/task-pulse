import Darwin
import Foundation
import TaskPulseCore

/// Equal-size overwrites keep the descriptor identity. Restoring mtime leaves only ctime as evidence.
func checkJSONLineRevisions(_ scratch: URL) throws {
    let fm = FileManager.default
    let home = scratch.appendingPathComponent("jsonl-revisions")
    let sessions = home.appendingPathComponent("sessions")
    try fm.createDirectory(at: sessions, withIntermediateDirectories: true)
    let date = Date(timeIntervalSince1970: 1_700_000_000)
    func line(_ text: String) -> Data { Data(text.utf8) + [10] }
    func seed(_ url: URL, _ data: Data) throws {
        try data.write(to: url, options: .atomic)
        try fm.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }
    func overwrite(_ url: URL, _ data: Data) throws {
        var before = stat(), after = stat()
        guard stat(url.path, &before) == 0, before.st_size == data.count else {
            throw FixtureError.invalid("改写前后应当等长")
        }
        let file = try FileHandle(forWritingTo: url)
        try file.write(contentsOf: data)
        try file.close()
        try fm.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        guard stat(url.path, &after) == 0, before.st_ino == after.st_ino, before.st_dev == after.st_dev,
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
              before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec else {
            throw FixtureError.invalid("等长改写必须保留文件身份和修改时间")
        }
    }
    func rollout(_ turn: String, id: String = "abc", child: Bool = false, done: Bool = false) -> Data {
        let source = child ? "\"subagent\"" : "\"user\"    "
        let event = done ? "task_complete" : "task_pending_"
        return line(#"{"type":"session_meta","payload":{"id":"\#(id)","cwd":"/demo","thread_source":\#(source)}}"#)
            + line(#"{"type":"event_msg","payload":{"type":"task_started","turn_id":"\#(turn)","started_at":100}}"#)
            + line(#"{"type":"event_msg","payload":{"type":"user_message","message":"\#(turn)"}}"#)
            + line(#"{"type":"event_msg","payload":{"type":"\#(event)","turn_id":"\#(turn)"}}"#)
    }
    let file = sessions.appendingPathComponent("rollout-abc.jsonl")
    var codex = CodexSessions(home: home)
    var console = SessionConsoleTail()
    func poll(_ held: Bool = true, children: Bool = true) throws -> String? {
        let states = try codex.poll(open: held ? ["abc": [file]] : [:], now: date, includingSubagents: children)
        return states["abc"]?.turn?.id
    }
    try seed(file, rollout("T1"))
    let first = try poll()
    try console.update(file, agent: .codex)
    try overwrite(file, rollout("T2"))
    try console.update(file, agent: .codex)
    check("Codex 等长改写并还原修改时间后，缓存与终端同时切换轮次",
          try first == "T1" && poll() == "T2" && console.lines.map(\.text) == ["T2"])
    try overwrite(file, rollout("T2", done: true))
    let ended = try poll()
    try overwrite(file, rollout("T3"))
    check("等长改写结束本轮与重新开始均生效", try ended == nil && poll() == "T3")
    try overwrite(file, rollout("T3", id: "xyz"))
    check("等长替换首行后不再把另一会话归给原持锁线程", try poll() == nil && codex.readerCount == 0)
    try overwrite(file, rollout("T4", child: true))
    let skipped = try poll(children: false)
    try overwrite(file, rollout("T5"))
    check("延迟读取的子代理等长改成主会话后能重新识别首行", try skipped == nil && poll(children: false) == "T5")
    let beforeLoss = codex.bytesRead
    try overwrite(file, rollout("T6"))
    let lost = try poll(false)
    let noReplay = codex.bytesRead == beforeLoss
    try append(line(#"{"type":"event_msg","payload":{"type":"task_complete","turn_id":"T6"}}"#), to: file)
    check("失锁时不回扫，重获锁前文件继续增长仍按改写后的轮次判定结束",
          try lost == "T5" && noReplay && poll() == nil && codex.readerCount == 1)

    let index = home.appendingPathComponent("session_index.jsonl")
    let transcript = home.appendingPathComponent("claude.jsonl")
    func prompt(_ n: Int) -> Data {
        line(#"{"type":"user","turnPosition":{"promptIndex":1,"turnIndex":\#(n)},"message":{"content":"T\#(n)"}}"#)
    }
    func name(_ n: Int) -> Data { line(#"{"id":"id\#(n)","thread_name":"T\#(n)"}"#) }
    var names = ThreadNames(), claude = ClaudeTranscriptReader(), tail = SessionConsoleTail()
    func read() throws {
        try names.update(from: index)
        try claude.update(from: transcript)
        try tail.update(transcript, agent: .claude)
    }
    func meters() -> [UInt64] { [names.bytesRead, claude.bytesRead, tail.bytesRead] }
    try seed(index, name(1))
    try seed(transcript, prompt(1).dropLast())
    try read()
    try overwrite(index, name(2))
    try overwrite(transcript, prompt(2).dropLast())
    try read()
    check("索引等长改写清除旧名称，Claude 等长改写半行仍须等待换行",
          names.titles == ["id2": "T2"] && claude.transcript.turn == nil && tail.lines.isEmpty)
    let before = meters()
    try append(name(3), to: index)
    try append(Data([10]), to: transcript)
    try read()
    let after = meters()
    check("Claude 补齐等长改写的新半行，转录、终端和索引各自只读新增字节",
          claude.transcript.turn?.id == "1/2" && tail.lines.map(\.text) == ["T2"] && names.titles["id3"] == "T3"
          && zip(after, before).map(-) == [UInt64(name(3).count), 1, 1])
    try read()
    check("改写后追加的下一轮静置读取量为零", meters() == after)

    try fm.setAttributes([.modificationDate: date], ofItemAtPath: transcript.path)
    try read()
    try overwrite(transcript, prompt(3))
    try read()
    var cold = ClaudeTranscriptReader()
    try cold.update(from: transcript)
    check("Claude 完整转录等长改写时，缓存轮次、标题和终端与冷读一致",
          claude.transcript == cold.transcript && claude.transcript.turn?.id == "1/3"
          && claude.transcript.turn?.promptTitle == "T3" && tail.lines.map(\.text) == ["T3"])

    let child = home.appendingPathComponent("projects/-demo/ses/subagents")
    try fm.createDirectory(at: child, withIntermediateDirectories: true)
    let metadata = child.appendingPathComponent("agent-x.meta.json")
    let log = child.appendingPathComponent("agent-x.jsonl")
    try seed(sessions.appendingPathComponent("77.json"),
             line(#"{"pid":77,"sessionId":"ses","cwd":"/demo","startedAt":100000,"status":"idle"}"#))
    func usage(_ n: Int) -> Data {
        line(#"{"type":"assistant","isSidechain":true,"message":{"usage":{"input_tokens":\#(n)}}}"#)
    }
    var children = ClaudeSessions(home: home)
    func rows() throws -> [TaskRow] {
        _ = try children.poll(now: date.timeIntervalSince1970, includingSubagents: true) { _ in 100 }
        return children.subagentRows
    }
    try seed(metadata, line(#"{"requestShape":"background","description":"A","finished":false}"#))
    try seed(log, usage(100))
    let old = try rows()
    try overwrite(metadata, line(#"{"requestShape":"background","description":"B","finished":false}"#))
    try overwrite(log, usage(200))
    let changed = try rows()
    try overwrite(metadata, line(#"{"requestShape":"background","description":"B","finished":true }"#))
    check("Claude 子代理等长改写时同步标题、用量和完成标记",
          try old.first?.title == "A" && old.first?.contextUsage?.usedTokens == 100
          && changed.first?.title == "B" && changed.first?.contextUsage?.usedTokens == 200 && rows().isEmpty)
}
