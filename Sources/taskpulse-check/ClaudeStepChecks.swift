import Foundation
import TaskPulseCore

// 007: the in-memory step buffer of the current Claude turn, driven through ClaudeTranscriptReader.
// Fixtures/claude-steps.jsonl is copied under a scratch TASKPULSE_CLAUDE_HOME; records are appended there.
private let session = "c1aude00-0000-4000-8000-0000000000a7"

func checkClaudeSteps(_ dir: URL) throws {
    let fm = FileManager.default
    let saved = ProcessInfo.processInfo.environment["TASKPULSE_CLAUDE_HOME"]
    setenv("TASKPULSE_CLAUDE_HOME", dir.appendingPathComponent("steps-claude").path, 1)
    defer { if let saved { setenv("TASKPULSE_CLAUDE_HOME", saved, 1) } else { unsetenv("TASKPULSE_CLAUDE_HOME") } }
    guard let home = ProcessInfo.processInfo.environment["TASKPULSE_CLAUDE_HOME"] else {
        throw FixtureError.invalid("TASKPULSE_CLAUDE_HOME")
    }
    let project = URL(fileURLWithPath: home).appendingPathComponent("projects")
        .appendingPathComponent(ClaudeSessionRecord.projectDirectoryName("/示例/花园"))
    try fm.createDirectory(at: project, withIntermediateDirectories: true)
    let url = project.appendingPathComponent("\(session).jsonl")
    try fm.copyItem(at: fixtures.appendingPathComponent("claude-steps.jsonl"), to: url)
    // The fixture's last record has no timestamp; its step takes the file modification time.
    let base = try Date("2026-11-26T00:00:00Z", strategy: .iso8601).timeIntervalSince1970
    try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: base + 9)], ofItemAtPath: url.path)

    var reader = ClaudeTranscriptReader()
    func steps() -> [Step] { reader.transcript.turn?.steps ?? [] }
    func add(_ records: [[String: Any]]) throws {
        var data = Data()
        for record in records {
            data.append(try JSONSerialization.data(withJSONObject: record))
            data.append(10)
        }
        try append(data, to: url)
        try reader.update(from: url)
    }
    func stamp(_ time: Double) -> String {
        Date.ISO8601FormatStyle(includingFractionalSeconds: true).format(Date(timeIntervalSince1970: base + time))
    }
    func message(_ role: String, at time: Double, _ content: Any) -> [String: Any] {
        ["type": role, "timestamp": stamp(time), "isSidechain": false, "message": ["role": role, "content": content]]
    }
    func say(_ text: String, at time: Double) -> [String: Any] {
        message("assistant", at: time, [["type": "text", "text": text]])
    }
    func tool(_ id: String, _ name: String, _ input: [String: Any], at time: Double) -> [String: Any] {
        message("assistant", at: time, [["type": "tool_use", "id": id, "name": name, "input": input]])
    }
    func result(_ id: String, _ content: Any, at time: Double) -> [String: Any] {
        message("user", at: time, [["type": "tool_result", "tool_use_id": id, "content": content]])
    }
    func prompt(_ text: String, turn: Int, at time: Double) -> [String: Any] {
        var object = message("user", at: time, text)
        object["turnPosition"] = ["promptIndex": 1, "turnIndex": turn]
        object["origin"] = ["kind": "human"]
        object["promptSource"] = "typed"
        return object
    }
    func row(now: Double) -> TaskRow? {
        let record = ClaudeSessionRecord(pid: 4343, sessionId: session, cwd: "/示例/花园", startedAt: base * 1000,
                                         procStart: nil, status: "busy")
        var summary = ClaudeSummary()
        return summary.collect([ClaudeSession(record: record, alive: true, transcript: reader.transcript)],
                               now: base + now).tasks.first
    }

    // Normal path: the fixture holds one turn with all five kinds.
    try reader.update(from: url)
    let fixture = steps()
    check("Claude 步骤按发生先后排列，每条带记录时间",
          fixture.map { $0.at - base } == [2, 3, 4, 5, 6, 8, 9])
    check("Claude 步骤覆盖工具调用、命令、修改的文件、过程说明、结果摘要五类",
          fixture.map(\.kind) == [.commentary, .command, .result, .fileChange, .result, .toolCall, .fileChange]
          && Set(fixture.map(\.kind)) == Set(StepKind.allCases))
    check("Claude 命令记命令行，修改文件只记文件名，其他工具记工具名，过程说明并成一行",
          fixture.map(\.text) == ["先查看花期记录。 然后修改页面。", "make check", "PASS 花期记录可读", "花园.swift",
                                  "The file /示例/花园/Sources/花园.swift has been updated.", "Grep", "花期.md"])
    check("Claude 结果摘要只取第一行，块列表形式的结果也能读出",
          fixture.count == 7 && !fixture[2].text.contains("第二行") && fixture[4].text.hasPrefix("The file"))
    check("Claude 记录缺少 timestamp 时步骤时间取文件修改时间", fixture.last?.at == base + 9)
    check("Claude 侧链记录不进入步骤", !fixture.contains { $0.text.contains("rm -rf") })
    check("Claude 接入步骤后活动文字与轮次不变", row(now: 8)?.activity == "正在修改文件：花期.md"
          && row(now: 8)?.turnId == "1/1" && row(now: 8)?.startedAt == base + 1)
    let snapshot = Snapshot(tasks: [row(now: 8)].compactMap { $0 }, interrupted: [], sessionsReadable: true,
                            daemon: "未使用", collectMs: 1)
    let encoded = String(decoding: try JSONEncoder().encode(snapshot), as: UTF8.self)
    check("Claude 步骤不进入快照 JSON：Claude 行固定输出空的 steps", !encoded.contains("PASS") && !encoded.contains("Grep")
          && encoded.contains("\"steps\":[]") && encoded.components(separatedBy: "\"steps\"").count == 2)

    // A returned tool keeps its step; the activity moves on.
    try add([result("toolu_write", "ok", at: 10), result("toolu_grep", "a.swift:1", at: 11)])
    check("Claude 工具返回后对应步骤仍在缓冲区，活动回落到过程说明",
          Array(steps().prefix(fixture.count)) == fixture && steps().suffix(2).map(\.kind) == [.result, .result]
          && row(now: 11)?.activity == "先查看花期记录。")

    // Clipping: commands, commentary and result summaries stay within the fixed limit.
    try add([prompt("截短", turn: 2, at: 20)])
    let longCommand = "echo " + String(repeating: "花", count: 300)
    let longText = String(repeating: "整理", count: 150)
    let longOutput = String(repeating: "叶", count: 300) + "\n" + Array(repeating: "SECRET-LINE", count: 2000).joined(separator: "\n")
    try add([tool("long", "Bash", ["command": longCommand], at: 21), say(longText, at: 22),
             result("long", longOutput, at: 23)])
    let clipped = steps()
    check("Claude 超长命令、过程说明和结果摘要截到固定上限并以「…」结尾",
          clipped.map(\.kind) == [.command, .commentary, .result]
          && clipped.allSatisfy { $0.text.count == Step.textLimit && $0.text.hasSuffix("…") }
          && clipped[0].text.hasPrefix("echo 花花") && clipped[1].text.hasPrefix("整理") && clipped[2].text.hasPrefix("叶叶"))
    check("Claude 结果摘要不含完整输出", clipped.count == 3 && !clipped[2].text.contains("SECRET"))
    let exact = String(repeating: "芽", count: Step.textLimit)
    try add([tool("exact", "Bash", ["command": exact], at: 24), say(exact, at: 25)])
    check("Claude 恰好达到上限的文本原样保留，不加省略号",
          steps().suffix(2).map(\.text) == [exact, exact] && steps().suffix(2).map(\.kind) == [.command, .commentary])

    // Bad input: a result of an unexpected shape still closes the tool and records "无输出".
    try add([tool("odd", "Bash", ["command": "make app"], at: 26)])
    let running = row(now: 26)?.activity
    try add([result("odd", 42, at: 27)])
    check("Claude 结果内容格式不对时记一条「无输出」，并结束该工具",
          running == "正在执行：make app" && steps().last?.kind == .result && steps().last?.text == "无输出"
          && row(now: 27)?.activity != running)

    // Capacity: only the most recent StepBuffer.capacity steps are kept.
    let n = StepBuffer.capacity
    try add([prompt("容量", turn: 3, at: 30)] + (1...n).map { say("第 \($0) 步。", at: 30 + Double($0)) })
    let full = steps()
    check("Claude 恰好 capacity 条时全部保留", full.count == n && full.first?.text == "第 1 步。" && full.last?.text == "第 \(n) 步。")
    try add((n + 1...n + 5).map { say("第 \($0) 步。", at: 30 + Double($0)) })
    let wrapped = steps()
    check("Claude 超过 capacity 条时只保留最近 capacity 条，仍按先后排列",
          wrapped.count == n && wrapped.map(\.text) == (6...n + 5).map { "第 \($0) 步。" }
          && zip(wrapped, wrapped.dropFirst()).allSatisfy { $0.at < $1.at })

    // Turn switches.
    try add([prompt("容量", turn: 3, at: 60)])
    check("Claude 同一轮次 id 重复出现时不清空", reader.transcript.turn?.id == "1/3" && steps() == wrapped)
    try add([prompt("换一轮", turn: 4, at: 61)])
    check("Claude 轮次 id 变化时缓冲区清空", reader.transcript.turn?.id == "1/4" && steps().isEmpty)
    try add([say("新一轮开始。", at: 62)])
    check("Claude 新轮次只含本轮步骤", steps().map(\.text) == ["新一轮开始。"])
    try add([["type": "system", "subtype": "turn_duration", "timestamp": stamp(63), "durationMs": 1000,
              "pendingBackgroundAgentCount": 1, "isSidechain": false],
             say("后台子代理还在跑。", at: 64)])
    check("Claude 本轮结束时缓冲区随轮次一并清空，结束后不再追加",
          reader.transcript.turn?.ended == true && steps().isEmpty && row(now: 64)?.activity == "正在等待 1 个后台子代理")
    try add([prompt("下一轮", turn: 5, at: 70)])
    let fresh = steps()
    try add([tool("next", "Read", ["file_path": "/示例/花园/a.md"], at: 71)])
    check("Claude 本轮结束后新轮次从空缓冲区开始", fresh.isEmpty && reader.transcript.turn?.id == "1/5"
          && steps().map(\.kind) == [.toolCall] && steps().first?.text == "Read")
}
