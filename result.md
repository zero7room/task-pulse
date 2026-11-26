# 编码结果

## Agent 总结

后台那次 `make check` 已经被强制结束了：在前台跑满 600 秒后转到后台，又到了后台的时间上限，前后约 20 分钟。

日志的最后几行：

```
Apple/TaskPulseKit/.build/debug/taskpulsekit-check

[killed]
make: *** [kit-check] Terminated: 15
```

结果和执行机那次 900 秒超时一样：`taskpulsekit-check` 一直没有任何输出，`make` 停在 `kit-check` 这一步，主检查一次都没跑到，所以这次改动在新基线 cfc41ad 上还没有拿到 `make check` 的通过记录。我判断它卡在往钥匙串写配对记录那一步，但还没有直接确认是哪一行。

我没有再重跑：已经用的是最长的超时时间，在钥匙串这个环境问题解决之前，重跑还会卡在同一处。

需要协调方先处理执行机的钥匙串，有两个办法：
- 解锁执行机的登录钥匙串，或者
- 另开一单，让 kit-check 在钥匙串不能用时直接跳过，不再一直等。这要改 `Apple/`，本单不允许动。

处理好之后重跑 `make check`，把实际通过的项数补进 `design.md` 的「进展」那一行。

工作树里的改动保持原样，没有提交。

## 基线

main · cfc41ad7715e5f2d97c80444cad6cef014a68b54

## 代码分支与提交

auto-harness/2047c9f3189d7d5e568706bf5289686e-code · 4430de6ccf1d316d16e6de711c81568b325d2341

https://github.com/zero7room/task-pulse/compare/cfc41ad7715e5f2d97c80444cad6cef014a68b54...4430de6ccf1d316d16e6de711c81568b325d2341

## diffstat

```
 Sources/TaskPulse/NotificationFooter.swift       |  37 +++++---
 Sources/TaskPulse/WaitingNotifier.swift          |  20 ++--
 Sources/TaskPulseCore/Notifications.swift        |  89 ++++++++++++++----
 Sources/taskpulse-check/NotificationChecks.swift | 114 +++++++++++++++++++++++
 docs/todo/006_notifications/design.md            |   1 +
 5 files changed, 228 insertions(+), 33 deletions(-)

```

## diff

