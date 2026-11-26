# 编码结果

## Agent 总结

冲突已解决：我在新的 main（cfc41ad）上重新做了上一版的全部改动。`make check` 357 项全部通过（0 失败，包括全部 PerfChecks），`make lint` 也通过，两条命令的退出码都是 0。没有提交。

## 冲突原因和解决办法
main 在两版之间合入了「重新打开的轮次不计数」的改动：`PanelView.swift` 里多了 `counted`（取 `snapshot.countedTasks`），页头的数字和 Codex、Claude 分项都改用它。我的改动在同一个文件的列表区和 `onAppear`、`onChange` 里，两处代码不重叠。

所以我没有套旧 diff，而是在新文件上重新改了一遍：`counted` 和页头逻辑原样保留，只加上 `model`、`orderedTasks` 和分组渲染。面板的分工因此是：页头数字按「计入的任务」算，列表按 Core 的分组列出全部任务。被重新打开的轮次带遗忘原因，所以会出现在「可能被遗忘」组里，但不计入页头数字。

## 改了什么（和上一版一致）
- **新增 `Sources/TaskPulseCore/PanelModel.swift`**
  - `PanelGroup` 负责分组：在等待就归「等你确认」，带遗忘原因也一样；否则有遗忘原因的归「可能被遗忘」；其余归「运行中」。
  - `precedes` 负责组内排序：前两组按 `lastEventAt`、`startedAt`、`threadId` 升序，运行中组按 `startedAt`、`threadId` 升序。排序不看当前时刻。
  - `PanelRow` 给出行内字段：`directory`、`activity`（去掉末尾的静默提示）、`quiet`、`waitingHint`、`forgottenHint`。
  - `PanelModel` 把 Codex 和 Claude 的任务合在一起分组，并给出组标题。
- **`TaskRowView.swift`**：删掉 `RowPhase` 判定和两处提示文字的拼接，改用 `PanelRow`。状态灯颜色仍在界面层，按 `PanelGroup` 选色。
- **`PanelView.swift`**：按 `model.sections` 渲染并显示组标题，键盘选择也按显示顺序走。
- **`ReviewChecks.swift`**：新增 `checkPanelModel()`，在 `checkOpenFiles()` 末尾调用，共 27 项。例如「等你确认的任务即使带遗忘原因也归入等你确认组」「同一组任务在不同时刻和不同输入顺序下排序相同」「只有运行中一组时不显示组标题」「静默字段的时长经过 durationText」「多条遗忘原因时取第一条并写另有 N 条」。
- **`design.md`**：相关条目从「待新增」改为现有；「进展」追加一行：2026-11-26，新增 27 项检查，make check 357 项通过。

## 验证
- `make check`：合计 357 PASS、0 FAIL，比 306 的下限多；`check-workflow.py` 也全部通过。
- `make lint`：两个包都编译通过，警告按错误处理，没有报错。
- 进展这一行是跑完 `make check` 后才加的，只改了文档，不影响检查数。
- 核对改动文件清单的 `git status` 需要授权，没有执行。我这次只改了上面五个文件，`main.swift` 和本单范围外的文件都没动。

## 设计决定
- **页头数字和列表的口径不同**：页头数字和 main 一致，用 `countedTasks`；列表用全部 `tasks` 分组。「N 项可能被遗忘」的计数也沿用 `tasks`，没有改。
- **静默时长由 Core 重新计算**（`now - lastEventAt`，经 `durationText`），同时从 `activity` 里去掉采集时拼上的同一句提示，避免显示两遍。
  - 这样会多出一种情况：Claude 本轮已结束、只剩后台任务的行，现在也会显示「N 分钟无新记录」。这符合设计文档的规则，如果不想要，需要另加条件。
- **`forgottenHint` 不再带「可能被遗忘 · 」前缀**，由月亮图标和组标题表明含义。
- **采集端还保留原来的排序**：`Collector.swift`、`TaskSummary.collect`、`ClaudeSummary.collect` 本单不能改。面板会重新排一次，不影响显示；以后可以另开一单改成复用 `PanelGroup.precedes`。
- **已知不足**：
  - 读屏朗读用的 `spokenSummary` 仍读 `row.activity`，会带上采集时的静默后缀。
  - README 没有同步组标题和遗忘提示的新写法（本单不让改），需要另开一单。
  - 展开区的 `lastEvent` 和最近步骤不在本单范围。

## 基线

main · cfc41ad7715e5f2d97c80444cad6cef014a68b54

## 代码分支与提交

auto-harness/35abec2daa9b911fd149b4ff526216ee-code · c76ec9c117089f701defaed73437b4c1d88bb57c

https://github.com/zero7room/task-pulse/compare/cfc41ad7715e5f2d97c80444cad6cef014a68b54...c76ec9c117089f701defaed73437b4c1d88bb57c

## diffstat

```
 Sources/TaskPulse/PanelView.swift          |  33 ++++++---
 Sources/TaskPulse/UI/TaskRowView.swift     |  78 +++++++++------------
 Sources/TaskPulseCore/PanelModel.swift     | 108 +++++++++++++++++++++++++++++
 Sources/taskpulse-check/ReviewChecks.swift |  76 ++++++++++++++++++++
 docs/todo/005_panel_hierarchy/design.md    |  13 ++--
 5 files changed, 248 insertions(+), 60 deletions(-)

```

## diff

