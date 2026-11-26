# 编码结果

## Agent 总结

后台的 `make check`（任务 `b03p2g0tl`）跑到时间上限后被系统终止了，一直没有越过 `taskpulsekit-check` 这一步。没有重新跑：这一步要访问登录钥匙串，在弹窗处理掉之前会再次挂起。

所以现状和上一条一样：
- **`make check`**：没跑完，没有退出码，没有通过项数。13 项新检查从未执行，不知道能否通过。
- **`make lint`**：通过。
- **改动**：只有 `Sources/taskpulse-check/ClaudeChecks.swift`。Core 没改，design.md 的进展行也还没写，因为通过项数还没有。

接下来需要有人在本机允许或关掉钥匙串弹窗，再跑一次 `make check`。之后要根据结果决定 Core 是否需要最小修复，再补上 design.md 进展行。

## 基线

main · dadfdd246687ae1b9095b9c243babdbfc16626f9

## 代码分支与提交

auto-harness/4ef394d16d753f27ff51cfd2c66f7342-code · 7eee1d56aa3bdb0e0883627efacc8bf084fd315e

https://github.com/zero7room/task-pulse/compare/dadfdd246687ae1b9095b9c243babdbfc16626f9...7eee1d56aa3bdb0e0883627efacc8bf084fd315e

## diffstat

```
 Sources/taskpulse-check/ClaudeChecks.swift | 184 +++++++++++++++++++++++++++++
 1 file changed, 184 insertions(+)

```

## diff

