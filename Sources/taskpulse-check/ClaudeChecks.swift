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

    try checkClaudeBadInput(dir)
    try checkClaudePresenceRecovery(dir)
}

/// A changed presence file must be verified again, even after a successful poll.
private func checkClaudePresenceRecovery(_ dir: URL) throws {
    let home = dir.appendingPathComponent("claude-presence")
    let files = home.appendingPathComponent("sessions")
    let primary = files.appendingPathComponent("71.json")
    let children = home.appendingPathComponent("projects/-demo/a/subagents")
    let fm = FileManager.default
    try fm.createDirectory(at: files, withIntermediateDirectories: true)
    try fm.createDirectory(at: children, withIntermediateDirectories: true)
    try line(["requestShape": "background"]).write(to: children.appendingPathComponent("agent-x.meta.json"))
    let busy = #"{"pid":71,"sessionId":"a","cwd":"/demo","status":"busy","startedAt":100000,"statusUpdatedAt":105000}"#
    let sibling = busy.replacingOccurrences(of: "71", with: "72").replacingOccurrences(of: #""a""#, with: #""b""#)
    try Data(sibling.utf8).write(to: files.appendingPathComponent("72.json"))

    var cache = ClaudeSessions(home: home)
    var summary = ClaudeSummary()
    var tracker = NotificationTracker()
    func poll(_ birth: Double? = 100) throws -> (TaskList, [NotificationKind]) {
        let sessions = try cache.poll(now: 120, includingSubagents: true) { $0 == 71 ? birth : 100 }
        let list = summary.collect(sessions, now: 120, unverifiedIDs: cache.unverifiedIDs)
        let snapshot = Snapshot(tasks: list.tasks, interrupted: list.interrupted, sessionsReadable: true,
                                daemon: "", collectMs: 0, unverifiedClaudeIDs: cache.unverifiedIDs)
        let notes = tracker.update(snapshot, waitingEnabled: true, orphanEnabled: true,
                                   completedEnabled: true, interruptedEnabled: true)
        return (list, notes.map(\.kind))
    }
    func verified() throws -> Bool {
        let (list, notes) = try poll()
        return list.count == 2 && list.tasks.first(where: { $0.id == "a" }).map(TaskManagement.controls) == [.terminate]
            && cache.subagentRows.count == 1 && cache.unverifiedIDs.isEmpty && notes.isEmpty
    }
    func suspended(_ birth: Double? = 100) throws -> Bool {
        let (list, notes) = try poll(birth)
        return list.tasks.map(\.id) == ["b"] && list.interrupted.isEmpty && cache.subagentRows.isEmpty
            && cache.unverifiedIDs == ["a"] && cache.recordCount == 1 && notes.isEmpty
    }

    let good = Data(busy.utf8)
    try good.write(to: primary)
    check("Claude 热缓存有可操作的主会话和活动子项", try verified())
    chmod(primary.path, 0)
    let unreadable = try suspended()
    chmod(primary.path, 0o600)
    check("Claude 仅权限改变也会移除不可读会话和子项，恢复时不误发通知", try unreadable && verified())

    let invalid = #"{"pid":71,"sessionId":"a","cwd":"/demo","startedAt":null,"procStart":false,"status":"idle"}"#
    let failures = ["", "{", invalid, busy.replacingOccurrences(of: "71", with: "null")]
    check("Claude 半写或复合损坏不沿用旧行，未核实期间不推断退出或进程复用", try failures.allSatisfy {
        try Data($0.utf8).write(to: primary, options: .atomic)
        let hidden = try suspended() && suspended(nil) && suspended(150)
        try good.write(to: primary)
        return try hidden && verified()
    })

    let alternate = files.appendingPathComponent("73.json")
    try Data("{".utf8).write(to: primary)
    try Data(busy.replacingOccurrences(of: "71", with: "73").utf8).write(to: alternate)
    let replacement = try verified()
    try Data("{".utf8).write(to: alternate)
    check("Claude 同会话有可读记录时正常接管，全部损坏后保留通知基线", try replacement && suspended())
    try fm.removeItem(at: alternate)
    try good.write(to: primary)
    let recovered = try verified()
    try fm.removeItem(at: primary)
    try fm.createSymbolicLink(at: primary, withDestinationURL: home.appendingPathComponent("absent"))
    check("Claude 目录中仍有文件但目标不可读时保留通知基线", try recovered && suspended() && suspended())
    try fm.removeItem(at: primary)
    check("Claude 未核实文件实际删除只发一次完成通知",
          try poll().1 == [.completed] && cache.unverifiedIDs.isEmpty && poll().1.isEmpty)

    let date = Date(timeIntervalSince1970: 120)
    try good.write(to: primary)
    try fm.setAttributes([.modificationDate: date], ofItemAtPath: primary.path)
    let started = try verified()
    try Data(busy.replacingOccurrences(of: "busy", with: "idle").utf8).write(to: primary)
    try fm.setAttributes([.modificationDate: date], ofItemAtPath: primary.path)
    let (after, notes) = try poll()
    check("Claude 等长原地改写并还原修改时间后识别空闲", started && after.tasks.map(\.id) == ["b"] && notes == [.completed])
}

// Bad transcript input: a torn last line, non-UTF-8 lines, an oversized line and unreadable files.
// Everything lives in a scratch home that TASKPULSE_CLAUDE_HOME / TASKPULSE_CODEX_HOME point at.
private func checkClaudeBadInput(_ dir: URL) throws {
    let fm = FileManager.default
    let root = dir.appendingPathComponent("claude-bad-\(UUID().uuidString)")
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let saved = ["TASKPULSE_CODEX_HOME", "TASKPULSE_CLAUDE_HOME"].map { ($0, ProcessInfo.processInfo.environment[$0]) }
    setenv("TASKPULSE_CODEX_HOME", root.appendingPathComponent("codex").path, 1)
    setenv("TASKPULSE_CLAUDE_HOME", root.appendingPathComponent("claude").path, 1)
    defer {
        for (key, value) in saved {
            if let value { setenv(key, value, 1) } else { unsetenv(key) }
        }
    }
    func home(_ key: String) throws -> URL {
        guard let path = ProcessInfo.processInfo.environment[key] else { throw FixtureError.invalid(key) }
        return URL(fileURLWithPath: path)
    }
    let claudeHome = try home("TASKPULSE_CLAUDE_HOME")
    let project = claudeHome.appendingPathComponent("projects")
        .appendingPathComponent(ClaudeSessionRecord.projectDirectoryName("/示例/花园 x"))
    try fm.createDirectory(at: project, withIntermediateDirectories: true)
    let url = project.appendingPathComponent("\(session).jsonl")
    func busy(_ transcript: ClaudeTranscript) -> TaskList {
        var summary = ClaudeSummary()
        return summary.collect([ClaudeSession(record: record("busy"), alive: true, transcript: transcript)], now: 1030)
    }
    func cold(_ file: URL) throws -> ClaudeTranscriptReader {
        var reader = ClaudeTranscriptReader()
        try reader.update(from: file)
        return reader
    }
    let opening = try prompt("核对坏行", at: 1000, turn: 2) + say("先看看。", at: 1001)

    // 1. Torn tail: half a JSON line without a newline is held back until the rest arrives.
    try opening.write(to: url)
    var reader = try cold(url)
    let settled = reader.transcript
    let tail = try tool("t1", "Read", ["file_path": "/示例/notes.md"], at: 1002)
    let cut = tail.count / 2
    try append(tail.prefix(cut), to: url)
    var meter = reader.bytesRead
    try reader.update(from: url)
    check("Claude 转录末行写到一半（无换行、JSON 不完整）：不崩溃、不计入，只读新增的半行",
          reader.transcript == settled && reader.bytesRead - meter == UInt64(cut)
          && reader.offset == UInt64(opening.count + cut) && busy(reader.transcript).tasks.first?.activity == "先看看。")
    var torn = try cold(url)
    check("Claude 冷启动遇到末尾半行同样不计入", torn.transcript == settled)
    try append(tail.dropFirst(cut), to: url)
    meter = reader.bytesRead
    try reader.update(from: url)
    try torn.update(from: url)
    check("Claude 半行补齐换行后下一轮解析出该行，只读补上的字节",
          busy(reader.transcript).tasks.first?.activity == "正在读取：notes.md"
          && reader.bytesRead - meter == UInt64(tail.count - cut) && torn.transcript == reader.transcript)

    // 2. Non-UTF-8 lines in the middle: a prompt that would open turn 3 and a line of raw bytes.
    var broken = try prompt("坏提问", at: 1002, turn: 3)
    guard let word = broken.range(of: Data("坏提问".utf8)) else { throw FixtureError.invalid("坏提问") }
    broken.replaceSubrange(word, with: [0xFF, 0xFE, 0xC3, 0x28, 0x80])
    let garbage = Data([0xC0, 0xAF, 0xFF, 0x7B, 0x22, 0x74, 0x79, 0x70, 0x65, 0x22, 0xED, 0xA0, 0x80, 10])
    let later = try tool("t2", "Edit", ["file_path": "/示例/b.swift"], at: 1003)
    let control = root.appendingPathComponent("control.jsonl")
    try (opening + later).write(to: control)
    try (opening + broken + garbage + later).write(to: url)
    let clean = try cold(control)
    let dirty = try cold(url)
    check("Claude 冷启动跳过非 UTF-8 行：本轮与状态同去掉坏行的对照夹具",
          dirty.transcript == clean.transcript && dirty.transcript.turn?.id == "1/2"
          && busy(dirty.transcript).tasks == busy(clean.transcript).tasks
          && busy(dirty.transcript).tasks.first?.activity == "正在修改文件：b.swift")
    try opening.write(to: url, options: .atomic)
    var incremental = try cold(url)
    try append(broken + garbage + later, to: url)
    meter = incremental.bytesRead
    try incremental.update(from: url)
    check("Claude 增量读到非 UTF-8 行：跳过坏行，前后正常行照常解析，任务数与对照相同",
          incremental.transcript == clean.transcript && busy(incremental.transcript).count == busy(clean.transcript).count
          && incremental.bytesRead - meter == UInt64(broken.count + garbage.count + later.count))

    // 3. An oversized line: larger than the 128 KiB incremental chunk and the 1 MiB reverse-scan block.
    let hugeSize = 4 * 1024 * 1024
    var huge = Data(#"{"type":"progress","data":""#.utf8)
    huge.append(Data(repeating: 120, count: hugeSize))
    huge.append(Data("\"}\n".utf8))
    let after = try tool("t3", "Bash", ["command": "make check"], at: 1005)
    try opening.write(to: url, options: .atomic)
    var big = try cold(url)
    meter = big.bytesRead
    try append(huge + after, to: url)
    try big.update(from: url)
    let incrementalBytes = big.bytesRead - meter
    let incrementalLimit: UInt64 = 4 * 1024 * 1024 + 64 * 1024
    check("Claude 超大单行（4 MiB）增量轮：不崩溃，只读新增字节且不超过 4 MiB + 64 KiB，后续行照常解析",
          incrementalBytes == UInt64(huge.count + after.count) && incrementalBytes <= incrementalLimit
          && busy(big.transcript).tasks.first?.activity == "正在运行测试：make check")
    let bigCold = try cold(url)
    print("INFO Claude 超大单行冷启动：\(bigCold.bytesRead) 字节")
    check("Claude 超大单行冷启动：回找本轮读取不超过 10 MiB，后续行照常解析",
          bigCold.bytesRead <= 10 * 1024 * 1024 && bigCold.transcript == big.transcript)

    // 4. Unreadable files. Codex is polled from the same scratch home to show it is unaffected.
    let codexHome = try home("TASKPULSE_CODEX_HOME")
    let codexDay = codexHome.appendingPathComponent("sessions/2026/11/26")
    try fm.createDirectory(at: codexDay, withIntermediateDirectories: true)
    let rollout = codexDay.appendingPathComponent("rollout-bad-input.jsonl")
    try fm.copyItem(at: fixtures.appendingPathComponent("exec.jsonl"), to: rollout)
    var codex = CodexSessions(home: codexHome)
    var codexSummary = TaskSummary()
    let codexID = "bbbbbbbb-0000-4000-8000-000000000002"
    func codexRows() throws -> [TaskRow] {
        let states = try codex.poll(open: [codexID: [rollout]], now: Date(timeIntervalSince1970: 200))
        let owner = LockOwner(pid: 7, executable: "/bin/codex", arguments: ["exec"], openRollouts: [rollout])
        return codexSummary.collect(states: states, owners: [codexID: owner], daemon: .unused, titles: codex.titles,
                                    now: 200).tasks
    }

    let presence = claudeHome.appendingPathComponent("sessions")
    try fm.createDirectory(at: presence, withIntermediateDirectories: true)
    func presenceRecord(pid: Int32, id: String) throws {
        try JSONSerialization.data(withJSONObject: [
            "pid": pid, "sessionId": id, "cwd": "/示例/花园 x", "startedAt": 1_000_000, "procStart": "Sun Nov 22 00:39:16 2026",
            "kind": "interactive", "entrypoint": "cli", "status": "busy", "statusUpdatedAt": 1_000_500
        ] as [String: Any]).write(to: presence.appendingPathComponent("\(pid).json"))
    }
    try presenceRecord(pid: 4242, id: session)
    try opening.write(to: url, options: .atomic)
    // Injected kernel start times: no real process is inspected.
    func birth(_ pid: Int32) -> TimeInterval? { pid == 4242 || pid == 4343 ? 1_795_307_956 : nil }
    var claude = ClaudeSessions(home: claudeHome)
    var claudeSummary = ClaudeSummary()
    func poll() -> (rows: [TaskRow], readable: Bool) {
        // Mirrors ClaudeCollector.collect: a poll that throws marks Claude unreadable.
        guard let sessions = try? claude.poll(birth: birth) else { return ([], false) }
        return (claudeSummary.collect(sessions, now: 1030).tasks, true)
    }
    let codexBefore = try codexRows()
    let readable = poll()
    check("Claude 不可读对照：可读时本轮起点取自转录", readable.readable && readable.rows.count == 1
          && readable.rows.first?.startedAt == 1000 && codexBefore.count == 1)

    // An unreadable transcript drops its reader; the presence record keeps the existing rule.
    let locked = [url.path, project.path, presence.path]
    defer { for path in locked { chmod(path, 0o755) } }
    chmod(url.path, 0o000)
    let noTranscript = poll()
    check("Claude 转录文件不可读：不崩溃，丢弃读取器，按会话记录口径回退起点",
          access(url.path, R_OK) != 0 && noTranscript.readable && claude.transcriptCount == 0
          && noTranscript.rows.count == 1 && noTranscript.rows.first?.startedAt == 1000.5)
    chmod(url.path, 0o644)
    chmod(project.path, 0o000)
    let noProject = poll()
    check("Claude 会话目录（projects 下）不可读：不崩溃，不缓存读取器，Claude 仍可读",
          access(project.path, R_OK) != 0 && noProject.readable && claude.transcriptCount == 0 && noProject.rows.count == 1)
    chmod(project.path, 0o755)

    // A presence record that cannot be read is not a running session.
    let other = "c1aude00-0000-4000-8000-000000000003"
    try presenceRecord(pid: 4343, id: other)
    let hidden = presence.appendingPathComponent("4343.json")
    chmod(hidden.path, 0o000)
    let noRecord = poll()
    chmod(hidden.path, 0o644)
    check("Claude 会话记录文件不可读：不当成运行中，其他会话照常计数",
          noRecord.readable && noRecord.rows.map(\.threadId) == [session])
    try fm.removeItem(at: hidden)

    chmod(presence.path, 0o000)
    let blind = poll()
    let codexAfter = try codexRows()
    chmod(presence.path, 0o755)
    let snapshot = Snapshot(tasks: codexAfter + blind.rows, interrupted: [], sessionsReadable: true, daemon: "未使用",
                            collectMs: 1, claudeReadable: blind.readable)
    check("Claude sessions 目录不可读：不崩溃、标为不可读、不计 Claude 任务，Codex 计数不变",
          !blind.readable && blind.rows.isEmpty && codexAfter == codexBefore && codexAfter.count == 1
          && snapshot.count == nil && MenuStatus(snapshot).suffix == " 1?"
          && snapshot.approvalNotes.contains("Claude 会话状态不可读"))
    let recovered = poll()
    check("Claude sessions 目录恢复可读后照常计数", recovered.readable && recovered.rows.count == 1)
}

private extension Data {
    func replacingOccurrences(of target: String, with replacement: String) -> Data {
        Data(String(decoding: self, as: UTF8.self).replacingOccurrences(of: target, with: replacement).utf8)
    }
}