```diff
diff --git a/Sources/TaskPulse/PanelView.swift b/Sources/TaskPulse/PanelView.swift
index 003c4e6..8d1d17b 100644
--- a/Sources/TaskPulse/PanelView.swift
+++ b/Sources/TaskPulse/PanelView.swift
@@ -31,6 +31,10 @@ struct PanelView: View {
     private var tasks: [TaskRow] { snapshot?.tasks ?? [] }
     /// The header number uses the menu bar's count: reopened turns are listed but not counted.
     private var counted: [TaskRow] { snapshot?.countedTasks ?? [] }
+    /// Groups, order and row fields from Core. Sorting ignores `now`; it only words `quiet`.
+    private var model: PanelModel { PanelModel(tasks: tasks, now: previewNow ?? Date().timeIntervalSince1970) }
+    /// Display order, which keyboard selection follows.
+    private var orderedTasks: [TaskRow] { model.rows.map(\.task) }
     private var waitingCount: Int { tasks.filter(\.waiting).count }
     private var orphanCount: Int { tasks.filter { !$0.orphanReasons.isEmpty }.count }
     private var mood: PanelMood { waitingCount > 0 ? .waiting : (tasks.isEmpty ? .idle : .running) }
@@ -47,11 +51,12 @@ struct PanelView: View {
             .onAppear {
                 guard live else { return }
                 ui.perform = actions.perform
-                ui.reconcile(tasks)
+                ui.reconcile(orderedTasks)
                 ui.startKeys()
             }
             .onDisappear { ui.stopKeys() }
-            .onChange(of: tasks) { _, rows in ui.reconcile(rows) }
+            // The order does not depend on the clock, so any `now` gives the same rows.
+            .onChange(of: tasks) { _, rows in ui.reconcile(PanelModel(tasks: rows, now: 0).rows.map(\.task)) }
     }
 
     private var content: some View {
@@ -157,13 +162,25 @@ struct PanelView: View {
 
     private var taskList: some View {
         let hostCounts = Dictionary(grouping: tasks.compactMap(\.pid), by: { $0 }).mapValues(\.count)
+        let model = self.model
         let rows = VStack(spacing: 2) {
-            ForEach(tasks) { row in
-                TaskRowView(row: row, selected: ui.selected == row.id, expanded: ui.expanded == row.id,
-                            confirming: ui.confirming == row.id,
-                            sent: ui.sent?.row == row.id ? ui.sent?.control : nil,
-                            sharedHost: row.pid.map { (hostCounts[$0] ?? 1) - 1 } ?? 0, ui: ui)
-                    .id(row.id)
+            ForEach(model.sections) { section in
+                if let title = section.title {
+                    SectionLabel(text: title)
+                        .frame(maxWidth: .infinity, alignment: .leading)
+                        .padding(.horizontal, 20 - Theme.rowInset)
+                        .padding(.top, section.group == model.sections.first?.group ? 0 : 8)
+                        .padding(.bottom, 4)
+                        .accessibilityAddTraits(.isHeader)
+                }
+                ForEach(section.rows) { item in
+                    let row = item.task
+                    TaskRowView(item: item, selected: ui.selected == row.id, expanded: ui.expanded == row.id,
+                                confirming: ui.confirming == row.id,
+                                sent: ui.sent?.row == row.id ? ui.sent?.control : nil,
+                                sharedHost: row.pid.map { (hostCounts[$0] ?? 1) - 1 } ?? 0, ui: ui)
+                        .id(row.id)
+                }
             }
         }
         .padding(.horizontal, Theme.rowInset)
diff --git a/Sources/TaskPulse/UI/TaskRowView.swift b/Sources/TaskPulse/UI/TaskRowView.swift
index 7b4eaad..e27a133 100644
--- a/Sources/TaskPulse/UI/TaskRowView.swift
+++ b/Sources/TaskPulse/UI/TaskRowView.swift
@@ -8,16 +8,9 @@ struct ActivityLine {
     let verb: String
     let detail: String?
     let monospaced: Bool
-    let stale: String?
-
-    init(_ raw: String, waiting: Bool) {
-        var text = raw
-        var stale: String?
-        if let range = text.range(of: " · ", options: .backwards), text[range.upperBound...].hasSuffix("无新记录") {
-            stale = String(text[range.upperBound...])
-            text = String(text[..<range.lowerBound])
-        }
-        self.stale = stale
+
+    /// `text` is `PanelRow.activity`: Core has already moved the quiet note into its own field.
+    init(_ text: String, waiting: Bool) {
         let parts = text.split(separator: "：", maxSplits: 1).map(String.init)
         let head = parts.first ?? text
         let tail = parts.count > 1 ? parts[1] : nil
@@ -68,21 +61,13 @@ extension TaskRow {
     }
 }
 
-/// What the status light on a row says.
-enum RowPhase: Equatable {
-    case waiting, running, quiet, orphan
-
-    init(_ row: TaskRow, stale: Bool) {
-        if row.waiting { self = .waiting }
-        else if !row.orphanReasons.isEmpty { self = .orphan }
-        else if stale { self = .quiet }
-        else { self = .running }
-    }
+extension PanelGroup {
+    /// Colour of the status light; the group itself comes from Core.
     var color: Color {
         switch self {
         case .waiting: return Theme.amber
-        case .running, .quiet: return Theme.jade
-        case .orphan: return Theme.mist
+        case .running: return Theme.jade
+        case .forgotten: return Theme.mist
         }
     }
 }
@@ -90,7 +75,8 @@ enum RowPhase: Equatable {
 // MARK: - Row
 
 struct TaskRowView: View {
-    let row: TaskRow
+    /// Grouping and the worded fields come from Core (`PanelModel`); this view only renders.
+    let item: PanelRow
     let selected: Bool
     let expanded: Bool
     let confirming: Bool
@@ -100,9 +86,10 @@ struct TaskRowView: View {
     let ui: PanelInteraction
 
     @Environment(\.panelLive) private var live
-    private var activity: ActivityLine { ActivityLine(row.activity, waiting: row.waiting) }
-    private var orphan: Bool { !row.orphanReasons.isEmpty }
-    private var directory: String { URL(fileURLWithPath: row.cwd).lastPathComponent }
+    private var row: TaskRow { item.task }
+    private var activity: ActivityLine { ActivityLine(item.activity, waiting: row.waiting) }
+    private var orphan: Bool { item.forgottenHint != nil }
+    private var directory: String { item.directory }
 
     var body: some View {
         VStack(alignment: .leading, spacing: 0) {
@@ -128,9 +115,8 @@ struct TaskRowView: View {
 
     private var summary: some View {
         let line = activity
-        let phase = RowPhase(row, stale: line.stale != nil)
         return HStack(alignment: .top, spacing: 12) {
-            AgentTile(agent: row.agent, phase: phase, lastEventAt: row.lastEventAt)
+            AgentTile(agent: row.agent, group: item.group, quiet: item.quiet != nil, lastEventAt: row.lastEventAt)
             VStack(alignment: .leading, spacing: 0) {
                 HStack(alignment: .firstTextBaseline, spacing: 8) {
                     Text(verbatim: row.title)
@@ -156,14 +142,11 @@ struct TaskRowView: View {
                     .truncationMode(.middle)
                     .padding(.top, 2)
                 activityRow(line).padding(.top, 8)
-                if row.waiting, !expanded {
-                    note(symbol: "arrow.uturn.backward", tint: Theme.amber.opacity(0.78),
-                         text: row.hosting == .client ? "回到客户端回应后继续" : "回到终端窗口确认后继续")
+                if let hint = item.waitingHint, !expanded {
+                    note(symbol: "arrow.uturn.backward", tint: Theme.amber.opacity(0.78), text: hint)
                 }
-                if orphan, !expanded {
-                    let extra = row.orphanReasons.count - 1
-                    note(symbol: "moon.zzz.fill", tint: Theme.mist,
-                         text: "可能被遗忘 · " + row.orphanReasons[0] + (extra > 0 ? "，另有 \(extra) 条" : ""))
+                if let hint = item.forgottenHint, !expanded {
+                    note(symbol: "moon.zzz.fill", tint: Theme.mist, text: hint)
                 }
             }
         }
@@ -212,10 +195,10 @@ struct TaskRowView: View {
                     .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Theme.hairline))
             }
             Spacer(minLength: 0)
-            if let stale = line.stale {
+            if let quiet = item.quiet {
                 HStack(spacing: 3) {
                     Image(systemName: "clock")
-                    Text(verbatim: stale)
+                    Text(verbatim: quiet)
                 }
                 .font(.system(size: 10.5))
                 .foregroundStyle(Theme.tertiary)
@@ -366,7 +349,8 @@ private struct RevealLayout: Layout {
 
 private struct AgentTile: View {
     let agent: AgentKind
-    let phase: RowPhase
+    let group: PanelGroup
+    let quiet: Bool
     let lastEventAt: TimeInterval
 
     var body: some View {
@@ -388,7 +372,7 @@ private struct AgentTile: View {
         .foregroundStyle(tint.opacity(0.92))
         .frame(width: 32, height: 32)
         .overlay(alignment: .bottomTrailing) {
-            StatusLight(phase: phase, lastEventAt: lastEventAt).offset(x: 5, y: 5)
+            StatusLight(group: group, quiet: quiet, lastEventAt: lastEventAt).offset(x: 5, y: 5)
         }
         .padding(.top, 1)
         .accessibilityHidden(true)
@@ -398,14 +382,16 @@ private struct AgentTile: View {
 /// Steady light for the task state. For two seconds after the task writes a new record it
 /// wears a ring; the ring is switched on the panel's shared one-second beat, not animated.
 private struct StatusLight: View {
-    let phase: RowPhase
+    let group: PanelGroup
+    /// Core's `PanelRow.quiet` is present: running, but no new record for a while.
+    let quiet: Bool
     let lastEventAt: TimeInterval
     /// When the latest record reached the panel (its own timestamp is older: collection runs every two seconds).
     @State private var arrivedAt: TimeInterval = 0
 
     var body: some View {
         Group {
-            if phase == .running {
+            if group == .running, !quiet {
                 Ticking(interval: PanelClock.beat) { now in light(fresh: now - arrivedAt < 2) }
             } else {
                 light(fresh: false)
@@ -415,18 +401,18 @@ private struct StatusLight: View {
     }
 
     private func light(fresh: Bool) -> some View {
-        let color = phase.color
+        let color = group.color
         return ZStack {
             // Knocks the light out of the tile behind it.
             Circle().fill(Theme.canvasBottom).frame(width: 11, height: 11)
-            switch phase {
+            switch group {
+            case .running where quiet:
+                Circle().fill(color.opacity(0.45)).frame(width: 7, height: 7)
             case .running, .waiting:
                 Circle().fill(color.opacity(0.22)).frame(width: 13, height: 13)
                 Circle().fill(color).frame(width: 7, height: 7)
                 if fresh { Circle().strokeBorder(color.opacity(0.55), lineWidth: 1).frame(width: 17, height: 17) }
-            case .quiet:
-                Circle().fill(color.opacity(0.45)).frame(width: 7, height: 7)
-            case .orphan:
+            case .forgotten:
                 Circle().strokeBorder(color, lineWidth: 1.4).frame(width: 7.5, height: 7.5)
             }
         }
diff --git a/Sources/TaskPulseCore/PanelModel.swift b/Sources/TaskPulseCore/PanelModel.swift
new file mode 100644
index 0000000..c0b14f0
--- /dev/null
+++ b/Sources/TaskPulseCore/PanelModel.swift
@@ -0,0 +1,108 @@
+import Foundation
+
+// Panel information hierarchy (docs/todo/005_panel_hierarchy/design.md).
+// The UI renders these values as given; it does not group, sort or word anything itself.
+
+/// Where a task sits on the panel. Declaration order is the top-to-bottom order.
+public enum PanelGroup: Int, CaseIterable, Comparable {
+    case waiting, forgotten, running
+
+    /// First matching rule wins: waiting beats forgotten, even when reasons are present.
+    public init(_ row: TaskRow) {
+        if row.waiting { self = .waiting }
+        else if !row.orphanReasons.isEmpty { self = .forgotten }
+        else { self = .running }
+    }
+
+    public var name: String {
+        switch self {
+        case .waiting: return "等你确认"
+        case .forgotten: return "可能被遗忘"
+        case .running: return "运行中"
+        }
+    }
+
+    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
+
+    /// Order inside the group. Keys are record times and the thread id only, never the
+    /// collection time, so the same rows sort the same way on every refresh.
+    public func precedes(_ lhs: TaskRow, _ rhs: TaskRow) -> Bool {
+        switch self {
+        case .waiting, .forgotten:
+            return (lhs.lastEventAt, lhs.startedAt, lhs.threadId) < (rhs.lastEventAt, rhs.startedAt, rhs.threadId)
+        case .running:
+            return (lhs.startedAt, lhs.threadId) < (rhs.startedAt, rhs.threadId)
+        }
+    }
+}
+
+/// One task as the panel shows it: the row plus the fields worded by Core.
+public struct PanelRow: Identifiable, Equatable {
+    public let task: TaskRow
+    public let group: PanelGroup
+    /// Last component of the working directory.
+    public let directory: String
+    /// Current activity without the collector's "N 分钟无新记录" suffix (shown as `quiet`).
+    public let activity: String
+    /// "N 分钟无新记录": only when not waiting and at least two minutes since the last record.
+    public let quiet: String?
+    /// Where to go to answer a waiting task.
+    public let waitingHint: String?
+    /// First reason the task may be forgotten, plus how many more there are.
+    public let forgottenHint: String?
+
+    public var id: String { task.id }
+
+    /// Seconds without a new record before the row says so (unchanged from 001).
+    public static let quietAfter: TimeInterval = 120
+
+    public init(_ task: TaskRow, now: TimeInterval) {
+        self.task = task
+        group = PanelGroup(task)
+        directory = URL(fileURLWithPath: task.cwd).lastPathComponent
+        activity = Self.strippingQuiet(task.activity)
+        let silent = now - task.lastEventAt
+        quiet = !task.waiting && silent >= Self.quietAfter ? "\(durationText(minutes: Int(silent / 60)))无新记录" : nil
+        waitingHint = task.waiting ? (task.hosting == .client ? "回到客户端回应后继续" : "回到终端窗口确认后继续") : nil
+        if let first = task.orphanReasons.first {
+            let extra = task.orphanReasons.count - 1
+            forgottenHint = extra > 0 ? "\(first)，另有 \(extra) 条" : first
+        } else {
+            forgottenHint = nil
+        }
+    }
+
+    private static func strippingQuiet(_ text: String) -> String {
+        guard let range = text.range(of: " · ", options: .backwards),
+              text[range.upperBound...].hasSuffix("无新记录") else { return text }
+        return String(text[..<range.lowerBound])
+    }
+}
+
+/// A non-empty group with its rows in display order.
+public struct PanelSection: Identifiable, Equatable {
+    public let group: PanelGroup
+    public let rows: [PanelRow]
+    /// "等你确认 N" and so on; nil when running tasks are the only group.
+    public let title: String?
+    public var id: PanelGroup { group }
+}
+
+/// The task list as the panel lays it out: groups top to bottom, rows in stable order.
+public struct PanelModel: Equatable {
+    public let sections: [PanelSection]
+
+    /// Codex and Claude rows are merged before grouping; input order does not matter.
+    public init(tasks: [TaskRow], now: TimeInterval) {
+        let grouped = Dictionary(grouping: tasks, by: { PanelGroup($0) })
+        let present = PanelGroup.allCases.filter { grouped[$0] != nil }
+        let titled = present != [.running]
+        sections = present.map { group in
+            let rows = grouped[group, default: []].sorted(by: group.precedes).map { PanelRow($0, now: now) }
+            return PanelSection(group: group, rows: rows, title: titled ? "\(group.name) \(rows.count)" : nil)
+        }
+    }
+
+    /// All rows in display order (keyboard selection follows this order).
+    public var rows: [PanelRow] { sections.flatMap(\.rows) }
+}
diff --git a/Sources/taskpulse-check/ReviewChecks.swift b/Sources/taskpulse-check/ReviewChecks.swift
index ff996a9..fafc908 100644
--- a/Sources/taskpulse-check/ReviewChecks.swift
+++ b/Sources/taskpulse-check/ReviewChecks.swift
@@ -15,6 +15,82 @@ func checkOpenFiles() {
     check("打开的旧分段文件按文件名归属各自的线程", files.rollouts(for: "abc").map(\.path) == [segment]
           && files.rollouts(for: "def").map(\.lastPathComponent) == ["rollout-def.jsonl"])
     check("临时对话没有 rollout 候选", files.rollouts(for: "temporary").isEmpty)
+    checkPanelModel()
+}
+
+/// 005: grouping, stable order and row fields of the panel model.
+func checkPanelModel() {
+    func task(_ id: String, agent: AgentKind = .codex, waiting: Bool = false, reasons: [String] = [],
+              started: Double, last: Double, hosting: Hosting = .terminal, cwd: String = "/work/garden",
+              activity: String = "进行中") -> TaskRow {
+        var row = TaskRow(threadId: id, turnId: "t-" + id, title: id, hosting: hosting, source: "", approvalReadable: true,
+                          lastEventAt: last, cwd: cwd, activity: activity, waiting: waiting, startedAt: started, elapsedSeconds: 0)
+        row.agent = agent
+        row.orphanReasons = reasons
+        return row
+    }
+    func order(_ model: PanelModel) -> [String] { model.rows.map(\.id) }
+
+    let mixed = [
+        task("run-b", started: 100, last: 900),
+        task("lost-late", agent: .claude, reasons: ["启动方已退出"], started: 50, last: 700),
+        task("wait-new", waiting: true, started: 10, last: 800),
+        task("run-a", agent: .claude, started: 100, last: 950),
+        task("wait-old-orphan", agent: .claude, waiting: true, reasons: ["等你确认已 12 分钟"], started: 300, last: 200),
+        task("lost-early", reasons: ["已 31 分钟无新记录"], started: 400, last: 300),
+        task("run-early", started: 20, last: 990),
+        task("lost-tie-b", reasons: ["没有控制终端"], started: 60, last: 300),
+        task("lost-tie-a", agent: .claude, reasons: ["没有控制终端"], started: 60, last: 300),
+    ]
+    let model = PanelModel(tasks: mixed, now: 1000)
+    let groupOf = Dictionary(uniqueKeysWithValues: model.rows.map { ($0.id, $0.group) })
+    check("等你确认的任务即使带遗忘原因也归入等你确认组", groupOf["wait-old-orphan"] == .waiting && groupOf["wait-new"] == .waiting)
+    check("不在等待且有遗忘原因的任务归入可能被遗忘组", groupOf["lost-late"] == .forgotten && groupOf["lost-early"] == .forgotten)
+    check("没有等待也没有遗忘原因的任务归入运行中组", groupOf["run-a"] == .running && groupOf["run-early"] == .running)
+    check("分组函数与面板模型给出同一结果", mixed.allSatisfy { PanelGroup($0) == groupOf[$0.threadId] })
+    check("组间顺序为等你确认、可能被遗忘、运行中", model.sections.map(\.group) == [.waiting, .forgotten, .running])
+    check("等你确认组按最近记录时间升序", model.sections[0].rows.map(\.id) == ["wait-old-orphan", "wait-new"])
+    check("可能被遗忘组按最近记录、开始时间、线程 id 升序，Codex 与 Claude 合并排序",
+          model.sections[1].rows.map(\.id) == ["lost-tie-a", "lost-tie-b", "lost-early", "lost-late"])
+    check("运行中组按开始时间再按线程 id 升序，不看最近记录",
+          model.sections[2].rows.map(\.id) == ["run-early", "run-a", "run-b"])
+    check("同一组任务在不同时刻和不同输入顺序下排序相同",
+          [0.0, 1000, 5000, 86_400].allSatisfy { order(PanelModel(tasks: Array(mixed.reversed()), now: $0)) == order(model) }
+          && order(PanelModel(tasks: mixed.shuffled(), now: 2_000_000)) == order(model))
+    check("组标题写组名和任务数", model.sections.map(\.title) == ["等你确认 2", "可能被遗忘 4", "运行中 3"])
+
+    let runningOnly = PanelModel(tasks: [task("r1", started: 1, last: 990), task("r2", started: 2, last: 990)], now: 1000)
+    check("只有运行中一组时不显示组标题", runningOnly.sections.count == 1 && runningOnly.sections[0].title == nil)
+    let noForgotten = PanelModel(tasks: [task("w", waiting: true, started: 1, last: 1), task("r", started: 2, last: 990)], now: 1000)
+    check("空组不出现，其余组照常显示标题", noForgotten.sections.map(\.title) == ["等你确认 1", "运行中 1"])
+    let forgottenOnly = PanelModel(tasks: [task("f", reasons: ["启动方已退出"], started: 1, last: 990)], now: 1000)
+    check("只有可能被遗忘一组时仍显示标题", forgottenOnly.sections.map(\.title) == ["可能被遗忘 1"])
+    check("没有任务时没有分组", PanelModel(tasks: [], now: 1000).sections.isEmpty)
+
+    func row(_ task: TaskRow, now: Double = 1000) -> PanelRow { PanelRow(task, now: now) }
+    check("目录取工作目录的最后一级", row(task("d", started: 0, last: 1000, cwd: "/Users/me/src/billing")).directory == "billing"
+          && row(task("d", started: 0, last: 1000, cwd: "/Users/me/src/billing/")).directory == "billing")
+    let quiet = task("q", started: 0, last: 1000, activity: "正在执行：make check · 2 分钟无新记录")
+    check("不足 2 分钟没有静默字段", row(quiet, now: 1119.999).quiet == nil)
+    check("满 2 分钟给出静默字段，分钟向下取整", row(quiet, now: 1120).quiet == "2 分钟无新记录"
+          && row(quiet, now: 1000 + 179.9).quiet == "2 分钟无新记录")
+    check("静默字段的时长经过 durationText", row(quiet, now: 1000 + 3600).quiet == "1 小时无新记录"
+          && row(quiet, now: 1000 + 7500).quiet == "\(durationText(minutes: 125))无新记录")
+    check("等待中的任务不显示静默字段", row(task("qw", waiting: true, started: 0, last: 0), now: 1000).quiet == nil)
+    check("活动文字去掉采集时拼接的静默提示，其余保留", row(quiet).activity == "正在执行：make check"
+          && row(task("a", started: 0, last: 1000, activity: "正在执行：echo a · b")).activity == "正在执行：echo a · b")
+    check("在客户端等待时提示回到客户端",
+          row(task("wc", waiting: true, started: 0, last: 0, hosting: .client)).waitingHint == "回到客户端回应后继续")
+    check("在终端等待时提示回到终端窗口", [Hosting.terminal, .daemon, .exec].allSatisfy {
+        row(task("wt", waiting: true, started: 0, last: 0, hosting: $0)).waitingHint == "回到终端窗口确认后继续" })
+    check("不在等待时没有等待提示", row(task("nw", started: 0, last: 1000, hosting: .client)).waitingHint == nil)
+    check("只有一条遗忘原因时只写这一条", row(task("f1", reasons: ["启动方已退出"], started: 0, last: 1000)).forgottenHint == "启动方已退出")
+    check("多条遗忘原因时取第一条并写另有 N 条",
+          row(task("f3", reasons: ["启动方已退出", "没有控制终端", "已 31 分钟无新记录"], started: 0, last: 1000)).forgottenHint
+              == "启动方已退出，另有 2 条")
+    check("没有遗忘原因时没有遗忘提示", row(task("f0", started: 0, last: 1000)).forgottenHint == nil)
+    check("等待中的任务带遗忘原因时也给出遗忘提示",
+          row(task("wf", waiting: true, reasons: ["等你确认已 12 分钟"], started: 0, last: 0)).forgottenHint == "等你确认已 12 分钟")
 }
 
 func checkQuietTurns(_ dir: URL) throws {
diff --git a/docs/todo/005_panel_hierarchy/design.md b/docs/todo/005_panel_hierarchy/design.md
index 84a58ef..4a04e62 100644
--- a/docs/todo/005_panel_hierarchy/design.md
+++ b/docs/todo/005_panel_hierarchy/design.md
@@ -29,7 +29,7 @@
 - Codex 与 Claude 的任务不分开排，合并后统一按上表分组。
 - 阈值沿用 004 的 10 分钟（`TaskManagement.waitingLimit`）、30 分钟（`TaskManagement.quietLimit`）和行内「无新记录」的 2 分钟，本文不改动。
 - 组标题：组里有任务时才显示，文字为「等你确认 N」「可能被遗忘 N」「运行中 N」。只有「运行中」一组时不显示组标题，与现在的样子一致。
-- 待新增（标准 4）：Core 中新增分组枚举（暂名 `PanelGroup`：`waiting`、`forgotten`、`running`）和统一的排序函数，`Collector.swift`、`TaskSummary.collect`、`ClaudeSummary.collect` 改用它；`TaskRowView.swift` 中 `RowPhase` 的判定移入 Core。
+- 现有（标准 4）：`TaskPulseCore/PanelModel.swift` 的分组枚举 `PanelGroup`（`waiting`、`forgotten`、`running`）、组内排序 `PanelGroup.precedes` 和 `PanelModel`（分组、排序、组标题）。`PanelView.swift` 按 `PanelModel.sections` 渲染，键盘选择也按这个顺序；`TaskRowView.swift` 不再有 `RowPhase`，状态灯颜色按 `PanelGroup` 映射。`Collector.swift`、`TaskSummary.collect`、`ClaudeSummary.collect` 仍保留原有排序（不影响面板，面板会重新排），留待后续单改为复用。
 
 ## 行内字段
 
@@ -41,12 +41,12 @@
 | `title` | 任务标题，单行，截短到 40 字符 | 线程名称（`titles`），否则本轮第一条用户消息 `Turn.userTitle`、`messageFallback`，否则「目录 · id 前 8 位」 | 自定义标题 `custom-title`，否则用户命名的 `record.name`，否则 `ai-title`，否则本轮提示词首行 `ClaudeTurn.promptTitle`，否则「目录 · id 前 8 位」 | 现有：`TaskRow.title` |
 | `elapsed` | 本轮已用时，时钟格式 `m:ss` 或 `h:mm:ss` | 本轮 `task_started` 的 `started_at`（`Turn.startedAt`） | 开启本轮的用户记录时间（`ClaudeTurn.startedAt`），没有记录时用 `statusUpdatedAt` | 现有：`TaskRow.startedAt`，由 `elapsedText` 格式化 |
 | `source` | 托管方式（客户端、终端、exec 等） | `LockOwner.hosting` 的 `Hosting.source` | `ClaudeSessionRecord.surface` | 现有：`TaskRow.source`，行内去掉重复的代理名 |
-| `directory` | 工作目录的最后一级 | 线程元数据 `ThreadMetadata.cwd` | 会话记录 `ClaudeSessionRecord.cwd` | 现有：由 `TaskRow.cwd` 在界面里取最后一级；待新增：移入 Core 展示模型 |
+| `directory` | 工作目录的最后一级 | 线程元数据 `ThreadMetadata.cwd` | 会话记录 `ClaudeSessionRecord.cwd` | 现有：`PanelRow.directory` |
 | `activity` | 当前活动，单行，命令截短到 60 字符 | `Turn.activity`：最后一个未结束的工具调用（`ToolCall.command`、`ToolCall.label`），否则过程说明 `commentary` | 最后一个未结束的工具（`ClaudeTool.activity`），否则过程说明 `commentary`；等待时取 `waitingFor` | 现有：`TaskRow.activity` |
-| `quiet` | 「N 分钟无新记录」，不在等待且距最近一条记录满 2 分钟时显示 | `now - Turn.lastEventAt` | `now - ClaudeTurn.lastEventAt` | 现有：拼在 `TaskRow.activity` 末尾，界面再拆开；待新增：作为展示模型的独立字段 |
-| `group` | 所属分组，决定位置和状态灯 | 见「分组与顺序」 | 见「分组与顺序」 | 待新增：`PanelGroup`，取代界面里的 `RowPhase` 判定 |
-| `waitingHint` | 等你确认时的去处提示：「回到客户端回应后继续」或「回到终端窗口确认后继续」 | `TaskRow.hosting` | `TaskRow.hosting`（由 `surface` 给出） | 现有：写在 `TaskRowView.swift`；待新增：移入 Core 展示模型 |
-| `forgottenHint` | 可能被遗忘的第一条原因，另有几条时写「另有 N 条」 | `TaskRow.orphanReasons` | `TaskRow.orphanReasons` | 现有：文字在 `TaskRowView.swift` 中拼接；待新增：移入 Core 展示模型 |
+| `quiet` | 「N 分钟无新记录」，不在等待且距最近一条记录满 2 分钟时显示 | `now - Turn.lastEventAt` | `now - ClaudeTurn.lastEventAt` | 现有：`PanelRow.quiet`（按 `now - lastEventAt` 计算，经 `durationText`）；`PanelRow.activity` 去掉采集时拼在 `TaskRow.activity` 末尾的同一提示 |
+| `group` | 所属分组，决定位置和状态灯 | 见「分组与顺序」 | 见「分组与顺序」 | 现有：`PanelRow.group`（`PanelGroup`），已取代界面里的 `RowPhase` 判定 |
+| `waitingHint` | 等你确认时的去处提示：「回到客户端回应后继续」或「回到终端窗口确认后继续」 | `TaskRow.hosting` | `TaskRow.hosting`（由 `surface` 给出） | 现有：`PanelRow.waitingHint` |
+| `forgottenHint` | 可能被遗忘的第一条原因，另有几条时写「另有 N 条」 | `TaskRow.orphanReasons` | `TaskRow.orphanReasons` | 现有：`PanelRow.forgottenHint`（行内不再加「可能被遗忘 · 」前缀，由图标和组标题表明） |
 
 ## 展开区字段
 
@@ -101,3 +101,4 @@
 ## 进展
 
 - 2026-11-25　立项，写成本设计文档：分组与顺序、行内与展开区字段表、最近步骤、不显示的内容。只改文档，不改代码，新增 0 项检查，make check 273 项通过。
+- 2026-11-26　新增 `TaskPulseCore/PanelModel.swift`（`PanelGroup`、分组与组内稳定排序、组标题、行内字段 `directory`、`quiet`、`waitingHint`、`forgottenHint`）；`PanelView` 按分组渲染并显示组标题，`TaskRowView` 删去 `RowPhase` 判定和提示拼接。新增 27 项检查（`checkPanelModel`），make check 357 项通过。

```

