import Foundation
import TaskPulseCore

func checkSubagents(_ root: URL) throws {
    func json(_ event: [String: Any]) throws -> Data { try JSONSerialization.data(withJSONObject: event) + [10] }
    let fm = FileManager.default
    let home = root.appendingPathComponent("child-check")
    let presence = home.appendingPathComponent("sessions")
    try fm.createDirectory(at: presence, withIntermediateDirectories: true)
    let stamp = Date().timeIntervalSince1970
    let birth = stamp - 10
    let cwd = "/example"
    let session = UUID().uuidString.lowercased()
    let parent = home.appendingPathComponent("projects/-example/\(session).jsonl")
    let folder = parent.deletingPathExtension().appendingPathComponent("subagents")
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    let record = try json(["pid": 10, "sessionId": session, "startedAt": birth * 1000, "cwd": cwd, "kind": "interactive", "status": "idle"])
    try record.write(to: presence.appendingPathComponent("10.json"))
    let meta = folder.appendingPathComponent("agent-a.meta.json")
    let log = folder.appendingPathComponent("agent-a.jsonl")
    let running: [String: Any] = ["description": "核对片头", "requestShape": "background"]
    let done = running.merging(["finished": true]) { _, new in new }
    try json(running).write(to: meta)
    try json(done).write(to: folder.appendingPathComponent("agent-previous.meta.json"))
    try json(["type": "assistant", "agentId": "a", "isSidechain": true, "message": [
        "content": "子任务自己的输出",
        "usage": ["input_tokens": 180, "cache_creation_input_tokens": 1_220, "cache_read_input_tokens": 9_400, "output_tokens": 300]
    ]]).write(to: log)
    let readings = home.appendingPathComponent("statusline")
    try fm.createDirectory(at: readings, withIntermediateDirectories: true)
    let reading = readings.appendingPathComponent(session + ".json")
    var claude = ClaudeSessions(home: home, contextDirectory: readings)
    func rows(_ includingSubagents: Bool = true, _ alive: Bool = true) throws -> [TaskRow] {
        _ = try claude.poll(now: stamp, includingSubagents: includingSubagents) { _ in alive ? birth : nil }
        return claude.subagentRows
    }
    check("只采集主会话时跳过 Claude 子任务", try rows(false).isEmpty)
    guard let child = try rows().first else { throw FixtureError.invalid("未识别 Claude 子任务") }
    check("主会话空闲仍可发现同进程子任务，已完成的旁支不出现", try rows().count == 1 && child.title == "核对片头"
          && child.agent == .claude && child.transcriptURL == log && child.isSubagent && child.pid == nil
          && child.parentThreadID == session)
    check("Claude 子代理使用自己的输入与缓存 token", child.contextUsage == ContextUsage(tokens: 10_800))
    var console = SessionConsoleTail()
    try console.update(log, agent: child.agent)
    check("子任务只读终端读取自己的对话", console.lines.map(\.text) == ["子任务自己的输出"])
    try append(json(["type": "assistant", "isSidechain": true, "message": [
        "model": "claude-opus-5-5", "usage": ["input_tokens": 72_000]
    ]]), to: log)
    check("Claude 子代理使用自身模型的默认窗口计算百分比", try rows().first?.contextUsage
          == ContextUsage(tokens: 72_000, window: 1_000_000) && rows().first?.contextUsage?.percent == 7)
    try json(["observedAt": stamp, "modelID": "claude-sonnet-5-5", "window": 200_000]).write(to: reading)
    check("Claude 子代理不会套用其他模型的状态栏窗口", try rows().first?.contextUsage?.percent == 7)
    try json(["observedAt": stamp, "modelID": "claude-opus-5-5", "window": 200_000]).write(to: reading, options: .atomic)
    check("Claude 子代理优先使用同模型窗口并保留自身 token 数",
          try rows().first?.contextUsage == ContextUsage(tokens: 72_000, window: 200_000) && rows().first?.contextUsage?.percent == 36)
    try append(json(["type": "assistant", "isSidechain": true, "message": [
        "model": "custom-model", "usage": ["input_tokens": 71_000]
    ]]), to: log)
    check("Claude 子代理切换到未知模型时只显示自身 token 数",
          try rows().first?.contextUsage == ContextUsage(tokens: 71_000))
    try append(json(["type": "system", "subtype": "compact_boundary", "isSidechain": true]), to: log)
    check("Claude 子代理压缩后清除读数", try rows().first?.contextUsage == nil)
    try json(done).write(to: meta, options: .atomic)
    check("Claude 更新完成标记即下线", try rows().isEmpty)
    try json(running).write(to: meta, options: .atomic)
    check("同一 Claude 子任务恢复后重新出现", try rows().count == 1)
    try append(json(["type": "user", "isSidechain": true, "message": [
        "content": [["type": "text", "text": "[Request interrupted by user]"]]
    ]]), to: log)
    try append(json(["type": "system", "subtype": "metadata", "isSidechain": true]), to: log)
    check("Claude 子代理明确中断即下线，后续元数据不复活", try rows().isEmpty && rows().isEmpty)
    try append(json(["type": "assistant", "isSidechain": true, "message": ["content": "继续核对"]]), to: log)
    check("Claude 中断后的新助手记录让同一子代理重新出现", try rows().count == 1)
    check("宿主退出清理 Claude 子任务", try rows(true, false).isEmpty)
    for url in [meta, log] { try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: birth - 60)], ofItemAtPath: url.path) }
    check("重启宿主不复活前一进程遗留的未完成记录", try rows().isEmpty)

    let id = UUID().uuidString.lowercased()
    let codexFile = root.appendingPathComponent("child-codex.jsonl")
    try (json(["type": "session_meta", "payload": ["id": id, "cwd": cwd, "thread_source": "subagent",
                    "agent_path": "/root/check_build", "source": ["subagent": ["thread_spawn": ["depth": 1, "parent_thread_id": session]]]]])
         + json(["type": "event_msg", "payload": ["type": "task_started", "turn_id": "turn", "started_at": 10]])
         + json(["type": "event_msg", "payload": ["type": "token_count", "info": [
            "model_context_window": 200_000, "last_token_usage": ["total_tokens": 44_000]
         ]]])).write(to: codexFile)
    var reader = RolloutReader()
    try reader.update(from: codexFile, includingSubagents: false)
    check("只采集主会话时跳过 Codex 子任务的对话内容", reader.state?.turn == nil)
    try reader.update(from: codexFile, includingSubagents: true)
    let owner = LockOwner(pid: 7, executable: "/bin/codex", arguments: ["exec"])
    var summary = TaskSummary()
    guard let state = reader.state, let codex = summary.collect(states: [id: state], owners: [id: owner], daemon: .unused, titles: [:], now: 12).tasks.first else {
        throw FixtureError.invalid("未识别 Codex 子任务")
    }
    check("采集可识别已有 Codex 子任务", codex.source == "子代理" && codex.title == "check_build"
          && codex.parentThreadID == session && TaskManagement.controls(codex).isEmpty)
    check("Codex 子代理使用本轮模型窗口和 token", codex.contextUsage?.percent == 22)
    try append(json(["type": "event_msg", "payload": ["type": "task_complete", "turn_id": "turn"]]), to: codexFile)
    try reader.update(from: codexFile)
    check("Codex 子任务轮次完成后下线", reader.state?.turn == nil)
    let board = Snapshot(tasks: [codex, child], interrupted: [], sessionsReadable: true, daemon: "", collectMs: 0)
    check("子任务计入菜单栏和面板，配对端主会话视图不含子任务",
          board.count == 2 && MenuStatus(board).suffix == " 2" && board.mainSessions.count == 0)
}
