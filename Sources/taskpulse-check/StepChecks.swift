import Foundation
import TaskPulseCore
import TaskPulseKit
import TaskPulseLAN

// 007: the in-memory step buffer of the current Codex turn, driven through RolloutReader
// with Fixtures/steps.jsonl copied into the scratch directory and records appended there.
func checkSteps(_ dir: URL) throws {
    let url = dir.appendingPathComponent("step-buffer.jsonl")
    try FileManager.default.copyItem(at: fixtures.appendingPathComponent("steps.jsonl"), to: url)
    var reader = RolloutReader()
    func steps() -> [Step] { reader.state?.turn?.steps ?? [] }
    func add(_ records: [[String: Any]]) throws {
        var data = Data()
        for record in records {
            data.append(try JSONSerialization.data(withJSONObject: record))
            data.append(10)
        }
        try append(data, to: url)
        try reader.update(from: url)
    }
    // Appended records carry numeric timestamps, in seconds after the fixture's turn start.
    let base = try Date("2026-11-26T00:00:00Z", strategy: .iso8601).timeIntervalSince1970
    func record(_ kind: String, at time: Double, _ payload: [String: Any]) -> [String: Any] {
        ["timestamp": base + time, "type": kind, "payload": payload]
    }
    func comment(_ text: String, at time: Double) -> [String: Any] {
        record("event_msg", at: time, ["type": "agent_message", "phase": "commentary", "message": text])
    }
    func start(_ turn: String, at time: Double) -> [String: Any] {
        record("event_msg", at: time, ["type": "task_started", "turn_id": turn, "started_at": time])
    }
    func call(_ id: String, _ command: String, at time: Double) -> [String: Any] {
        let arguments = String(decoding: try! JSONSerialization.data(withJSONObject: ["cmd": command]), as: UTF8.self)
        return record("response_item", at: time, ["type": "function_call", "call_id": id, "name": "exec_command",
                                                  "arguments": arguments])
    }
    func output(_ id: String, _ output: Any, at time: Double) -> [String: Any] {
        record("response_item", at: time, ["type": "function_call_output", "call_id": id, "output": output])
    }
    // Evaluated at the turn's last record time so no "无新记录" suffix is appended.
    func activity() -> String? {
        guard let state = reader.state, let turn = state.turn else { return nil }
        let id = state.meta.id
        var summary = TaskSummary()
        let owner = LockOwner(pid: 109, executable: "/local/bin/codex", arguments: [])
        return summary.collect(states: [id: state], owners: [id: owner], daemon: DaemonStatus(connected: false),
                               titles: [:], now: turn.lastEventAt).tasks.first?.activity
    }

    // Normal path: the fixture holds one turn with all five kinds.
    try reader.update(from: url)
    let fixture = steps()
    check("步骤按发生先后排列，每条带记录时间戳", fixture.map { $0.at - base } == [2, 3, 4, 5, 6, 7])
    check("步骤覆盖工具调用、命令、修改的文件、过程说明、结果摘要五类",
          fixture.map(\.kind) == [.commentary, .command, .result, .fileChange, .result, .toolCall]
          && Set(fixture.map(\.kind)) == Set(StepKind.allCases))
    check("同一句过程说明以事件和消息各写一次时只记一条", fixture.filter { $0.kind == .commentary }.count == 1
          && fixture.first?.text == "先查看花期记录。")
    check("命令步骤记命令行，修改文件步骤记补丁里的路径，工具调用记工具名",
          fixture.count == 6 && fixture[1].text == "make check" && fixture[3].text == "Sources/花园.swift、docs/花期.md"
          && fixture[5].text == "view_image")
    check("结果摘要只取退出码和第一行内容，不含其余输出",
          fixture.count == 6 && fixture[2].text == "退出码 0：PASS 花期记录可读" && !fixture[2].text.contains("第二行")
          && fixture[4].text == "退出码 0：Success. Updated the following files:")

    // Call results remove the call from `calls` but not its step.
    try add([call("prune", "make lint", at: 2000)])
    let running = activity()
    try add([output("prune", "ok\n", at: 2001)])
    let afterOutput = steps()
    check("调用结果到达并从 calls 删除后，对应的命令步骤仍在缓冲区中",
          running == "正在执行：make lint" && activity() != running
          && afterOutput.suffix(2).map(\.kind) == [.command, .result] && afterOutput.suffix(2).first?.text == "make lint"
          && Array(afterOutput.prefix(fixture.count)) == fixture)

    // Clipping: commands, commentary and result summaries stay within the fixed limit.
    try add([start("clip", at: 3000)])
    let longCommand = "echo " + String(repeating: "花", count: 300)
    let longComment = String(repeating: "整理", count: 150)
    let longFirstLine = String(repeating: "叶", count: 300)
    let longOutput = longFirstLine + "\n" + Array(repeating: "SECRET-LINE", count: 2000).joined(separator: "\n")
    try add([call("long", longCommand, at: 3001), comment(longComment, at: 3002), output("long", longOutput, at: 3003)])
    let clipped = steps()
    check("命令、过程说明和结果摘要都截到固定字符上限并以「…」结尾",
          clipped.map(\.kind) == [.command, .commentary, .result]
          && clipped.allSatisfy { $0.text.count <= Step.textLimit && $0.text.hasSuffix("…") }
          && clipped[0].text.hasPrefix("echo 花花") && clipped[2].text.hasPrefix("叶叶"))
    check("结果摘要不含完整输出", clipped.count == 3 && !clipped[2].text.contains("SECRET") && clipped[2].text.count < longOutput.count)
    let exact = String(repeating: "芽", count: Step.textLimit)
    try add([call("exact", exact, at: 3004)])
    check("恰好达到上限的文本原样保留，不加省略号", steps().last?.text == exact)

    // Bad input: an output of an unexpected shape still closes the call and records an empty summary.
    try add([call("odd", "make app", at: 3005)])
    try add([output("odd", 42, at: 3006)])
    check("结果字段格式不对时仍记一条结果步骤，写「无输出」，并结束该调用",
          steps().last?.kind == .result && steps().last?.text == "无输出" && activity() != "正在执行：make app")

    // Capacity: N is a constant no larger than 20; the oldest step goes first.
    check("步骤缓冲区容量是不超过 20 的常量", StepBuffer.capacity > 0 && StepBuffer.capacity <= 20)
    let n = StepBuffer.capacity
    try add([start("full", at: 4000)] + (1...n).map { comment("第 \($0) 步。", at: 4000 + Double($0)) })
    let full = steps()
    check("恰好 N 条时全部保留", full.count == n && full.first?.text == "第 1 步。" && full.last?.text == "第 \(n) 步。")
    try add((n + 1...n + 8).map { comment("第 \($0) 步。", at: 4000 + Double($0)) })
    let wrapped = steps()
    check("超过 N 条时只保留最近 N 条，仍按先后排列",
          wrapped.count == n && wrapped.map(\.text) == (9...n + 8).map { "第 \($0) 步。" }
          && zip(wrapped, wrapped.dropFirst()).allSatisfy { $0.at < $1.at })

    // Turn switches.
    try add([start("full", at: 5000)])
    check("同一 id 的 task_started 重复出现时不清空", steps() == wrapped)
    try add([start("frost", at: 5001)])
    let switched = reader.state?.turn
    check("task_started 的 id 变化时缓冲区清空", switched?.id == "frost" && switched?.steps.isEmpty == true)
    try add([comment("新一轮开始。", at: 5002)])
    check("新轮次只含本轮步骤", steps().map(\.text) == ["新一轮开始。"])
    try add([record("event_msg", at: 5003, ["type": "task_complete", "turn_id": "frost"])])
    check("本轮结束时缓冲区随轮次一并清空", reader.state?.turn == nil && steps().isEmpty)
    try add([start("thaw", at: 5004)])
    check("结束后再开新轮次从空缓冲区开始", reader.state?.turn?.id == "thaw" && steps().isEmpty)

    // Snapshot: one collection round over a scratch Codex home (TASKPULSE_CODEX_HOME points there,
    // never at the real one), encoded the way `TaskPulse --snapshot` does. Everything below is a
    // fixed number of synchronous file reads: no polling, waiting, processes or network.
    let fm = FileManager.default
    let root = dir.appendingPathComponent("step-snapshot-\(UUID().uuidString)")
    let savedHome = ProcessInfo.processInfo.environment["TASKPULSE_CODEX_HOME"]
    setenv("TASKPULSE_CODEX_HOME", root.appendingPathComponent("codex").path, 1)
    defer {
        if let savedHome { setenv("TASKPULSE_CODEX_HOME", savedHome, 1) } else { unsetenv("TASKPULSE_CODEX_HOME") }
        try? fm.removeItem(at: root)
    }
    guard let homePath = ProcessInfo.processInfo.environment["TASKPULSE_CODEX_HOME"] else {
        throw FixtureError.invalid("TASKPULSE_CODEX_HOME")
    }
    let codexHome = URL(fileURLWithPath: homePath)
    let day = codexHome.appendingPathComponent("sessions/2026/11/26")
    try fm.createDirectory(at: day, withIntermediateDirectories: true)
    let threadID = "dddddddd-0000-4000-8000-000000000004"
    let rollout = day.appendingPathComponent("rollout-2026-11-26T00-00-00-\(threadID).jsonl")
    try fm.copyItem(at: fixtures.appendingPathComponent("steps.jsonl"), to: rollout)
    func write(_ records: [[String: Any]]) throws {
        var data = Data()
        for record in records {
            data.append(try JSONSerialization.data(withJSONObject: record))
            data.append(10)
        }
        try append(data, to: rollout)
    }
    // A long command and a tool output over 4 KB (about 12 KB, built once) whose tails must never
    // reach the JSON, then enough commentary to push the fixture's own steps out of the buffer.
    let hiddenCommand = "echo " + String(repeating: "花", count: 200) + " COMMAND-TAIL-MARKER"
    let hiddenOutput = "Process exited with code 0\n花期输出第一行\n"
        + Array(repeating: "OUTPUT-BODY-MARKER 花期明细", count: 400).joined(separator: "\n")
    try write([call("flood", hiddenCommand, at: 10), output("flood", hiddenOutput, at: 11)]
              + (1...10).map { comment("核对第 \($0) 批花期。", at: 11 + Double($0)) })

    let owner = LockOwner(pid: 110, executable: "/local/bin/codex", arguments: [], openRollouts: [rollout])
    var sessions = CodexSessions(home: codexHome)
    var summary = TaskSummary()
    // Claude rows come from the existing initializer and never carry a steps field.
    let claudeRow = sampleSnapshot().tasks[0]
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    func collect() throws -> (snapshot: Snapshot, json: String, rows: [[String: Any]]) {
        let now = base + 100
        let states = try sessions.poll(open: [threadID: [rollout]], now: Date(timeIntervalSince1970: now))
        let list = summary.collect(states: states, owners: [threadID: owner], daemon: .unused,
                                   titles: sessions.titles, now: now)
        let snapshot = Snapshot(tasks: list.tasks + [claudeRow], interrupted: list.interrupted, sessionsReadable: true,
                                daemon: DaemonStatus.unused.label, collectMs: 0)
        let data = try encoder.encode(snapshot)
        let rows = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["tasks"] as? [[String: Any]] ?? []
        return (snapshot, String(decoding: data, as: UTF8.self), rows)
    }
    func codexSteps(_ rows: [[String: Any]]) -> [[String: Any]]? {
        rows.first(where: { $0["threadId"] as? String == threadID })?["steps"] as? [[String: Any]]
    }

    let round = try collect()
    let stepJSON = codexSteps(round.rows) ?? []
    let times = stepJSON.compactMap { $0["at"] as? Double }
    let memory = round.snapshot.tasks.first(where: { $0.threadId == threadID })?.steps ?? []
    check("快照 JSON 中 Codex 任务的 steps 按发生先后排列，条数不超过缓冲区容量",
          stepJSON.count == StepBuffer.capacity && times.count == stepJSON.count
          && zip(times, times.dropFirst()).allSatisfy { $0 < $1 }
          && stepJSON.compactMap { $0["text"] as? String } == memory.map(\.text)
          && stepJSON.last?["text"] as? String == "核对第 10 批花期。")
    check("快照 JSON 中每条步骤只有 kind、at、text 三个键，文本不超过字符上限",
          !stepJSON.isEmpty && stepJSON.allSatisfy { step in
              Set(step.keys) == ["kind", "at", "text"] && StepKind(rawValue: step["kind"] as? String ?? "") != nil
                  && ((step["text"] as? String)?.count ?? Int.max) <= Step.textLimit
          })
    check("超过 4 KB 的工具输出全文和超长命令原文不出现在快照 JSON 中",
          hiddenOutput.utf8.count > 4096 && memory.first?.kind == .command && memory.first?.text.hasPrefix("echo 花") == true
          && memory.dropFirst().first?.text == "退出码 0：花期输出第一行"
          && !round.json.contains("OUTPUT-BODY-MARKER") && !round.json.contains("COMMAND-TAIL-MARKER"))
    let claudeJSON = round.rows.first(where: { $0["agent"] as? String == "claude" })
    check("Claude 任务行在快照 JSON 中不带 steps 键", claudeRow.agent == .claude && claudeRow.steps == nil
          && claudeJSON != nil && claudeJSON?["steps"] == nil)

    // The LAN wire model is mapped field by field and must not pick steps up.
    let wire = WireSnapshot(round.snapshot, macName: "工作室", serverTime: base + 100, home: "/Users/me")
    let wireData = try HTTPResponse.encoder.encode(wire)
    let wireText = String(decoding: wireData, as: UTF8.self)
    let wireRows = (try JSONSerialization.jsonObject(with: wireData) as? [String: Any])?["tasks"] as? [[String: Any]] ?? []
    let activity = round.snapshot.tasks.first(where: { $0.threadId == threadID })?.activity ?? ""
    check("按局域网服务的方式编码快照时不含 steps 键和步骤文字",
          wireRows.count == 2 && wireRows.allSatisfy { $0["steps"] == nil } && !wireText.contains("\"steps\"")
          && memory.count == StepBuffer.capacity
          && memory.filter { !activity.contains($0.text) }.allSatisfy { !wireText.contains($0.text) })

    // A new turn: the next snapshot holds only that turn's steps.
    try write([start("sprout", at: 30)])
    let fresh = try collect()
    try write([comment("新一轮先看花苗。", at: 31)])
    let next = try collect()
    check("新轮次开始后，下一轮快照的 steps 为空数组或只含新轮次的步骤",
          fresh.snapshot.tasks.first(where: { $0.threadId == threadID })?.turnId == "sprout"
          && codexSteps(fresh.rows)?.isEmpty == true
          && codexSteps(next.rows)?.compactMap { $0["text"] as? String } == ["新一轮先看花苗。"])
}
