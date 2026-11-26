# 编码结果

## Agent 总结

被另一个进程重新打开的 Codex 轮次，现在不再计入菜单栏数字和 `--snapshot` 的 `count`。这一行仍留在面板的任务列表里，显示原因「本轮由已退出的进程发起，现在的进程只是重新打开了对话，本轮实际已停止」。最终状态下 `make check` 退出码 0，合计 312 PASS、0 FAIL（不少于 308）；`make lint` 退出码 0；已有的 PerfChecks 全部通过。

## 改了什么、为什么

- **判定（TaskPulseCore）**：`TaskManagement.swift` 新增两项：
  - `reopenedReason`：这条原因的原文，产生原因和判定计数用的是同一个字符串。
  - `isCounted(row)`：纯函数，行的原因里有这一条就不计数。

  判断「重新打开」的两条规则没有改：同一轮换了 PID，或托管进程启动比本轮晚 2 秒以上。10、30、2 分钟阈值也没动。
- **共用计数口径**：`Snapshot.swift` 新增 `countedTasks`。`Snapshot.count` 和菜单栏的 `MenuStatus`（数字、举手图标、无障碍文字）都改用它。
- **必要接线，布局不变**：
  - 面板顶部的大数字、各 agent 的数量和标题改用 `countedTasks`，与菜单栏一致；任务列表照旧用全部行。
  - 局域网的 `waitingCount` 也改用 `countedTasks`，避免出现 `count` 为 0 而等待数为 1。协议字段没有改动。
- **文档**：
  - README「计数口径」改为「桌面端接手的残留轮次不计入数字」，写明面板里能看到原因，也写明 TaskPulse 晚于接手才启动时的局限；孤岛原因表里补了「这一行不计入数字」。
  - `ReadmeChecks` 第 33 行的断言随之更新，并新增一条：README 里不能再出现「目前仍计入数字」。
  - 004 design.md 中该条用删除线标为已解决，引用了下面 6 项检查的名称；「进展」追加了 2026-11-26 一行。

## 新增检查（ManagementChecks.swift 中原有的 `checkManagement`，共 6 项，全部 PASS）

1. 同一轮先后由两个 PID 托管时不计入菜单栏数字和 --snapshot 的 count
2. 托管进程晚于本轮开始 2 秒以上时不计数，恰好 2 秒仍计数
3. 不计数的重新打开轮次仍留在面板列表，原因写明本轮实际已停止
4. 正常运行、等你确认，以及仅因父进程为 launchd、没有终端或 30 分钟无新记录而可能被遗忘的任务照常计数
5. 坏输入：缺少托管进程的 PID 与事实时不判为重新打开，照常计数
6. Codex 会话目录夹具：终端发起的轮次被桌面端重新打开后，列表保留一行但计数为 0

第 6 项用临时目录：把 `TASKPULSE_CODEX_HOME` 和 `TASKPULSE_CLAUDE_HOME` 指向它，复制 `Fixtures/exec.jsonl` 进去，走一遍 `TaskSummary` → 填 pid → `annotate` → `Snapshot`，结束后恢复环境变量并删除目录。另外更新了 1 项 README 检查。

## 验证

- `make lint`：退出码 0。
- `make check`（最终状态）：退出码 0。Kit 检查 22 passed（钥匙串不可写，跳过 1 项，与本单无关）；`taskpulse-check` 合计 312 PASS、0 FAIL；`check-workflow.py` 通过。
- 我在本机直接调用 `swift build` 和检查程序都没有权限，所以只跑了 `make` 目标。
- 第一轮 `make check` 也是退出码 0、312 项，但那一轮的构建和我的编辑在时间上有交错，以上面最终状态这一轮为准。
- **没有按「先失败再通过」的要求做到**：检查写好后实现跟得太快，没有拿到一次实现前的失败运行记录。从逻辑上看，第 1、2、6 项在改动前会失败，因为改动前 `count` 等于全部行数。

## 已知不足

- 如果 TaskPulse 在接手之后才启动，而接手的进程（例如早已开着的桌面端）又启动得比本轮早，两条证据都拿不到，这一项仍会计数，要等 30 分钟无新记录才提示。README 和 design.md 都写了这一点。
- 判定靠原因文字是否在列表里。行必须经过 `annotate` 才有这个原因，目前 Collector 的所有行都会经过。

## 设计决定

- **用纯函数，不加 TaskRow 字段**：`TaskRow` 是自动生成编码的，加存储字段会改变 `--snapshot` 输出的 JSON 结构。用原因常量判定，加上 `orphanReasons` 本来就是计数口径的唯一来源，不会和面板显示的原因不一致。
- **只排除这一条原因**：其他原因（launchd、没有终端、等你确认超时、30 分钟无新记录）仍然只是提示，任务照常计数，与验收标准第 4 条一致。
- **面板顶部数字跟着菜单栏**：如果顶部数字和菜单栏不一样，用户会以为出了错。「N 项可能被遗忘」用的仍是全部行，所以不计数的行会体现在这里。
- **局域网 `waitingCount` 也用计数后的行**：只改了数值，没改字段，所以手机端协议保持向后兼容。
- **未决问题**：
  - 重新打开的行如果恰好在等待中，面板的 `waitingCount` 和氛围色仍按全部行计算，我没有改。需要的话再定。
  - 实机验收（真实 TUI 被杀后由桌面端接手）这次没有做。

## 基线

main · 0407d01c6415f742d2e45ec70f20f09e9a9f064e

## 代码分支与提交

auto-harness/a40c398af51b36dbfd6b608d3188cbbb-code · dadfdd246687ae1b9095b9c243babdbfc16626f9

https://github.com/zero7room/task-pulse/compare/0407d01c6415f742d2e45ec70f20f09e9a9f064e...dadfdd246687ae1b9095b9c243babdbfc16626f9

## diffstat

```
 README.md                                      |  4 +-
 Sources/TaskPulse/PanelView.swift              | 12 ++--
 Sources/TaskPulseCore/Snapshot.swift           |  7 ++-
 Sources/TaskPulseCore/TaskManagement.swift     | 11 +++-
 Sources/TaskPulseLAN/LANServer.swift           |  3 +-
 Sources/taskpulse-check/ManagementChecks.swift | 83 ++++++++++++++++++++++++++
 Sources/taskpulse-check/ReadmeChecks.swift     |  8 ++-
 docs/todo/004_task_management/design.md        |  3 +-
 8 files changed, 116 insertions(+), 15 deletions(-)

```

