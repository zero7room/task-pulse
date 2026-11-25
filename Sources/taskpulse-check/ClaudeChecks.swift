import Foundation
import TaskPulseCore

// 003: Claude Code sessions. All records are synthetic; none are copied from a real transcript.
private let session = "c1aude00-0000-4000-8000-000000000001"

private func line(_ object: [String: Any]) throws -> Data {
    var data = try JSONSerialization.data(withJSONObject: object)
    data.append(10)
    return data
}

private func stamp(_ seconds: Double) -> String {
    let format = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    return format.format(Date(timeIntervalSince1970: seconds))
}

private func prompt(_ text: Any, at time: Double, turn: Int, origin: String? = "human", meta: Bool = false) throws -> Data {
    var object: [String: Any] = ["type": "user", "timestamp": stamp(time), "isSidechain": false, "sessionId": session,
                                 "message": ["role": "user", "content": text],
                                 "turnPosition": ["promptIndex": 1, "turnIndex": turn]]
    if let origin { object["origin"] = ["kind": origin]; object["promptSource"] = origin == "human" ? "typed" : "system" }
    if meta { object["isMeta"] = true }
    return try line(object)
}

private func tool(_ id: String, _ name: String, _ input: [String: Any], at time: Double, sidechain: Bool = false) throws -> Data {
    try line(["type": "assistant", "timestamp": stamp(time), "isSidechain": sidechain,
              "message": ["role": "assistant", "content": [["type": "tool_use", "id": id, "name": name, "input": input]]]])
}

private func result(_ id: String, at time: Double) throws -> Data {
    try line(["type": "user", "timestamp": stamp(time), "isSidechain": false,
              "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": id, "content": "ok"]]]])
}

private func say(_ text: String, at time: Double) throws -> Data {
    try line(["type": "assistant", "timestamp": stamp(time), "isSidechain": false,
              "message": ["role": "assistant", "content": [["type": "thinking", "thinking": "…"], ["type": "text", "text": text]]]])
}

private func turnEnd(at time: Double, agents: Int = 0) throws -> Data {
    try line(["type": "system", "subtype": "turn_duration", "timestamp": stamp(time), "durationMs": 1000,
              "pendingBackgroundAgentCount": agents, "isSidechain": false])
}

private func record(_ status: String?, waitingFor: String? = nil, pid: Int32 = 4242, id: String = session,
                    entrypoint: String = "cli", kind: String = "interactive", name: String? = nil,
                    nameSource: String? = "derived", spare: Bool? = nil, procStart: String? = "Sun Nov 22 00:39:16 2026")
    -> ClaudeSessionRecord {
    ClaudeSessionRecord(pid: pid, sessionId: id, cwd: "/示例/花园 x", startedAt: 1_000_000, procStart: procStart,
                        kind: kind, entrypoint: entrypoint, name: name ?? "garden-1", nameSource: nameSource,
                        status: status, waitingFor: waitingFor, statusUpdatedAt: 1_000_500, spare: spare)
}