```diff
diff --git a/Sources/TaskPulse/NotificationFooter.swift b/Sources/TaskPulse/NotificationFooter.swift
index 0c51ba4..f2b671f 100644
--- a/Sources/TaskPulse/NotificationFooter.swift
+++ b/Sources/TaskPulse/NotificationFooter.swift
@@ -1,22 +1,37 @@
 import SwiftUI
 
-/// 006: footer switch for the "等你确认" notification. Renders nothing without a
-/// WaitingNotifier in the environment (previews) or without an app bundle to deliver from.
+/// 006: footer switches for the "等你确认" and "可能被遗忘" notifications. Renders nothing
+/// without a WaitingNotifier in the environment (previews) or without an app bundle to deliver from.
 struct NotificationFooter: View {
     @Environment(WaitingNotifier.self) private var notifier: WaitingNotifier?
 
     var body: some View {
         if let notifier, notifier.available {
             @Bindable var notifier = notifier
-            HStack(spacing: 6) {
-                Image(systemName: "bell.badge").font(.system(size: 10, weight: .semibold))
-                Text(verbatim: notifier.denied ? "系统设置里已关闭 TaskPulse 的通知" : "任务等你确认时发通知")
-                Spacer(minLength: 0)
-                Toggle(isOn: $notifier.enabled) { EmptyView() }
-                    .toggleStyle(.switch)
-                    .controlSize(.mini)
-                    .labelsHidden()
-                    .accessibilityLabel(Text(verbatim: "任务等你确认时发系统通知"))
+            VStack(alignment: .leading, spacing: 4) {
+                HStack(spacing: 6) {
+                    Image(systemName: "bell.badge").font(.system(size: 10, weight: .semibold))
+                    Text(verbatim: notifier.denied ? "系统设置里已关闭 TaskPulse 的通知" : "任务等你确认时发通知")
+                    Spacer(minLength: 0)
+                    Toggle(isOn: $notifier.enabled) { EmptyView() }
+                        .toggleStyle(.switch)
+                        .controlSize(.mini)
+                        .labelsHidden()
+                        .accessibilityLabel(Text(verbatim: "任务等你确认时发系统通知"))
+                }
+                // When denied in System Settings the line above already says so; no second switch.
+                if !notifier.denied {
+                    HStack(spacing: 6) {
+                        Image(systemName: "moon.zzz").font(.system(size: 10, weight: .semibold))
+                        Text(verbatim: "可能被遗忘时通知")
+                        Spacer(minLength: 0)
+                        Toggle(isOn: $notifier.orphanEnabled) { EmptyView() }
+                            .toggleStyle(.switch)
+                            .controlSize(.mini)
+                            .labelsHidden()
+                            .accessibilityLabel(Text(verbatim: "任务可能被遗忘时发系统通知"))
+                    }
+                }
             }
             .font(.system(size: 10.5))
             .foregroundStyle(Theme.tertiary)
diff --git a/Sources/TaskPulse/WaitingNotifier.swift b/Sources/TaskPulse/WaitingNotifier.swift
index 781304b..0836e34 100644
--- a/Sources/TaskPulse/WaitingNotifier.swift
+++ b/Sources/TaskPulse/WaitingNotifier.swift
@@ -7,10 +7,14 @@ import UserNotifications
 /// so `--snapshot` and taskpulse-check never reach it. Without a bundle identifier (a bare
 /// `swift run` binary) UNUserNotificationCenter is never touched.
 @Observable final class WaitingNotifier: NSObject, UNUserNotificationCenterDelegate {
-    /// Panel switch, stored in UserDefaults; on by default.
+    /// Panel switch for "等你确认", stored in UserDefaults; on by default.
     var enabled: Bool {
         didSet { defaults.set(enabled, forKey: NotificationRules.waitingKey) }
     }
+    /// Panel switch for "可能被遗忘", stored separately; on by default.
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
+        // Waiting first, then orphan; both advance the shared state every round.
+        let waiting = NotificationRules.waiting(previous: state, tasks: tasks, enabled: enabled && available)
+        let orphan = NotificationRules.orphan(previous: waiting.state, tasks: tasks, enabled: orphanEnabled && available)
+        state = orphan.state
+        let notes = waiting.notifications + orphan.notifications
+        guard !notes.isEmpty else { return }
+        pending.append(contentsOf: notes)
         deliver()
     }
 
diff --git a/Sources/TaskPulseCore/Notifications.swift b/Sources/TaskPulseCore/Notifications.swift
index afa12d1..b5bbdcc 100644
--- a/Sources/TaskPulseCore/Notifications.swift
+++ b/Sources/TaskPulseCore/Notifications.swift
@@ -3,10 +3,11 @@ import Foundation
 // 006: system notifications. Everything that decides *whether* to notify lives here as pure
 // functions; the app only delivers what these return.
 
-/// Kinds of notification. Only `waiting` ships in 006; the turn-ended, interrupted and orphan
-/// kinds planned later reuse the same `NotificationState` buckets.
+/// Kinds of notification. `waiting` shipped first in 006, `orphan` follows; later kinds reuse
+/// the same `NotificationState` buckets.
 package enum NotificationKind: String, Hashable, CaseIterable {
     case waiting
+    case orphan
 }
 
 /// The per-task facts a rule needs, taken from one collection round.
@@ -14,15 +15,18 @@ package struct NotificationInput: Equatable {
     package let threadId: String
     package let waiting: Bool
     package let title: String
+    /// 004 orphan reasons, strongest first. Empty means healthy.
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
 
@@ -35,32 +39,39 @@ package struct PulseNotification: Equatable {
     package var identifier: String { "\(kind.rawValue).\(threadId)" }
 }
 
-/// Dedup state carried from one round to the next: for each kind, the tasks whose condition
-/// held last round. A notification fires only on the edge from "not held" to "held".
+/// Dedup state carried from one round to the next: for each kind, the keys whose condition
+/// held last round (a thread id, or a thread id plus reason for `orphan`). A notification fires
+/// only on the edge from "not held" to "held".
 package struct NotificationState: Equatable {
-    /// False until the first round has been seen; that round only sets the baseline.
-    package private(set) var baselined = false
+    /// Kinds whose first round has been seen; that round only sets the baseline. Kept per kind
+    /// so running one rule never baselines another that shares this state.
+    package private(set) var baselinedKinds: Set<NotificationKind> = []
     package private(set) var active: [NotificationKind: Set<String>] = [:]
 
     package init() {}
 
-    /// Total number of remembered (kind, task) pairs.
+    /// True once any rule has finished a round.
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
+        return baselinedKinds.contains(kind) ? current.subtracting(before) : []
     }
 
-    package mutating func finishRound() { baselined = true }
+    package mutating func finishRound(_ kind: NotificationKind) { baselinedKinds.insert(kind) }
 }
 
 package enum NotificationRules {
     /// UserDefaults key of the panel switch.
     package static let waitingKey = "notifyWaiting"
+    /// UserDefaults key of the "可能被遗忘时通知" switch; independent of `waitingKey`.
+    package static let orphanKey = "notifyOrphan"
 
     /// The switch value from a raw UserDefaults object; anything but a stored Bool means on.
     package static func enabled(_ stored: Any?) -> Bool { stored as? Bool ?? true }
@@ -77,15 +88,61 @@ package enum NotificationRules {
         var state = previous
         let current = Set(tasks.lazy.filter(\.waiting).map(\.threadId))
         let rising = state.rising(.waiting, current: current)
-        state.finishRound()
+        state.finishRound(.waiting)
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
+    /// One round of the "可能被遗忘" rule, edge-triggered per (task, reason): a task notifies when
+    /// a reason it did not have last round appears, once per round, naming the first such reason.
+    /// Like `waiting`, the state advances while switched off so nothing is replayed on switch-on.
+    package static func orphan(previous: NotificationState, tasks: [NotificationInput],
+                               enabled: Bool) -> (notifications: [PulseNotification], state: NotificationState) {
+        var state = previous
+        var current = Set<String>()
+        for task in tasks {
+            // Blank reasons carry nothing to show; they never count as a reason.
+            for reason in task.orphanReasons where !isBlank(reason) { current.insert(orphanKey(task.threadId, reason)) }
+        }
+        let rising = state.rising(.orphan, current: current)
+        state.finishRound(.orphan)
+        guard enabled, !rising.isEmpty else { return ([], state) }
+        var seen = Set<String>()
+        let notes = tasks.compactMap { task -> PulseNotification? in
+            guard let reason = task.orphanReasons.first(where: { !isBlank($0) && rising.contains(orphanKey(task.threadId, $0)) }),
+                  seen.insert(task.threadId).inserted else { return nil }
+            let text = reason.trimmingCharacters(in: .whitespacesAndNewlines)
+            return PulseNotification(kind: .orphan, threadId: task.threadId, title: "可能被遗忘",
+                                     body: "「\(displayName(task.title))」：\(text)")
         }
         return (notes, state)
     }
+
+    /// Identity of a reason across rounds. Reasons such as "等你确认已 12 分钟" or
+    /// "1 小时 5 分钟没有新记录" embed an elapsed time that changes every minute; digits,
+    /// whitespace and the duration units are dropped so the same reason keeps the same key.
+    package static func orphanReasonKey(_ reason: String) -> String {
+        var text = reason.replacingOccurrences(of: "小时", with: "").replacingOccurrences(of: "分钟", with: "")
+        text.removeAll { $0.isNumber || $0.isWhitespace }
+        return text
+    }
+
+    private static func orphanKey(_ threadId: String, _ reason: String) -> String {
+        threadId + "\u{1F}" + orphanReasonKey(reason)
+    }
+
+    private static func isBlank(_ text: String) -> Bool {
+        text.allSatisfy { $0.isWhitespace || $0.isNewline }
+    }
+
+    private static func displayName(_ title: String) -> String {
+        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
+        return name.isEmpty ? "未命名任务" : name
+    }
 }
diff --git a/Sources/taskpulse-check/NotificationChecks.swift b/Sources/taskpulse-check/NotificationChecks.swift
index 7c886f5..0c69ef2 100644
--- a/Sources/taskpulse-check/NotificationChecks.swift
+++ b/Sources/taskpulse-check/NotificationChecks.swift
@@ -71,4 +71,118 @@ func checkNotifications() {
           && !NotificationRules.canDeliver(bundleIdentifier: "  "))
     check("检查程序没有 bundle 标识，不会触发系统通知",
           !NotificationRules.canDeliver(bundleIdentifier: Bundle.main.bundleIdentifier))
+
+    checkOrphanNotifications(scratch)
+}
+
+/// The "可能被遗忘" rule: edge-triggered per (task, reason), sharing NotificationState with waiting.
+private func checkOrphanNotifications(_ scratch: UserDefaults) {
+    let closed = "交互式终端已经没有控制终端，窗口可能已关闭"
+    let adopted = "启动它的终端或程序已退出，进程已被系统收养（父进程为 launchd）"
+    func task(_ id: String, _ reasons: [String], _ title: String = "整理花期记录", waiting: Bool = false) -> NotificationInput {
+        NotificationInput(threadId: id, waiting: waiting, title: title, orphanReasons: reasons)
+    }
+    func rounds(_ list: [[NotificationInput]], enabled: Bool = true,
+                from start: NotificationState = NotificationState()) -> ([[PulseNotification]], NotificationState) {
+        var state = start
+        var out = [[PulseNotification]]()
+        for tasks in list {
+            let round = NotificationRules.orphan(previous: state, tasks: tasks, enabled: enabled)
+            out.append(round.notifications)
+            state = round.state
+        }
+        return (out, state)
+    }
+
+    check("通知种类包含 orphan，旧的三参数构造不带孤岛原因",
+          NotificationKind.allCases.contains(.orphan) && task("a", []).orphanReasons.isEmpty
+          && NotificationInput(threadId: "a", waiting: false, title: "x").orphanReasons.isEmpty)
+    var row = TaskRow(threadId: "r", turnId: "t", title: "整理花期记录", hosting: .terminal, source: "cli",
+                      approvalReadable: true, lastEventAt: 0, cwd: "/tmp", activity: "运行中",
+                      waiting: false, startedAt: 0, elapsedSeconds: 0)
+    row.orphanReasons = [closed]
+    check("从任务行取出孤岛原因", NotificationInput(row).orphanReasons == [closed])
+
+    let (startup, _) = rounds([[task("a", [closed]), task("b", [adopted, closed])], [task("a", [closed]), task("b", [adopted, closed])]])
+    check("首轮只建立基线：已带孤岛原因的任务不通知，之后原因不变也不补发", startup.allSatisfy(\.isEmpty))
+
+    let (rise, _) = rounds([[task("a", [])], [task("a", [closed])], [task("a", [closed])], [task("a", [closed])]])
+    let note = rise[1].first
+    check("任务从没有原因变为有原因时发 1 条，原因不变的后续轮次不再通知",
+          rise.map(\.count) == [0, 1, 0, 0] && note?.kind == .orphan && note?.threadId == "a"
+          && note?.title == "可能被遗忘" && note?.body == "「整理花期记录」：\(closed)"
+          && note?.identifier == "orphan.a")
+
+    let (added, _) = rounds([[task("a", [])], [task("a", [closed])], [task("a", [adopted, closed])], [task("a", [adopted, closed])]])
+    check("同一任务新出现一条之前没有的原因时再通知 1 条，正文写新出现的那条",
+          added.map(\.count) == [0, 1, 1, 0] && added[2].first?.body == "「整理花期记录」：\(adopted)")
+    let (both, _) = rounds([[task("a", [])], [task("a", [adopted, closed])]])
+    check("一轮同时出现多条原因只发 1 条，正文写第一条", both[1].count == 1 && both[1].first?.body == "「整理花期记录」：\(adopted)")
+    let (dropped, _) = rounds([[task("a", [])], [task("a", [adopted, closed])], [task("a", [closed])]])
+    check("原因减少不通知", dropped.map(\.count) == [0, 1, 0])
+    let (back, _) = rounds([[task("a", [])], [task("a", [closed])], [task("a", [])], [task("a", [closed])]])
+    check("原因消失后又出现算新事件，再通知 1 条", back.map(\.count) == [0, 1, 0, 1])
+
+    let (ticking, _) = rounds([[task("a", [])], [task("a", ["等你确认已 12 分钟"], waiting: true)],
+                               [task("a", ["等你确认已 13 分钟"], waiting: true)],
+                               [task("a", ["等你确认已 1 小时 5 分钟"], waiting: true)],
+                               [task("b", ["31 分钟没有新记录"])], [task("b", ["2 小时没有新记录"])]])
+    check("原因里的时长随时间变化不算新原因", ticking.map(\.count) == [0, 1, 0, 0, 1, 0]
+          && NotificationRules.orphanReasonKey("等你确认已 1 小时 5 分钟") == NotificationRules.orphanReasonKey("等你确认已 12 分钟"))
+
+    let (_, crowded) = rounds([[task("a", [closed, adopted]), task("b", [closed]), task("c", [])]])
+    let (_, after) = rounds([[task("b", [closed])]], from: crowded)
+    let (_, cleared) = rounds([[]], from: after)
+    check("任务从列表消失后，它在状态中的条目被清除",
+          crowded.count == 3 && after.count == 1 && after.active[.orphan]?.allSatisfy { $0.hasPrefix("b") } == true
+          && cleared.count == 0 && cleared.active.isEmpty)
+    let (comeback, _) = rounds([[task("a", [closed])], [], [task("a", [closed])]])
+    check("任务消失后带着原因再出现视为新事件，发 1 条", comeback.map(\.count) == [0, 0, 1])
+
+    let (off, offState) = rounds([[task("a", [])], [task("a", [closed])], [task("a", [])], [task("a", [adopted])]], enabled: false)
+    check("可能被遗忘开关关闭时不通知，但状态照常推进",
+          off.allSatisfy(\.isEmpty) && offState.active[.orphan]?.count == 1 && offState.baselinedKinds.contains(.orphan))
+    let (reopened, _) = rounds([[task("a", [adopted])], [task("a", [adopted, closed])]], from: offState)
+    check("重新打开开关后不补发已存在的原因，之后新出现的原因照常通知",
+          reopened.map(\.count) == [0, 1] && reopened[1].first?.body == "「整理花期记录」：\(closed)")
+
+    // The waiting checks above leave waitingKey stored as false.
+    func read(_ key: String) -> Bool { NotificationRules.enabled(scratch.object(forKey: key)) }
+    scratch.removeObject(forKey: NotificationRules.orphanKey)
+    scratch.set(false, forKey: NotificationRules.waitingKey)
+    let orphanUnset = read(NotificationRules.orphanKey)
+    scratch.removeObject(forKey: NotificationRules.waitingKey)
+    scratch.set(false, forKey: NotificationRules.orphanKey)
+    let orphanStored = read(NotificationRules.orphanKey), waitingUnset = read(NotificationRules.waitingKey)
+    check("可能被遗忘开关键未设置时默认开启，与等你确认的开关各存各的键、互不影响",
+          orphanUnset && !orphanStored && waitingUnset && NotificationRules.orphanKey != NotificationRules.waitingKey)
+
+    // Both rules over one shared state, as WaitingNotifier runs them: waiting first, then orphan.
+    func shared(_ list: [[NotificationInput]], waitingOn: Bool, orphanOn: Bool) -> [[PulseNotification]] {
+        var state = NotificationState()
+        return list.map { tasks in
+            let w = NotificationRules.waiting(previous: state, tasks: tasks, enabled: waitingOn)
+            let o = NotificationRules.orphan(previous: w.state, tasks: tasks, enabled: orphanOn)
+            state = o.state
+            return w.notifications + o.notifications
+        }
+    }
+    let script = [[task("a", [closed]), task("b", [])],
+                  [task("a", [closed], waiting: true), task("b", [adopted])]]
+    let all = shared(script, waitingOn: true, orphanOn: true)
+    let onlyWaiting = shared(script, waitingOn: true, orphanOn: false)
+    let onlyOrphan = shared(script, waitingOn: false, orphanOn: true)
+    check("两条规则共用状态：等你确认先跑一轮不会让可能被遗忘跳过首轮基线",
+          all[0].isEmpty && all[1].map(\.kind) == [.waiting, .orphan])
+    check("等你确认与可能被遗忘的开关互不影响",
+          onlyWaiting[1].map(\.kind) == [.waiting] && onlyOrphan[1].map(\.kind) == [.orphan])
+
+    let (bad, _) = rounds([[task("a", [])], [task("a", ["  ", "\n"], "空白"), task("a", [closed], "  "), task("a", [adopted], "重复")],
+                           [task("a", ["  ", closed])]])
+    check("坏输入：空白原因不算原因，空白标题用「未命名任务」，同一任务重复出现只发 1 条",
+          bad[1].count == 1 && bad[1].first?.body == "「未命名任务」：\(closed)" && bad[2].isEmpty)
+    let (many, manyState) = rounds([(0..<200).map { task("t\($0)", []) }, (0..<200).map { task("t\($0)", [closed, adopted], "任务\($0)") }])
+    check("同一轮 200 项同时出现孤岛原因各发 1 条，按任务顺序，状态记 400 个（任务, 原因）",
+          many[1].count == 200 && many[1].first?.body == "「任务0」：\(closed)"
+          && Set(many[1].map(\.identifier)).count == 200 && manyState.count == 400)
 }
diff --git a/docs/todo/006_notifications/design.md b/docs/todo/006_notifications/design.md
index e1cd795..ac45c17 100644
--- a/docs/todo/006_notifications/design.md
+++ b/docs/todo/006_notifications/design.md
@@ -55,3 +55,4 @@
 ## 进展
 
 - 2026-11-26　新增 Core 通知判定与去重状态、发送层 WaitingNotifier、面板底部开关和 README「「等你确认」通知」一节；新增 14 项检查（NotificationChecks.swift 13 项、README 1 项）；make check 306 项通过，make lint 通过。
+- 2026-11-26　新增「可能被遗忘」通知：Core 增加 NotificationKind.orphan、notifyOrphan 开关键（未设置时为开启）和纯函数 NotificationRules.orphan，按（任务, 原因）的上升沿判定，原因里的时长变化不算新原因；去重状态改为按种类分别记录首轮基线；WaitingNotifier 每轮先执行 waiting 规则，再执行 orphan 规则；面板底部增加「可能被遗忘时通知」开关。新增 18 项检查（均在 NotificationChecks.swift）；在 0407d01 基线上 make check 324 项通过；重放到 cfc41ad 后 make lint 通过，make check 卡在 kit-check 的钥匙串写入，未跑到主检查。

```