## diff

```diff
diff --git a/README.md b/README.md
index 971d458..e27557d 100644
--- a/README.md
+++ b/README.md
@@ -26,7 +26,7 @@
 - 没有会话记录的临时对话；
 - 进程已退出、但没有写下结束事件的轮次。这类轮次放进面板底部的「异常中断」区，标「进程已退出，未正常结束」，10 分钟后移出；如果这期间它的会话记录文件被删除，下一次采集就移出。
 
-桌面端接手的残留轮次：一轮在终端里被杀掉、没有写下结束事件，之后又在桌面端打开这条对话时，桌面端会持有线程锁，这一项目前仍计入数字。TaskPulse 在运行期间看到同一轮换了托管进程，会在这一行标出原因「本轮由已退出的进程发起，现在的进程只是重新打开了对话，本轮实际已停止」；如果 TaskPulse 是之后才启动的，要等 30 分钟没有新记录后才会提示。
+桌面端接手的残留轮次不计入数字：一轮在终端里被杀掉、没有写下结束事件，之后又在桌面端打开这条对话时，桌面端会持有线程锁，但这一轮实际已经停止。TaskPulse 在运行期间看到同一轮换了托管进程，或者持锁进程的启动时间比本轮开始晚 2 秒以上，就不再把这一行计入菜单栏数字和 `--snapshot` 的 `count`；这一行仍留在面板的任务列表里，标出原因「本轮由已退出的进程发起，现在的进程只是重新打开了对话，本轮实际已停止」。局限：如果 TaskPulse 是在接手之后才启动的，而接手的进程（例如早已开着的桌面端）又启动得比本轮早，就看不出换过托管进程，这一项仍计入数字，要等 30 分钟没有新记录后才会提示。
 
 ### Claude Code
 
@@ -69,7 +69,7 @@
 
 | 原因文字 | 含义 |
 | --- | --- |
-| 本轮由已退出的进程发起，现在的进程只是重新打开了对话，本轮实际已停止 | 这一轮原来的 Codex 进程已经退出，现在持锁的是后来重新打开对话的进程（例如桌面端） |
+| 本轮由已退出的进程发起，现在的进程只是重新打开了对话，本轮实际已停止 | 这一轮原来的 Codex 进程已经退出，现在持锁的是后来重新打开对话的进程（例如桌面端）；这一行不计入数字 |
 | 启动它的终端或程序已退出，进程已被系统收养（父进程为 launchd） | `codex exec`、带 `-c` 启动的终端或 Claude 进程的启动方已经不在了 |
 | 交互式终端已经没有控制终端，窗口可能已关闭 | 带 `-c` 启动的 Codex 终端失去了控制终端 |
 | 没有找到这个目录的 Codex 终端，窗口已关闭，任务仍在后台守护进程里运行 | 守护进程托管的线程找不到对应的终端；同一目录另开着终端时不会出现这条 |
diff --git a/Sources/TaskPulse/PanelView.swift b/Sources/TaskPulse/PanelView.swift
index 898b6b3..003c4e6 100644
--- a/Sources/TaskPulse/PanelView.swift
+++ b/Sources/TaskPulse/PanelView.swift
@@ -29,6 +29,8 @@ struct PanelView: View {
     }
 
     private var tasks: [TaskRow] { snapshot?.tasks ?? [] }
+    /// The header number uses the menu bar's count: reopened turns are listed but not counted.
+    private var counted: [TaskRow] { snapshot?.countedTasks ?? [] }
     private var waitingCount: Int { tasks.filter(\.waiting).count }
     private var orphanCount: Int { tasks.filter { !$0.orphanReasons.isEmpty }.count }
     private var mood: PanelMood { waitingCount > 0 ? .waiting : (tasks.isEmpty ? .idle : .running) }
@@ -95,10 +97,10 @@ struct PanelView: View {
     // MARK: Header
 
     private func header(_ snapshot: Snapshot) -> some View {
-        let agents = Set(tasks.map(\.agent))
+        let agents = Set(counted.map(\.agent))
         let headline: String = {
             if !snapshot.sessionsReadable { return "读不到会话记录" }
-            if tasks.isEmpty { return "没有进行中的任务" }
+            if counted.isEmpty { return "没有进行中的任务" }
             return agents.count == 1 ? "项 \(agents.first!.displayName) 任务进行中" : "项任务进行中"
         }()
         return VStack(alignment: .leading, spacing: 2) {
@@ -110,7 +112,7 @@ struct PanelView: View {
                 Spacer()
                 if agents.count > 1 {
                     ForEach([AgentKind.codex, .claude], id: \.self) { agent in
-                        let count = tasks.filter { $0.agent == agent }.count
+                        let count = counted.filter { $0.agent == agent }.count
                         HStack(spacing: 4) {
                             Text(verbatim: agent.displayName).foregroundStyle(Theme.tertiary)
                             Text(verbatim: "\(count)").foregroundStyle(Theme.secondary).monospacedDigit()
@@ -120,11 +122,11 @@ struct PanelView: View {
                 }
             }
             HStack(alignment: .center, spacing: 12) {
-                Text(verbatim: snapshot.sessionsReadable ? "\(tasks.count)" : "?")
+                Text(verbatim: snapshot.sessionsReadable ? "\(counted.count)" : "?")
                     .font(.system(size: 46, weight: .light, design: .rounded))
                     .monospacedDigit()
                     .contentTransition(.numericText())
-                    .animation(.snappy(duration: 0.35), value: tasks.count)
+                    .animation(.snappy(duration: 0.35), value: counted.count)
                     .foregroundStyle(LinearGradient(colors: [Theme.ink, Theme.ink.opacity(0.62)], startPoint: .top, endPoint: .bottom))
                 VStack(alignment: .leading, spacing: 4) {
                     Text(verbatim: headline).font(.system(size: 14, weight: .semibold))
diff --git a/Sources/TaskPulseCore/Snapshot.swift b/Sources/TaskPulseCore/Snapshot.swift
index 1adc6be..709fc4e 100644
--- a/Sources/TaskPulseCore/Snapshot.swift
+++ b/Sources/TaskPulseCore/Snapshot.swift
@@ -8,8 +8,10 @@ package struct Snapshot: Encodable, Equatable {
     package let collectMs: Double
     /// `~/.claude/sessions` could be listed (a missing directory counts as readable and empty). Added by 003.
     package let claudeReadable: Bool
+    /// Rows that count as running. Reopened turns (004) stay in `tasks` but are left out here.
+    package var countedTasks: [TaskRow] { tasks.filter(TaskManagement.isCounted) }
     /// Codex plus Claude running tasks; unknown when either source cannot be read.
-    package var count: Int? { sessionsReadable && claudeReadable ? tasks.count : nil }
+    package var count: Int? { sessionsReadable && claudeReadable ? countedTasks.count : nil }
 
     package init(tasks: [TaskRow], interrupted: [InterruptedRow], sessionsReadable: Bool, daemon: String, collectMs: Double,
                  claudeReadable: Bool = true) {
@@ -59,7 +61,8 @@ package struct MenuStatus: Equatable {
     package let accessibilityLabel: String
 
     package init(_ snapshot: Snapshot?) {
-        let tasks = snapshot?.tasks ?? []
+        // Same rows as `Snapshot.count`: reopened turns are not counted.
+        let tasks = snapshot?.countedTasks ?? []
         let waiting = tasks.reduce(0) { $0 + ($1.waiting ? 1 : 0) }
         icon = waiting > 0 ? "hand.raised.fill" : "waveform.path.ecg"
         let codex = tasks.filter { $0.agent == .codex }.count
diff --git a/Sources/TaskPulseCore/TaskManagement.swift b/Sources/TaskPulseCore/TaskManagement.swift
index 25a9cef..62cd934 100644
--- a/Sources/TaskPulseCore/TaskManagement.swift
+++ b/Sources/TaskPulseCore/TaskManagement.swift
@@ -61,6 +61,15 @@ public struct TaskManagement {
     public static let waitingLimit: TimeInterval = 600
     /// Not waiting and no new record for this long is probably stuck or forgotten.
     public static let quietLimit: TimeInterval = 1800
+    /// A running turn reopened by another process (takeover, or a host started after the turn).
+    public static let reopenedReason = "本轮由已退出的进程发起，现在的进程只是重新打开了对话，本轮实际已停止"
+
+    /// Whether a row counts as running (menu bar number, `--snapshot` count). A reopened turn has
+    /// already stopped: it stays listed with its reason but is not counted. Every other reason
+    /// is only a hint and the row still counts.
+    public static func isCounted(_ row: TaskRow) -> Bool {
+        !row.orphanReasons.contains(reopenedReason)
+    }
 
     /// First host seen for each running turn ("thread/turn"), kept for a day after the row disappears:
     /// a turn whose host died drops out, then comes back when another process reopens the thread.
@@ -96,7 +105,7 @@ public struct TaskManagement {
         // A running turn never moves between processes. A host that started after the turn, or
         // a different process holding the lock than the one that ran the turn, only reopened it.
         if row.agent == .codex, takenOver || (facts.startedAt.map { $0 > row.startedAt + 2 } ?? false) {
-            reasons.append("本轮由已退出的进程发起，现在的进程只是重新打开了对话，本轮实际已停止")
+            reasons.append(reopenedReason)
         }
         if privateHost, facts.parentPID == 1 {
             reasons.append("启动它的终端或程序已退出，进程已被系统收养（父进程为 launchd）")
diff --git a/Sources/TaskPulseLAN/LANServer.swift b/Sources/TaskPulseLAN/LANServer.swift
index b6e7b2f..00d1250 100644
--- a/Sources/TaskPulseLAN/LANServer.swift
+++ b/Sources/TaskPulseLAN/LANServer.swift
@@ -17,7 +17,8 @@ extension WireSnapshot {
                      activity: scrub(row.activity), waiting: row.waiting, startedAt: row.startedAt,
                      lastEventAt: row.lastEventAt, orphanReasons: row.orphanReasons.map(scrub))
         }
-        self.init(macName: macName, count: snapshot.count, waitingCount: tasks.filter(\.waiting).count,
+        // Same counting as the menu bar: reopened turns (004) are listed but not counted.
+        self.init(macName: macName, count: snapshot.count, waitingCount: snapshot.countedTasks.filter(\.waiting).count,
                   tasks: tasks, sessionsReadable: snapshot.sessionsReadable, serverTime: serverTime)
     }
 }
diff --git a/Sources/taskpulse-check/ManagementChecks.swift b/Sources/taskpulse-check/ManagementChecks.swift
index e33821e..3c56862 100644
--- a/Sources/taskpulse-check/ManagementChecks.swift
+++ b/Sources/taskpulse-check/ManagementChecks.swift
@@ -58,6 +58,45 @@ func checkManagement() {
     check("新一轮重新记录托管进程", nextTurn.first?.orphanReasons.isEmpty == true)
     check("annotate 同时填写控制项", reopened.first?.controls == [.reveal])
 
+    // Reopened turns are listed with their reason but not counted (004 known gap 1).
+    let reopenedText = "本轮由已退出的进程发起，现在的进程只是重新打开了对话，本轮实际已停止"
+    func snap(_ rows: [TaskRow]) -> Snapshot {
+        Snapshot(tasks: rows, interrupted: [], sessionsReadable: true, daemon: "已连接", collectMs: 1)
+    }
+    var handover = TaskManagement()
+    let beforeHandover = handover.annotate([row(.terminal, pid: 600)], facts: [:], now: 1000)
+    let afterHandover = handover.annotate([row(.client, pid: 56)], facts: [:], now: 1004)
+    check("同一轮先后由两个 PID 托管时不计入菜单栏数字和 --snapshot 的 count",
+          snap(beforeHandover).count == 1 && MenuStatus(snap(beforeHandover)).suffix == " 1"
+          && snap(afterHandover).count == 0 && MenuStatus(snap(afterHandover)).suffix.isEmpty
+          && MenuStatus(snap(afterHandover)).accessibilityLabel == "运行中的任务 0 项")
+    var lateHost = TaskManagement()
+    let late = lateHost.annotate([row(.client, pid: 56)], facts: ["t1": HostFacts(startedAt: 903)], now: 1100)
+    var onTimeHost = TaskManagement()
+    let onTime = onTimeHost.annotate([row(.client, pid: 56)], facts: ["t1": HostFacts(startedAt: 902)], now: 1100)
+    check("托管进程晚于本轮开始 2 秒以上时不计数，恰好 2 秒仍计数",
+          snap(late).count == 0 && MenuStatus(snap(late)).suffix.isEmpty
+          && snap(onTime).count == 1 && MenuStatus(snap(onTime)).suffix == " 1")
+    check("不计数的重新打开轮次仍留在面板列表，原因写明本轮实际已停止",
+          snap(afterHandover).tasks.map(\.threadId) == ["t1"] && afterHandover.first?.orphanReasons.first == reopenedText
+          && snap(late).tasks.count == 1 && late.first?.orphanReasons.first == reopenedText)
+    let usual = [row(.exec, lastEventAt: 2700, id: "run"), row(.daemon, waiting: true, lastEventAt: 2700, id: "ask"),
+                 row(.exec, lastEventAt: 2700, id: "adopted"), row(.terminal, lastEventAt: 2700, id: "closed"),
+                 row(.client, id: "quiet")]
+    let usualFacts = ["run": healthy, "ask": healthy, "adopted": adopted, "closed": HostFacts(startedAt: 800, parentPID: 400, hasTerminal: false),
+                      "quiet": healthy]
+    var usualTracker = TaskManagement()
+    let usualRows = usualTracker.annotate(usual, facts: usualFacts, now: 2800)
+    let usualReasons = usualRows.map { $0.orphanReasons.count }
+    check("正常运行、等你确认，以及仅因父进程为 launchd、没有终端或 30 分钟无新记录而可能被遗忘的任务照常计数",
+          usualReasons == [0, 0, 1, 1, 1] && snap(usualRows).count == 5 && MenuStatus(snap(usualRows)).suffix == " 5"
+          && MenuStatus(snap(usualRows)).icon == "hand.raised.fill"
+          && !usualRows.contains { $0.orphanReasons.contains(reopenedText) })
+    check("坏输入：缺少托管进程的 PID 与事实时不判为重新打开，照常计数",
+          { var t = TaskManagement(); return snap(t.annotate([row(.client, pid: nil)], facts: [:], now: 1100)).count == 1 }())
+    check("Codex 会话目录夹具：终端发起的轮次被桌面端重新打开后，列表保留一行但计数为 0",
+          (try? takeoverFromRollout()) == true)
+
     // Controls per host.
     check("客户端只能打开对话", TaskManagement.controls(row(.client)) == [.reveal])
     check("守护进程线程可中断和结束本轮", TaskManagement.controls(row(.daemon)) == [.interrupt, .terminate]
@@ -109,3 +148,47 @@ func checkManagement() {
     check("Claude 进程按路径识别", refusal(claude, live(path: "/u/.local/share/claude/versions/2.1.330", args: [], lock: false)) == nil
           && refusal(claude, live(path: "/opt/node/bin/node", args: [], lock: false)) == "进程不是 claude")
 }
+
+/// A turn started in a TUI, then reopened by the desktop app, read from a rollout in a temporary
+/// Codex home (TASKPULSE_CODEX_HOME / TASKPULSE_CLAUDE_HOME point there, never at the real ones).
+private func takeoverFromRollout() throws -> Bool {
+    let fm = FileManager.default
+    let root = fm.temporaryDirectory.appendingPathComponent("taskpulse-takeover-\(UUID().uuidString)")
+    let saved = ["TASKPULSE_CODEX_HOME", "TASKPULSE_CLAUDE_HOME"].map { ($0, ProcessInfo.processInfo.environment[$0]) }
+    setenv("TASKPULSE_CODEX_HOME", root.appendingPathComponent("codex").path, 1)
+    setenv("TASKPULSE_CLAUDE_HOME", root.appendingPathComponent("claude").path, 1)
+    defer {
+        for (key, value) in saved {
+            if let value { setenv(key, value, 1) } else { unsetenv(key) }
+        }
+        try? fm.removeItem(at: root)
+    }
+    guard let codexHome = ProcessInfo.processInfo.environment["TASKPULSE_CODEX_HOME"] else { return false }
+    let sessions = URL(fileURLWithPath: codexHome).appendingPathComponent("sessions/2026/11/26")
+    try fm.createDirectory(at: sessions, withIntermediateDirectories: true)
+    try fm.createDirectory(at: root.appendingPathComponent("claude"), withIntermediateDirectories: true)
+    let url = sessions.appendingPathComponent("rollout-takeover.jsonl")
+    try fm.copyItem(at: fixtures.appendingPathComponent("exec.jsonl"), to: url)
+    let state = try read(url)
+    let id = state.meta.id
+    let tui = LockOwner(pid: 108, executable: "/local/bin/codex", arguments: ["-c", "a=b"])
+    let desktop = LockOwner(pid: 101, executable: "/Applications/ChatGPT.app/Contents/MacOS/codex", arguments: [])
+    var summary = TaskSummary()
+    var management = TaskManagement()
+    func snapshot(_ owner: LockOwner, now: TimeInterval) -> Snapshot {
+        // Same steps as Collector.manage: the lock owner's pid goes on the row, then annotate.
+        let rows = summary.collect(states: [id: state], owners: [id: owner], daemon: DaemonStatus(connected: false),
+                                   titles: [:], now: now).tasks.map { row -> TaskRow in
+            var row = row
+            row.pid = owner.pid
+            return row
+        }
+        return Snapshot(tasks: management.annotate(rows, facts: [:], now: now), interrupted: [], sessionsReadable: true,
+                        daemon: "未使用", collectMs: 1)
+    }
+    let running = snapshot(tui, now: 200)
+    let reopened = snapshot(desktop, now: 202)
+    return running.count == 1 && running.tasks.first?.orphanReasons.isEmpty == true
+        && reopened.count == 0 && reopened.tasks.map(\.threadId) == [id]
+        && reopened.tasks.first?.orphanReasons.first?.hasPrefix("本轮由已退出的进程发起") == true
+}
diff --git a/Sources/taskpulse-check/ReadmeChecks.swift b/Sources/taskpulse-check/ReadmeChecks.swift
index 02a8f22..2ccd5a9 100644
--- a/Sources/taskpulse-check/ReadmeChecks.swift
+++ b/Sources/taskpulse-check/ReadmeChecks.swift
@@ -30,9 +30,11 @@ func checkReadme() throws {
           has(counting, ["### Codex", "### Claude Code"])
           && has(codex, ["计入", "不计入", "子代理", "临时对话", "异常中断", "10 分钟"])
           && has(claude, ["计入", "不计入", "~/.claude/sessions", "claude -p", "空闲"]))
-    check("README 写明桌面端接手的残留轮次目前仍计入数字，并可在面板看到原因",
-          has(codex, ["桌面端接手的残留轮次", "仍计入数字",
-                      "本轮由已退出的进程发起，现在的进程只是重新打开了对话，本轮实际已停止"]))
+    check("README 写明桌面端接手的残留轮次不计入数字、可在面板看到原因，以及 TaskPulse 启动晚于接手时的局限",
+          has(codex, ["桌面端接手的残留轮次不计入数字", "仍留在面板的任务列表里", "2 秒以上", "--snapshot",
+                      "本轮由已退出的进程发起，现在的进程只是重新打开了对话，本轮实际已停止",
+                      "接手之后才启动", "30 分钟没有新记录"])
+          && !codex.contains("目前仍计入数字"))
 
     let waiting = section("## 等待与读不到时的显示")
     check("README 说明等你确认、2 分钟与 30 分钟无新记录的提示",
diff --git a/docs/todo/004_task_management/design.md b/docs/todo/004_task_management/design.md
index 2670205..b731825 100644
--- a/docs/todo/004_task_management/design.md
+++ b/docs/todo/004_task_management/design.md
@@ -127,7 +127,7 @@ VERIFY refused: 任务信息已过期，请等面板刷新后再试
 
 ## 已知不足
 
-- **桌面端接手的残留轮次**：一轮在 TUI 中被杀掉（没有 `turn_aborted`）后，如果桌面端打开这条对话，桌面 app-server 会持有线程锁，001 的规则会把它当作仍在运行的客户端任务。TaskPulse 正在运行时能凭「同一轮换了托管进程」标出「本轮实际已停止」；若 TaskPulse 是之后才启动的，只能等 30 分钟无新记录的提示。桌面端不会自动释放这类线程，守护进程的 `thread/archive` 也因「already has an active writer」拒绝。建议 001 后续考虑把这条判据从「提示」升级为「不计数」，由核心决策会话定。
+- ~~**桌面端接手的残留轮次**：一轮在 TUI 中被杀掉（没有 `turn_aborted`）后，如果桌面端打开这条对话，桌面 app-server 会持有线程锁，001 的规则会把它当作仍在运行的客户端任务。TaskPulse 正在运行时能凭「同一轮换了托管进程」标出「本轮实际已停止」；若 TaskPulse 是之后才启动的，只能等 30 分钟无新记录的提示。桌面端不会自动释放这类线程，守护进程的 `thread/archive` 也因「already has an active writer」拒绝。建议 001 后续考虑把这条判据从「提示」升级为「不计数」，由核心决策会话定。~~ **已解决（2026-11-26）**：负责人决定升级为「不计数」。带「本轮由已退出的进程发起…」原因的行（同一轮换了 PID，或托管进程启动晚于本轮 2 秒以上）由 `TaskManagement.isCounted` 判为不计数，`Snapshot.count`、菜单栏 `MenuStatus`、面板顶部数字和局域网计数共用 `Snapshot.countedTasks`；这一行仍留在任务列表里显示原因。检查：「同一轮先后由两个 PID 托管时不计入菜单栏数字和 --snapshot 的 count」「托管进程晚于本轮开始 2 秒以上时不计数，恰好 2 秒仍计数」「不计数的重新打开轮次仍留在面板列表，原因写明本轮实际已停止」「正常运行、等你确认，以及仅因父进程为 launchd、没有终端或 30 分钟无新记录而可能被遗忘的任务照常计数」「坏输入：缺少托管进程的 PID 与事实时不判为重新打开，照常计数」「Codex 会话目录夹具：终端发起的轮次被桌面端重新打开后，列表保留一行但计数为 0」。仍有的局限：TaskPulse 在接手之后才启动、且接手进程（如早已开着的桌面端）启动早于本轮时，两条证据都没有，这一项仍计数，只能等 30 分钟无新记录的提示。
 - 守护进程线程的「中断」与终端里按 Esc 一致，后台命令可能仍在运行；要彻底停掉需用「结束」。
 - 守护进程线程与终端窗口的对应靠工作目录匹配，同目录开着别的终端时不会报「没有终端」。
 - 客户端任务没有中断入口，只能打开对话后在桌面端处理。
@@ -138,3 +138,4 @@ VERIFY refused: 任务信息已过期，请等面板刷新后再试
 
 - 2026-11-22　立项并完成首版。实测各托管方式的信号与守护进程请求（见「实测」）；Core 中加入孤岛判定、控制项与信号安全校验；实现 `TaskControl.swift`、`DaemonClient.stop`、LockScanner 的进程事实与终端客户端、Collector 填充与 AppDelegate 注入；001 的只读约定改为「采集只读，用户点击后才发送单次操作」。`taskpulse-check` 新增 004 断言（每条孤岛判据及其边界、每种托管方式的控制项、PID 复用、共享宿主、非本人进程、非 codex/claude、不再持锁）。测试进程已全部清理（`ps` 中没有 `/tmp/tp004` 相关进程，守护进程已卸载全部测试线程）。遗留一项显示：深链实测时桌面端打开了测试线程 `01a20135…`（`/tmp/tp004/tui3dir`，其上一轮被 SIGINT 杀死、没有结束事件），桌面 app-server 一直持有它的锁，面板因此显示一条客户端任务，没有任何进程在跑；它会在桌面端释放该线程（如重启桌面端）后消失，见「已知不足」第一条。`make lint` 通过，`make check` 249 项通过。
 - 2026-11-25　时长文字统一：Core 新增 `durationText(minutes:)`（不足 60 分钟写「N 分钟」，满 60 分钟写「X 小时 Y 分钟」，Y 为 0 时只写「X 小时」），「等你确认已 …」「…没有新记录」、001/003 的「…无新记录」和异常中断区的「…前」都改用它；阈值、计时口径与向下取整不变。`taskpulse-check` 新增 4 项，原「等你确认已 66 分钟」改为「等你确认已 1 小时 6 分钟」；`make lint` 通过，`make check` 253 项通过。
+- 2026-11-26　「已知不足」第一条改为不计数：Core 新增 `TaskManagement.reopenedReason`、`TaskManagement.isCounted` 与 `Snapshot.countedTasks`，`--snapshot` 的 `count`、菜单栏数字与无障碍文字、面板顶部数字和局域网 `count`/`waitingCount` 都不再计入带「本轮由已退出的进程发起…」原因的行，这一行仍留在任务列表里；判据（换 PID、托管进程晚于本轮 2 秒以上）与 10、30 分钟阈值不变。README「计数口径」改写并写明 TaskPulse 启动晚于接手时的局限，ReadmeChecks 对应断言随之更新。`ManagementChecks` 新增 6 项；`make lint` 通过，`make check` 312 项通过。

```

