import Foundation
import TaskPulseCore

// Read volume per poll, asserted through the Core readers' byte meters.
// Synthetic files live under .build; both homes point at the scratch directory, never at real sessions.
func checkPerf(_ dir: URL) throws {
    let fm = FileManager.default
    let codexHome = dir.appendingPathComponent("perf-codex")
    let claudeHome = dir.appendingPathComponent("perf-claude")
    let saved = ["TASKPULSE_CODEX_HOME", "TASKPULSE_CLAUDE_HOME"].map { ($0, ProcessInfo.processInfo.environment[$0]) }
    setenv("TASKPULSE_CODEX_HOME", codexHome.path, 1)
    setenv("TASKPULSE_CLAUDE_HOME", claudeHome.path, 1)
    defer {
        for (key, value) in saved {
            if let value { setenv(key, value, 1) } else { unsetenv(key) }
        }
    }
    func home(_ key: String) throws -> URL {
        guard let path = ProcessInfo.processInfo.environment[key] else { throw FixtureError.invalid(key) }
        return URL(fileURLWithPath: path)
    }
    // Long filler lines make the cold start span several reverse-scan blocks.
    func filler(_ count: Int) -> Data {
        var data = Data()
        for index in 0..<count {
            data.append(Data(#"{"type":"other","payload":"\#(index)-"#.utf8))
            data.append(Data(repeating: 120, count: 4096))
            data.append(Data("\"}\n".utf8))
        }
        return data
    }

    // Codex rollout.
    let sessions = try home("TASKPULSE_CODEX_HOME").appendingPathComponent("sessions/2026/11/25")
    try fm.createDirectory(at: sessions, withIntermediateDirectories: true)
    let rollout = sessions.appendingPathComponent("rollout-perf.jsonl")
    try (Data(contentsOf: fixtures.appendingPathComponent("exec.jsonl")) + filler(512)).write(to: rollout)
    var reader = RolloutReader()
    try reader.update(from: rollout)
    let cold = reader.bytesRead
    check("Codex rollout 冷启动回扫的读取计入字节计数", cold > 0 && reader.state != nil)
    try reader.update(from: rollout)
    check("Codex rollout 无变化时，一轮读取 0 字节", reader.bytesRead == cold)
    let event = Data(#"{"type":"event_msg","payload":{"type":"agent_message","phase":"commentary","message":"核对完毕"}}"#.utf8) + [10]
    try append(event, to: rollout)
    try reader.update(from: rollout)
    check("Codex rollout 追加 N 字节后，这一轮读取恰好 N 字节", reader.bytesRead - cold == UInt64(event.count))

    // Claude transcript.
    let project = try home("TASKPULSE_CLAUDE_HOME").appendingPathComponent("projects")
        .appendingPathComponent(ClaudeSessionRecord.projectDirectoryName("/示例/花园"))
    try fm.createDirectory(at: project, withIntermediateDirectories: true)
    let transcriptURL = project.appendingPathComponent("c1aude00-0000-4000-8000-0000000000ff.jsonl")
    func json(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object) + [10]
    }
    let prompt = try json(["type": "user", "timestamp": "2026-11-25T00:00:00.000Z", "isSidechain": false,
                           "message": ["role": "user", "content": "核对花期"],
                           "turnPosition": ["promptIndex": 1, "turnIndex": 1], "origin": ["kind": "human"]])
    try (try json(["type": "ai-title", "aiTitle": "花期"]) + prompt + filler(512)).write(to: transcriptURL)
    var transcript = ClaudeTranscriptReader()
    try transcript.update(from: transcriptURL)
    let claudeCold = transcript.bytesRead
    try transcript.update(from: transcriptURL)
    check("Claude 会话记录无变化时，读取 0 字节", claudeCold > 0 && transcript.bytesRead == claudeCold)
    let reply = try json(["type": "assistant", "timestamp": "2026-11-25T00:00:05.000Z", "isSidechain": false,
                          "message": ["role": "assistant", "content": [["type": "text", "text": "核对完毕"]]]])
    try append(reply, to: transcriptURL)
    try transcript.update(from: transcriptURL)
    check("Claude 会话记录追加 N 字节后，读取恰好 N 字节", transcript.bytesRead - claudeCold == UInt64(reply.count))

    // Thread names index.
    let index = try home("TASKPULSE_CODEX_HOME").appendingPathComponent("session_index.jsonl")
    try fm.copyItem(at: fixtures.appendingPathComponent("session_index.jsonl"), to: index)
    var names = ThreadNames()
    try names.update(from: index)
    let namesCold = names.bytesRead
    try names.update(from: index)
    check("thread names 无变化时，读取 0 字节", namesCold > 0 && names.bytesRead == namesCold)
    let entry = Data(#"{"id":"perf","thread_name":"性能"}"#.utf8) + [10]
    try append(entry, to: index)
    try names.update(from: index)
    check("thread names 追加 N 字节后，读取恰好 N 字节",
          names.bytesRead - namesCold == UInt64(entry.count) && names.titles["perf"] == "性能")
}
