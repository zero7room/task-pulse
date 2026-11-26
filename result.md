# 编码结果

## Agent 总结

design.md「进展」一节那一行已按要求改写。`make check` 和 `make lint` 都在本机跑完，退出码都是 0。

**有一点和要求不同：** 这个工作树停在 base 3b8a92a 上，本地没有 54cdbd75，`git fetch` 需要审批，所以拿不到那个提交。我按上一轮交付记录里完整的 diff，在工作树里重建了 54cdbd75 的全部改动：11 个文件，代码和检查逐字照抄。唯一不同的是 design.md「进展」那一行。所以如果拿 54cdbd75 对比，应该只有这一行不同，但我没法在本地用 git 核实这一点。如果执行机是在 54cdbd75 上落这次改动，只需取 `docs/todo/006_notifications/design.md`。按要求我没有提交。

## 改了什么
「进展」一行改写为：

> 2026-11-26　新增 Core 通知判定与去重状态、发送层 WaitingNotifier、面板底部开关和 README「「等你确认」通知」一节；新增 14 项检查（NotificationChecks.swift 13 项、README 1 项）；make check 306 项通过，make lint 通过。

删掉了「base 上停在 taskpulsekit-check」和「检查数待记录」这类与执行机记录不符的说法。其他文件都和 54cdbd75 一致。Makefile 和 `Apple/` 没动，也没有删除或放宽任何检查。

## 验证
- `make lint`：退出码 0，主包和 `Apple/TaskPulseKit` 都编译成功。
- `make check`：退出码 0，输出「合计 306 PASS，0 FAIL」，`check-workflow.py` 的检查也全部 PASS。14 项新检查都在其中，而且都通过了。这次 `taskpulsekit-check` 在本机没有卡住，正常跑完了。

## 设计决定
- **在工作树里重建改动，不去拉远端提交**：拉取需要审批。交付记录里的 diff 是执行机确认过的事实，照它重建能保证内容一致。
- **未决**：之前 kit-check 在本机卡住，这次却没有，原因没查明，可能和环境（比如钥匙串状态）有关。下次如果再卡住，需要另开一单处理 `Apple/TaskPulseKit`。

## 基线

main · 3b8a92a0daa3bca2bce2cbd44516a7af1d2fbdfb

## 代码分支与提交

auto-harness/5cdf05fb756e42e0d62b2e9f9405d17f-code · 0407d01c6415f742d2e45ec70f20f09e9a9f064e

https://github.com/zero7room/task-pulse/compare/3b8a92a0daa3bca2bce2cbd44516a7af1d2fbdfb...0407d01c6415f742d2e45ec70f20f09e9a9f064e

## diffstat

```
 README.md                                        | 10 +++
 Sources/TaskPulse/NotificationFooter.swift       | 26 +++++++
 Sources/TaskPulse/PanelView.swift                |  1 +
 Sources/TaskPulse/TaskPulseApp.swift             |  5 +-
 Sources/TaskPulse/WaitingNotifier.swift          | 81 +++++++++++++++++++++
 Sources/TaskPulseCore/Notifications.swift        | 91 ++++++++++++++++++++++++
 Sources/taskpulse-check/NotificationChecks.swift | 74 +++++++++++++++++++
 Sources/taskpulse-check/ReadmeChecks.swift       |  5 ++
 Sources/taskpulse-check/main.swift               |  1 +
 docs/todo/006_notifications/design.md            | 57 +++++++++++++++
 docs/todo/README.md                              |  1 +
 11 files changed, 351 insertions(+), 1 deletion(-)

```

## diff

