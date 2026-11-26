# 编码结果

## Agent 总结

改动已写完，但**没有经过验证**：本环境的 Bash 每次调用都返回退出码 126，`pwd` 也一样，关掉沙箱后结果相同。所以 `make check`、`make lint` 都没跑，代码也没编译过。两条命令的退出码和通过项数需要执行机来记录。

## 改了什么

现在 `TaskPulse --snapshot` 输出的 JSON 里，每项任务多一个 `steps` 数组：
- **Codex 任务**：当前轮次最近的步骤，按先后排列，最多 12 条（`StepBuffer.capacity`）。
- **Claude 任务**：空数组。
- **每条步骤**：只有 `kind`、`at`、`text` 三个键。

快照的顶层键不变，发往手机的局域网协议也不变。

改动文件：
- `Sources/TaskPulseCore/Steps.swift`：`StepKind` 和 `Step` 改为可编码，用显式的键列表把编码限定在这三个键。
- `Sources/TaskPulseCore/TaskSummary.swift`：`TaskRow` 新增 `steps` 字段，默认空数组，所以现有的几处构造调用都不用改。Codex 行在 `collect` 里从当前轮次取步骤。
- `Sources/taskpulse-check/StepChecks.swift`：在现有的 `checkSteps` 末尾加了 6 项检查，`main.swift` 没动。
- `docs/todo/007_步骤时间线/design.md`：「进展」追加了一行。因为没跑成命令，通过项数写的是"预计 330 项，待执行机核实"，核实后需要改成实际数字。

## 怎么验证

检查在临时目录里搭一个 Codex 目录，用 `TASKPULSE_CODEX_HOME` 指过去，结束时恢复这个变量并删掉临时目录，不读本机真实会话。夹具是复制过去的 `Fixtures/steps.jsonl`，再追加一条超长命令、一段超过 4 KB 的工具输出（两者末尾各带一个标记串）和 10 条过程说明，让总步骤数超过 12。然后跑一轮采集，按 `--snapshot` 的方式编码。新增的 6 项检查：

1. 快照 JSON 中 Codex 任务的 steps 按发生先后排列，条数不超过缓冲区容量
2. 快照 JSON 中每条步骤只有 kind、at、text 三个键，文本不超过字符上限
3. 超过 4 KB 的工具输出全文和超长命令原文不出现在快照 JSON 中
4. Claude 任务行的 steps 为空数组
5. 按局域网服务的方式编码快照时不含 steps 键和步骤文字
6. 新轮次开始后，下一轮快照的 steps 为空数组或只含新轮次的步骤

**结果：都还没运行。** 原有 324 项加这 6 项，预计 330 项，满足"不少于 306"。我逐行复查了新代码的语法、运算符优先级和可能触发警告的写法，但这不能代替编译。

## 已知不足

- 没编译，也没跑检查，可能有编译错误或某项检查不通过。
- `--snapshot` 的输出变了，按约定 README 应该同步更新，但本单明确不改 README.md，所以 README 还没提到 `steps`。
- design.md 的「目标」和「不做」两节仍写着"不改 Snapshot JSON"，与本单不一致，我只追加了进展行，没改这两节。

## 设计决定

- **`steps` 不参与 `TaskRow` 的相等比较。** 界面还不显示步骤，如果算进去，只有步骤变化时也会触发面板重绘和向局域网推送。代价是将来界面显示步骤时，必须把它加回相等比较，否则界面不会刷新。
- **`steps` 用带默认值的可变字段，不加构造参数。** 这样现有的构造调用（`ClaudeSession`、`PanelPreview`、各检查文件）都不用改，Claude 行自然是空数组。
- **局域网模型不用改。** `WireSnapshot` 是逐个字段映射的，本来就不会带上 `steps`，第 5 项检查把这一点固定下来。
- **检查里的 Claude 行取自 `sampleSnapshot()`，不是真的跑一遍 Claude 采集。** 它和 `ClaudeSession.swift` 用的是同一个构造方式，足以说明 Claude 行为空数组，但不算端到端验证。
- **采集流程照搬 `PerfChecks` 的写法**（`CodexSessions` 加 `TaskSummary`），因为 `Collector` 在 App 那个 target 里，检查程序用不到。
- **待定：**
  - 拿到执行机结果后，把 design.md 里的项数改成实际值。
  - 如果编译失败，最可能的原因是 `StepChecks.swift` 新代码里某个长条件表达式类型推断超时，拆成几个局部变量就能解决。

