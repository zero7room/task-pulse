# 编码结果

## Agent 总结

I've reapplied the change, but it is still **unverified**. Bash fails with exit code 126 on every call here (even `pwd`), so I couldn't compile it or run `make check` / `make lint`. Those results have to come from the executor.

## Why `make check` timed out
The most likely cause is the keychain step in `kit-check`, not the new checks. I couldn't run anything to confirm it; this comes from reading the code against the executor's output.

- **Where the output stops:** right after `taskpulsekit-check` is built. None of its PASS lines appear (output to a pipe only shows up when the program exits), and the next step, the main `swift build`, never starts. So the run hung inside `taskpulsekit-check`, before any of this change's code ran.
- **What blocks there:** that program has no loops, waits or network calls. The only call that can hang is `PairingStore.save` at `Apple/TaskPulseKit/Sources/taskpulsekit-check/main.swift:78`, which writes to the macOS login keychain. On a machine with no logged-in session, or with the keychain locked, macOS can sit waiting for an unlock or permission prompt indefinitely. The "skip if unavailable" branch only helps if the call returns.
- **The new snapshot checks:** I read them again against `CodexSessions.poll`, `RolloutReader.update` and `TaskSummary.collect`. Nothing waits on files or sockets, nothing spawns processes, and every loop ends. They point `TASKPULSE_CODEX_HOME` at a temporary directory, put it back afterwards, and delete the directory.
- **PerfChecks:** none of them encode steps. The new `steps` field only adds an array copy per row, so it can't explain the timeout.

The keychain code is in `Apple/` and runs from the Makefile, and this ticket can't change either. **The executor needs its login keychain unlocked (or to run in a logged-in session) before `make check` can finish.** Otherwise it will time out the same way with or without this change.

## What changed
The worktree didn't contain commit c427ae62, so I reapplied the same diff (it built under `-warnings-as-errors` in the executor's `make lint`):
- **`Sources/TaskPulseCore/Steps.swift`:** steps can now be encoded, and only as the keys `kind`, `at` and `text`.
- **`Sources/TaskPulseCore/TaskSummary.swift`:** each task row gets a `steps` list that defaults to empty, so existing callers don't change. Codex rows take the current turn's steps; Claude rows stay empty.
- **`Sources/taskpulse-check/StepChecks.swift`:** 6 new checks at the end of the existing `checkSteps` function. `main.swift` is unchanged.
  1. 快照 JSON 中 Codex 任务的 steps 按发生先后排列，条数不超过缓冲区容量
  2. 快照 JSON 中每条步骤只有 kind、at、text 三个键，文本不超过字符上限
  3. 超过 4 KB 的工具输出全文和超长命令原文不出现在快照 JSON 中
  4. Claude 任务行的 steps 为空数组
  5. 按局域网服务的方式编码快照时不含 steps 键和步骤文字
  6. 新轮次开始后，下一轮快照的 steps 为空数组或只含新轮次的步骤
- **`docs/todo/007_步骤时间线/design.md`:** added a progress line. It says the total should be 324 + 6 = 330 and that the actual count is still pending.

I also checked a few things the checks depend on:
- The fixture's thread ID matches the one the check uses.
- The over-4 KB output summarizes to `退出码 0：花期输出第一行`.
- The long command gets cut off before its end marker.
- Task rows are encoded automatically, so `steps` shows up in the JSON.
- No existing check asserts the exact set of task keys.

## Known gaps
- Nothing compiled or ran this round. The `make check` count (should be 330) still needs to be recorded and written into design.md.
- The `--snapshot` output now has `steps`, but this ticket doesn't allow editing README.md, so the README doesn't mention it yet.
- design.md's "目标" and "不做" sections still say "不改 Snapshot JSON", which contradicts this ticket.

