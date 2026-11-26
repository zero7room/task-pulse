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

    // --snapshot JSON: fixtures go to temporary Codex and Claude homes that the env vars point at.
    let fm = FileManager.default
    let root = dir.appendingPathComponent("step-snapshot-\(UUID().uuidString)")
    let saved = ["TASKPULSE_CODEX_HOME", "TASKPULSE_CLAUDE_HOME"].map { ($0, ProcessInfo.processInfo.environment[$0]) }
    setenv("TASKPULSE_CODEX_HOME", root.appendingPathComponent("codex").path, 1)
    setenv("TASKPULSE_CLAUDE_HOME", root.appendingPathComponent("claude").path, 1)
    defer {
        for (key, value) in saved {
            if let value { setenv(key, value, 1) } else { unsetenv(key) }
        }
        try? fm.removeItem(at: root)
    }
    let environment = ProcessInfo.processInfo.environment
    guard let codexHome = environment["TASKPULSE_CODEX_HOME"], let claudeHome = environment["TASKPULSE_CLAUDE_HOME"] else {
        check("步骤快照检查的临时目录已设置", false)
        return
    }
    let sessions = URL(fileURLWithPath: codexHome).appendingPathComponent("sessions/2026/11/26")
    try fm.createDirectory(at: sessions, withIntermediateDirectories: true)
    let rollout = sessions.appendingPathComponent("rollout-steps.jsonl")
    try fm.copyItem(at: fixtures.appendingPathComponent("steps.jsonl"), to: rollout)
    var codex = RolloutReader()
    func addRollout(_ records: [[String: Any]]) throws {
        var data = Data()
        for record in records {
            data.append(try JSONSerialization.data(withJSONObject: record))
            data.append(10)
        }
        try append(data, to: rollout)
        try codex.update(from: rollout)
    }

    // Claude: one running session whose transcript sits under the temporary Claude home.
    let claudeID = "c1aude00-0000-4000-8000-000000000007"
    let claudeCwd = "/示例/花园"
    let project = URL(fileURLWithPath: claudeHome).appendingPathComponent("projects")
        .appendingPathComponent(ClaudeSessionRecord.projectDirectoryName(claudeCwd))
    try fm.createDirectory(at: project, withIntermediateDirectories: true)
    let transcriptURL = project.appendingPathComponent("\(claudeID).jsonl")
    let prompt: [String: Any] = ["type": "user", "timestamp": "2026-11-26T00:00:01.000Z", "isSidechain": false,
                                 "sessionId": claudeID, "origin": ["kind": "human"], "promptSource": "typed",
                                 "message": ["role": "user", "content": "巡检温室"],
                                 "turnPosition": ["promptIndex": 1, "turnIndex": 1]]
    try (JSONSerialization.data(withJSONObject: prompt) + [10]).write(to: transcriptURL)
    var transcript = ClaudeTranscriptReader()
    try transcript.update(from: transcriptURL)
    let claudeRecord = ClaudeSessionRecord(pid: 4343, sessionId: claudeID, cwd: claudeCwd, startedAt: base,
                                           procStart: nil, status: "busy", statusUpdatedAt: base + 1)

    var summary = TaskSummary()
    var claudeSummary = ClaudeSummary()
    // Same encoder settings as `TaskPulse --snapshot` (Launcher).
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    func snapshot() -> Snapshot {
        guard let state = codex.state else {
            return Snapshot(tasks: [], interrupted: [], sessionsReadable: true, daemon: "未使用", collectMs: 1)
        }
        let id = state.meta.id
        let now = state.turn?.lastEventAt ?? base
        let owner = LockOwner(pid: 110, executable: "/local/bin/codex", arguments: [])
        let codexRows = summary.collect(states: [id: state], owners: [id: owner], daemon: DaemonStatus(connected: false),
                                        titles: [:], now: now).tasks
        let claudeRows = claudeSummary.collect([ClaudeSession(record: claudeRecord, alive: true,
                                                              transcript: transcript.transcript)], now: now).tasks
        return Snapshot(tasks: codexRows + claudeRows, interrupted: [], sessionsReadable: true, daemon: "未使用", collectMs: 1)
    }
    func json(_ snapshot: Snapshot) throws -> (text: String, tasks: [[String: Any]]) {
        let data = try encoder.encode(snapshot)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return (String(decoding: data, as: UTF8.self), object?["tasks"] as? [[String: Any]] ?? [])
    }
    func row(_ tasks: [[String: Any]], _ agent: String) -> [String: Any]? { tasks.first { $0["agent"] as? String == agent } }

    // Normal path, the fixture's turn plus a long command, an output over 4 KB and enough steps to wrap.
    let commandMarker = "LONGCMD-ORIGINAL-TAIL"
    let bigCommand = "echo " + String(repeating: "花", count: 400) + commandMarker
    let outputMarker = "BIG-OUTPUT-HIDDEN-LINE"
    let bigOutput = "第一行结果\n" + Array(repeating: outputMarker + String(repeating: "x", count: 40), count: 200)
        .joined(separator: "\n")
    try addRollout([call("big", bigCommand, at: 10), output("big", bigOutput, at: 11)]
                   + (1...StepBuffer.capacity).map { comment("快照第 \($0) 步。", at: 20 + Double($0)) }
                   + [call("tail", bigCommand, at: 40), output("tail", bigOutput, at: 41)])
    let encoded = try json(snapshot())
    let codexSteps: [[String: Any]] = row(encoded.tasks, "codex")?["steps"] as? [[String: Any]] ?? []
    let times: [Double] = codexSteps.compactMap { $0["at"] as? Double }
    let texts: [String] = codexSteps.compactMap { $0["text"] as? String }
    let kinds: [StepKind] = codexSteps.compactMap { ($0["kind"] as? String).flatMap(StepKind.init(rawValue:)) }
    let ordered = zip(times, times.dropFirst()).allSatisfy { $0 < $1 }
    let expected: [String] = codex.state?.turn?.steps.map(\.text) ?? []
    check("快照 JSON 的 Codex 行带 steps，按发生先后排列，条数不超过 StepBuffer.capacity",
          codexSteps.count == StepBuffer.capacity && times.count == codexSteps.count && ordered
          && times.last == base + 41 && texts == expected)
    let onlyThreeKeys = codexSteps.allSatisfy { Set($0.keys) == ["kind", "at", "text"] }
    check("快照中每条步骤只有 kind、at、text 三个键，text 不超过 Step.textLimit 个字符",
          !codexSteps.isEmpty && onlyThreeKeys && texts.count == codexSteps.count && kinds.count == codexSteps.count
          && texts.allSatisfy { $0.count <= Step.textLimit })
    let resultShown = zip(kinds, texts).contains { $0.0 == .result && $0.1 == "第一行结果" }
    check("超过 4 KB 的工具输出全文和超长命令原文不出现在快照 JSON 中",
          bigOutput.utf8.count > 4096 && bigCommand.count > Step.textLimit
          && !encoded.text.contains(outputMarker) && !encoded.text.contains(commandMarker) && resultShown)
    let claudeSteps: [Any]? = row(encoded.tasks, "claude")?["steps"] as? [Any]
    check("快照 JSON 的 Claude 行 steps 为空数组", claudeSteps?.isEmpty == true)

    // Turn switch: the next snapshot carries only the new turn's steps, or none.
    try addRollout([start("sprout", at: 50)])
    let fresh = row(try json(snapshot()).tasks, "codex")?["steps"] as? [[String: Any]]
    try addRollout([comment("新一轮的第一步。", at: 51)])
    let next = row(try json(snapshot()).tasks, "codex")?["steps"] as? [[String: Any]]
    let nextTexts: [String] = next?.compactMap { $0["text"] as? String } ?? []
    let nextAt: Double? = next?.first?["at"] as? Double
    check("新轮次开始后，下一轮快照只含新轮次的步骤或为空数组",
          fresh?.isEmpty == true && nextTexts == ["新一轮的第一步。"] && nextAt == base + 51)

    // LAN: WireSnapshot encoded the way LANServer answers /v1/snapshot carries no steps.
    // The command and its result exist only as steps; the row's activity falls back to the commentary.
    try addRollout([call("wire", "make wire-only-step", at: 52), output("wire", "WIRE-ONLY-RESULT\n", at: 53)])
    let source = snapshot()
    let local = try json(source).text
    let wire = WireSnapshot(source, macName: "工作室", serverTime: base + 60, home: "/Users/me")
    let body = String(decoding: HTTPResponse.json(200, wire).body, as: UTF8.self)
    check("按 LANServer 的方式编码 WireSnapshot，结果中不含 steps 键和步骤文字",
          local.contains("wire-only-step") && local.contains("WIRE-ONLY-RESULT") && body.contains("\"tasks\"")
          && !body.contains("\"steps\"") && !body.contains("wire-only-step") && !body.contains("WIRE-ONLY-RESULT"))
}
