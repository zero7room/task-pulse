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

// Cold start over ~50 MB transcripts. Byte ceilings follow from the Core scan sizes
// (1 MiB reverse-scan blocks, 32 KiB readLine blocks): a turn start near the tail costs a few blocks,
// a turn start near the head costs one reverse pass plus one forward replay of the whole file.
private let coldFillerBytes = 50 * 1024 * 1024
private let codexColdTailByteLimit: UInt64 = 4 * 1024 * 1024
private let codexColdHeadByteLimit: UInt64 = 104 * 1024 * 1024
private let claudeColdTailByteLimit: UInt64 = 8 * 1024 * 1024
private let claudeColdHeadByteLimit: UInt64 = 104 * 1024 * 1024
// Wall-clock ceilings in seconds, at least 5x the measured debug-build cold start.
private let coldTailSecondsLimit = 2.0
private let coldHeadSecondsLimit = 20.0

func checkColdStartPerf(_ dir: URL) throws {
    let fm = FileManager.default
    let root = dir.appendingPathComponent("perf-cold-\(UUID().uuidString)")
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

    // 4 KiB filler records that carry no turn marker, built once and shared by all four files.
    let opening = Data(#"{"type":"other","payload":""#.utf8)
    let close = Data("\"}\n".utf8)
    let lineBytes = 4096
    var fillerLine = opening
    fillerLine.append(Data(repeating: 120, count: lineBytes - opening.count - close.count))
    fillerLine.append(close)
    var filler = Data(capacity: coldFillerBytes)
    for _ in 0..<(coldFillerBytes / lineBytes) { filler.append(fillerLine) }

    // Writes head + filler + tail, deletes the file afterwards even when a step throws.
    func measure<Reader>(_ url: URL, head: Data, tail: Data, _ reader: inout Reader,
                         _ update: (inout Reader, URL) throws -> Void) throws -> Double {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: url) }
        try head.write(to: url)
        try append(filler, to: url)
        try append(tail, to: url)
        let start = DispatchTime.now().uptimeNanoseconds
        try update(&reader, url)
        return Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
    }
    func line(_ text: String) -> Data { Data(text.utf8) + [10] }

    // Codex rollout.
    let rollout = try home("TASKPULSE_CODEX_HOME").appendingPathComponent("sessions/2026/11/25/rollout-cold.jsonl")
    let exec = try Data(contentsOf: fixtures.appendingPathComponent("exec.jsonl"))
    let commentary = line(#"{"type":"event_msg","payload":{"type":"agent_message","phase":"commentary","message":"核对完毕"}}"#)
    let lateStart = line(#"{"type":"event_msg","payload":{"type":"task_started","turn_id":"autumn","started_at":200}}"#)
    var codexTail = RolloutReader()
    let codexTailSeconds = try measure(rollout, head: exec, tail: lateStart + commentary, &codexTail) { try $0.update(from: $1) }
    var codexHead = RolloutReader()
    let codexHeadSeconds = try measure(rollout, head: exec, tail: commentary, &codexHead) { try $0.update(from: $1) }
    print("INFO Codex 50 MB 冷启动：尾部 \(codexTail.bytesRead) 字节 \(codexTailSeconds) 秒，开头 \(codexHead.bytesRead) 字节 \(codexHeadSeconds) 秒")
    check("Codex 50 MB rollout 冷启动，开始事件靠近尾部时读取不超过 4 MiB", codexTail.bytesRead <= codexColdTailByteLimit)
    check("Codex 50 MB rollout 冷启动，开始事件靠近开头时读取不超过 104 MiB", codexHead.bytesRead <= codexColdHeadByteLimit)
    check("Codex 50 MB rollout 冷启动识别最后一轮的 turn id 和起点",
          codexTail.state?.turn?.id == "autumn" && codexTail.state?.turn?.startedAt == 200
          && codexHead.state?.turn?.id == "summer" && codexHead.state?.turn?.startedAt == 120)
    check("Codex 50 MB rollout 冷启动耗时低于阈值（尾部 2 秒，开头 20 秒）",
          codexTailSeconds < coldTailSecondsLimit && codexHeadSeconds < coldHeadSecondsLimit)

    // Claude transcript. Title lines are written literally so "type" stays the first key the reader matches on.
    let transcriptURL = try home("TASKPULSE_CLAUDE_HOME").appendingPathComponent("projects")
        .appendingPathComponent(ClaudeSessionRecord.projectDirectoryName("/示例/花园"))
        .appendingPathComponent("c1aude00-0000-4000-8000-0000000000fe.jsonl")
    func prompt(_ index: Int, _ text: String) -> Data {
        line(#"{"type":"user","timestamp":"2026-11-25T00:0\#(index):00.000Z","isSidechain":false,"message":{"role":"user","content":"\#(text)"},"turnPosition":{"promptIndex":\#(index),"turnIndex":1},"origin":{"kind":"human"}}"#)
    }
    let aiTitle = line(#"{"type":"ai-title","aiTitle":"花期"}"#)
    let reply = line(#"{"type":"assistant","timestamp":"2026-11-25T00:09:00.000Z","isSidechain":false,"message":{"role":"assistant","content":[{"type":"text","text":"核对完毕"}]}}"#)
    // Tail layout: an earlier prompt and both title records sit just before the last prompt,
    // so neither the turn search nor the title search has to cross the filler.
    let tailEnd = prompt(2, "第二轮提问") + aiTitle + line(#"{"type":"custom-title","customTitle":"花园巡检"}"#)
        + prompt(3, "末轮提问") + reply
    var claudeTail = ClaudeTranscriptReader()
    let claudeTailSeconds = try measure(transcriptURL, head: aiTitle + prompt(1, "首轮提问"), tail: tailEnd,
                                        &claudeTail) { try $0.update(from: $1) }
    var claudeHead = ClaudeTranscriptReader()
    let claudeHeadSeconds = try measure(transcriptURL, head: aiTitle + prompt(1, "首轮提问"), tail: reply,
                                        &claudeHead) { try $0.update(from: $1) }
    print("INFO Claude 50 MB 冷启动：尾部 \(claudeTail.bytesRead) 字节 \(claudeTailSeconds) 秒，开头 \(claudeHead.bytesRead) 字节 \(claudeHeadSeconds) 秒")
    check("Claude 50 MB 会话记录冷启动，提问靠近尾部时读取不超过 8 MiB", claudeTail.bytesRead <= claudeColdTailByteLimit)
    check("Claude 50 MB 会话记录冷启动，提问靠近开头时读取不超过 104 MiB", claudeHead.bytesRead <= claudeColdHeadByteLimit)
    let tailTranscript = claudeTail.transcript
    let headTranscript = claudeHead.transcript
    check("Claude 50 MB 会话记录冷启动识别最后的提问和标题",
          tailTranscript.turn?.id == "3/1" && tailTranscript.turn?.promptTitle == "末轮提问"
          && tailTranscript.aiTitle == "花期" && tailTranscript.customTitle == "花园巡检"
          && headTranscript.turn?.id == "1/1" && headTranscript.turn?.promptTitle == "首轮提问"
          && headTranscript.aiTitle == "花期")
    check("Claude 50 MB 会话记录冷启动耗时低于阈值（尾部 2 秒，开头 20 秒）",
          claudeTailSeconds < coldTailSecondsLimit && claudeHeadSeconds < coldHeadSecondsLimit)
    check("冷启动合成文件读完即删除", !fm.fileExists(atPath: rollout.path) && !fm.fileExists(atPath: transcriptURL.path))
}

// 30 Codex rollouts and 30 Claude sessions through the Core caches the collectors use:
// a cold poll, an unchanged incremental poll (timed), then a poll after 10 of each were deleted.
private let cacheSessionCount = 30
private let cacheDeletedCount = 10
// Wall-clock ceiling in seconds for one unchanged poll of all 60 sessions, at least 5x the measured debug build.
private let incrementalSecondsLimit = 0.25

func checkSessionCaches(_ dir: URL) throws {
    let fm = FileManager.default
    let root = dir.appendingPathComponent("perf-caches-\(UUID().uuidString)")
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
    func line(_ text: String) -> Data { Data(text.utf8) + [10] }
    var filler = Data()
    for index in 0..<16 {
        filler.append(Data(#"{"type":"other","payload":"\#(index)-"#.utf8))
        filler.append(Data(repeating: 120, count: 4096))
        filler.append(Data("\"}\n".utf8))
    }
    let now = Date()
    let day = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: now)
    let all = 0..<cacheSessionCount
    let deleted = 0..<cacheDeletedCount

    // Codex: rollouts in today's directory. Even sessions name their open rollout, odd ones fall back to the catalog.
    let codexHome = try home("TASKPULSE_CODEX_HOME")
    let dayDirectory = codexHome.appendingPathComponent(String(format: "sessions/%04d/%02d/%02d", day.year!, day.month!, day.day!))
    try fm.createDirectory(at: dayDirectory, withIntermediateDirectories: true)
    let exec = try String(contentsOf: fixtures.appendingPathComponent("exec.jsonl"), encoding: .utf8)
    let codexIDs = all.map { String(format: "cccccccc-0000-4000-8000-%012d", $0) }
    let rollouts = codexIDs.map { dayDirectory.appendingPathComponent("rollout-\($0).jsonl") }
    for (id, url) in zip(codexIDs, rollouts) {
        try (Data(exec.replacingOccurrences(of: "bbbbbbbb-0000-4000-8000-000000000002", with: id).utf8) + filler).write(to: url)
    }
    let indexURL = codexHome.appendingPathComponent("session_index.jsonl")
    // Atomic replace gives the index a new inode, as a rewrite by Codex would.
    func writeIndex(_ indices: Range<Int>) throws {
        try indices.reduce(Data()) { $0 + line(#"{"id":"\#(codexIDs[$1])","thread_name":"会话 \#($1)"}"#) }
            .write(to: indexURL, options: .atomic)
    }
    try writeIndex(all)
    func held(_ indices: Range<Int>) -> [String: [URL]] {
        Dictionary(uniqueKeysWithValues: indices.map { index -> (String, [URL]) in
            (codexIDs[index], index % 2 == 0 ? [rollouts[index]] : [])
        })
    }

    // Claude: presence records plus transcripts. The first 5 PIDs report no process (interrupted rows).
    let claudeHome = try home("TASKPULSE_CLAUDE_HOME")
    let presence = claudeHome.appendingPathComponent("sessions")
    let project = claudeHome.appendingPathComponent("projects")
        .appendingPathComponent(ClaudeSessionRecord.projectDirectoryName("/示例/花园"))
    try fm.createDirectory(at: presence, withIntermediateDirectories: true)
    try fm.createDirectory(at: project, withIntermediateDirectories: true)
    let claudeIDs = all.map { String(format: "c1aude00-0000-4000-8000-%012d", $0) }
    let records = all.map { presence.appendingPathComponent("\(50_000 + $0).json") }
    let transcripts = claudeIDs.map { project.appendingPathComponent("\($0).jsonl") }
    let launchedAt = now.timeIntervalSince1970 - 60
    for index in all {
        try JSONSerialization.data(withJSONObject: [
            "pid": 50_000 + index, "sessionId": claudeIDs[index], "cwd": "/示例/花园", "startedAt": launchedAt * 1000,
            "kind": "interactive", "entrypoint": "cli", "status": "busy"
        ] as [String: Any]).write(to: records[index])
        let prompt = line(#"{"type":"user","timestamp":"2026-11-25T00:01:00.000Z","isSidechain":false,"message":{"role":"user","content":"核对花期 \#(index)"},"turnPosition":{"promptIndex":1,"turnIndex":1},"origin":{"kind":"human"}}"#)
        try (line(#"{"type":"ai-title","aiTitle":"花期"}"#) + prompt + filler).write(to: transcripts[index])
    }
    // Injected kernel start times: no real process is inspected or signalled.
    func birth(_ pid: Int32) -> TimeInterval? { pid >= 50_005 ? launchedAt : nil }

    var codex = CodexSessions(home: codexHome)
    var claude = ClaudeSessions(home: claudeHome)
    var codexSummary = TaskSummary()
    var claudeSummary = ClaudeSummary()
    // Mirrors Collector.collect and ClaudeCollector.collect without the lock scanner and daemon.
    func poll(_ owned: [String: [URL]]) throws -> (codex: TaskList, claude: TaskList) {
        let owners = owned.mapValues { LockOwner(pid: 7, executable: "/bin/codex", arguments: ["exec"], openRollouts: $0) }
        let states = try codex.poll(open: owned, now: now)
        let codexList = codexSummary.collect(states: states, owners: owners, daemon: .unused,
                                             titles: codex.titles, now: now.timeIntervalSince1970)
        codex.retain(Set(owned.keys).union(codexList.interrupted.map(\.threadId)))
        let sessions = try claude.poll(birth: birth)
        let claudeList = claudeSummary.collect(sessions, now: now.timeIntervalSince1970)
        return (codexList, claudeList)
    }
    func cacheSizes() -> [Int] {
        [codex.readerCount, codex.catalog.fileCount, codex.catalog.matchCount, codex.titles.count, codexSummary.lossCount,
         claude.recordCount, claude.transcriptCount, claudeSummary.lossCount]
    }

    let cold = try poll(held(all))
    check("30 个 Codex 和 30 个 Claude 会话冷启动：Codex 30 项进行中，Claude 25 项进行中、5 项中断",
          cold.codex.count == 30 && cold.codex.interrupted.isEmpty
          && cold.claude.count == 25 && cold.claude.interrupted.count == 5)

    let bytesBefore = codex.bytesRead + claude.bytesRead
    let start = DispatchTime.now().uptimeNanoseconds
    let warm = try poll(held(all))
    let seconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
    let warmBytes = codex.bytesRead + claude.bytesRead - bytesBefore
    print("INFO 60 个会话无变化的增量轮：\(warmBytes) 字节 \(seconds) 秒")
    check("60 个会话无变化的增量轮读取 0 字节，结果与冷启动相同",
          warmBytes == 0 && warm.codex.count == 30 && warm.claude.count == 25 && warm.claude.interrupted.count == 5)
    check("60 个会话无变化的增量轮耗时低于 0.25 秒", seconds < incrementalSecondsLimit)
    check("Codex 缓存不超过会话数：读取器、目录文件、目录候选、标题、中断记录都不超过 30，日期目录不超过 14",
          codex.readerCount <= cacheSessionCount && codex.catalog.fileCount <= cacheSessionCount
          && codex.catalog.matchCount <= cacheSessionCount && codex.titles.count <= cacheSessionCount
          && codexSummary.lossCount <= cacheSessionCount && codex.catalog.directoryCount <= 14)
    check("Claude 缓存不超过会话数：会话记录、对话读取器、中断记录都不超过 30",
          claude.recordCount <= cacheSessionCount && claude.transcriptCount <= cacheSessionCount
          && claudeSummary.lossCount <= cacheSessionCount)

    // Delete 10 sessions of each kind: rollout, index line, presence record and transcript.
    // Sessions 10..<15 of Codex only lose their lock, so they stay as interrupted rows.
    for index in deleted {
        try fm.removeItem(at: rollouts[index])
        try fm.removeItem(at: records[index])
        try fm.removeItem(at: transcripts[index])
    }
    try writeIndex(cacheDeletedCount..<cacheSessionCount)
    let after = try poll(held(15..<cacheSessionCount))
    let goneCodex = Set(codexIDs[deleted])
    let goneClaude = Set(claudeIDs[deleted])
    check("删除 10 个 Codex 会话后，对应的读取器和标题已清除",
          codex.readerIDs.isDisjoint(with: goneCodex) && goneCodex.allSatisfy { codex.titles[$0] == nil })
    check("删除 10 个 Claude 会话后，对应的会话记录、对话读取器和中断记录已清除",
          claude.recordCount == cacheSessionCount - cacheDeletedCount && claude.transcriptIDs.isDisjoint(with: goneClaude)
          && claudeSummary.lossCount == 0 && after.claude.interrupted.isEmpty)
    check("删除 10 个会话后，两边各缓存元素数都不超过 20", cacheSizes().allSatisfy { $0 <= 20 })
    check("删除后 Codex 15 项进行中、5 项仅失去锁的显示为中断，Claude 20 项进行中",
          after.codex.count == 15 && Set(after.codex.interrupted.map(\.threadId)) == Set(codexIDs[10..<15])
          && after.claude.count == 20)

    try fm.removeItem(at: root)
    check("缓存检查的合成文件用完即删除", !fm.fileExists(atPath: root.path))
}
