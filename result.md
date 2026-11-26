# 编码结果

## Agent 总结

「可能被遗忘」通知已在 0407d01 的工作树上完整实现，没有切换分支。本机运行 `make check` 共 323 项通过、0 失败，PerfChecks 全部通过；`make lint` 也通过。改动没有提交。`git status` 需要审批，所以我没能用 git 核对改动的文件清单，只能确认我只编辑了下面这 5 个文件。

## 行为变化

- **`Sources/TaskPulseCore/Notifications.swift`**
  - 新增 `NotificationKind.orphan` 和开关键 `NotificationRules.orphanKey = "notifyOrphan"`，键未设置时为开启。
  - `NotificationInput` 增加 `orphanReasons`，默认为空数组，原来的构造方式不用改；从 `TaskRow` 构造时会带上原因。
  - 新增纯函数 `NotificationRules.orphan(previous:tasks:enabled:)`，按（任务, 原因）的上升沿判定：
    - 原因里的时长变化（「31 分钟」变成「1 小时 5 分钟」）不算新原因。
    - 每个任务每轮最多发 1 条。标题是「可能被遗忘」，正文是「「任务名」：新出现的第一条原因」。
    - 开关关闭时状态照常推进，重新打开后不补发。任务消失后，它的全部原因状态都清除。
  - 去重状态的首轮基线原来是所有种类共用一个标记，现在改为按种类分别记录。不改的话，orphan 在 waiting 之后、同一轮执行时，自己的第一轮就会被当成上升沿而发通知。原来只在 Core 内部使用的 `finishRound()` 已去掉，`baselined` 保留为只读属性。
- **`Sources/TaskPulse/WaitingNotifier.swift`**：新增 `orphanEnabled` 开关，存到 UserDefaults。每轮先执行 waiting 规则，再执行 orphan 规则，两类通知合并后走原来的发送路径。规则只有在 `canDeliver` 为真时才会被允许发通知，没有 bundle 标识时不会碰系统通知。
- **`Sources/TaskPulse/NotificationFooter.swift`**：面板底部新增一行「可能被遗忘时通知」开关，无障碍标签是「任务出现新的可能被遗忘原因时发系统通知」。系统设置里关掉通知后，这一行不显示。

## 检查

全部写在 `NotificationChecks.swift` 的 `checkNotifications()` 里（末尾调用同一文件内的私有函数 `checkOrphanNotifications`）。`main.swift` 没有改。新增 17 项：

- 输入构造兼容
- 首轮只建立基线
- waiting 规则不会占用 orphan 自己的首轮基线
- 原因从无到有时发 1 条，标题和正文正确
- 同一原因持续存在只在上升沿通知一次
- 时长增加不算新原因
- 已有原因时又出现新原因
- 同一轮出现多条新原因只发 1 条，正文写第一条
- 原因消失后再出现
- 任务消失后清除状态
- 任务消失后带同一原因重新出现
- 开关关闭时不通知但状态照常推进
- 重新打开开关后不补发
- notifyOrphan 默认开启，且不影响 waiting 开关
- 两个开关互不影响
- 坏输入：空白标题和同一任务重复出现
- 同一轮 200 项

`docs/todo/006_notifications/design.md` 的「进展」追加了一行，写的是「新增 17 项检查；make check 323 项通过，make lint 通过」。

**已知不足**
- 交接要求的检查数「不少于 306」已满足。上一轮记录里的 348 项和 18 项是在 4430de6（多了 `StepChecks.swift`）上得出的，与这次结果不可比。
- 交接写「改完提交」，但本步骤的指令写明不提交，我按不提交处理。
- README 按本单约束没有改，所以 README 里还没有这个新开关的说明。

## 设计决定

- **按种类分别建立基线**：去重状态改成每个种类自己记录是否过了首轮，这样一个状态对象能被多条规则依次推进。这是本单里最关键的结构改动。
- **原因的去重键**：用正则把「N 小时 M 分钟 / N 小时 / N 分钟」替换成占位符，再拼上线程 id 作为键。依据是 `durationText` 的固定格式；以后要是改了时长的写法，这个正则也要跟着改。
- **每个任务每轮一条**：通知标识是「种类.线程」，同一任务后来的通知会替换通知中心里的旧条目。同一轮出现多条新原因时，只写排在最前面的那条（证据最强）。
- **系统通知被拒时隐藏孤岛开关**：避免两行都显示「已关闭」。
- **未决**：README 什么时候补上这个开关的说明，需要另开一单，或者把 README 放进本单 scope；另外要不要提交请协调方定。