## 技能

起步：std-coding、std-testing

执行中加载：无

## 执行机独立验证

["make", "check"] · 退出码 0

```
PASS 阻塞式 function_call 压过命令
PASS 其他调用的输出不解除等待
PASS 同一 call_id 的输出解除等待
PASS 阻塞式 custom_tool_call
PASS 自定义提问收到输出
PASS 代码模式的阻塞式提问
PASS 代码模式按外层 call_id 解除等待
PASS 异步提问继续执行
PASS 代码模式的异步提问继续执行
PASS 引号内的提问示例不会触发等待
PASS 其他轮次的中断不影响当前轮
PASS 同一轮中断即移出
PASS 新轮清空调用与说明并重新计时
PASS 前轮迟到的完成事件无效
PASS 本轮首条消息先去除标题标记和空白，再截四十字加省略号
PASS 过程说明合并换行、制表与连续空白，去成对反引号
PASS 过程说明保留孤立反引号
PASS 跨行配对反引号只去标记
PASS 六十字过程说明完整显示
PASS 超长过程说明截六十字并加省略号
PASS 命令合并空白并去成对反引号
PASS 代码模式的转义换行和制表按实际命令显示
PASS heredoc 只显示到重定向标记
PASS 反引号包围的 heredoc 先去掉成对标记
PASS 代码模式的多行 heredoc 也只显示标记
PASS 引号内的双小于号和 here-string 保留
PASS 刚好六十字的命令完整显示
PASS 测试分类读取六十字以后的命令
PASS 小写子串识别 test
PASS 小写子串识别 pytest
PASS 小写子串识别 make check
PASS 小写子串识别 swift test
PASS 小写子串识别 npm test
PASS 小写子串识别 pnpm test
PASS 小写子串识别 go test
PASS 小写子串识别 cargo test
PASS 小写子串识别 xcodebuild test
PASS 匹配轮次完成后移出
PASS 线程 id 取自首行，轮次取自开始事件
PASS 写到 UTF-8 字符中间暂不消费
PASS 失锁时仍能补读刚写完整的结束事件
PASS 无新字节保留偏移
PASS 文件截断后重置
PASS 失锁后只补读增量，换文件不触发冷启动回扫
PASS 同路径换文件后重读首行
PASS 分段文件名误中时只认首行权威 id
PASS 增量读取六 MiB 填充行后仍从原起点计时
PASS 持锁线程冷启动找回距尾超过六 MiB 的开始事件
PASS 忽略正文中的同名标记，回放至最后一行
PASS 开始标记跨回扫块边界仍能识别
PASS 只有正文标记和未写完的开始行时冷启动无任务
PASS 冷启动缓存的半行补齐后增量识别起点
PASS 多轮冷启动只取最后一个开始事件
PASS 冷启动回放到中断事件后不计旧轮次
PASS Claude 运行中：busy 且进程存活计一项
PASS Claude 本轮起点取最后一个 turnPosition 的用户记录
PASS Claude 活动文字：未返回的 Bash 测试命令
PASS Claude 标题：派生会话名不用，去掉图片占位与包裹标签取首行
PASS Claude 来源与托管
PASS Claude 工具返回后回落到最近一句说明
PASS Claude 修改文件显示文件名
PASS Claude 子代理不计数，侧链记录不改本轮与活动
PASS Claude 空闲、仅后台 shell、未认领的 spare 和守护进程都不计数
PASS Claude 等你确认：读 waitingFor，置顶且仍计数
PASS Claude 等待回答提问
PASS Claude 轮次进行中打开对话框仍算等待
PASS Claude 本轮结束但后台子代理在跑：只算一项，起点不变
PASS Claude 空闲时打开菜单（dialog open 且本轮已结束）不计数
PASS Claude 通知开启新一轮，从新起点计时
PASS Claude 非人工输入不作标题，回退到目录与短 id
PASS Claude 两分钟无新记录时注明
PASS Claude 静默超过一小时按「小时 分钟」注明
PASS Claude 标题优先用 AI 标题
PASS Claude 标题优先用用户命名的会话名
PASS Claude 标题最优先 /rename 的自定义标题
PASS Claude procStart 按 UTC 解析
PASS Claude 单位数日期的 ps 补空格格式
PASS Claude 进程起始时间一致才算同一进程
PASS Claude 无 procStart 时进程须早于记录
PASS Claude 进程已退出（或 PID 被复用）但记录仍为 busy：不计数，进入异常中断区
PASS Claude 异常中断满十分钟移除
PASS Claude 记录消失后清除异常中断
PASS Claude 来源：print、桌面、VS Code、后台
PASS Claude 读不到对话记录时起点回退到状态变化时间
PASS Claude 对话目录名与 Claude Code 相同（UTF-16 单元替换）
PASS Claude 冷启动从尾部回找最后一轮及其之前最近的 AI 标题，正文里的同名标记不算
PASS Claude 增量读取只读新增字节
PASS 菜单栏数字是 Codex 与 Claude 之和
PASS 无障碍文字分列两种任务和等待
PASS Claude 行不触发 Codex 审批脚注
PASS Claude 会话目录不可读：Codex 照常计数，总数标问号并注明
PASS 快照每项带 agent，Claude 行带 pid
PASS 配对码是 6 位数字并写入偏好设置
PASS 重启后沿用同一配对码
PASS 错误配对码被拒
PASS 格式不对的配对码也算失败
PASS 正确配对码换取 43 位随机 token
PASS 带 Bearer token 通过
PASS 无 token、错 token、缺 Bearer 前缀都被拒
PASS 只存 token 的摘要，不存原文
PASS 重启后已配对设备仍有效
PASS 一分钟内第 5 次错误后进入限速，正确码也不再比对
PASS 限速期间错误码不再累计
PASS 窗口过去后可以再配对
PASS 重置换新码并吊销所有 token
PASS 局域网与本机地址放行
PASS 公网、CGNAT 和主机名拒绝
PASS 解析 GET：去掉查询串，头名小写
PASS 头没收完时等待
PASS 正文没收完时等待
PASS 正文收齐后解析
PASS 超长头、超大正文、分块传输、乱码请求行被拒
PASS 局域网快照与本机同口径：计数、等待数、起点
PASS cwd 只给目录名
PASS 标题和活动里的家目录写成 ~
PASS 带上 agent 与可能被遗忘的原因
PASS 会话不可读时 count 为 null
PASS 公网来源一律 403
PASS 不提供写操作：对快照 POST 得 405，未知路径 404
PASS 配对请求缺正文 400
PASS 无 token 访问事件流 401
PASS 本机回环上启动局域网服务
PASS /v1/info 不需要 token，带服务器 id
PASS 无 token 取快照 401
PASS 伪造 token 取快照 401
PASS 错误配对码 401 pairing_code_invalid
PASS 正确配对码返回 token 与服务器 id
PASS 首轮采集前取快照 503
PASS 配对后取到快照
PASS 快照 JSON 字段齐全
PASS 快照不泄露完整路径、pid 和操作项
PASS 响应不缓存
PASS 事件流先推当前快照，变化后再推一次
PASS 一分钟内 5 次错误配对后限速 429，正确码也被挡
PASS 重置配对码后旧 token 失效
PASS README 计数口径分 Codex 与 Claude Code 两节，各写计入与不计入
PASS README 写明桌面端接手的残留轮次不计入数字、可在面板看到原因，以及 TaskPulse 启动晚于接手时的局限
PASS README 说明等你确认、2 分钟与 30 分钟无新记录的提示
PASS README 列出读不到审批或会话记录时的显示文案
PASS README 说明「等你确认」通知的时机、启动不通知和面板开关
PASS README 逐条解释孤岛原因并说明在面板中怎么查看
PASS README 说明中断与结束的条件、二次确认和安全规则
PASS README 说明手机配对、重置配对和关闭局域网的方法
PASS README 写明操作日志的文件位置
PASS README 不写费用和限额
PASS Codex rollout 冷启动回扫的读取计入字节计数
PASS Codex rollout 无变化时，一轮读取 0 字节
PASS Codex rollout 追加 N 字节后，这一轮读取恰好 N 字节
PASS Claude 会话记录无变化时，读取 0 字节
PASS Claude 会话记录追加 N 字节后，读取恰好 N 字节
PASS thread names 无变化时，读取 0 字节
PASS thread names 追加 N 字节后，读取恰好 N 字节
INFO Codex 50 MB 冷启动：尾部 3178882 字节 0.00130325 秒，开头 105973217 字节 0.137100584 秒
PASS Codex 50 MB rollout 冷启动，开始事件靠近尾部时读取不超过 4 MiB
PASS Codex 50 MB rollout 冷启动，开始事件靠近开头时读取不超过 104 MiB
PASS Codex 50 MB rollout 冷启动识别最后一轮的 turn id 和起点
PASS Codex 50 MB rollout 冷启动耗时低于阈值（尾部 2 秒，开头 20 秒）
INFO Claude 50 MB 冷启动：尾部 7341553 字节 0.001340834 秒，开头 105940672 字节 0.201654417 秒
PASS Claude 50 MB 会话记录冷启动，提问靠近尾部时读取不超过 8 MiB
PASS Claude 50 MB 会话记录冷启动，提问靠近开头时读取不超过 104 MiB
PASS Claude 50 MB 会话记录冷启动识别最后的提问和标题
PASS Claude 50 MB 会话记录冷启动耗时低于阈值（尾部 2 秒，开头 20 秒）
PASS 冷启动合成文件读完即删除
PASS 30 个 Codex 和 30 个 Claude 会话冷启动：Codex 30 项进行中，Claude 25 项进行中、5 项中断
INFO 60 个会话无变化的增量轮：0 字节 0.003828125 秒
PASS 60 个会话无变化的增量轮读取 0 字节，结果与冷启动相同
PASS 60 个会话无变化的增量轮耗时低于 0.25 秒
PASS Codex 缓存不超过会话数：读取器、目录文件、目录候选、标题、中断记录都不超过 30，日期目录不超过 14
PASS Claude 缓存不超过会话数：会话记录、对话读取器、中断记录都不超过 30
PASS 删除 10 个 Codex 会话后，对应的读取器和标题已清除
PASS 删除 10 个 Claude 会话后，对应的会话记录、对话读取器和中断记录已清除
PASS 删除 10 个会话后，两边各缓存元素数都不超过 20
PASS 删除后 Codex 15 项进行中、5 项仅失去锁的显示为中断，Claude 20 项进行中
PASS 缓存检查的合成文件用完即删除
PASS 线程从未等待变为等待时恰好发 1 条通知，文案为中文并含任务标题
PASS 持续等待的后续轮次不再通知，退出等待后再次进入时再发 1 条
PASS 启动第一轮已在等待的任务不通知，之后持续等待也不补发
PASS 第一轮没有任务时只建立基线，下一轮新出现的等待任务照常通知
PASS 开关关闭时任何轮次都不通知
PASS 关闭期间已在等待的任务，打开开关后不补发，之后重新进入等待才通知
PASS 通知开关默认开启，存为关闭后读出关闭，非布尔值按开启处理
PASS 消失的线程在下一轮从去重状态清除，状态元素数不超过本轮任务数
PASS 线程消失后再以等待状态出现时视为新进入，发 1 条
PASS 坏输入：空白标题用「未命名任务」，同一线程重复出现只发 1 条
PASS 同一轮 200 项同时进入等待各发 1 条，按任务顺序，标识互不相同
PASS 只有 bundle 标识不为空时才允许调用系统通知
PASS 检查程序没有 bundle 标识，不会触发系统通知
合计 312 PASS，0 FAIL
python3 scripts/check-workflow.py
PASS 非 codex 同进程第二轮跳过 proc_pidpath
PASS PID 相同且仅启动微秒不同也重新识别
PASS PID 相同且启动秒不同重新识别
PASS 进程消失后负缓存已清除
PASS 同 PID 同启动时间的 shell exec 成 codex 后可被识别并继续扫描
PASS 持锁进程打开的旧分段优先于最近目录的同 id 更新文件，首行 id 错配不计
PASS 打开的候选首行不匹配时回退到目录候选
PASS 仅有锁的临时线程不计；有记录的线程仍能通过目录回退
PASS 存在守护进程持锁且连接失败仍计数并提示
PASS 无守护进程持锁时快照标未使用，监听套接字未收到连接
PASS install 演练只替换目标目录下的同名应用，未实际安装
```