## 设计决定
- **Timeout cause:** pinned on the `kit-check` keychain step, based on where the output stops. This is an inference I couldn't confirm by running anything. If the executor still times out after unlocking the keychain, the next step is to run `.build/debug/taskpulse-check` on its own and see which check it stops at.
- **`steps` is left out of row equality**, so changes in steps alone don't trigger a panel redraw or a LAN push. Once the UI shows steps, it has to be added back, or the panel won't refresh.
- **`steps` is a field with a default value, not an initializer argument**, so existing calls compile unchanged and Claude rows come out empty.
- **The LAN model needed no change**: it copies fields one by one, so it never picks up `steps`. Check 5 locks that in.
- **The Claude row in the checks comes from `sampleSnapshot()`** rather than a real Claude collection run, so check 4 isn't end-to-end.
- **Still open:** fill in the actual `make check` count in design.md, and decide who fixes the keychain-dependent `kit-check` (it's in `Apple/`, outside this ticket).

## 基线

main · cfc41ad7715e5f2d97c80444cad6cef014a68b54

## 代码分支与提交

auto-harness/8dba0c28cce63afe2485463f7a90feed-code · 41c9b4c8d6d5d4a81bcf3c8e0d6befc16107c96c

https://github.com/zero7room/task-pulse/compare/cfc41ad7715e5f2d97c80444cad6cef014a68b54...41c9b4c8d6d5d4a81bcf3c8e0d6befc16107c96c

## diffstat

```
 Sources/TaskPulseCore/Steps.swift                  |   6 +-
 Sources/TaskPulseCore/TaskSummary.swift            |  14 ++-
 Sources/taskpulse-check/StepChecks.swift           | 101 +++++++++++++++++++++
 .../design.md"                                     |   1 +
 4 files changed, 116 insertions(+), 6 deletions(-)

```

## diff

```diff
diff --git a/Sources/TaskPulseCore/Steps.swift b/Sources/TaskPulseCore/Steps.swift
index 19c1365..022a660 100644
--- a/Sources/TaskPulseCore/Steps.swift
+++ b/Sources/TaskPulseCore/Steps.swift
@@ -1,13 +1,15 @@
 import Foundation
 
 /// The five kinds of step recorded for the current Codex turn.
-public enum StepKind: String, CaseIterable {
+public enum StepKind: String, CaseIterable, Encodable {
     case toolCall, command, fileChange, commentary, result
 }
 
 /// One step of the current turn. Text is a single line, already cut to `textLimit` characters.
 /// Steps live in memory only; they are never written to disk or sent to paired devices.
-public struct Step: Equatable {
+/// Encoded for `TaskPulse --snapshot` only, as exactly the keys `kind`, `at` and `text`.
+public struct Step: Equatable, Encodable {
+    enum CodingKeys: String, CodingKey { case kind, at, text }
     /// Maximum characters of `text`, the trailing "…" included.
     public static let textLimit = 80
     public let kind: StepKind
diff --git a/Sources/TaskPulseCore/TaskSummary.swift b/Sources/TaskPulseCore/TaskSummary.swift
index 9b94482..b542ba4 100644
--- a/Sources/TaskPulseCore/TaskSummary.swift
+++ b/Sources/TaskPulseCore/TaskSummary.swift
@@ -44,6 +44,10 @@ public struct TaskRow: Encodable, Identifiable, Equatable {
     public var orphanReasons: [String] = []
     /// Controls available for this task. Filled by 004.
     public var controls: [TaskControl] = []
+    /// Recent steps of the current Codex turn, oldest first (007). Empty for Claude rows.
+    /// Memory only: encoded in `--snapshot`, never mapped onto the LAN wire model.
+    /// Not part of `==`: no visible row content depends on it yet, so it must not trigger republishing.
+    public var steps: [Step] = []
     public let threadId: String
     public let turnId: String
     public let title: String
@@ -137,10 +141,12 @@ public struct TaskSummary {
             var activity = turn.activity(waiting: waiting, approval: approval)
             let quiet = now - turn.lastEventAt
             if !waiting, quiet >= 120 { activity += " · \(durationText(minutes: Int(quiet / 60)))无新记录" }
-            tasks.append(TaskRow(threadId: id, turnId: turn.id, title: title, hosting: hosting, source: hosting.source,
-                                 approvalReadable: terminalStatus || hosting == .exec, lastEventAt: turn.lastEventAt,
-                                 cwd: state.meta.cwd, activity: activity, waiting: waiting, startedAt: turn.startedAt,
-                                 elapsedSeconds: max(0, Int((now - turn.startedAt).rounded(.down)))))
+            var row = TaskRow(threadId: id, turnId: turn.id, title: title, hosting: hosting, source: hosting.source,
+                              approvalReadable: terminalStatus || hosting == .exec, lastEventAt: turn.lastEventAt,
+                              cwd: state.meta.cwd, activity: activity, waiting: waiting, startedAt: turn.startedAt,
+                              elapsedSeconds: max(0, Int((now - turn.startedAt).rounded(.down))))
+            row.steps = turn.steps
+            tasks.append(row)
         }
         tasks.sort {
             if $0.waiting != $1.waiting { return $0.waiting }
diff --git a/Sources/taskpulse-check/StepChecks.swift b/Sources/taskpulse-check/StepChecks.swift
index e3eb004..ba7e5cd 100644
--- a/Sources/taskpulse-check/StepChecks.swift
+++ b/Sources/taskpulse-check/StepChecks.swift
@@ -1,5 +1,7 @@
 import Foundation
 import TaskPulseCore
+import TaskPulseKit
+import TaskPulseLAN
 
 // 007: the in-memory step buffer of the current Codex turn, driven through RolloutReader
 // with Fixtures/steps.jsonl copied into the scratch directory and records appended there.
@@ -119,4 +121,103 @@ func checkSteps(_ dir: URL) throws {
     check("本轮结束时缓冲区随轮次一并清空", reader.state?.turn == nil && steps().isEmpty)
     try add([start("thaw", at: 5004)])
     check("结束后再开新轮次从空缓冲区开始", reader.state?.turn?.id == "thaw" && steps().isEmpty)
+
+    // Snapshot: one collection round over a scratch Codex home (TASKPULSE_CODEX_HOME points there,
+    // never at the real one), encoded the way `TaskPulse --snapshot` does.
+    let fm = FileManager.default
+    let root = dir.appendingPathComponent("step-snapshot-\(UUID().uuidString)")
+    let savedHome = ProcessInfo.processInfo.environment["TASKPULSE_CODEX_HOME"]
+    setenv("TASKPULSE_CODEX_HOME", root.appendingPathComponent("codex").path, 1)
+    defer {
+        if let savedHome { setenv("TASKPULSE_CODEX_HOME", savedHome, 1) } else { unsetenv("TASKPULSE_CODEX_HOME") }
+        try? fm.removeItem(at: root)
+    }
+    guard let homePath = ProcessInfo.processInfo.environment["TASKPULSE_CODEX_HOME"] else {
+        throw FixtureError.invalid("TASKPULSE_CODEX_HOME")
+    }
+    let codexHome = URL(fileURLWithPath: homePath)
+    let day = codexHome.appendingPathComponent("sessions/2026/11/26")
+    try fm.createDirectory(at: day, withIntermediateDirectories: true)
+    let threadID = "dddddddd-0000-4000-8000-000000000004"
+    let rollout = day.appendingPathComponent("rollout-2026-11-26T00-00-00-\(threadID).jsonl")
+    try fm.copyItem(at: fixtures.appendingPathComponent("steps.jsonl"), to: rollout)
+    func write(_ records: [[String: Any]]) throws {
+        var data = Data()
+        for record in records {
+            data.append(try JSONSerialization.data(withJSONObject: record))
+            data.append(10)
+        }
+        try append(data, to: rollout)
+    }
+    // A long command and a tool output over 4 KB whose tails must never reach the JSON,
+    // then enough commentary to push the fixture's own steps out of the buffer.
+    let hiddenCommand = "echo " + String(repeating: "花", count: 200) + " COMMAND-TAIL-MARKER"
+    let hiddenOutput = "Process exited with code 0\n花期输出第一行\n"
+        + Array(repeating: "OUTPUT-BODY-MARKER 花期明细", count: 400).joined(separator: "\n")
+    try write([call("flood", hiddenCommand, at: 10), output("flood", hiddenOutput, at: 11)]
+              + (1...10).map { comment("核对第 \($0) 批花期。", at: 11 + Double($0)) })
+
+    let owner = LockOwner(pid: 110, executable: "/local/bin/codex", arguments: [], openRollouts: [rollout])
+    var sessions = CodexSessions(home: codexHome)
+    var summary = TaskSummary()
+    // Claude rows come from the existing initializer and never carry steps.
+    let claudeRow = sampleSnapshot().tasks[0]
+    let encoder = JSONEncoder()
+    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
+    func collect() throws -> (snapshot: Snapshot, json: String, rows: [[String: Any]]) {
+        let now = base + 100
+        let states = try sessions.poll(open: [threadID: [rollout]], now: Date(timeIntervalSince1970: now))
+        let list = summary.collect(states: states, owners: [threadID: owner], daemon: .unused,
+                                   titles: sessions.titles, now: now)
+        let snapshot = Snapshot(tasks: list.tasks + [claudeRow], interrupted: list.interrupted, sessionsReadable: true,
+                                daemon: DaemonStatus.unused.label, collectMs: 0)
+        let data = try encoder.encode(snapshot)
+        let rows = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["tasks"] as? [[String: Any]] ?? []
+        return (snapshot, String(decoding: data, as: UTF8.self), rows)
+    }
+    func codexSteps(_ rows: [[String: Any]]) -> [[String: Any]]? {
+        rows.first(where: { $0["threadId"] as? String == threadID })?["steps"] as? [[String: Any]]
+    }
+
+    let round = try collect()
+    let stepJSON = codexSteps(round.rows) ?? []
+    let times = stepJSON.compactMap { $0["at"] as? Double }
+    let memory = round.snapshot.tasks.first(where: { $0.threadId == threadID })?.steps ?? []
+    check("快照 JSON 中 Codex 任务的 steps 按发生先后排列，条数不超过缓冲区容量",
+          stepJSON.count == StepBuffer.capacity && times.count == stepJSON.count
+          && zip(times, times.dropFirst()).allSatisfy { $0 < $1 }
+          && stepJSON.compactMap { $0["text"] as? String } == memory.map(\.text)
+          && stepJSON.last?["text"] as? String == "核对第 10 批花期。")
+    check("快照 JSON 中每条步骤只有 kind、at、text 三个键，文本不超过字符上限",
+          !stepJSON.isEmpty && stepJSON.allSatisfy { step in
+              Set(step.keys) == ["kind", "at", "text"] && StepKind(rawValue: step["kind"] as? String ?? "") != nil
+                  && ((step["text"] as? String)?.count ?? Int.max) <= Step.textLimit
+          })
+    check("超过 4 KB 的工具输出全文和超长命令原文不出现在快照 JSON 中",
+          hiddenOutput.utf8.count > 4096 && memory.first?.kind == .command && memory.first?.text.hasPrefix("echo 花") == true
+          && memory.dropFirst().first?.text == "退出码 0：花期输出第一行"
+          && !round.json.contains("OUTPUT-BODY-MARKER") && !round.json.contains("COMMAND-TAIL-MARKER"))
+    let claudeJSON = round.rows.first(where: { $0["agent"] as? String == "claude" })
+    check("Claude 任务行的 steps 为空数组", claudeRow.steps.isEmpty && (claudeJSON?["steps"] as? [Any])?.isEmpty == true)
+
+    // The LAN wire model is mapped field by field and must not pick steps up.
+    let wire = WireSnapshot(round.snapshot, macName: "工作室", serverTime: base + 100, home: "/Users/me")
+    let wireData = try HTTPResponse.encoder.encode(wire)
+    let wireText = String(decoding: wireData, as: UTF8.self)
+    let wireRows = (try JSONSerialization.jsonObject(with: wireData) as? [String: Any])?["tasks"] as? [[String: Any]] ?? []
+    let activity = round.snapshot.tasks.first(where: { $0.threadId == threadID })?.activity ?? ""
+    check("按局域网服务的方式编码快照时不含 steps 键和步骤文字",
+          wireRows.count == 2 && wireRows.allSatisfy { $0["steps"] == nil } && !wireText.contains("\"steps\"")
+          && memory.count == StepBuffer.capacity
+          && memory.filter { !activity.contains($0.text) }.allSatisfy { !wireText.contains($0.text) })
+
+    // A new turn: the next snapshot holds only that turn's steps.
+    try write([start("sprout", at: 30)])
+    let fresh = try collect()
+    try write([comment("新一轮先看花苗。", at: 31)])
+    let next = try collect()
+    check("新轮次开始后，下一轮快照的 steps 为空数组或只含新轮次的步骤",
+          fresh.snapshot.tasks.first(where: { $0.threadId == threadID })?.turnId == "sprout"
+          && codexSteps(fresh.rows)?.isEmpty == true
+          && codexSteps(next.rows)?.compactMap { $0["text"] as? String } == ["新一轮先看花苗。"])
 }
diff --git "a/docs/todo/007_\346\255\245\351\252\244\346\227\266\351\227\264\347\272\277/design.md" "b/docs/todo/007_\346\255\245\351\252\244\346\227\266\351\227\264\347\272\277/design.md"
index 53f84a7..f85b6fa 100644
--- "a/docs/todo/007_\346\255\245\351\252\244\346\227\266\351\227\264\347\272\277/design.md"
+++ "b/docs/todo/007_\346\255\245\351\252\244\346\227\266\351\227\264\347\272\277/design.md"
@@ -51,3 +51,4 @@
 ## 进展
 
 - 2026-11-26　新增 Core 步骤类型与环形缓冲区，`ThreadState.consume` 按 rollout 记录追加步骤；新增 18 项检查（StepChecks.swift）和夹具 `Fixtures/steps.jsonl`；make check 324 项通过（0 项失败），make lint 通过。
+- 2026-11-26　`--snapshot` 的 JSON 中每项任务新增 `steps`（Codex 取当前轮次的步骤，Claude 为空数组），每条只编码 `kind`、`at`、`text`；局域网协议不变，不推送到手机。新增 6 项检查（StepChecks.swift），应为 324 + 6 = 330 项；make lint 通过；make check 的实际通过项数尚未取得：执行机首轮在 kit-check 阶段（钥匙串存取，早于本单代码）超时，本机执行环境无法运行命令，待执行机记录后补上。

```

## 技能

起步：std-coding、std-testing

执行中加载：无

## 执行机独立验证

["make", "check"] · 退出码 124

```
swift build --package-path Apple/TaskPulseKit
Building for debugging...
[0/7] Write sources
[1/7] Write taskpulsekit-check-entitlement.plist
[2/7] Write sources
[3/7] Write swift-version--1AB21518FC5DEDBE.txt
[5/14] Compiling TaskPulseKit Protocol.swift
[6/14] Compiling TaskPulseKit Pairing.swift
[7/14] Compiling TaskPulseKit Feed.swift
[8/14] Compiling TaskPulseKit Display.swift
[9/14] Emitting module TaskPulseKit
[10/14] Compiling TaskPulseKit Discovery.swift
[11/14] Compiling TaskPulseKit Client.swift
[12/16] Compiling taskpulsekit_check main.swift
[13/16] Emitting module taskpulsekit_check
[13/16] Write Objects.LinkFileList
[14/16] Linking taskpulsekit-check
[15/16] Applying taskpulsekit-check
Build complete! (30.15s)
Apple/TaskPulseKit/.build/debug/taskpulsekit-check
```

["make", "lint"] · 退出码 0

```
swift build -Xswiftc -warnings-as-errors
Building for debugging...
[0/14] Write sources
[4/14] Write TaskPulse-entitlement.plist
[4/14] Write taskpulse-check-entitlement.plist
[7/14] Write swift-version--1AB21518FC5DEDBE.txt
[9/35] Emitting module TaskPulseCore
[10/36] Compiling TaskPulseCore JSONLines.swift
[11/36] Compiling TaskPulseCore LockOwner.swift
[12/36] Compiling TaskPulseCore ClaudeSession.swift
[13/36] Compiling TaskPulseCore DisplayText.swift
[14/36] Compiling TaskPulseCore RolloutEvent.swift
[15/36] Compiling TaskPulseCore SessionCaches.swift
[16/36] Compiling TaskPulseCore Notifications.swift
[17/36] Compiling TaskPulseCore RolloutCatalog.swift
[18/36] Compiling TaskPulseCore TaskManagement.swift
[19/36] Compiling TaskPulseCore ToolCall.swift
[20/36] Compiling TaskPulseCore Snapshot.swift
[21/36] Compiling TaskPulseCore Steps.swift
[22/36] Compiling TaskPulseCore ThreadState.swift
[23/36] Compiling TaskPulseCore TaskSummary.swift
[24/36] Compiling TaskPulseKit Pairing.swift
[25/36] Compiling TaskPulseKit Protocol.swift
[26/36] Compiling TaskPulseKit Display.swift
[27/36] Compiling TaskPulseKit Feed.swift
[28/36] Emitting module TaskPulseKit
[29/36] Compiling TaskPulseKit Client.swift
[30/36] Compiling TaskPulseKit Discovery.swift
[31/41] Emitting module TaskPulseLAN
[32/41] Compiling TaskPulseLAN PairingAuthority.swift
[33/41] Compiling TaskPulseLAN HTTP.swift
[34/41] Compiling TaskPulseLAN LocalNetwork.swift
[35/41] Compiling TaskPulseLAN LANServer.swift
[36/70] Compiling taskpulse_check ReadmeChecks.swift
[37/70] Compiling taskpulse_check NotificationChecks.swift
[38/70] Compiling taskpulse_check PerfChecks.swift
[39/70] Emitting module taskpulse_check
[40/70] Compiling taskpulse_check ManagementChecks.swift
[41/70] Compiling taskpulse_check LANChecks.swift
[42/70] Compiling taskpulse_check ClaudeChecks.swift
[43/70] Compiling taskpulse_check ReviewChecks.swift
[44/70] Compiling taskpulse_check StepChecks.swift
[45/70] Compiling taskpulse_check main.swift
[45/70] Write Objects.LinkFileList
[46/70] Linking taskpulse-check
[47/70] Applying taskpulse-check
[49/70] Emitting module TaskPulse
[50/71] Compiling TaskPulse ClaudeCollector.swift
[51/71] Compiling TaskPulse Collector.swift
[52/71] Compiling TaskPulse DaemonClient.swift
[53/71] Compiling TaskPulse LANService.swift
[54/71] Compiling TaskPulse WaitingNotifier.swift
[55/71] Compiling TaskPulse RolloutCatalog.swift
[56/71] Compiling TaskPulse TaskControl.swift
[57/71] Compiling TaskPulse Launcher.swift
[58/71] Compiling TaskPulse LockScanner.swift
[59/71] Compiling TaskPulse PanelActions.swift
[60/71] Compiling TaskPulse PanelView.swift
[61/71] Compiling TaskPulse NotificationFooter.swift
[62/71] Compiling TaskPulse PairingFooter.swift
[63/71] Compiling TaskPulse TaskPulseApp.swift
[64/71] Compiling TaskPulse PanelInteraction.swift
[65/71] Compiling TaskPulse PanelPreview.swift
[66/71] Compiling TaskPulse PulseStrip.swift
[67/71] Compiling TaskPulse TaskRowView.swift
[68/71] Compiling TaskPulse Theme.swift
[68/71] Write Objects.LinkFileList
[69/71] Linking TaskPulse
[70/71] Applying TaskPulse
Build complete! (53.33s)
swift build --package-path Apple/TaskPulseKit -Xswiftc -warnings-as-errors
[0/1] Planning build
Building for debugging...
[0/4] Write swift-version--1AB21518FC5DEDBE.txt
[2/11] Compiling TaskPulseKit Feed.swift
[3/11] Compiling TaskPulseKit Discovery.swift
[4/11] Emitting module TaskPulseKit
[5/11] Compiling TaskPulseKit Client.swift
[6/11] Compiling TaskPulseKit Display.swift
[7/11] Compiling TaskPulseKit Pairing.swift
[8/11] Compiling TaskPulseKit Protocol.swift
[9/13] Compiling taskpulsekit_check main.swift
[10/13] Emitting module taskpulsekit_check
[10/12] Linking taskpulsekit-check
[11/12] Applying taskpulsekit-check
Build complete! (1.32s)
```