## 基线

main · 0407d01c6415f742d2e45ec70f20f09e9a9f064e

## 代码分支与提交

auto-harness/101c58bda25d36d912f68ebd8928d2b8-code · 6943d7d4cafa956c1003a7c6650e863fbba4ea7c

https://github.com/zero7room/task-pulse/compare/0407d01c6415f742d2e45ec70f20f09e9a9f064e...6943d7d4cafa956c1003a7c6650e863fbba4ea7c

## diffstat

```
 Sources/TaskPulse/NotificationFooter.swift       |  17 +++-
 Sources/TaskPulse/WaitingNotifier.swift          |  18 ++--
 Sources/TaskPulseCore/Notifications.swift        |  72 ++++++++++++----
 Sources/taskpulse-check/NotificationChecks.swift | 104 +++++++++++++++++++++++
 docs/todo/006_notifications/design.md            |   1 +
 5 files changed, 189 insertions(+), 23 deletions(-)

```

## diff

```diff
diff --git a/Sources/TaskPulse/NotificationFooter.swift b/Sources/TaskPulse/NotificationFooter.swift
index 0c51ba4..c3932c9 100644
--- a/Sources/TaskPulse/NotificationFooter.swift
+++ b/Sources/TaskPulse/NotificationFooter.swift
@@ -1,6 +1,6 @@
 import SwiftUI
 
-/// 006: footer switch for the "等你确认" notification. Renders nothing without a
+/// 006: footer switches for the "等你确认" and "可能被遗忘" notifications. Renders nothing without a
 /// WaitingNotifier in the environment (previews) or without an app bundle to deliver from.
 struct NotificationFooter: View {
     @Environment(WaitingNotifier.self) private var notifier: WaitingNotifier?
@@ -21,6 +21,21 @@ struct NotificationFooter: View {
             .font(.system(size: 10.5))
             .foregroundStyle(Theme.tertiary)
             .lineLimit(1)
+            if !notifier.denied {
+                HStack(spacing: 6) {
+                    Image(systemName: "moon.zzz").font(.system(size: 10, weight: .semibold))
+                    Text(verbatim: "可能被遗忘时通知")
+                    Spacer(minLength: 0)
+                    Toggle(isOn: $notifier.orphanEnabled) { EmptyView() }
+                        .toggleStyle(.switch)
+                        .controlSize(.mini)
+                        .labelsHidden()
+                        .accessibilityLabel(Text(verbatim: "任务出现新的可能被遗忘原因时发系统通知"))
+                }
+                .font(.system(size: 10.5))
+                .foregroundStyle(Theme.tertiary)
+                .lineLimit(1)
+            }
         }
     }
 }
diff --git a/Sources/TaskPulse/WaitingNotifier.swift b/Sources/TaskPulse/WaitingNotifier.swift
index 781304b..e6d328d 100644
--- a/Sources/TaskPulse/WaitingNotifier.swift
+++ b/Sources/TaskPulse/WaitingNotifier.swift
@@ -11,6 +11,10 @@ import UserNotifications
     var enabled: Bool {
         didSet { defaults.set(enabled, forKey: NotificationRules.waitingKey) }
     }
+    /// "可能被遗忘" switch, stored in UserDefaults; on by default and independent of `enabled`.
+    var orphanEnabled: Bool {
+        didSet { defaults.set(orphanEnabled, forKey: NotificationRules.orphanKey) }
+    }
     /// The user turned TaskPulse notifications off in System Settings.
     private(set) var denied = false
     let available: Bool
@@ -24,6 +28,7 @@ import UserNotifications
     init(defaults: UserDefaults = .standard, bundleIdentifier: String? = Bundle.main.bundleIdentifier) {
         self.defaults = defaults
         enabled = NotificationRules.enabled(defaults.object(forKey: NotificationRules.waitingKey))
+        orphanEnabled = NotificationRules.enabled(defaults.object(forKey: NotificationRules.orphanKey))
         available = NotificationRules.canDeliver(bundleIdentifier: bundleIdentifier)
         super.init()
     }
@@ -31,11 +36,14 @@ import UserNotifications
     /// Called on the main queue for every published snapshot.
     func update(_ snapshot: Snapshot?) {
         guard let snapshot else { return }
-        let round = NotificationRules.waiting(previous: state, tasks: snapshot.tasks.map(NotificationInput.init),
-                                              enabled: enabled && available)
-        state = round.state
-        guard !round.notifications.isEmpty else { return }
-        pending.append(contentsOf: round.notifications)
+        let tasks = snapshot.tasks.map(NotificationInput.init)
+        let waiting = NotificationRules.waiting(previous: state, tasks: tasks, enabled: enabled && available)
+        let orphan = NotificationRules.orphan(previous: waiting.state, tasks: tasks,
+                                              enabled: orphanEnabled && available)
+        state = orphan.state
+        let notes = waiting.notifications + orphan.notifications
+        guard !notes.isEmpty else { return }
+        pending.append(contentsOf: notes)
         deliver()
     }
 
diff --git a/Sources/TaskPulseCore/Notifications.swift b/Sources/TaskPulseCore/Notifications.swift
index afa12d1..9229054 100644
--- a/Sources/TaskPulseCore/Notifications.swift
+++ b/Sources/TaskPulseCore/Notifications.swift
@@ -3,10 +3,11 @@ import Foundation
 // 006: system notifications. Everything that decides *whether* to notify lives here as pure
 // functions; the app only delivers what these return.
 
-/// Kinds of notification. Only `waiting` ships in 006; the turn-ended, interrupted and orphan
-/// kinds planned later reuse the same `NotificationState` buckets.
+/// Kinds of notification. `waiting` shipped first; `orphan` reuses the same `NotificationState`
+/// buckets, as will the turn-ended and interrupted kinds planned later.
 package enum NotificationKind: String, Hashable, CaseIterable {
     case waiting
+    case orphan
 }
 
 /// The per-task facts a rule needs, taken from one collection round.
@@ -14,15 +15,18 @@ package struct NotificationInput: Equatable {
     package let threadId: String
     package let waiting: Bool
     package let title: String
+    /// Orphan reasons from `TaskManagement`, strongest first. Empty means healthy.
+    package let orphanReasons: [String]
 
-    package init(threadId: String, waiting: Bool, title: String) {
+    package init(threadId: String, waiting: Bool, title: String, orphanReasons: [String] = []) {
         self.threadId = threadId
         self.waiting = waiting
         self.title = title
+        self.orphanReasons = orphanReasons
     }
 
     package init(_ row: TaskRow) {
-        self.init(threadId: row.threadId, waiting: row.waiting, title: row.title)
+        self.init(threadId: row.threadId, waiting: row.waiting, title: row.title, orphanReasons: row.orphanReasons)
     }
 }
 
@@ -35,32 +39,36 @@ package struct PulseNotification: Equatable {
     package var identifier: String { "\(kind.rawValue).\(threadId)" }
 }
 
-/// Dedup state carried from one round to the next: for each kind, the tasks whose condition
+/// Dedup state carried from one round to the next: for each kind, the keys whose condition
 /// held last round. A notification fires only on the edge from "not held" to "held".
 package struct NotificationState: Equatable {
-    /// False until the first round has been seen; that round only sets the baseline.
-    package private(set) var baselined = false
+    /// Kinds whose first round has been seen. Each kind's first round only sets its own
+    /// baseline, so a rule run after another one in the same round is not announced early.
+    package private(set) var baselinedKinds: Set<NotificationKind> = []
     package private(set) var active: [NotificationKind: Set<String>] = [:]
 
     package init() {}
 
-    /// Total number of remembered (kind, task) pairs.
+    /// True once any kind has seen its first round.
+    package var baselined: Bool { !baselinedKinds.isEmpty }
+
+    /// Total number of remembered (kind, key) pairs.
     package var count: Int { active.values.reduce(0) { $0 + $1.count } }
 
-    /// Records which tasks hold `kind` this round and returns the ones that just started to.
-    /// Tasks absent from `current` are dropped, so vanished threads never linger.
+    /// Records which keys hold `kind` this round and returns the ones that just started to.
+    /// Keys absent from `current` are dropped, so vanished threads never linger.
     package mutating func rising(_ kind: NotificationKind, current: Set<String>) -> Set<String> {
         let before = active[kind] ?? []
         active[kind] = current.isEmpty ? nil : current
-        return baselined ? current.subtracting(before) : []
+        return baselinedKinds.insert(kind).inserted ? [] : current.subtracting(before)
     }
-
-    package mutating func finishRound() { baselined = true }
 }
 
 package enum NotificationRules {
-    /// UserDefaults key of the panel switch.
+    /// UserDefaults key of the "等你确认" panel switch.
     package static let waitingKey = "notifyWaiting"
+    /// UserDefaults key of the "可能被遗忘" panel switch; unset means on, like `waitingKey`.
+    package static let orphanKey = "notifyOrphan"
 
     /// The switch value from a raw UserDefaults object; anything but a stored Bool means on.
     package static func enabled(_ stored: Any?) -> Bool { stored as? Bool ?? true }
@@ -77,15 +85,45 @@ package enum NotificationRules {
         var state = previous
         let current = Set(tasks.lazy.filter(\.waiting).map(\.threadId))
         let rising = state.rising(.waiting, current: current)
-        state.finishRound()
         guard enabled, !rising.isEmpty else { return ([], state) }
         var seen = Set<String>()
         let notes = tasks.compactMap { task -> PulseNotification? in
             guard rising.contains(task.threadId), seen.insert(task.threadId).inserted else { return nil }
-            let name = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
             return PulseNotification(kind: .waiting, threadId: task.threadId, title: "等你确认",
-                                     body: "「\(name.isEmpty ? "未命名任务" : name)」需要你确认后才能继续")
+                                     body: "「\(displayName(task.title))」需要你确认后才能继续")
+        }
+        return (notes, state)
+    }
+
+    /// One round of the "可能被遗忘" rule, edge-triggered per (task, reason). A reason whose only
+    /// change is its duration ("31 分钟" to "32 分钟") counts as the same reason. At most one
+    /// notification per task per round, naming the first newly appeared reason. Like `waiting`,
+    /// the state is advanced while switched off and the first round only sets the baseline.
+    package static func orphan(previous: NotificationState, tasks: [NotificationInput],
+                               enabled: Bool) -> (notifications: [PulseNotification], state: NotificationState) {
+        var state = previous
+        let current = Set(tasks.flatMap { task in task.orphanReasons.map { reasonKey(task.threadId, $0) } })
+        let rising = state.rising(.orphan, current: current)
+        guard enabled, !rising.isEmpty else { return ([], state) }
+        var seen = Set<String>()
+        let notes = tasks.compactMap { task -> PulseNotification? in
+            guard let reason = task.orphanReasons.first(where: { rising.contains(reasonKey(task.threadId, $0)) }),
+                  seen.insert(task.threadId).inserted else { return nil }
+            return PulseNotification(kind: .orphan, threadId: task.threadId, title: "可能被遗忘",
+                                     body: "「\(displayName(task.title))」：\(reason)")
         }
         return (notes, state)
     }
+
+    /// Dedup key of one (task, reason) pair. Durations are masked so a growing count is not new.
+    package static func reasonKey(_ threadId: String, _ reason: String) -> String {
+        let masked = reason.replacingOccurrences(of: "[0-9]+ 小时( [0-9]+ 分钟)?|[0-9]+ 分钟", with: "#",
+                                                 options: .regularExpression)
+        return threadId + "\u{1F}" + masked
+    }
+
+    private static func displayName(_ title: String) -> String {
+        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
+        return name.isEmpty ? "未命名任务" : name
+    }
 }
diff --git a/Sources/taskpulse-check/NotificationChecks.swift b/Sources/taskpulse-check/NotificationChecks.swift
index 7c886f5..a64c5a1 100644
--- a/Sources/taskpulse-check/NotificationChecks.swift
+++ b/Sources/taskpulse-check/NotificationChecks.swift
@@ -71,4 +71,108 @@ func checkNotifications() {
           && !NotificationRules.canDeliver(bundleIdentifier: "  "))
     check("检查程序没有 bundle 标识，不会触发系统通知",
           !NotificationRules.canDeliver(bundleIdentifier: Bundle.main.bundleIdentifier))
+
+    checkOrphanNotifications(scratch)
+}
+
+/// The "可能被遗忘" rule: edge-triggered per (task, reason), sharing the dedup state with "等你确认".
+private func checkOrphanNotifications(_ scratch: UserDefaults) {
+    let closed = "交互式终端已经没有控制终端，窗口可能已关闭"
+    let adopted = "启动它的终端或程序已退出，进程已被系统收养（父进程为 launchd）"
+    func task(_ id: String, _ reasons: [String], waiting: Bool = false,
+              _ title: String = "整理花期记录") -> NotificationInput {
+        NotificationInput(threadId: id, waiting: waiting, title: title, orphanReasons: reasons)
+    }
+    /// Runs waiting then orphan each round, as WaitingNotifier does.
+    func rounds(_ list: [[NotificationInput]], waiting: Bool = true, orphan: Bool = true,
+                from start: NotificationState = NotificationState())
+        -> (waiting: [[PulseNotification]], orphan: [[PulseNotification]], state: NotificationState) {
+        var state = start
+        var outW = [[PulseNotification]](), outO = [[PulseNotification]]()
+        for tasks in list {
+            let w = NotificationRules.waiting(previous: state, tasks: tasks, enabled: waiting)
+            let o = NotificationRules.orphan(previous: w.state, tasks: tasks, enabled: orphan)
+            outW.append(w.notifications)
+            outO.append(o.notifications)
+            state = o.state
+        }
+        return (outW, outO, state)
+    }
+
+    let legacy = NotificationInput(threadId: "a", waiting: true, title: "旧构造")
+    var row = TaskRow(threadId: "r", turnId: "t", title: "整理花期记录", hosting: .terminal, source: "cli",
+                      approvalReadable: true, lastEventAt: 0, cwd: "/tmp", activity: "", waiting: false,
+                      startedAt: 0, elapsedSeconds: 0)
+    row.orphanReasons = [closed, "31 分钟没有新记录"]
+    check("通知输入原有构造方式不变，原因默认为空；由任务行构造时带上可能被遗忘的原因",
+          legacy.orphanReasons.isEmpty && NotificationInput(row).orphanReasons == [closed, "31 分钟没有新记录"])
+
+    let startup = rounds([[task("a", [closed]), task("b", [])], [task("a", [closed]), task("b", [])]])
+    check("可能被遗忘：启动第一轮已有原因的任务只建立基线，之后原因持续也不通知",
+          startup.orphan.allSatisfy(\.isEmpty))
+    let lateBase = rounds([[task("a", [], waiting: true)], [task("a", [closed], waiting: true)]])
+    check("可能被遗忘：等你确认规则先建立基线不影响孤岛规则自己的首轮基线，下一轮新原因照常通知",
+          lateBase.orphan.map(\.count) == [0, 1] && lateBase.waiting.allSatisfy(\.isEmpty))
+    let firstOrphan = rounds([[task("a", [])], [task("a", [closed])]]).orphan[1].first
+    check("可能被遗忘：原因从无到有时发 1 条，标题「可能被遗忘」，正文写任务名和原因",
+          firstOrphan?.kind == .orphan && firstOrphan?.threadId == "a" && firstOrphan?.title == "可能被遗忘"
+          && firstOrphan?.body == "「整理花期记录」：\(closed)" && firstOrphan?.identifier == "orphan.a")
+
+    let steady = rounds([[task("a", [])], [task("a", [closed])], [task("a", [closed])], [task("a", [closed])]])
+    check("可能被遗忘：同一原因持续存在只在上升沿通知一次", steady.orphan.map(\.count) == [0, 1, 0, 0])
+    let ticking = rounds([[task("a", [])], [task("a", ["30 分钟没有新记录"])], [task("a", ["31 分钟没有新记录"])],
+                          [task("a", ["1 小时没有新记录"])], [task("a", ["1 小时 5 分钟没有新记录"])]])
+    check("可能被遗忘：原因里的时长增加不算新原因", ticking.orphan.map(\.count) == [0, 1, 0, 0, 0])
+
+    let added = rounds([[task("a", [])], [task("a", [closed])], [task("a", [adopted, closed])]])
+    check("可能被遗忘：已有原因时又出现新原因再发 1 条，正文写新出现的那条",
+          added.orphan.map(\.count) == [0, 1, 1] && added.orphan[2].first?.body == "「整理花期记录」：\(adopted)")
+    let both = rounds([[task("a", [])], [task("a", [adopted, closed])]])
+    check("可能被遗忘：同一轮出现多条新原因只发 1 条，正文写第一条",
+          both.orphan[1].count == 1 && both.orphan[1].first?.body == "「整理花期记录」：\(adopted)")
+    let recur = rounds([[task("a", [])], [task("a", [closed])], [task("a", [])], [task("a", [closed])]])
+    check("可能被遗忘：原因消失后再次出现视为复现，再发 1 条", recur.orphan.map(\.count) == [0, 1, 0, 1])
+
+    let crowd = rounds([[task("a", [closed, adopted]), task("b", [closed])]])
+    let shrunk = rounds([[task("b", [closed])]], from: crowd.state)
+    let gone = rounds([[]], from: shrunk.state)
+    check("可能被遗忘：任务消失后下一轮清除它的全部原因状态",
+          crowd.state.active[.orphan]?.count == 3 && shrunk.state.active[.orphan]?.count == 1
+          && gone.state.count == 0 && gone.state.active.isEmpty)
+    let comeback = rounds([[task("a", [closed])], [], [task("a", [closed])]])
+    check("可能被遗忘：任务消失后带同一原因重新出现时再发 1 条", comeback.orphan.map(\.count) == [0, 0, 1])
+
+    let off = rounds([[task("a", [])], [task("a", [closed])], [task("a", [closed, adopted])]], orphan: false)
+    check("可能被遗忘：开关关闭时任何轮次都不通知，状态照常推进",
+          off.orphan.allSatisfy(\.isEmpty) && off.state.active[.orphan]?.count == 2)
+    let reopened = rounds([[task("a", [closed, adopted])], [task("a", [closed])], [task("a", [closed, adopted])]],
+                          from: off.state)
+    check("可能被遗忘：关闭期间已有的原因，重新打开开关后不补发，之后新出现才通知",
+          reopened.orphan.map(\.count) == [0, 0, 1])
+
+    let unset = NotificationRules.enabled(scratch.object(forKey: NotificationRules.orphanKey))
+    scratch.set(false, forKey: NotificationRules.orphanKey)
+    let storedOff = NotificationRules.enabled(scratch.object(forKey: NotificationRules.orphanKey))
+    scratch.removeObject(forKey: NotificationRules.waitingKey)
+    let waitingStill = NotificationRules.enabled(scratch.object(forKey: NotificationRules.waitingKey))
+    check("可能被遗忘开关键为 notifyOrphan，未设置时默认开启，存为关闭后读出关闭，且不影响等你确认开关",
+          NotificationRules.orphanKey == "notifyOrphan" && NotificationRules.orphanKey != NotificationRules.waitingKey
+          && unset && !storedOff && waitingStill)
+
+    let mixed = [[task("a", [], waiting: false)], [task("a", [closed], waiting: true)]]
+    let onlyWaiting = rounds(mixed, waiting: true, orphan: false)
+    let onlyOrphan = rounds(mixed, waiting: false, orphan: true)
+    let allOn = rounds(mixed)
+    check("等你确认与可能被遗忘两个开关互不影响，同一任务两类各发 1 条，标识不同",
+          onlyWaiting.waiting[1].count == 1 && onlyWaiting.orphan[1].isEmpty
+          && onlyOrphan.waiting[1].isEmpty && onlyOrphan.orphan[1].count == 1
+          && allOn.waiting[1].first?.identifier == "waiting.a" && allOn.orphan[1].first?.identifier == "orphan.a")
+
+    let bad = rounds([[task("a", [])], [task("a", [closed], "  "), task("a", [closed], "重复")]])
+    check("可能被遗忘坏输入：空白标题用「未命名任务」，同一任务重复出现只发 1 条",
+          bad.orphan[1].count == 1 && bad.orphan[1].first?.body == "「未命名任务」：\(closed)")
+    let many = rounds([(0..<200).map { task("t\($0)", []) }, (0..<200).map { task("t\($0)", [closed, adopted]) }])
+    check("可能被遗忘：同一轮 200 项同时出现原因各发 1 条，按任务顺序，状态不超过任务数乘原因数",
+          many.orphan[1].count == 200 && many.orphan[1].first?.threadId == "t0"
+          && Set(many.orphan[1].map(\.identifier)).count == 200 && many.state.count == 400)
 }
diff --git a/docs/todo/006_notifications/design.md b/docs/todo/006_notifications/design.md
index e1cd795..535ca2e 100644
--- a/docs/todo/006_notifications/design.md
+++ b/docs/todo/006_notifications/design.md
@@ -55,3 +55,4 @@
 ## 进展
 
 - 2026-11-26　新增 Core 通知判定与去重状态、发送层 WaitingNotifier、面板底部开关和 README「「等你确认」通知」一节；新增 14 项检查（NotificationChecks.swift 13 项、README 1 项）；make check 306 项通过，make lint 通过。
+- 2026-11-26　新增「可能被遗忘」通知：Core 增加 NotificationKind.orphan、notifyOrphan 开关键（未设置时为开启）、NotificationInput.orphanReasons 和纯函数 NotificationRules.orphan，按（任务, 原因）的上升沿判定，原因里的时长变化不算新原因，正文写任务名和新出现的第一条原因；去重状态改为按种类分别建立首轮基线；WaitingNotifier 每轮先执行 waiting 规则，再执行 orphan 规则；面板底部增加「可能被遗忘时通知」开关。新增 17 项检查（均在 NotificationChecks.swift）；make check 323 项通过，make lint 通过。

```

