import Foundation
import TaskPulseCore

// Read-volume guards: an unchanged file costs zero bytes, an append costs exactly the appended bytes.
// All files are synthetic and live under the scratch directory inside .build.
func checkPerf(_ scratch: URL) throws {
    let fm = FileManager.default
    let root = scratch.appendingPathComponent("perf")
    let codexHome = root.appendingPathComponent("codex")
    let claudeHome = root.appendingPathComponent("claude")
    let sessions = codexHome.appendingPathComponent("sessions")
    let projects = claudeHome.appendingPathComponent("projects/perf")
    try fm.createDirectory(at: sessions, withIntermediateDirectories: true)
    try fm.createDirectory(at: projects, withIntermediateDirectories: true)
    // Point both homes at the scratch tree so nothing here can reach real sessions.
    setenv("TASKPULSE_CODEX_HOME", codexHome.path, 1)
    setenv("TASKPULSE_CLAUDE_HOME", claudeHome.path, 1)

    // Codex rollout.
    let rollout = sessions.appendingPathComponent("rollout-perf.jsonl")
    try fm.copyItem(at: fixtures.appendingPathComponent("exec.jsonl"), to: rollout)
    var reader = RolloutReader()
    try reader.update(from: rollout)
    var mark = reader.bytesRead
    try reader.update(from: rollout)
    check("Codex rollout 无变化时一轮读取 0 字节", mark > 0 && reader.bytesRead - mark == 0)
    let event = Data(#"{"type":"event_msg","payload":{"type":"agent_message","phase":"commentary","message":"整理花期"}}"#.utf8) + [10]
    try append(event, to: rollout)
    mark = reader.bytesRead
    try reader.update(from: rollout)
    check("Codex rollout 追加 N 字节后一轮读取恰为 N 字节", reader.bytesRead - mark == UInt64(event.count))

    // Claude transcript.
    let transcript = projects.appendingPathComponent("c1aude00-0000-4000-8000-0000000000ff.jsonl")
    let prompt = Data(#"{"type":"user","timestamp":"2026-11-25T00:00:00.000Z","isSidechain":false,"message":{"role":"user","content":"核对花期"},"turnPosition":{"promptIndex":1,"turnIndex":1}}"#.utf8) + [10]
    try prompt.write(to: transcript)
    var claude = ClaudeTranscriptReader()
    try claude.update(from: transcript)
    mark = claude.bytesRead
    try claude.update(from: transcript)
    check("Claude 会话记录无变化时读取 0 字节", mark > 0 && claude.bytesRead - mark == 0)
    let reply = Data(#"{"type":"assistant","timestamp":"2026-11-25T00:00:01.000Z","isSidechain":false,"message":{"role":"assistant","content":[{"type":"text","text":"好的"}]}}"#.utf8) + [10]
    try append(reply, to: transcript)
    mark = claude.bytesRead
    try claude.update(from: transcript)
    check("Claude 会话记录追加 N 字节后读取恰为 N 字节", claude.bytesRead - mark == UInt64(reply.count))

    // Thread names index.
    let index = codexHome.appendingPathComponent("session_index.jsonl")
    try fm.copyItem(at: fixtures.appendingPathComponent("session_index.jsonl"), to: index)
    let size = try fm.attributesOfItem(atPath: index.path)[.size] as? UInt64
    var names = ThreadNames()
    try names.update(from: index)
    check("thread names 首次读取恰为文件大小", names.bytesRead == size)
    mark = names.bytesRead
    try names.update(from: index)
    check("thread names 无变化时读取 0 字节", names.bytesRead - mark == 0)
}