## 技能

起步：std-coding、std-testing

执行中加载：无

## 执行机独立验证

["make", "check"] · 退出码 0

```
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
INFO Codex 50 MB 冷启动：尾部 3178882 字节 0.000694834 秒，开头 105973217 字节 0.126784542 秒
PASS Codex 50 MB rollout 冷启动，开始事件靠近尾部时读取不超过 4 MiB
PASS Codex 50 MB rollout 冷启动，开始事件靠近开头时读取不超过 104 MiB
PASS Codex 50 MB rollout 冷启动识别最后一轮的 turn id 和起点
PASS Codex 50 MB rollout 冷启动耗时低于阈值（尾部 2 秒，开头 20 秒）
INFO Claude 50 MB 冷启动：尾部 7341553 字节 0.001336791 秒，开头 105940672 字节 0.184788541 秒
PASS Claude 50 MB 会话记录冷启动，提问靠近尾部时读取不超过 8 MiB
PASS Claude 50 MB 会话记录冷启动，提问靠近开头时读取不超过 104 MiB
PASS Claude 50 MB 会话记录冷启动识别最后的提问和标题
PASS Claude 50 MB 会话记录冷启动耗时低于阈值（尾部 2 秒，开头 20 秒）
PASS 冷启动合成文件读完即删除
PASS 30 个 Codex 和 30 个 Claude 会话冷启动：Codex 30 项进行中，Claude 25 项进行中、5 项中断
INFO 60 个会话无变化的增量轮：0 字节 0.002940083 秒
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
PASS 步骤按发生先后排列，每条带记录时间戳
PASS 步骤覆盖工具调用、命令、修改的文件、过程说明、结果摘要五类
PASS 同一句过程说明以事件和消息各写一次时只记一条
PASS 命令步骤记命令行，修改文件步骤记补丁里的路径，工具调用记工具名
PASS 结果摘要只取退出码和第一行内容，不含其余输出
PASS 调用结果到达并从 calls 删除后，对应的命令步骤仍在缓冲区中
PASS 命令、过程说明和结果摘要都截到固定字符上限并以「…」结尾
PASS 结果摘要不含完整输出
PASS 恰好达到上限的文本原样保留，不加省略号
PASS 结果字段格式不对时仍记一条结果步骤，写「无输出」，并结束该调用
PASS 步骤缓冲区容量是不超过 20 的常量
PASS 恰好 N 条时全部保留
PASS 超过 N 条时只保留最近 N 条，仍按先后排列
PASS 同一 id 的 task_started 重复出现时不清空
PASS task_started 的 id 变化时缓冲区清空
PASS 新轮次只含本轮步骤
PASS 本轮结束时缓冲区随轮次一并清空
PASS 结束后再开新轮次从空缓冲区开始
合计 357 PASS，0 FAIL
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
[2/29] Emitting module TaskPulseCore
[3/30] Compiling TaskPulseCore ThreadState.swift
[4/30] Compiling TaskPulseCore Steps.swift
[5/30] Compiling TaskPulseKit Pairing.swift
[6/30] Compiling TaskPulseKit Feed.swift
[7/30] Compiling TaskPulseKit Protocol.swift
[8/30] Compiling TaskPulseCore TaskManagement.swift
[9/30] Compiling TaskPulseCore Notifications.swift
[10/30] Compiling TaskPulseCore PanelModel.swift
[11/30] Compiling TaskPulseKit Display.swift
[12/30] Compiling TaskPulseKit Client.swift
[13/30] Compiling TaskPulseKit Discovery.swift
[14/30] Emitting module TaskPulseKit
[15/30] Compiling TaskPulseCore ToolCall.swift
[16/30] Compiling TaskPulseCore TaskSummary.swift
[17/30] Compiling TaskPulseCore RolloutCatalog.swift
[18/30] Compiling TaskPulseCore RolloutEvent.swift
[19/30] Compiling TaskPulseCore SessionCaches.swift
[20/30] Compiling TaskPulseCore Snapshot.swift
[21/30] Compiling TaskPulseCore JSONLines.swift
[22/30] Compiling TaskPulseCore LockOwner.swift
[23/30] Compiling TaskPulseCore ClaudeSession.swift
[24/30] Compiling TaskPulseCore DisplayText.swift
[25/35] Compiling TaskPulseLAN LANServer.swift
[26/35] Emitting module TaskPulseLAN
[27/35] Compiling TaskPulseLAN HTTP.swift
[28/35] Compiling TaskPulseLAN LocalNetwork.swift
[29/35] Compiling TaskPulseLAN PairingAuthority.swift
[30/64] Emitting module TaskPulse
[31/65] Compiling TaskPulse Launcher.swift
[32/65] Compiling TaskPulse LockScanner.swift
[33/65] Compiling TaskPulse ClaudeCollector.swift
[34/65] Compiling TaskPulse Collector.swift
[35/65] Compiling TaskPulse DaemonClient.swift
[36/65] Compiling TaskPulse LANService.swift
[37/65] Compiling TaskPulse RolloutCatalog.swift
[38/65] Compiling TaskPulse TaskControl.swift
[39/65] Compiling TaskPulse WaitingNotifier.swift
[40/65] Compiling TaskPulse TaskPulseApp.swift
[41/65] Compiling TaskPulse PanelInteraction.swift
[42/65] Compiling taskpulse_check PerfChecks.swift
[43/65] Emitting module taskpulse_check
[44/65] Compiling taskpulse_check ManagementChecks.swift
[45/65] Compiling taskpulse_check ClaudeChecks.swift
[46/65] Compiling taskpulse_check main.swift
[47/65] Compiling taskpulse_check LANChecks.swift
[48/65] Compiling taskpulse_check NotificationChecks.swift
[49/65] Compiling taskpulse_check ReadmeChecks.swift
[50/65] Compiling taskpulse_check StepChecks.swift
[51/65] Compiling taskpulse_check ReviewChecks.swift
[52/64] Compiling TaskPulse NotificationFooter.swift
[53/64] Compiling TaskPulse PairingFooter.swift
[54/64] Compiling TaskPulse PanelActions.swift
[55/64] Compiling TaskPulse PanelView.swift
[55/64] Linking taskpulse-check
[56/64] Applying taskpulse-check
[58/64] Compiling TaskPulse PanelPreview.swift
[59/64] Compiling TaskPulse PulseStrip.swift
[60/64] Compiling TaskPulse TaskRowView.swift
[61/64] Compiling TaskPulse Theme.swift
[61/63] Linking TaskPulse
[62/63] Applying TaskPulse
Build complete! (5.56s)
swift build --package-path Apple/TaskPulseKit -Xswiftc -warnings-as-errors
[0/1] Planning build
Building for debugging...
[0/4] Write swift-version--1AB21518FC5DEDBE.txt
[2/11] Compiling TaskPulseKit Pairing.swift
[3/11] Compiling TaskPulseKit Feed.swift
[4/11] Compiling TaskPulseKit Protocol.swift
[5/11] Compiling TaskPulseKit Client.swift
[6/11] Compiling TaskPulseKit Display.swift
[7/11] Emitting module TaskPulseKit
[8/11] Compiling TaskPulseKit Discovery.swift
[9/13] Compiling taskpulsekit_check main.swift
[10/13] Emitting module taskpulsekit_check
[10/12] Linking taskpulsekit-check
[11/12] Applying taskpulsekit-check
Build complete! (1.28s)
```