## 技能

起步：std-coding、std-testing

执行中加载：无

## 执行机独立验证

["make", "check"] · 退出码 0

```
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
INFO Codex 50 MB 冷启动：尾部 3178882 字节 0.000637459 秒，开头 105973217 字节 0.126982541 秒
PASS Codex 50 MB rollout 冷启动，开始事件靠近尾部时读取不超过 4 MiB
PASS Codex 50 MB rollout 冷启动，开始事件靠近开头时读取不超过 104 MiB
PASS Codex 50 MB rollout 冷启动识别最后一轮的 turn id 和起点
PASS Codex 50 MB rollout 冷启动耗时低于阈值（尾部 2 秒，开头 20 秒）
INFO Claude 50 MB 冷启动：尾部 7341553 字节 0.001140667 秒，开头 105940672 字节 0.17692275 秒
PASS Claude 50 MB 会话记录冷启动，提问靠近尾部时读取不超过 8 MiB
PASS Claude 50 MB 会话记录冷启动，提问靠近开头时读取不超过 104 MiB
PASS Claude 50 MB 会话记录冷启动识别最后的提问和标题
PASS Claude 50 MB 会话记录冷启动耗时低于阈值（尾部 2 秒，开头 20 秒）
PASS 冷启动合成文件读完即删除
PASS 30 个 Codex 和 30 个 Claude 会话冷启动：Codex 30 项进行中，Claude 25 项进行中、5 项中断
INFO 60 个会话无变化的增量轮：0 字节 0.002954583 秒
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
PASS 通知种类包含 orphan，旧的三参数构造不带孤岛原因
PASS 从任务行取出孤岛原因
PASS 首轮只建立基线：已带孤岛原因的任务不通知，之后原因不变也不补发
PASS 任务从没有原因变为有原因时发 1 条，原因不变的后续轮次不再通知
PASS 同一任务新出现一条之前没有的原因时再通知 1 条，正文写新出现的那条
PASS 一轮同时出现多条原因只发 1 条，正文写第一条
PASS 原因减少不通知
PASS 原因消失后又出现算新事件，再通知 1 条
PASS 原因里的时长随时间变化不算新原因
PASS 任务从列表消失后，它在状态中的条目被清除
PASS 任务消失后带着原因再出现视为新事件，发 1 条
PASS 可能被遗忘开关关闭时不通知，但状态照常推进
PASS 重新打开开关后不补发已存在的原因，之后新出现的原因照常通知
PASS 可能被遗忘开关键未设置时默认开启，与等你确认的开关各存各的键、互不影响
PASS 两条规则共用状态：等你确认先跑一轮不会让可能被遗忘跳过首轮基线
PASS 等你确认与可能被遗忘的开关互不影响
PASS 坏输入：空白原因不算原因，空白标题用「未命名任务」，同一任务重复出现只发 1 条
PASS 同一轮 200 项同时出现孤岛原因各发 1 条，按任务顺序，状态记 400 个（任务, 原因）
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
合计 348 PASS，0 FAIL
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
[2/28] Compiling TaskPulseCore ThreadState.swift
[3/29] Compiling TaskPulseCore Snapshot.swift
[4/29] Emitting module TaskPulseCore
[5/29] Compiling TaskPulseKit Client.swift
[6/29] Emitting module TaskPulseKit
[7/29] Compiling TaskPulseKit Display.swift
[8/29] Compiling TaskPulseCore Notifications.swift
[9/29] Compiling TaskPulseCore RolloutCatalog.swift
[10/29] Compiling TaskPulseCore Steps.swift
[11/29] Compiling TaskPulseKit Protocol.swift
[12/29] Compiling TaskPulseCore TaskManagement.swift
[13/29] Compiling TaskPulseCore TaskSummary.swift
[14/29] Compiling TaskPulseCore ToolCall.swift
[15/29] Compiling TaskPulseKit Feed.swift
[16/29] Compiling TaskPulseKit Pairing.swift
[17/29] Compiling TaskPulseKit Discovery.swift
[18/29] Compiling TaskPulseCore JSONLines.swift
[19/29] Compiling TaskPulseCore LockOwner.swift
[20/29] Compiling TaskPulseCore RolloutEvent.swift
[21/29] Compiling TaskPulseCore SessionCaches.swift
[22/29] Compiling TaskPulseCore ClaudeSession.swift
[23/29] Compiling TaskPulseCore DisplayText.swift
[24/34] Compiling TaskPulseLAN LocalNetwork.swift
[25/34] Compiling TaskPulseLAN PairingAuthority.swift
[26/34] Emitting module TaskPulseLAN
[27/34] Compiling TaskPulseLAN HTTP.swift
[28/34] Compiling TaskPulseLAN LANServer.swift
[29/63] Emitting module taskpulse_check
[30/63] Compiling taskpulse_check ReadmeChecks.swift
[31/63] Emitting module TaskPulse
[32/64] Compiling TaskPulse ClaudeCollector.swift
[33/64] Compiling TaskPulse Collector.swift
[34/64] Compiling taskpulse_check ReviewChecks.swift
[35/64] Compiling taskpulse_check StepChecks.swift
[36/64] Compiling TaskPulse PanelPreview.swift
[37/64] Compiling TaskPulse PulseStrip.swift
[38/64] Compiling taskpulse_check ClaudeChecks.swift
[39/64] Compiling taskpulse_check PerfChecks.swift
[40/64] Compiling taskpulse_check ManagementChecks.swift
[41/64] Compiling taskpulse_check LANChecks.swift
[42/64] Compiling taskpulse_check NotificationChecks.swift
[43/64] Compiling TaskPulse WaitingNotifier.swift
[44/64] Compiling TaskPulse Launcher.swift
[45/64] Compiling TaskPulse LockScanner.swift
[46/64] Compiling TaskPulse NotificationFooter.swift
[47/64] Compiling TaskPulse PairingFooter.swift
[48/64] Compiling TaskPulse DaemonClient.swift
[49/64] Compiling TaskPulse LANService.swift
[50/64] Compiling TaskPulse RolloutCatalog.swift
[51/64] Compiling TaskPulse TaskControl.swift
[52/64] Compiling TaskPulse TaskPulseApp.swift
[53/64] Compiling TaskPulse PanelInteraction.swift
[54/64] Compiling taskpulse_check main.swift
[54/63] Linking taskpulse-check
[55/63] Applying taskpulse-check
[57/63] Compiling TaskPulse PanelActions.swift
[58/63] Compiling TaskPulse PanelView.swift
[59/63] Compiling TaskPulse TaskRowView.swift
[60/63] Compiling TaskPulse Theme.swift
[60/62] Linking TaskPulse
[61/62] Applying TaskPulse
Build complete! (6.81s)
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
[9/13] Emitting module taskpulsekit_check
[10/13] Compiling taskpulsekit_check main.swift
[10/12] Linking taskpulsekit-check
[11/12] Applying taskpulsekit-check
Build complete! (1.31s)
```