["make", "lint"] · 退出码 0

```
swift build -Xswiftc -warnings-as-errors
[0/1] Planning build
Building for debugging...
[0/7] Write swift-version--1AB21518FC5DEDBE.txt
[2/27] Compiling TaskPulseCore RolloutEvent.swift
[3/28] Compiling TaskPulseCore Notifications.swift
[4/28] Compiling TaskPulseCore RolloutCatalog.swift
[5/28] Compiling TaskPulseCore Snapshot.swift
[6/28] Compiling TaskPulseCore SessionCaches.swift
[7/28] Compiling TaskPulseCore ToolCall.swift
[8/28] Compiling TaskPulseKit Protocol.swift
[9/28] Compiling TaskPulseKit Feed.swift
[10/28] Compiling TaskPulseKit Pairing.swift
[11/28] Compiling TaskPulseKit Display.swift
[12/28] Emitting module TaskPulseKit
[13/28] Compiling TaskPulseKit Client.swift
[14/28] Compiling TaskPulseKit Discovery.swift
[15/28] Compiling TaskPulseCore ThreadState.swift
[16/28] Compiling TaskPulseCore TaskManagement.swift
[17/28] Compiling TaskPulseCore TaskSummary.swift
[18/28] Compiling TaskPulseCore JSONLines.swift
[19/28] Compiling TaskPulseCore LockOwner.swift
[20/28] Emitting module TaskPulseCore
[21/28] Compiling TaskPulseCore ClaudeSession.swift
[22/28] Compiling TaskPulseCore DisplayText.swift
[23/33] Compiling TaskPulseLAN LocalNetwork.swift
[24/33] Compiling TaskPulseLAN HTTP.swift
[25/33] Compiling TaskPulseLAN PairingAuthority.swift
[26/33] Emitting module TaskPulseLAN
[27/33] Compiling TaskPulseLAN LANServer.swift
[28/61] Compiling taskpulse_check NotificationChecks.swift
[29/61] Compiling TaskPulse ClaudeCollector.swift
[30/61] Compiling TaskPulse Collector.swift
[31/62] Emitting module TaskPulse
[32/62] Compiling TaskPulse WaitingNotifier.swift
[33/62] Compiling taskpulse_check ManagementChecks.swift
[34/62] Compiling taskpulse_check LANChecks.swift
[35/62] Compiling taskpulse_check PerfChecks.swift
[36/62] Emitting module taskpulse_check
[37/62] Compiling taskpulse_check ClaudeChecks.swift
[38/62] Compiling TaskPulse Launcher.swift
[39/62] Compiling TaskPulse LockScanner.swift
[40/62] Compiling TaskPulse NotificationFooter.swift
[41/62] Compiling TaskPulse PairingFooter.swift
[42/62] Compiling TaskPulse DaemonClient.swift
[43/62] Compiling TaskPulse LANService.swift
[44/62] Compiling TaskPulse PanelActions.swift
[45/62] Compiling TaskPulse PanelView.swift
[46/62] Compiling TaskPulse RolloutCatalog.swift
[47/62] Compiling TaskPulse TaskControl.swift
[48/62] Compiling TaskPulse TaskPulseApp.swift
[49/62] Compiling TaskPulse PanelInteraction.swift
[50/62] Compiling taskpulse_check ReviewChecks.swift
[51/62] Compiling taskpulse_check ReadmeChecks.swift
[52/62] Compiling taskpulse_check main.swift
[52/61] Linking taskpulse-check
[53/61] Applying taskpulse-check
[55/61] Compiling TaskPulse PanelPreview.swift
[56/61] Compiling TaskPulse PulseStrip.swift
[57/61] Compiling TaskPulse TaskRowView.swift
[58/61] Compiling TaskPulse Theme.swift
[58/60] Linking TaskPulse
[59/60] Applying TaskPulse
Build complete! (10.33s)
swift build --package-path Apple/TaskPulseKit -Xswiftc -warnings-as-errors
[0/1] Planning build
Building for debugging...
[0/4] Write swift-version--1AB21518FC5DEDBE.txt
[2/11] Compiling TaskPulseKit Pairing.swift
[3/11] Compiling TaskPulseKit Display.swift
[4/11] Compiling TaskPulseKit Protocol.swift
[5/11] Compiling TaskPulseKit Feed.swift
[6/11] Emitting module TaskPulseKit
[7/11] Compiling TaskPulseKit Client.swift
[8/11] Compiling TaskPulseKit Discovery.swift
[9/13] Compiling taskpulsekit_check main.swift
[10/13] Emitting module taskpulsekit_check
[10/12] Linking taskpulsekit-check
[11/12] Applying taskpulsekit-check
Build complete! (1.87s)
```