```diff
diff --git a/README.md b/README.md
index 3636638..971d458 100644
--- a/README.md
+++ b/README.md
@@ -53,6 +53,16 @@
   展开这类任务的详情，会看到「此任务的命令审批状态无法读取」。
 - **会话记录读不到**　`~/.codex/sessions` 读不到时，菜单栏数字改为「?」，面板写「读不到会话记录」，并提示检查 `~/.codex/sessions` 的读取权限，恢复后会自动继续。`~/.claude/sessions` 读不到时只影响 Claude：菜单栏显示已知数字加问号（如「2?」），面板底部写「Claude 会话状态不可读」。
 
+## 「等你确认」通知
+
+任务从运行变为「等你确认」时，TaskPulse 发一条系统通知，标题是「等你确认」，正文是「「任务标题」需要你确认后才能继续」。
+
+- 同一项任务一直等着时只通知一次；你处理后它继续运行，下次再进入等待时会再通知一次。
+- TaskPulse 启动时已经在等待的任务不通知，只在菜单栏显示举手图标。
+- 第一次需要发通知时，macOS 会询问是否允许 TaskPulse 发通知。拒绝后，面板底部写「系统设置里已关闭 TaskPulse 的通知」，可在「系统设置 › 通知」里重新打开。
+- **开关**　面板底部「任务等你确认时发通知」一行右侧的开关，默认开启。关闭期间不发通知；关闭时已在等待的任务，重新打开开关后也不会补发。设置保存在本机，重启后不变。
+- 只有以 `make run` 或 `make install` 打包出的 TaskPulse.app 才会发通知；直接运行可执行文件或 `TaskPulse --snapshot` 不发，面板里也不显示这个开关。
+
 ## 孤岛原因
 
 孤岛是还在运行、但已经没有人能看到或操作的任务。TaskPulse 不替你下结论，只在有证据时把原因写出来：
diff --git a/Sources/TaskPulse/NotificationFooter.swift b/Sources/TaskPulse/NotificationFooter.swift
new file mode 100644
index 0000000..0c51ba4
--- /dev/null
+++ b/Sources/TaskPulse/NotificationFooter.swift
@@ -0,0 +1,26 @@
+import SwiftUI
+
+/// 006: footer switch for the "等你确认" notification. Renders nothing without a
+/// WaitingNotifier in the environment (previews) or without an app bundle to deliver from.
+struct NotificationFooter: View {
+    @Environment(WaitingNotifier.self) private var notifier: WaitingNotifier?
+
+    var body: some View {
+        if let notifier, notifier.available {
+            @Bindable var notifier = notifier
+            HStack(spacing: 6) {
+                Image(systemName: "bell.badge").font(.system(size: 10, weight: .semibold))
+                Text(verbatim: notifier.denied ? "系统设置里已关闭 TaskPulse 的通知" : "任务等你确认时发通知")
+                Spacer(minLength: 0)
+                Toggle(isOn: $notifier.enabled) { EmptyView() }
+                    .toggleStyle(.switch)
+                    .controlSize(.mini)
+                    .labelsHidden()
+                    .accessibilityLabel(Text(verbatim: "任务等你确认时发系统通知"))
+            }
+            .font(.system(size: 10.5))
+            .foregroundStyle(Theme.tertiary)
+            .lineLimit(1)
+        }
+    }
+}
diff --git a/Sources/TaskPulse/PanelView.swift b/Sources/TaskPulse/PanelView.swift
index 09aef56..898b6b3 100644
--- a/Sources/TaskPulse/PanelView.swift
+++ b/Sources/TaskPulse/PanelView.swift
@@ -231,6 +231,7 @@ struct PanelView: View {
                     .foregroundStyle(Theme.tertiary)
                 }
                 PairingFooter() // 002: iPhone/Watch pairing code
+                NotificationFooter() // 006: "等你确认" notification switch
             }
             .padding(.horizontal, 20)
             .padding(.top, 9)
diff --git a/Sources/TaskPulse/TaskPulseApp.swift b/Sources/TaskPulse/TaskPulseApp.swift
index f0990d2..98902ae 100644
--- a/Sources/TaskPulse/TaskPulseApp.swift
+++ b/Sources/TaskPulse/TaskPulseApp.swift
@@ -90,6 +90,8 @@ final class AppDelegate: NSObject, NSApplicationDelegate {
     private var outsideClick: Any?
     /// 002: read-only LAN service for the iPhone and Apple Watch apps.
     private var lan: LANService?
+    /// 006: "等你确认" system notifications.
+    private let notifier = WaitingNotifier()
 
     func applicationDidFinishLaunching(_ notification: Notification) {
         let key = "NSStatusItem Preferred Position \(Self.autosaveName)"
@@ -108,11 +110,12 @@ final class AppDelegate: NSObject, NSApplicationDelegate {
         lan?.update(monitor.snapshot)
         monitor.onSnapshotChange = { [weak self] in
             self?.lan?.update(self?.monitor.snapshot)
+            self?.notifier.update(self?.monitor.snapshot)
             // Grow or shrink with the task list while keeping the top edge under the menu bar.
             DispatchQueue.main.async { self?.refit() }
         }
 
-        panel = GlassPanel(content: LivePanel(monitor: monitor).environment(lan)
+        panel = GlassPanel(content: LivePanel(monitor: monitor).environment(lan).environment(notifier)
             .environment(\.panelActions, actions.panelActions).environment(actions))
         panel.onClose = { [weak self] in self?.hide() }
 
diff --git a/Sources/TaskPulse/WaitingNotifier.swift b/Sources/TaskPulse/WaitingNotifier.swift
new file mode 100644
index 0000000..781304b
--- /dev/null
+++ b/Sources/TaskPulse/WaitingNotifier.swift
@@ -0,0 +1,81 @@
+import Foundation
+import Observation
+import TaskPulseCore
+import UserNotifications
+
+/// 006: delivers the notifications `NotificationRules` decides on. Only built by AppDelegate,
+/// so `--snapshot` and taskpulse-check never reach it. Without a bundle identifier (a bare
+/// `swift run` binary) UNUserNotificationCenter is never touched.
+@Observable final class WaitingNotifier: NSObject, UNUserNotificationCenterDelegate {
+    /// Panel switch, stored in UserDefaults; on by default.
+    var enabled: Bool {
+        didSet { defaults.set(enabled, forKey: NotificationRules.waitingKey) }
+    }
+    /// The user turned TaskPulse notifications off in System Settings.
+    private(set) var denied = false
+    let available: Bool
+
+    @ObservationIgnored private let defaults: UserDefaults
+    @ObservationIgnored private var state = NotificationState()
+    @ObservationIgnored private var authorized: Bool?
+    @ObservationIgnored private var pending: [PulseNotification] = []
+    @ObservationIgnored private var asking = false
+
+    init(defaults: UserDefaults = .standard, bundleIdentifier: String? = Bundle.main.bundleIdentifier) {
+        self.defaults = defaults
+        enabled = NotificationRules.enabled(defaults.object(forKey: NotificationRules.waitingKey))
+        available = NotificationRules.canDeliver(bundleIdentifier: bundleIdentifier)
+        super.init()
+    }
+
+    /// Called on the main queue for every published snapshot.
+    func update(_ snapshot: Snapshot?) {
+        guard let snapshot else { return }
+        let round = NotificationRules.waiting(previous: state, tasks: snapshot.tasks.map(NotificationInput.init),
+                                              enabled: enabled && available)
+        state = round.state
+        guard !round.notifications.isEmpty else { return }
+        pending.append(contentsOf: round.notifications)
+        deliver()
+    }
+
+    /// Asks for permission the first time something is to be sent, then flushes the queue.
+    private func deliver() {
+        // Bundle guard: a bare binary must never reach UNUserNotificationCenter.
+        guard available else { pending.removeAll(); return }
+        let center = UNUserNotificationCenter.current()
+        switch authorized {
+        case true?:
+            let notes = pending
+            pending.removeAll()
+            for note in notes {
+                let content = UNMutableNotificationContent()
+                content.title = note.title
+                content.body = note.body
+                content.sound = .default
+                center.add(UNNotificationRequest(identifier: note.identifier, content: content, trigger: nil))
+            }
+        case false?:
+            pending.removeAll()
+        case nil:
+            guard !asking else { return }
+            asking = true
+            center.delegate = self
+            center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
+                DispatchQueue.main.async { [weak self] in
+                    guard let self else { return }
+                    asking = false
+                    authorized = granted
+                    denied = !granted
+                    deliver()
+                }
+            }
+        }
+    }
+
+    /// TaskPulse is a menu bar app; show the banner even while its panel has focus.
+    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
+                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
+        completionHandler([.banner, .sound])
+    }
+}
diff --git a/Sources/TaskPulseCore/Notifications.swift b/Sources/TaskPulseCore/Notifications.swift
new file mode 100644
index 0000000..afa12d1
--- /dev/null
+++ b/Sources/TaskPulseCore/Notifications.swift
@@ -0,0 +1,91 @@
+import Foundation
+
+// 006: system notifications. Everything that decides *whether* to notify lives here as pure
+// functions; the app only delivers what these return.
+
+/// Kinds of notification. Only `waiting` ships in 006; the turn-ended, interrupted and orphan
+/// kinds planned later reuse the same `NotificationState` buckets.
+package enum NotificationKind: String, Hashable, CaseIterable {
+    case waiting
+}
+
+/// The per-task facts a rule needs, taken from one collection round.
+package struct NotificationInput: Equatable {
+    package let threadId: String
+    package let waiting: Bool
+    package let title: String
+
+    package init(threadId: String, waiting: Bool, title: String) {
+        self.threadId = threadId
+        self.waiting = waiting
+        self.title = title
+    }
+
+    package init(_ row: TaskRow) {
+        self.init(threadId: row.threadId, waiting: row.waiting, title: row.title)
+    }
+}
+
+package struct PulseNotification: Equatable {
+    package let kind: NotificationKind
+    package let threadId: String
+    package let title: String
+    package let body: String
+    /// Stable per task and kind, so a repeat replaces the earlier banner in Notification Center.
+    package var identifier: String { "\(kind.rawValue).\(threadId)" }
+}
+
+/// Dedup state carried from one round to the next: for each kind, the tasks whose condition
+/// held last round. A notification fires only on the edge from "not held" to "held".
+package struct NotificationState: Equatable {
+    /// False until the first round has been seen; that round only sets the baseline.
+    package private(set) var baselined = false
+    package private(set) var active: [NotificationKind: Set<String>] = [:]
+
+    package init() {}
+
+    /// Total number of remembered (kind, task) pairs.
+    package var count: Int { active.values.reduce(0) { $0 + $1.count } }
+
+    /// Records which tasks hold `kind` this round and returns the ones that just started to.
+    /// Tasks absent from `current` are dropped, so vanished threads never linger.
+    package mutating func rising(_ kind: NotificationKind, current: Set<String>) -> Set<String> {
+        let before = active[kind] ?? []
+        active[kind] = current.isEmpty ? nil : current
+        return baselined ? current.subtracting(before) : []
+    }
+
+    package mutating func finishRound() { baselined = true }
+}
+
+package enum NotificationRules {
+    /// UserDefaults key of the panel switch.
+    package static let waitingKey = "notifyWaiting"
+
+    /// The switch value from a raw UserDefaults object; anything but a stored Bool means on.
+    package static func enabled(_ stored: Any?) -> Bool { stored as? Bool ?? true }
+
+    /// UNUserNotificationCenter needs an app bundle; a bare binary (swift run, --snapshot) has none.
+    package static func canDeliver(bundleIdentifier: String?) -> Bool {
+        !(bundleIdentifier?.trimmingCharacters(in: .whitespaces).isEmpty ?? true)
+    }
+
+    /// One round of the "等你确认" rule. The state is advanced even while switched off, so turning
+    /// the switch on does not announce tasks that were already waiting.
+    package static func waiting(previous: NotificationState, tasks: [NotificationInput],
+                                enabled: Bool) -> (notifications: [PulseNotification], state: NotificationState) {
+        var state = previous
+        let current = Set(tasks.lazy.filter(\.waiting).map(\.threadId))
+        let rising = state.rising(.waiting, current: current)
+        state.finishRound()
+        guard enabled, !rising.isEmpty else { return ([], state) }
+        var seen = Set<String>()
+        let notes = tasks.compactMap { task -> PulseNotification? in
+            guard rising.contains(task.threadId), seen.insert(task.threadId).inserted else { return nil }
+            let name = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
+            return PulseNotification(kind: .waiting, threadId: task.threadId, title: "等你确认",
+                                     body: "「\(name.isEmpty ? "未命名任务" : name)」需要你确认后才能继续")
+        }
+        return (notes, state)
+    }
+}
diff --git a/Sources/taskpulse-check/NotificationChecks.swift b/Sources/taskpulse-check/NotificationChecks.swift
new file mode 100644
index 0000000..7c886f5
--- /dev/null
+++ b/Sources/taskpulse-check/NotificationChecks.swift
@@ -0,0 +1,74 @@
+import Foundation
+import TaskPulseCore
+
+/// 006: the "等你确认" notification rule. Pure Core functions only; nothing here reaches
+/// UNUserNotificationCenter.
+func checkNotifications() {
+    func task(_ id: String, _ waiting: Bool, _ title: String = "整理花期记录") -> NotificationInput {
+        NotificationInput(threadId: id, waiting: waiting, title: title)
+    }
+    /// Runs the rule over consecutive rounds and returns each round's notifications.
+    func rounds(_ list: [[NotificationInput]], enabled: Bool = true,
+                from start: NotificationState = NotificationState()) -> ([[PulseNotification]], NotificationState) {
+        var state = start
+        var out = [[PulseNotification]]()
+        for tasks in list {
+            let round = NotificationRules.waiting(previous: state, tasks: tasks, enabled: enabled)
+            out.append(round.notifications)
+            state = round.state
+        }
+        return (out, state)
+    }
+
+    let (turnOn, _) = rounds([[task("a", false), task("b", false)], [task("a", true), task("b", false)]])
+    let note = turnOn[1].first
+    check("线程从未等待变为等待时恰好发 1 条通知，文案为中文并含任务标题",
+          turnOn[0].isEmpty && turnOn[1].count == 1 && note?.threadId == "a" && note?.kind == .waiting
+          && note?.title == "等你确认" && note?.body == "「整理花期记录」需要你确认后才能继续")
+
+    let (steady, _) = rounds([[task("a", false)], [task("a", true)], [task("a", true)], [task("a", true)],
+                              [task("a", false)], [task("a", true)]])
+    check("持续等待的后续轮次不再通知，退出等待后再次进入时再发 1 条",
+          steady.map(\.count) == [0, 1, 0, 0, 0, 1])
+
+    let (startup, _) = rounds([[task("a", true), task("b", true)], [task("a", true), task("b", true)]])
+    check("启动第一轮已在等待的任务不通知，之后持续等待也不补发", startup.allSatisfy(\.isEmpty))
+    let (emptyStart, _) = rounds([[], [task("a", true)]])
+    check("第一轮没有任务时只建立基线，下一轮新出现的等待任务照常通知", emptyStart.map(\.count) == [0, 1])
+
+    let (off, offState) = rounds([[task("a", false)], [task("a", true)], [task("a", false)], [task("a", true)]], enabled: false)
+    check("开关关闭时任何轮次都不通知", off.allSatisfy(\.isEmpty))
+    let (reopened, _) = rounds([[task("a", true)], [task("a", false)], [task("a", true)]], from: offState)
+    check("关闭期间已在等待的任务，打开开关后不补发，之后重新进入等待才通知", reopened.map(\.count) == [0, 0, 1])
+    let (scratch, suite) = scratchDefaults()
+    defer { scratch.removePersistentDomain(forName: suite) }
+    let unset = NotificationRules.enabled(scratch.object(forKey: NotificationRules.waitingKey))
+    scratch.set(false, forKey: NotificationRules.waitingKey)
+    let stored = NotificationRules.enabled(scratch.object(forKey: NotificationRules.waitingKey))
+    check("通知开关默认开启，存为关闭后读出关闭，非布尔值按开启处理",
+          unset && !stored && NotificationRules.enabled("否") && NotificationRules.enabled(nil))
+
+    let (_, crowded) = rounds([[task("a", true), task("b", true), task("c", false)]])
+    let (_, after) = rounds([[task("b", true)]], from: crowded)
+    let (_, cleared) = rounds([[]], from: after)
+    check("消失的线程在下一轮从去重状态清除，状态元素数不超过本轮任务数",
+          crowded.count == 2 && after.count == 1 && after.active[.waiting] == ["b"] && cleared.count == 0
+          && cleared.active.isEmpty)
+    let (comeback, _) = rounds([[task("a", true)], [], [task("a", true)]])
+    check("线程消失后再以等待状态出现时视为新进入，发 1 条", comeback.map(\.count) == [0, 0, 1])
+
+    let (dupes, _) = rounds([[task("a", false)], [task("a", true, "  "), task("a", true, "重复")]])
+    check("坏输入：空白标题用「未命名任务」，同一线程重复出现只发 1 条",
+          dupes[1].count == 1 && dupes[1].first?.body == "「未命名任务」需要你确认后才能继续")
+    let (many, manyState) = rounds([(0..<200).map { task("t\($0)", false) }, (0..<200).map { task("t\($0)", true, "任务\($0)") }])
+    check("同一轮 200 项同时进入等待各发 1 条，按任务顺序，标识互不相同",
+          many[1].count == 200 && many[1].first?.body == "「任务0」需要你确认后才能继续"
+          && Set(many[1].map(\.identifier)).count == 200 && manyState.count == 200)
+
+    check("只有 bundle 标识不为空时才允许调用系统通知",
+          NotificationRules.canDeliver(bundleIdentifier: "local.taskpulse")
+          && !NotificationRules.canDeliver(bundleIdentifier: nil) && !NotificationRules.canDeliver(bundleIdentifier: "")
+          && !NotificationRules.canDeliver(bundleIdentifier: "  "))
+    check("检查程序没有 bundle 标识，不会触发系统通知",
+          !NotificationRules.canDeliver(bundleIdentifier: Bundle.main.bundleIdentifier))
+}
diff --git a/Sources/taskpulse-check/ReadmeChecks.swift b/Sources/taskpulse-check/ReadmeChecks.swift
index 79dbdbb..02a8f22 100644
--- a/Sources/taskpulse-check/ReadmeChecks.swift
+++ b/Sources/taskpulse-check/ReadmeChecks.swift
@@ -41,6 +41,11 @@ func checkReadme() throws {
           has(waiting, ["客户端任务的命令审批无法读取", "带 -c 启动的终端任务审批无法读取", "终端审批状态不可读",
                         "此任务的命令审批状态无法读取", "读不到会话记录", "「?」", "Claude 会话状态不可读"]))
 
+    let notify = section("## 「等你确认」通知")
+    check("README 说明「等你确认」通知的时机、启动不通知和面板开关",
+          has(notify, ["系统通知", "只通知一次", "启动时已经在等待的任务不通知", "任务等你确认时发通知", "默认开启",
+                       "--snapshot"]))
+
     let orphans = section("## 孤岛原因")
     check("README 逐条解释孤岛原因并说明在面板中怎么查看",
           has(orphans, ["本轮由已退出的进程发起", "启动它的终端或程序已退出，进程已被系统收养（父进程为 launchd）",
diff --git a/Sources/taskpulse-check/main.swift b/Sources/taskpulse-check/main.swift
index d80a408..04e075c 100644
--- a/Sources/taskpulse-check/main.swift
+++ b/Sources/taskpulse-check/main.swift
@@ -291,6 +291,7 @@ do {
     try checkPerf(scratch)
     try checkColdStartPerf(scratch)
     try checkSessionCaches(scratch)
+    checkNotifications()
 } catch { print("FAIL 读取合成夹具（\(error)）"); failed += 1 }
 print("合计 \(passed) PASS，\(failed) FAIL")
 exit(failed == 0 ? 0 : 1)
diff --git a/docs/todo/006_notifications/design.md b/docs/todo/006_notifications/design.md
new file mode 100644
index 0000000..e1cd795
--- /dev/null
+++ b/docs/todo/006_notifications/design.md
@@ -0,0 +1,57 @@
+# 006 「等你确认」通知
+
+**目标**　任务从运行变为「等你确认」时发一条系统通知，让用户不必盯着菜单栏也能及时回去批准或回答。同一次等待只通知一次，启动时已在等待的任务不通知，面板底部有开关，默认开启。本单只做「等你确认」一类；本轮结束、异常中断、孤岛三类通知留给后续单，复用本单的去重状态。
+
+**完成信号**　打包运行的 TaskPulse.app 中，一项任务进入等待时收到 1 条中文通知，正文含任务标题；持续等待不重复通知，处理后再次进入等待再通知 1 次；关闭开关后不再通知。判定全部由 `TaskPulseCore` 的纯函数给出，`taskpulse-check` 的 `NotificationChecks.swift` 覆盖上述行为和去重状态的清理；`--snapshot` 与检查程序不调用 `UNUserNotificationCenter`；`make check`、`make lint` 通过。
+
+**起步计划**　先在 Core 新增 `NotificationState`（按通知种类记录上一轮条件成立的线程）和 `NotificationRules.waiting`，写检查；再在 TaskPulse 新增发送层 `WaitingNotifier`，在每次发布快照时调用；最后在面板底部加开关，更新 README。
+
+## 用户路径
+
+1. 用户在终端或客户端里开着若干任务，TaskPulse 在菜单栏运行。
+2. 某项任务开始等命令审批或回答提问 → 采集轮次（2 秒）发现 `waiting` 由假变真 → 发通知「等你确认」/「「标题」需要你确认后才能继续」。
+3. 第一次要发通知时，系统弹出授权请求；拒绝后不再发，面板底部改写「系统设置里已关闭 TaskPulse 的通知」。
+4. 用户在面板底部关闭「任务等你确认时发通知」开关后，不再收到通知。
+
+## 方案
+
+比较了两种去重方式：
+
+- A. 记住「已通知过的线程」，直到线程消失才清除。实现简单，但同一线程第二次进入等待时不会再通知，与验收要求不符。
+- B. 记住「上一轮条件成立的线程」，只在由不成立变为成立的那一轮通知（边沿触发）。选用 B：重复进入等待能再次通知，状态只含本轮成立的线程，天然不超过本轮任务数。
+
+数据结构与接口（`Sources/TaskPulseCore/Notifications.swift`）：
+
+| 名称 | 说明 |
+| --- | --- |
+| `NotificationKind` | 通知种类，本单只有 `waiting`；后续三类加在这里 |
+| `NotificationInput` | 一项任务的 `threadId`、`waiting`、`title`，可由 `TaskRow` 构造 |
+| `PulseNotification` | 要发的通知：种类、线程、标题、正文；`identifier` 为「种类.线程」，重复时替换通知中心里的旧条目 |
+| `NotificationState` | `baselined`（是否已过第一轮）和按种类分桶的线程集合；`rising(_:current:)` 返回本轮新成立的线程并丢弃消失的线程 |
+| `NotificationRules.waiting(previous:tasks:enabled:)` | 一轮判定，返回通知列表和新状态 |
+| `NotificationRules.enabled(_:)` | 由 UserDefaults 原值得出开关，非布尔值和缺省都算开启 |
+| `NotificationRules.canDeliver(bundleIdentifier:)` | bundle 标识为空或全空白时为假 |
+
+开关关闭时状态照常推进：重新打开开关后，关闭期间已在等待的任务不会补发。
+
+发送层（`Sources/TaskPulse/WaitingNotifier.swift`）只由 `AppDelegate` 创建，`--snapshot` 和检查程序都不会构造它；检查程序也不链接 TaskPulse 目标和 UserNotifications。没有 bundle 标识时不触碰 `UNUserNotificationCenter`；第一次有通知要发时才请求授权，授权期间产生的通知排队，授权后一并发出，被拒绝则丢弃。
+
+## 界面状态
+
+| 状态 | 显示 |
+| --- | --- |
+| 打包运行、已授权或未询问 | 底部一行「任务等你确认时发通知」加开关 |
+| 授权被拒绝 | 同一行改写「系统设置里已关闭 TaskPulse 的通知」，开关保留 |
+| 未打包（无 bundle 标识）、预览渲染 | 不显示这一行 |
+| 长标题 | 标题沿用 Core 已截短的 40 个字符；空白标题写「未命名任务」 |
+| 大量任务同时进入等待 | 每项各发 1 条，标识互不相同，系统通知中心负责合并显示 |
+
+## 不做
+
+- 本轮结束、异常中断、孤岛三类通知。
+- 通知上的操作按钮、点击通知打开面板。
+- 推送到手机。
+
+## 进展
+
+- 2026-11-26　新增 Core 通知判定与去重状态、发送层 WaitingNotifier、面板底部开关和 README「「等你确认」通知」一节；新增 14 项检查（NotificationChecks.swift 13 项、README 1 项）；make check 306 项通过，make lint 通过。
diff --git a/docs/todo/README.md b/docs/todo/README.md
index 26e22d4..9fd3880 100644
--- a/docs/todo/README.md
+++ b/docs/todo/README.md
@@ -9,3 +9,4 @@
 | 003 | [同时监控本机 Claude Code 的任务](003_claude_monitor/design.md) |
 | 004 | [任务管理与孤岛治理](004_task_management/design.md) |
 | 005 | [面板信息层级](005_panel_hierarchy/design.md) |
+| 006 | [「等你确认」通知](006_notifications/design.md) |

```