```diff
diff --git a/Sources/taskpulse-check/ClaudeChecks.swift b/Sources/taskpulse-check/ClaudeChecks.swift
index 1145ff3..dfe4771 100644
--- a/Sources/taskpulse-check/ClaudeChecks.swift
+++ b/Sources/taskpulse-check/ClaudeChecks.swift
@@ -196,6 +196,190 @@ func checkClaude(_ dir: URL) throws {
     let encoded = json?["tasks"] as? [[String: Any]]
     check("快照每项带 agent，Claude 行带 pid", encoded?.map { $0["agent"] as? String } == ["claude", "claude", "codex"]
           && encoded?.first?["pid"] as? Int == 4242 && json?["claudeReadable"] as? Bool == true)
+
+    try checkClaudeBadInput(dir)
+}
+
+// Bad transcript input: a torn last line, non-UTF-8 lines, an oversized line and unreadable files.
+// Everything lives in a scratch home that TASKPULSE_CLAUDE_HOME / TASKPULSE_CODEX_HOME point at.
+private func checkClaudeBadInput(_ dir: URL) throws {
+    let fm = FileManager.default
+    let root = dir.appendingPathComponent("claude-bad-\(UUID().uuidString)")
+    try fm.createDirectory(at: root, withIntermediateDirectories: true)
+    defer { try? fm.removeItem(at: root) }
+    let saved = ["TASKPULSE_CODEX_HOME", "TASKPULSE_CLAUDE_HOME"].map { ($0, ProcessInfo.processInfo.environment[$0]) }
+    setenv("TASKPULSE_CODEX_HOME", root.appendingPathComponent("codex").path, 1)
+    setenv("TASKPULSE_CLAUDE_HOME", root.appendingPathComponent("claude").path, 1)
+    defer {
+        for (key, value) in saved {
+            if let value { setenv(key, value, 1) } else { unsetenv(key) }
+        }
+    }
+    func home(_ key: String) throws -> URL {
+        guard let path = ProcessInfo.processInfo.environment[key] else { throw FixtureError.invalid(key) }
+        return URL(fileURLWithPath: path)
+    }
+    let claudeHome = try home("TASKPULSE_CLAUDE_HOME")
+    let project = claudeHome.appendingPathComponent("projects")
+        .appendingPathComponent(ClaudeSessionRecord.projectDirectoryName("/示例/花园 x"))
+    try fm.createDirectory(at: project, withIntermediateDirectories: true)
+    let url = project.appendingPathComponent("\(session).jsonl")
+    func busy(_ transcript: ClaudeTranscript) -> TaskList {
+        var summary = ClaudeSummary()
+        return summary.collect([ClaudeSession(record: record("busy"), alive: true, transcript: transcript)], now: 1030)
+    }
+    func cold(_ file: URL) throws -> ClaudeTranscriptReader {
+        var reader = ClaudeTranscriptReader()
+        try reader.update(from: file)
+        return reader
+    }
+    let opening = try prompt("核对坏行", at: 1000, turn: 2) + say("先看看。", at: 1001)
+
+    // 1. Torn tail: half a JSON line without a newline is held back until the rest arrives.
+    try opening.write(to: url)
+    var reader = try cold(url)
+    let settled = reader.transcript
+    let tail = try tool("t1", "Read", ["file_path": "/示例/notes.md"], at: 1002)
+    let cut = tail.count / 2
+    try append(tail.prefix(cut), to: url)
+    var meter = reader.bytesRead
+    try reader.update(from: url)
+    check("Claude 转录末行写到一半（无换行、JSON 不完整）：不崩溃、不计入，只读新增的半行",
+          reader.transcript == settled && reader.bytesRead - meter == UInt64(cut)
+          && reader.offset == UInt64(opening.count + cut) && busy(reader.transcript).tasks.first?.activity == "先看看。")
+    var torn = try cold(url)
+    check("Claude 冷启动遇到末尾半行同样不计入", torn.transcript == settled)
+    try append(tail.dropFirst(cut), to: url)
+    meter = reader.bytesRead
+    try reader.update(from: url)
+    try torn.update(from: url)
+    check("Claude 半行补齐换行后下一轮解析出该行，只读补上的字节",
+          busy(reader.transcript).tasks.first?.activity == "正在读取：notes.md"
+          && reader.bytesRead - meter == UInt64(tail.count - cut) && torn.transcript == reader.transcript)
+
+    // 2. Non-UTF-8 lines in the middle: a prompt that would open turn 3 and a line of raw bytes.
+    var broken = try prompt("坏提问", at: 1002, turn: 3)
+    guard let word = broken.range(of: Data("坏提问".utf8)) else { throw FixtureError.invalid("坏提问") }
+    broken.replaceSubrange(word, with: [0xFF, 0xFE, 0xC3, 0x28, 0x80])
+    let garbage = Data([0xC0, 0xAF, 0xFF, 0x7B, 0x22, 0x74, 0x79, 0x70, 0x65, 0x22, 0xED, 0xA0, 0x80, 10])
+    let later = try tool("t2", "Edit", ["file_path": "/示例/b.swift"], at: 1003)
+    let control = root.appendingPathComponent("control.jsonl")
+    try (opening + later).write(to: control)
+    try (opening + broken + garbage + later).write(to: url)
+    let clean = try cold(control)
+    let dirty = try cold(url)
+    check("Claude 冷启动跳过非 UTF-8 行：本轮与状态同去掉坏行的对照夹具",
+          dirty.transcript == clean.transcript && dirty.transcript.turn?.id == "1/2"
+          && busy(dirty.transcript).tasks == busy(clean.transcript).tasks
+          && busy(dirty.transcript).tasks.first?.activity == "正在修改文件：b.swift")
+    try opening.write(to: url, options: .atomic)
+    var incremental = try cold(url)
+    try append(broken + garbage + later, to: url)
+    meter = incremental.bytesRead
+    try incremental.update(from: url)
+    check("Claude 增量读到非 UTF-8 行：跳过坏行，前后正常行照常解析，任务数与对照相同",
+          incremental.transcript == clean.transcript && busy(incremental.transcript).count == busy(clean.transcript).count
+          && incremental.bytesRead - meter == UInt64(broken.count + garbage.count + later.count))
+
+    // 3. An oversized line: larger than the 128 KiB incremental chunk and the 1 MiB reverse-scan block.
+    let hugeSize = 4 * 1024 * 1024
+    var huge = Data(#"{"type":"progress","data":""#.utf8)
+    huge.append(Data(repeating: 120, count: hugeSize))
+    huge.append(Data("\"}\n".utf8))
+    let after = try tool("t3", "Bash", ["command": "make check"], at: 1005)
+    try opening.write(to: url, options: .atomic)
+    var big = try cold(url)
+    meter = big.bytesRead
+    try append(huge + after, to: url)
+    try big.update(from: url)
+    let incrementalBytes = big.bytesRead - meter
+    let incrementalLimit: UInt64 = 4 * 1024 * 1024 + 64 * 1024
+    check("Claude 超大单行（4 MiB）增量轮：不崩溃，只读新增字节且不超过 4 MiB + 64 KiB，后续行照常解析",
+          incrementalBytes == UInt64(huge.count + after.count) && incrementalBytes <= incrementalLimit
+          && busy(big.transcript).tasks.first?.activity == "正在运行测试：make check")
+    let bigCold = try cold(url)
+    print("INFO Claude 超大单行冷启动：\(bigCold.bytesRead) 字节")
+    check("Claude 超大单行冷启动：回找本轮读取不超过 10 MiB，后续行照常解析",
+          bigCold.bytesRead <= 10 * 1024 * 1024 && bigCold.transcript == big.transcript)
+
+    // 4. Unreadable files. Codex is polled from the same scratch home to show it is unaffected.
+    let codexHome = try home("TASKPULSE_CODEX_HOME")
+    let codexDay = codexHome.appendingPathComponent("sessions/2026/11/26")
+    try fm.createDirectory(at: codexDay, withIntermediateDirectories: true)
+    let rollout = codexDay.appendingPathComponent("rollout-bad-input.jsonl")
+    try fm.copyItem(at: fixtures.appendingPathComponent("exec.jsonl"), to: rollout)
+    var codex = CodexSessions(home: codexHome)
+    var codexSummary = TaskSummary()
+    let codexID = "bbbbbbbb-0000-4000-8000-000000000002"
+    func codexRows() throws -> [TaskRow] {
+        let states = try codex.poll(open: [codexID: [rollout]], now: Date(timeIntervalSince1970: 200))
+        let owner = LockOwner(pid: 7, executable: "/bin/codex", arguments: ["exec"], openRollouts: [rollout])
+        return codexSummary.collect(states: states, owners: [codexID: owner], daemon: .unused, titles: codex.titles,
+                                    now: 200).tasks
+    }
+
+    let presence = claudeHome.appendingPathComponent("sessions")
+    try fm.createDirectory(at: presence, withIntermediateDirectories: true)
+    func presenceRecord(pid: Int32, id: String) throws {
+        try JSONSerialization.data(withJSONObject: [
+            "pid": pid, "sessionId": id, "cwd": "/示例/花园 x", "startedAt": 1_000_000, "procStart": "Sun Nov 22 00:39:16 2026",
+            "kind": "interactive", "entrypoint": "cli", "status": "busy", "statusUpdatedAt": 1_000_500
+        ] as [String: Any]).write(to: presence.appendingPathComponent("\(pid).json"))
+    }
+    try presenceRecord(pid: 4242, id: session)
+    try opening.write(to: url, options: .atomic)
+    // Injected kernel start times: no real process is inspected.
+    func birth(_ pid: Int32) -> TimeInterval? { pid == 4242 || pid == 4343 ? 1_795_307_956 : nil }
+    var claude = ClaudeSessions(home: claudeHome)
+    var claudeSummary = ClaudeSummary()
+    func poll() -> (rows: [TaskRow], readable: Bool) {
+        // Mirrors ClaudeCollector.collect: a poll that throws marks Claude unreadable.
+        guard let sessions = try? claude.poll(birth: birth) else { return ([], false) }
+        return (claudeSummary.collect(sessions, now: 1030).tasks, true)
+    }
+    let codexBefore = try codexRows()
+    let readable = poll()
+    check("Claude 不可读对照：可读时本轮起点取自转录", readable.readable && readable.rows.count == 1
+          && readable.rows.first?.startedAt == 1000 && codexBefore.count == 1)
+
+    // An unreadable transcript drops its reader; the presence record keeps the existing rule.
+    let locked = [url.path, project.path, presence.path]
+    defer { for path in locked { chmod(path, 0o755) } }
+    chmod(url.path, 0o000)
+    let noTranscript = poll()
+    check("Claude 转录文件不可读：不崩溃，丢弃读取器，按会话记录口径回退起点",
+          access(url.path, R_OK) != 0 && noTranscript.readable && claude.transcriptCount == 0
+          && noTranscript.rows.count == 1 && noTranscript.rows.first?.startedAt == 1000.5)
+    chmod(url.path, 0o644)
+    chmod(project.path, 0o000)
+    let noProject = poll()
+    check("Claude 会话目录（projects 下）不可读：不崩溃，不缓存读取器，Claude 仍可读",
+          access(project.path, R_OK) != 0 && noProject.readable && claude.transcriptCount == 0 && noProject.rows.count == 1)
+    chmod(project.path, 0o755)
+
+    // A presence record that cannot be read is not a running session.
+    let other = "c1aude00-0000-4000-8000-000000000003"
+    try presenceRecord(pid: 4343, id: other)
+    let hidden = presence.appendingPathComponent("4343.json")
+    chmod(hidden.path, 0o000)
+    let noRecord = poll()
+    chmod(hidden.path, 0o644)
+    check("Claude 会话记录文件不可读：不当成运行中，其他会话照常计数",
+          noRecord.readable && noRecord.rows.map(\.threadId) == [session])
+    try fm.removeItem(at: hidden)
+
+    chmod(presence.path, 0o000)
+    let blind = poll()
+    let codexAfter = try codexRows()
+    chmod(presence.path, 0o755)
+    let snapshot = Snapshot(tasks: codexAfter + blind.rows, interrupted: [], sessionsReadable: true, daemon: "未使用",
+                            collectMs: 1, claudeReadable: blind.readable)
+    check("Claude sessions 目录不可读：不崩溃、标为不可读、不计 Claude 任务，Codex 计数不变",
+          !blind.readable && blind.rows.isEmpty && codexAfter == codexBefore && codexAfter.count == 1
+          && snapshot.count == nil && MenuStatus(snapshot).suffix == " 1?"
+          && snapshot.approvalNotes.contains("Claude 会话状态不可读"))
+    let recovered = poll()
+    check("Claude sessions 目录恢复可读后照常计数", recovered.readable && recovered.rows.count == 1)
 }
 
 private extension Data {

```