## 基线

main · cfc41ad7715e5f2d97c80444cad6cef014a68b54

## 代码分支与提交

auto-harness/b3f0edb5073f14061d9b70070837a77e-code · c427ae62a2d12fcf41238e04313e70454c588152

https://github.com/zero7room/task-pulse/compare/cfc41ad7715e5f2d97c80444cad6cef014a68b54...c427ae62a2d12fcf41238e04313e70454c588152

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
index 53f84a7..074b149 100644
--- "a/docs/todo/007_\346\255\245\351\252\244\346\227\266\351\227\264\347\272\277/design.md"
+++ "b/docs/todo/007_\346\255\245\351\252\244\346\227\266\351\227\264\347\272\277/design.md"
@@ -51,3 +51,4 @@
 ## 进展
 
 - 2026-11-26　新增 Core 步骤类型与环形缓冲区，`ThreadState.consume` 按 rollout 记录追加步骤；新增 18 项检查（StepChecks.swift）和夹具 `Fixtures/steps.jsonl`；make check 324 项通过（0 项失败），make lint 通过。
+- 2026-11-26　`--snapshot` 的 JSON 中每项任务新增 `steps`（Codex 取当前轮次的步骤，Claude 为空数组），每条只编码 `kind`、`at`、`text`；局域网协议不变，不推送到手机。新增 6 项检查（StepChecks.swift）；make check 预计 330 项，本机执行环境无法运行命令，通过项数待执行机记录核实。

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
[2/7] Write taskpulsekit-check-entitlement.plist
[3/7] Write swift-version--1AB21518FC5DEDBE.txt
[5/14] Compiling TaskPulseKit Feed.swift
[6/14] Compiling TaskPulseKit Protocol.swift
[7/14] Compiling TaskPulseKit Display.swift
[8/14] Compiling TaskPulseKit Pairing.swift
[9/14] Compiling TaskPulseKit Client.swift
[10/14] Emitting module TaskPulseKit
[11/14] Compiling TaskPulseKit Discovery.swift
[12/16] Emitting module taskpulsekit_check
[13/16] Compiling taskpulsekit_check main.swift
[13/16] Write Objects.LinkFileList
[14/16] Linking taskpulsekit-check
[15/16] Applying taskpulsekit-check
Build complete! (30.58s)
Apple/TaskPulseKit/.build/debug/taskpulsekit-check
```

["make", "lint"] · 退出码 0

```
swift build -Xswiftc -warnings-as-errors
Building for debugging...
[0/14] Write sources
[0/14] Write taskpulse-check-entitlement.plist
[0/14] Write sources
[1/14] Write TaskPulse-entitlement.plist
[5/14] Write sources
[7/14] Write swift-version--1AB21518FC5DEDBE.txt
[9/35] Emitting module TaskPulseCore
[10/36] Compiling TaskPulseCore JSONLines.swift
[11/36] Compiling TaskPulseCore LockOwner.swift
[12/36] Compiling TaskPulseCore Notifications.swift
[13/36] Compiling TaskPulseCore RolloutCatalog.swift
[14/36] Compiling TaskPulseCore ClaudeSession.swift
[15/36] Compiling TaskPulseCore DisplayText.swift
[16/36] Compiling TaskPulseCore Snapshot.swift
[17/36] Compiling TaskPulseCore ThreadState.swift
[18/36] Compiling TaskPulseCore TaskSummary.swift
[19/36] Compiling TaskPulseCore Steps.swift
[20/36] Compiling TaskPulseCore RolloutEvent.swift
[21/36] Compiling TaskPulseCore SessionCaches.swift
[22/36] Compiling TaskPulseCore TaskManagement.swift
[23/36] Compiling TaskPulseKit Feed.swift
[24/36] Compiling TaskPulseKit Client.swift
[25/36] Compiling TaskPulseKit Protocol.swift
[26/36] Compiling TaskPulseKit Pairing.swift
[27/36] Compiling TaskPulseCore ToolCall.swift
[28/36] Compiling TaskPulseKit Display.swift
[29/36] Compiling TaskPulseKit Discovery.swift
[30/36] Emitting module TaskPulseKit
[31/41] Compiling TaskPulseLAN PairingAuthority.swift
[32/41] Compiling TaskPulseLAN LocalNetwork.swift
[33/41] Compiling TaskPulseLAN HTTP.swift
[34/41] Compiling TaskPulseLAN LANServer.swift
[35/41] Emitting module TaskPulseLAN
[36/70] Compiling taskpulse_check LANChecks.swift
[37/70] Compiling taskpulse_check ReviewChecks.swift
[38/70] Compiling taskpulse_check ReadmeChecks.swift
[39/70] Compiling taskpulse_check StepChecks.swift
[40/70] Compiling taskpulse_check PerfChecks.swift
[41/70] Compiling taskpulse_check NotificationChecks.swift
[42/70] Compiling taskpulse_check ManagementChecks.swift
[43/70] Compiling taskpulse_check ClaudeChecks.swift
[44/70] Emitting module taskpulse_check
[45/70] Compiling taskpulse_check main.swift
[45/70] Write Objects.LinkFileList
[46/70] Linking taskpulse-check
[47/70] Applying taskpulse-check
[49/70] Compiling TaskPulse ClaudeCollector.swift
[50/70] Compiling TaskPulse Collector.swift
[51/71] Emitting module TaskPulse
[52/71] Compiling TaskPulse WaitingNotifier.swift
[53/71] Compiling TaskPulse DaemonClient.swift
[54/71] Compiling TaskPulse LANService.swift
[55/71] Compiling TaskPulse Launcher.swift
[56/71] Compiling TaskPulse LockScanner.swift
[57/71] Compiling TaskPulse RolloutCatalog.swift
[58/71] Compiling TaskPulse TaskControl.swift
[59/71] Compiling TaskPulse NotificationFooter.swift
[60/71] Compiling TaskPulse PairingFooter.swift
[61/71] Compiling TaskPulse PanelActions.swift
[62/71] Compiling TaskPulse PanelView.swift
[63/71] Compiling TaskPulse PanelPreview.swift
[64/71] Compiling TaskPulse PulseStrip.swift
[65/71] Compiling TaskPulse TaskPulseApp.swift
[66/71] Compiling TaskPulse PanelInteraction.swift
[67/71] Compiling TaskPulse TaskRowView.swift
[68/71] Compiling TaskPulse Theme.swift
[68/71] Write Objects.LinkFileList
[69/71] Linking TaskPulse
[70/71] Applying TaskPulse
Build complete! (50.25s)
swift build --package-path Apple/TaskPulseKit -Xswiftc -warnings-as-errors
[0/1] Planning build
Building for debugging...
[0/4] Write swift-version--1AB21518FC5DEDBE.txt
[2/11] Compiling TaskPulseKit Display.swift
[3/11] Emitting module TaskPulseKit
[4/11] Compiling TaskPulseKit Feed.swift
[5/11] Compiling TaskPulseKit Pairing.swift
[6/11] Compiling TaskPulseKit Protocol.swift
[7/11] Compiling TaskPulseKit Discovery.swift
[8/11] Compiling TaskPulseKit Client.swift
[9/13] Emitting module taskpulsekit_check
[10/13] Compiling taskpulsekit_check main.swift
[10/12] Linking taskpulsekit-check
[11/12] Applying taskpulsekit-check
Build complete! (1.28s)
```