## 技能

起步：std-coding、std-testing

执行中加载：无

## 执行机独立验证

["make", "check"] · 退出码 0

```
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
PASS README 写明桌面端接手的残留轮次目前仍计入数字，并可在面板看到原因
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
INFO Codex 50 MB 冷启动：尾部 3178882 字节 0.000633792 秒，开头 105973217 字节 0.129126375 秒
PASS Codex 50 MB rollout 冷启动，开始事件靠近尾部时读取不超过 4 MiB
PASS Codex 50 MB rollout 冷启动，开始事件靠近开头时读取不超过 104 MiB
PASS Codex 50 MB rollout 冷启动识别最后一轮的 turn id 和起点
PASS Codex 50 MB rollout 冷启动耗时低于阈值（尾部 2 秒，开头 20 秒）
INFO Claude 50 MB 冷启动：尾部 7341553 字节 0.001269042 秒，开头 105940672 字节 0.179554792 秒
PASS Claude 50 MB 会话记录冷启动，提问靠近尾部时读取不超过 8 MiB
PASS Claude 50 MB 会话记录冷启动，提问靠近开头时读取不超过 104 MiB
PASS Claude 50 MB 会话记录冷启动识别最后的提问和标题
PASS Claude 50 MB 会话记录冷启动耗时低于阈值（尾部 2 秒，开头 20 秒）
PASS 冷启动合成文件读完即删除
PASS 30 个 Codex 和 30 个 Claude 会话冷启动：Codex 30 项进行中，Claude 25 项进行中、5 项中断
INFO 60 个会话无变化的增量轮：0 字节 0.0057065 秒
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
PASS 通知输入原有构造方式不变，原因默认为空；由任务行构造时带上可能被遗忘的原因
PASS 可能被遗忘：启动第一轮已有原因的任务只建立基线，之后原因持续也不通知
PASS 可能被遗忘：等你确认规则先建立基线不影响孤岛规则自己的首轮基线，下一轮新原因照常通知
PASS 可能被遗忘：原因从无到有时发 1 条，标题「可能被遗忘」，正文写任务名和原因
PASS 可能被遗忘：同一原因持续存在只在上升沿通知一次
PASS 可能被遗忘：原因里的时长增加不算新原因
PASS 可能被遗忘：已有原因时又出现新原因再发 1 条，正文写新出现的那条
PASS 可能被遗忘：同一轮出现多条新原因只发 1 条，正文写第一条
PASS 可能被遗忘：原因消失后再次出现视为复现，再发 1 条
PASS 可能被遗忘：任务消失后下一轮清除它的全部原因状态
PASS 可能被遗忘：任务消失后带同一原因重新出现时再发 1 条
PASS 可能被遗忘：开关关闭时任何轮次都不通知，状态照常推进
PASS 可能被遗忘：关闭期间已有的原因，重新打开开关后不补发，之后新出现才通知
PASS 可能被遗忘开关键为 notifyOrphan，未设置时默认开启，存为关闭后读出关闭，且不影响等你确认开关
PASS 等你确认与可能被遗忘两个开关互不影响，同一任务两类各发 1 条，标识不同
PASS 可能被遗忘坏输入：空白标题用「未命名任务」，同一任务重复出现只发 1 条
PASS 可能被遗忘：同一轮 200 项同时出现原因各发 1 条，按任务顺序，状态不超过任务数乘原因数
合计 323 PASS，0 FAIL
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
[2/27] Compiling TaskPulseKit Display.swift
[3/27] Compiling TaskPulseCore ThreadState.swift
[4/28] Compiling TaskPulseKit Pairing.swift
[5/28] Emitting module TaskPulseCore
[6/28] Compiling TaskPulseKit Feed.swift
[7/28] Compiling TaskPulseKit Protocol.swift
[8/28] Compiling TaskPulseKit Client.swift
[9/28] Emitting module TaskPulseKit
[10/28] Compiling TaskPulseKit Discovery.swift
[11/28] Compiling TaskPulseCore ToolCall.swift
[12/28] Compiling TaskPulseCore TaskManagement.swift
[13/28] Compiling TaskPulseCore Snapshot.swift
[14/28] Compiling TaskPulseCore SessionCaches.swift
[15/28] Compiling TaskPulseCore RolloutEvent.swift
[16/28] Compiling TaskPulseCore Notifications.swift
[17/28] Compiling TaskPulseCore RolloutCatalog.swift
[18/28] Compiling TaskPulseCore TaskSummary.swift
[19/28] Compiling TaskPulseCore JSONLines.swift
[20/28] Compiling TaskPulseCore LockOwner.swift
[21/28] Compiling TaskPulseCore ClaudeSession.swift
[22/28] Compiling TaskPulseCore DisplayText.swift
[23/33] Compiling TaskPulseLAN LANServer.swift
[24/33] Emitting module TaskPulseLAN
[25/33] Compiling TaskPulseLAN HTTP.swift
[26/33] Compiling TaskPulseLAN LocalNetwork.swift
[27/33] Compiling TaskPulseLAN PairingAuthority.swift
[28/61] Compiling TaskPulse NotificationFooter.swift
[29/61] Compiling TaskPulse PairingFooter.swift
[30/62] Compiling TaskPulse PanelPreview.swift
[31/62] Compiling TaskPulse PulseStrip.swift
[32/62] Emitting module TaskPulse
[33/62] Compiling TaskPulse Launcher.swift
[34/62] Compiling TaskPulse LockScanner.swift
[35/62] Compiling TaskPulse ClaudeCollector.swift
[36/62] Compiling TaskPulse Collector.swift
[37/62] Compiling TaskPulse WaitingNotifier.swift
[38/62] Compiling TaskPulse RolloutCatalog.swift
[39/62] Compiling TaskPulse TaskControl.swift
[40/62] Compiling taskpulse_check LANChecks.swift
[41/62] Compiling taskpulse_check ReadmeChecks.swift
[42/62] Compiling taskpulse_check NotificationChecks.swift
[43/62] Compiling taskpulse_check ClaudeChecks.swift
[44/62] Emitting module taskpulse_check
[45/62] Compiling taskpulse_check PerfChecks.swift
[46/62] Compiling taskpulse_check ManagementChecks.swift
[47/62] Compiling taskpulse_check ReviewChecks.swift
[48/62] Compiling taskpulse_check main.swift
[49/61] Compiling TaskPulse DaemonClient.swift
[50/61] Compiling TaskPulse LANService.swift
[51/61] Compiling TaskPulse PanelActions.swift
[52/61] Compiling TaskPulse PanelView.swift
[53/61] Compiling TaskPulse TaskPulseApp.swift
[54/61] Compiling TaskPulse PanelInteraction.swift
[54/61] Linking taskpulse-check
[55/61] Applying taskpulse-check
[57/61] Compiling TaskPulse TaskRowView.swift
[58/61] Compiling TaskPulse Theme.swift
[58/60] Linking TaskPulse
[59/60] Applying TaskPulse
Build complete! (6.24s)
swift build --package-path Apple/TaskPulseKit -Xswiftc -warnings-as-errors
[0/1] Planning build
Building for debugging...
[0/4] Write swift-version--1AB21518FC5DEDBE.txt
[2/11] Compiling TaskPulseKit Pairing.swift
[3/11] Compiling TaskPulseKit Feed.swift
[4/11] Compiling TaskPulseKit Protocol.swift
[5/11] Compiling TaskPulseKit Display.swift
[6/11] Compiling TaskPulseKit Client.swift
[7/11] Emitting module TaskPulseKit
[8/11] Compiling TaskPulseKit Discovery.swift
[9/13] Emitting module taskpulsekit_check
[10/13] Compiling taskpulsekit_check main.swift
[10/12] Linking taskpulsekit-check
[11/12] Applying taskpulsekit-check
Build complete! (1.30s)
```
