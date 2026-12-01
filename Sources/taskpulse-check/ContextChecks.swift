import Foundation
import TaskPulseCore

func checkContextUsage(_ scratch: URL) throws {
    let root = scratch.appendingPathComponent("context-usage")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let rollout = root.appendingPathComponent("rollout.jsonl")
    let records = """
    {"type":"session_meta","payload":{"id":"context","cwd":"/example","thread_source":"user"}}
    {"type":"event_msg","payload":{"type":"task_started","turn_id":"first","started_at":100}}
    {"type":"event_msg","payload":{"type":"token_count","info":{"model_context_window":200000,"last_token_usage":{"total_tokens":82000},"total_token_usage":{"total_tokens":900000}}}}

    """
    try Data(records.utf8).write(to: rollout)
    var reader = RolloutReader()
    var codex = TaskSummary()
    try reader.update(from: rollout)
    func codexUsage() -> ContextUsage? {
        guard let state = reader.state else { return nil }
        let owner = LockOwner(pid: 123, executable: "/local/bin/codex", arguments: ["exec"])
        return codex.collect(states: ["context": state], owners: ["context": owner], daemon: .unused,
                             titles: [:], now: 120).tasks.first?.contextUsage
    }
    check("Codex 上下文用最近一次用量除以窗口容量，忽略累计用量",
          codexUsage() == ContextUsage(tokens: 82_000, window: 200_000) && codexUsage()?.percent == 41)
    try append(Data("{\"type\":\"event_msg\",\"payload\":{\"type\":\"token_count\",\"info\":null}}\n".utf8), to: rollout)
    try reader.update(from: rollout)
    check("Codex 只有限额的事件保留上下文读数", codexUsage()?.percent == 41)
    try append(Data("{\"type\":\"compacted\",\"payload\":{}}\n".utf8), to: rollout)
    try reader.update(from: rollout)
    check("Codex 压缩后等待新的上下文读数", codexUsage() == nil)
    try append(Data("""
    {"type":"event_msg","payload":{"type":"token_count","info":{"model_context_window":200000,"last_token_usage":{"total_tokens":25000}}}}

    """.utf8), to: rollout)
    try reader.update(from: rollout)
    check("Codex 压缩后的新读数随现有增量读取衔接", codexUsage()?.percent == 13)

    let sessionID = "context-claude"
    let home = root.appendingPathComponent("claude")
    let presence = home.appendingPathComponent("sessions")
    let project = home.appendingPathComponent("projects/-example")
    let cache = root.appendingPathComponent("statusline")
    for directory in [presence, project, cache] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    try Data("""
    {"pid":123,"sessionId":"\(sessionID)","cwd":"/example","startedAt":100000,"status":"busy"}
    """.utf8).write(to: presence.appendingPathComponent("123.json"))
    let transcript = project.appendingPathComponent(sessionID + ".jsonl")
    try Data("""
    {"type":"user","timestamp":"1970-01-01T00:01:41Z","turnPosition":{"promptIndex":1,"turnIndex":1},"message":{"content":"核对结果"}}
    {"type":"assistant","timestamp":"1970-01-01T00:01:42Z","message":{"content":[{"type":"text","text":"先运行检查。"}],"usage":{"input_tokens":12000,"cache_creation_input_tokens":10000,"cache_read_input_tokens":60000,"output_tokens":30000}}}

    """.utf8).write(to: transcript)
    var sessions = ClaudeSessions(home: home, contextDirectory: cache)
    var claude = ClaudeSummary()
    func claudeRow() throws -> TaskRow? {
        claude.collect(try sessions.poll(now: 120) { _ in 100 }, now: 120).tasks.first
    }
    let fallback = try claudeRow()
    check("Claude 无状态栏数据时只显示输入和缓存 token",
          fallback?.contextUsage == ContextUsage(tokens: 82_000) && fallback?.contextUsage?.percent == nil)
    check("Claude 的现有步骤透传到面板模型",
          fallback.map { PanelRow($0, now: 120).recentSteps.map(\.text) } == ["先运行检查。"])
    let sidecar = cache.appendingPathComponent(sessionID + ".json")
    try Data("{\"observedAt\":99,\"tokens\":82000,\"window\":200000,\"percent\":41}".utf8).write(to: sidecar)
    check("Claude 忽略早于当前进程的状态栏缓存", try claudeRow()?.contextUsage?.percent == nil)
    try Data("{\"observedAt\":103,\"tokens\":82000,\"window\":200000,\"percent\":41}".utf8).write(to: sidecar)
    check("Claude 用同一会话的状态栏百分比并触发快照变化",
          try claudeRow()?.contextUsage?.percent == 41 && claudeRow() != fallback)
    try append(Data("""
    {"type":"system","subtype":"compact_boundary","timestamp":"1970-01-01T00:01:44Z"}

    """.utf8), to: transcript)
    check("Claude 压缩边界使先前的状态栏读数失效", try claudeRow()?.contextUsage == nil)
    try Data("{\"observedAt\":105,\"window\":200000}".utf8).write(to: sidecar)
    check("Claude 空读数保持未知", try claudeRow()?.contextUsage == nil)
}