func checkClaude(_ dir: URL) throws {
    let url = dir.appendingPathComponent("\(session).jsonl")
    var reader = ClaudeTranscriptReader()
    func write(_ parts: [Data]) throws { try parts.reduce(Data(), +).write(to: url) }
    func add(_ parts: [Data]) throws { try append(parts.reduce(Data(), +), to: url); try reader.update(from: url) }
    func rows(_ records: [ClaudeSessionRecord], alive: Bool = true, now: Double = 1030, transcript: ClaudeTranscript? = nil)
        -> TaskList {
        var summary = ClaudeSummary()
        return summary.collect(records.map { ClaudeSession(record: $0, alive: alive, transcript: transcript ?? reader.transcript) },
                               now: now)
    }

    // A running turn: the latest human prompt opens it, the pending tool is the activity.
    try write([prompt("旧问题", at: 900, turn: 1), turnEnd(at: 950),
               prompt("[Image #1]\n<pasted_content id=\"x\">\n## 核对花期记录\n第二行", at: 1000, turn: 2),
               prompt("[Image: source: /tmp/a.png]", at: 1000, turn: 2, origin: nil, meta: true),
               say("先看看测试。然后修复。", at: 1001), tool("t1", "Bash", ["command": "make check"], at: 1002)])
    try reader.update(from: url)
    var list = rows([record("busy")])
    var row = list.tasks.first
    check("Claude 运行中：busy 且进程存活计一项", list.count == 1 && row?.agent == .claude && row?.pid == 4242)
    check("Claude 本轮起点取最后一个 turnPosition 的用户记录", row?.startedAt == 1000 && row?.turnId == "1/2"
          && row?.elapsedSeconds == 30)
    check("Claude 活动文字：未返回的 Bash 测试命令", row?.activity == "正在运行测试：make check")
    check("Claude 标题：派生会话名不用，去掉图片占位与包裹标签取首行", row?.title == "核对花期记录")
    check("Claude 来源与托管", row?.source == "Claude · 终端" && row?.hosting == .terminal && row?.approvalReadable == true)

    try add([result("t1", at: 1003)])
    check("Claude 工具返回后回落到最近一句说明", rows([record("busy")]).tasks.first?.activity == "先看看测试。")
    try add([tool("t2", "Edit", ["file_path": "/示例/花园/a.swift", "old_string": "x"], at: 1004)])
    check("Claude 修改文件显示文件名", rows([record("busy")]).tasks.first?.activity == "正在修改文件：a.swift")
    try add([result("t2", at: 1005), tool("t3", "Agent", ["description": "检查页面", "prompt": "…"], at: 1006),
             tool("s1", "Bash", ["command": "rm -rf build"], at: 1007, sidechain: true),
             say("子代理里的说明。", at: 1008).replacingOccurrences(of: #""isSidechain":false"#, with: #""isSidechain":true"#),
             prompt("子代理提示", at: 1009, turn: 9).replacingOccurrences(of: #""isSidechain":false"#, with: #""isSidechain":true"#)])
    list = rows([record("busy")])
    check("Claude 子代理不计数，侧链记录不改本轮与活动", list.count == 1 && list.tasks.first?.turnId == "1/2"
          && list.tasks.first?.activity == "正在运行子代理：检查页面")

    // Idle, shell (background shell only), spare and daemon records are not running tasks.
    check("Claude 空闲、仅后台 shell、未认领的 spare 和守护进程都不计数",
          rows([record("idle"), record("shell"), record("busy", spare: true), record("busy", kind: "daemon"), record(nil)]).count == 0)

    // Waiting: permission prompts are read from the presence record and sorted first.
    let other = "c1aude00-0000-4000-8000-000000000002"
    let mixed = rows([record("busy", id: other), record("waiting", waitingFor: "permission prompt")])
    check("Claude 等你确认：读 waitingFor，置顶且仍计数", mixed.count == 2 && mixed.tasks.first?.id == session
          && mixed.tasks.first?.waiting == true && mixed.tasks.first?.activity == "等你确认：工具权限")
    check("Claude 等待回答提问", rows([record("waiting", waitingFor: "input needed")]).tasks.first?.activity == "等你确认：回答提问")
    check("Claude 轮次进行中打开对话框仍算等待", rows([record("waiting", waitingFor: "dialog open")]).count == 1)

    // The main loop finished but background agents keep the session busy: one task, same start.
    try add([turnEnd(at: 1010, agents: 2)])
    row = rows([record("busy")], now: 1500).tasks.first
    check("Claude 本轮结束但后台子代理在跑：只算一项，起点不变", row?.activity == "正在等待 2 个后台子代理"
          && row?.startedAt == 1000)
    check("Claude 空闲时打开菜单（dialog open 且本轮已结束）不计数", rows([record("waiting", waitingFor: "dialog open")]).count == 0)

    // A task notification opens a new turn and restarts the clock; it is not a title.
    try add([prompt("<task-notification>完成</task-notification>", at: 1100, turn: 3, origin: "task-notification")])
    row = rows([record("busy")], now: 1130).tasks.first
    check("Claude 通知开启新一轮，从新起点计时", row?.startedAt == 1100 && row?.turnId == "1/3" && row?.elapsedSeconds == 30)
    check("Claude 非人工输入不作标题，回退到目录与短 id", row?.title == "花园 x · c1aude00")
    check("Claude 两分钟无新记录时注明", rows([record("busy")], now: 1225).tasks.first?.activity == "进行中 · 2 分钟无新记录")
    check("Claude 静默超过一小时按「小时 分钟」注明", rows([record("busy")], now: 5100).tasks.first?.activity == "进行中 · 1 小时 6 分钟无新记录")

    // Title order: custom title, user-set name, AI title, prompt.
    try add([try line(["type": "ai-title", "aiTitle": "花园巡检", "sessionId": session])])
    check("Claude 标题优先用 AI 标题", rows([record("busy")]).tasks.first?.title == "花园巡检")
    check("Claude 标题优先用用户命名的会话名", rows([record("busy", name: "我的花园", nameSource: "user")]).tasks.first?.title == "我的花园")
    try add([try line(["type": "custom-title", "customTitle": "改名后的标题", "sessionId": session])])
    check("Claude 标题最优先 /rename 的自定义标题", rows([record("busy", name: "我的花园", nameSource: "user")]).tasks.first?.title == "改名后的标题")

    // PID reuse: the recorded start time must match the live process.
    let recorded = ClaudeSessionRecord.parseProcStart("Sun Nov 22 00:39:16 2026")
    check("Claude procStart 按 UTC 解析", recorded == 1_795_307_956)
    check("Claude 单位数日期的 ps 补空格格式", ClaudeSessionRecord.parseProcStart("Mon Nov  2 01:02:03 2026") == 1_793_581_323)
    let alive = record("busy")
    check("Claude 进程起始时间一致才算同一进程", alive.isSameProcess(birth: 1_795_307_956.4)
          && !alive.isSameProcess(birth: 1_795_309_000))
    check("Claude 无 procStart 时进程须早于记录", record("busy", procStart: nil).isSameProcess(birth: 999)
          && !record("busy", procStart: nil).isSameProcess(birth: 1_000_100))
    var summary = ClaudeSummary()
    let dead = ClaudeSession(record: alive, alive: false, transcript: reader.transcript)
    let lost = summary.collect([dead], now: 2000)
    check("Claude 进程已退出（或 PID 被复用）但记录仍为 busy：不计数，进入异常中断区", lost.count == 0
          && lost.interrupted.first?.agent == .claude && lost.interrupted.first?.title == "改名后的标题")
    check("Claude 异常中断满十分钟移除", summary.collect([dead], now: 2599).interrupted.count == 1
          && summary.collect([dead], now: 2600).interrupted.isEmpty)
    check("Claude 记录消失后清除异常中断", summary.collect([], now: 2601).interrupted.isEmpty
          && summary.collect([dead], now: 2602).interrupted.first?.interruptedAt == 2602)

    // Sources by entrypoint and kind.
    let sources = [record("busy", entrypoint: "sdk-cli"), record("busy", entrypoint: "claude-desktop"),
                   record("busy", entrypoint: "claude-vscode"), record("busy", kind: "bg")]
        .map { rows([$0], transcript: ClaudeTranscript()).tasks.first?.source ?? "" }
    check("Claude 来源：print、桌面、VS Code、后台", sources == ["Claude · 终端 · print", "Claude · 桌面", "Claude · VS Code", "Claude · 后台"])
    check("Claude 读不到对话记录时起点回退到状态变化时间", rows([record("busy")], transcript: ClaudeTranscript()).tasks.first?.startedAt == 1000.5)
    check("Claude 对话目录名与 Claude Code 相同（UTF-16 单元替换）",
          ClaudeSessionRecord.projectDirectoryName("/Users/a/花园 x.y") == "-Users-a----x-y")

    // Cold start finds the last turn behind a large tail and ignores an escaped marker inside text.
    var big = try prompt("很早的一轮", at: 100, turn: 1)
    // Claude writes "type" first on these lines; JSONSerialization does not keep key order.
    big += Data(#"{"type":"ai-title","aiTitle":"早先的标题","sessionId":"x"}"#.utf8) + [10]
    big += Data(#"{"type":"ai-title","aiTitle":"温室巡检","sessionId":"x"}"#.utf8) + [10]
    big += try prompt("巡检温室", at: 200, turn: 2)
    big += try say(String(repeating: "长", count: 3 * 1024 * 1024) + " \"turnPosition\" 不是起点。", at: 201)
    big += try line(["type": "api-request-blob", "message": String(repeating: "x", count: 1024 * 1024) + "\"turnPosition\""])
    big += Data(#"{"type":"other","note":{"turnPosition":{"turnIndex":7}}}"#.utf8) + [10]
    big += try tool("t9", "Read", ["file_path": "/a/b/notes.md"], at: 202)
    try big.write(to: url)
    var cold = ClaudeTranscriptReader()
    try cold.update(from: url)
    check("Claude 冷启动从尾部回找最后一轮及其之前最近的 AI 标题，正文里的同名标记不算", cold.transcript.turn?.id == "1/2"
          && cold.transcript.turn?.startedAt == 200 && cold.transcript.turn?.promptTitle == "巡检温室"
          && cold.transcript.aiTitle == "温室巡检"
          && cold.offset > 0 && rows([record("busy")], now: 210, transcript: cold.transcript).tasks.first?.activity == "正在读取：notes.md")
    let size = UInt64(big.count)
    try append(try result("t9", at: 203) + turnEnd(at: 204), to: url)
    try cold.update(from: url)
    check("Claude 增量读取只读新增字节", cold.transcript.turn?.ended == true && cold.offset > size)

    // Snapshot and menu bar.
    let codexRow = TaskRow(threadId: "codex-1", turnId: "t", title: "Codex", hosting: .terminal, source: "终端",
                           approvalReadable: false, lastEventAt: 0, cwd: "/", activity: "进行中", waiting: false,
                           startedAt: 0, elapsedSeconds: 0)
    let claudeRows = mixed.tasks
    let both = Snapshot(tasks: claudeRows + [codexRow], interrupted: [], sessionsReadable: true, daemon: "未使用", collectMs: 1)
    check("菜单栏数字是 Codex 与 Claude 之和", MenuStatus(both).suffix == " 3" && both.count == 3)
    check("无障碍文字分列两种任务和等待", MenuStatus(both).accessibilityLabel == "运行中的任务 3 项（Codex 1 项，Claude 2 项），其中 1 项等你确认")
    check("Claude 行不触发 Codex 审批脚注", Snapshot(tasks: claudeRows, interrupted: [], sessionsReadable: true, daemon: "未使用",
                                                    collectMs: 1).approvalNotes.isEmpty
          && both.approvalNotes == ["带 -c 启动的终端任务审批无法读取"])
    let blind = Snapshot(tasks: [codexRow], interrupted: [], sessionsReadable: true, daemon: "未使用", collectMs: 1,
                         claudeReadable: false)
    check("Claude 会话目录不可读：Codex 照常计数，总数标问号并注明", MenuStatus(blind).suffix == " 1?" && blind.count == nil
          && blind.approvalNotes == ["带 -c 启动的终端任务审批无法读取", "Claude 会话状态不可读"]
          && MenuStatus(blind).accessibilityLabel.hasSuffix("Claude 会话状态不可读") && blind != both)
    let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(both)) as? [String: Any]
    let encoded = json?["tasks"] as? [[String: Any]]
    check("快照每项带 agent，Claude 行带 pid", encoded?.map { $0["agent"] as? String } == ["claude", "claude", "codex"]
          && encoded?.first?["pid"] as? Int == 4242 && json?["claudeReadable"] as? Bool == true)
}

private extension Data {
    func replacingOccurrences(of target: String, with replacement: String) -> Data {
        Data(String(decoding: self, as: UTF8.self).replacingOccurrences(of: target, with: replacement).utf8)
    }
}