## 技能

起步：std-coding、std-design、std-testing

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
INFO Codex 50 MB 冷启动：尾部 3178882 字节 0.000713 秒，开头 105973217 字节 0.131216291 秒
PASS Codex 50 MB rollout 冷启动，开始事件靠近尾部时读取不超过 4 MiB
PASS Codex 50 MB rollout 冷启动，开始事件靠近开头时读取不超过 104 MiB
PASS Codex 50 MB rollout 冷启动识别最后一轮的 turn id 和起点
PASS Codex 50 MB rollout 冷启动耗时低于阈值（尾部 2 秒，开头 20 秒）
INFO Claude 50 MB 冷启动：尾部 7341553 字节 0.0012445 秒，开头 105940672 字节 0.179218875 秒
PASS Claude 50 MB 会话记录冷启动，提问靠近尾部时读取不超过 8 MiB
PASS Claude 50 MB 会话记录冷启动，提问靠近开头时读取不超过 104 MiB
PASS Claude 50 MB 会话记录冷启动识别最后的提问和标题
PASS Claude 50 MB 会话记录冷启动耗时低于阈值（尾部 2 秒，开头 20 秒）
PASS 冷启动合成文件读完即删除
PASS 30 个 Codex 和 30 个 Claude 会话冷启动：Codex 30 项进行中，Claude 25 项进行中、5 项中断
INFO 60 个会话无变化的增量轮：0 字节 0.003750291 秒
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
合计 306 PASS，0 FAIL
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
[2/27] Compiling TaskPulseCore ThreadState.swift
[3/28] Emitting module TaskPulseCore
[4/28] Compiling TaskPulseCore Snapshot.swift
[5/28] Compiling TaskPulseCore TaskManagement.swift
[6/28] Compiling TaskPulseCore RolloutEvent.swift
[7/28] Compiling TaskPulseKit Feed.swift
[8/28] Compiling TaskPulseKit Pairing.swift
[9/28] Compiling TaskPulseKit Display.swift
[10/28] Compiling TaskPulseKit Protocol.swift
[11/28] Compiling TaskPulseCore SessionCaches.swift
[12/28] Emitting module TaskPulseKit
[13/28] Compiling TaskPulseKit Discovery.swift
[14/28] Compiling TaskPulseKit Client.swift
[15/28] Compiling TaskPulseCore ToolCall.swift
[16/28] Compiling TaskPulseCore TaskSummary.swift
[17/28] Compiling TaskPulseCore JSONLines.swift
[18/28] Compiling TaskPulseCore LockOwner.swift
[19/28] Compiling TaskPulseCore Notifications.swift
[20/28] Compiling TaskPulseCore RolloutCatalog.swift
[21/28] Compiling TaskPulseCore ClaudeSession.swift
[22/28] Compiling TaskPulseCore DisplayText.swift
[23/33] Compiling TaskPulseLAN PairingAuthority.swift
[24/33] Compiling TaskPulseLAN HTTP.swift
[25/33] Emitting module TaskPulseLAN
[26/33] Compiling TaskPulseLAN LANServer.swift
[27/33] Compiling TaskPulseLAN LocalNetwork.swift
[28/61] Emitting module TaskPulse
[29/62] Compiling TaskPulse WaitingNotifier.swift
[30/62] Compiling TaskPulse ClaudeCollector.swift
[31/62] Compiling TaskPulse Collector.swift
[32/62] Compiling TaskPulse PanelActions.swift
[33/62] Compiling TaskPulse PanelView.swift
[34/62] Compiling TaskPulse Launcher.swift
[35/62] Compiling TaskPulse LockScanner.swift
[36/62] Compiling TaskPulse DaemonClient.swift
[37/62] Compiling TaskPulse LANService.swift
[38/62] Compiling TaskPulse RolloutCatalog.swift
[39/62] Compiling TaskPulse TaskControl.swift
[40/62] Compiling TaskPulse NotificationFooter.swift
[41/62] Compiling TaskPulse PairingFooter.swift
[42/62] Compiling TaskPulse TaskPulseApp.swift
[43/62] Compiling TaskPulse PanelInteraction.swift
[44/62] Compiling taskpulse_check ReadmeChecks.swift
[45/62] Compiling taskpulse_check ManagementChecks.swift
[46/62] Compiling taskpulse_check ReviewChecks.swift
[47/62] Compiling taskpulse_check ClaudeChecks.swift
[48/62] Compiling taskpulse_check NotificationChecks.swift
[49/62] Compiling taskpulse_check PerfChecks.swift
[50/62] Compiling taskpulse_check LANChecks.swift
[51/62] Emitting module taskpulse_check
[52/62] Compiling taskpulse_check main.swift
[52/61] Linking taskpulse-check
[53/61] Applying taskpulse-check
[55/61] Compiling TaskPulse TaskRowView.swift
[56/61] Compiling TaskPulse Theme.swift
[57/61] Compiling TaskPulse PanelPreview.swift
[58/61] Compiling TaskPulse PulseStrip.swift
[58/60] Linking TaskPulse
[59/60] Applying TaskPulse
Build complete! (6.44s)
swift build --package-path Apple/TaskPulseKit -Xswiftc -warnings-as-errors
[0/1] Planning build
Building for debugging...
[0/4] Write swift-version--1AB21518FC5DEDBE.txt
[2/11] Compiling TaskPulseKit Pairing.swift
[3/11] Compiling TaskPulseKit Protocol.swift
[4/11] Compiling TaskPulseKit Feed.swift
[5/11] Compiling TaskPulseKit Display.swift
[6/11] Emitting module TaskPulseKit
[7/11] Compiling TaskPulseKit Client.swift
[8/11] Compiling TaskPulseKit Discovery.swift
[9/13] Emitting module taskpulsekit_check
[10/13] Compiling taskpulsekit_check main.swift
[10/12] Linking taskpulsekit-check
[11/12] Applying taskpulsekit-check
Build complete! (1.56s)
```