## 技能

起步：std-coding、std-testing、std-debugging

执行中加载：无

## 执行机独立验证

["make", "check"] · 退出码 124

```
swift build --package-path Apple/TaskPulseKit
Building for debugging...
[0/7] Write taskpulsekit-check-entitlement.plist
[1/7] Write sources
[3/7] Write swift-version--1AB21518FC5DEDBE.txt
[5/14] Compiling TaskPulseKit Protocol.swift
[6/14] Compiling TaskPulseKit Display.swift
[7/14] Compiling TaskPulseKit Feed.swift
[8/14] Compiling TaskPulseKit Pairing.swift
[9/14] Emitting module TaskPulseKit
[10/14] Compiling TaskPulseKit Discovery.swift
[11/14] Compiling TaskPulseKit Client.swift
[12/16] Compiling taskpulsekit_check main.swift
[13/16] Emitting module taskpulsekit_check
[13/16] Write Objects.LinkFileList
[14/16] Linking taskpulsekit-check
[15/16] Applying taskpulsekit-check
Build complete! (29.58s)
Apple/TaskPulseKit/.build/debug/taskpulsekit-check
```

["make", "lint"] · 退出码 0

```
swift build -Xswiftc -warnings-as-errors
Building for debugging...
[0/14] Write sources
[0/14] Write taskpulse-check-entitlement.plist
[0/14] Write TaskPulse-entitlement.plist
[2/14] Write sources
[7/14] Write swift-version--1AB21518FC5DEDBE.txt
[9/34] Compiling TaskPulseCore Notifications.swift
[10/34] Compiling TaskPulseCore RolloutCatalog.swift
[11/35] Emitting module TaskPulseCore
[12/35] Compiling TaskPulseCore JSONLines.swift
[13/35] Compiling TaskPulseCore LockOwner.swift
[14/35] Compiling TaskPulseCore TaskManagement.swift
[15/35] Compiling TaskPulseCore ClaudeSession.swift
[16/35] Compiling TaskPulseCore DisplayText.swift
[17/35] Compiling TaskPulseCore RolloutEvent.swift
[18/35] Compiling TaskPulseCore ThreadState.swift
[19/35] Compiling TaskPulseCore SessionCaches.swift
[20/35] Compiling TaskPulseCore Snapshot.swift
[21/35] Compiling TaskPulseCore TaskSummary.swift
[22/35] Compiling TaskPulseKit Protocol.swift
[23/35] Compiling TaskPulseKit Display.swift
[24/35] Compiling TaskPulseKit Pairing.swift
[25/35] Compiling TaskPulseKit Feed.swift
[26/35] Compiling TaskPulseCore ToolCall.swift
[27/35] Emitting module TaskPulseKit
[28/35] Compiling TaskPulseKit Client.swift
[29/35] Compiling TaskPulseKit Discovery.swift
[30/40] Compiling TaskPulseLAN PairingAuthority.swift
[31/40] Emitting module TaskPulseLAN
[32/40] Compiling TaskPulseLAN HTTP.swift
[33/40] Compiling TaskPulseLAN LANServer.swift
[34/40] Compiling TaskPulseLAN LocalNetwork.swift
[35/68] Compiling taskpulse_check main.swift
[36/68] Compiling taskpulse_check ReviewChecks.swift
[37/68] Compiling taskpulse_check PerfChecks.swift
[38/68] Compiling taskpulse_check ReadmeChecks.swift
[39/68] Compiling taskpulse_check NotificationChecks.swift
[40/68] Emitting module taskpulse_check
[41/68] Compiling taskpulse_check ManagementChecks.swift
[42/68] Compiling taskpulse_check LANChecks.swift
[43/68] Compiling taskpulse_check ClaudeChecks.swift
[43/68] Write Objects.LinkFileList
[44/68] Linking taskpulse-check
[45/68] Applying taskpulse-check
[47/68] Compiling TaskPulse ClaudeCollector.swift
[48/68] Compiling TaskPulse Collector.swift
[49/69] Emitting module TaskPulse
[50/69] Compiling TaskPulse WaitingNotifier.swift
[51/69] Compiling TaskPulse DaemonClient.swift
[52/69] Compiling TaskPulse LANService.swift
[53/69] Compiling TaskPulse Launcher.swift
[54/69] Compiling TaskPulse LockScanner.swift
[55/69] Compiling TaskPulse NotificationFooter.swift
[56/69] Compiling TaskPulse PairingFooter.swift
[57/69] Compiling TaskPulse PanelActions.swift
[58/69] Compiling TaskPulse PanelView.swift
[59/69] Compiling TaskPulse RolloutCatalog.swift
[60/69] Compiling TaskPulse TaskControl.swift
[61/69] Compiling TaskPulse TaskPulseApp.swift
[62/69] Compiling TaskPulse PanelInteraction.swift
[63/69] Compiling TaskPulse PanelPreview.swift
[64/69] Compiling TaskPulse PulseStrip.swift
[65/69] Compiling TaskPulse TaskRowView.swift
[66/69] Compiling TaskPulse Theme.swift
[66/69] Write Objects.LinkFileList
[67/69] Linking TaskPulse
[68/69] Applying TaskPulse
Build complete! (53.81s)
swift build --package-path Apple/TaskPulseKit -Xswiftc -warnings-as-errors
[0/1] Planning build
Building for debugging...
[0/4] Write swift-version--1AB21518FC5DEDBE.txt
[2/11] Compiling TaskPulseKit Protocol.swift
[3/11] Compiling TaskPulseKit Display.swift
[4/11] Compiling TaskPulseKit Feed.swift
[5/11] Compiling TaskPulseKit Pairing.swift
[6/11] Emitting module TaskPulseKit
[7/11] Compiling TaskPulseKit Client.swift
[8/11] Compiling TaskPulseKit Discovery.swift
[9/13] Emitting module taskpulsekit_check
[10/13] Compiling taskpulsekit_check main.swift
[10/12] Linking taskpulsekit-check
[11/12] Applying taskpulsekit-check
Build complete! (1.31s)
```
