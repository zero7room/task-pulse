# 编码结果

## Agent 总结

「等你确认」通知已经写完，`make lint` 通过，但 `make check` 没有跑完，所以新加的 14 项检查一项都还没有真正运行过。`make check` 的第一步是 `taskpulsekit-check`（Apple/TaskPulseKit 自带的检查，本单没改），它一直没有输出，到 10 分钟后台时限被强制停止，后面的主检查和 `check-workflow.py` 都没执行。我猜是工作树的沙箱拦了本机网络，但没有核实。我只能运行 `make check` / `make lint`，单独运行检查程序需要授权，所以通过数和总检查数请以执行机记录为准。

## 改了什么

**Core 判定**（新增 `Sources/TaskPulseCore/Notifications.swift`，纯函数）
- `NotificationRules.waiting(previous:tasks:enabled:)`：输入上一轮的去重状态、本轮每项任务的 threadId、是否等待、标题，以及开关；输出要发的通知和新的去重状态。
- 只在任务从「未等待」变成「等待」的那一轮发通知，持续等待不重复发。处理完再次进入等待，会再发 1 条。
- 第一轮只记下现状，不发通知；本轮不在等待的线程（包括已消失的）会从状态里删掉。
- 去重状态 `NotificationState` 按通知种类分开存，后面三类通知可以直接加种类复用。
- 通知标题是「等你确认」，正文是「「任务标题」需要你确认后才能继续」；标题为空白时写「未命名任务」。
- 开关读取规则 `enabled(_:)`：没存过或存的不是布尔值都算开启。
- 能否调用系统通知 `canDeliver(bundleIdentifier:)`：bundle 标识为空或全是空格时为否。

**发送层**（新增 `Sources/TaskPulse/WaitingNotifier.swift`）
- 只由 `AppDelegate` 创建，每次发布快照时调用一次。`--snapshot` 不会创建它，检查程序也不链接 TaskPulse 目标，所以两者都不会触发通知。
- 没有 bundle 标识时完全不碰 `UNUserNotificationCenter`。第一次有通知要发时才请求授权；授权期间的通知先排队，允许后发出，拒绝则丢弃。
- 设置了通知代理，面板正在前台时横幅也会显示。

**开关**
- 存在 UserDefaults 的 `notifyWaiting` 键，默认开启。
- 面板底部新增一行「任务等你确认时发通知」，右侧是开关，无障碍标签为「任务等你确认时发系统通知」。
- 授权被拒绝时这一行改写「系统设置里已关闭 TaskPulse 的通知」。
- 没有 bundle 标识时（直接运行可执行文件）和预览渲染时不显示这一行。

**文档**
- 新增 `docs/todo/006_notifications/design.md`（目标、完成信号、起步计划、方案、界面状态、进展）。
- `docs/todo/README.md` 表末加了 006 一行。
- README 新增「「等你确认」通知」一节，写明通知时机、启动时不通知和开关。

## 新增的检查（14 项）

`NotificationChecks.swift` 13 项，在 `main.swift` 末尾注册：
1. 线程从未等待变为等待时恰好发 1 条通知，文案为中文并含任务标题
2. 持续等待的后续轮次不再通知，退出等待后再次进入时再发 1 条
3. 启动第一轮已在等待的任务不通知，之后持续等待也不补发
4. 第一轮没有任务时只建立基线，下一轮新出现的等待任务照常通知
5. 开关关闭时任何轮次都不通知
6. 关闭期间已在等待的任务，打开开关后不补发，之后重新进入等待才通知
7. 通知开关默认开启，存为关闭后读出关闭，非布尔值按开启处理
8. 消失的线程在下一轮从去重状态清除，状态元素数不超过本轮任务数
9. 线程消失后再以等待状态出现时视为新进入，发 1 条
10. 坏输入：空白标题用「未命名任务」，同一线程重复出现只发 1 条
11. 同一轮 200 项同时进入等待各发 1 条，按任务顺序，标识互不相同
12. 只有 bundle 标识不为空时才允许调用系统通知
13. 检查程序没有 bundle 标识，不会触发系统通知

`ReadmeChecks.swift` 1 项：
14. README 说明「等你确认」通知的时机、启动不通知和面板开关

没有删除或放宽任何已有检查，没有改 Makefile 和 Apple/ 目录。

## 验证结果

| 命令 | 结果 |
| --- | --- |
| `make lint` | 通过，两个包在警告即错误下都构建完成 |
| `make check` | 未完成：停在 `Apple/TaskPulseKit/.build/debug/taskpulsekit-check`，无输出，到时限被强制停止 |

**已知不足**
- 新检查没有在改动前先跑一遍、确认它们会失败，因为检查程序一次都没能运行。
- 系统通知的真实投递和授权弹窗没有在打包的 app 里手动试过。

## 设计决定

- **去重方式选边沿触发，不选「已通知集合」**：后者在同一线程第二次进入等待时不会再通知，不满足标准 2。边沿触发时，状态里只有本轮正在等待的线程，自然不超过本轮任务数（标准 5）。
- **开关关闭时状态照样推进**：这样重新打开开关时，不会把已经在等的任务一次性全部补发。
- **通知标识用「种类.线程」**：同一任务再次通知时替换通知中心里的旧条目，不会堆积。
- **开关放在面板底部**：面板原本没有设置区，所以和配对码那一行并列，做成同样的小字一行；没有新建设置页。
- **未决问题**
  - `taskpulsekit-check` 卡住的原因要在执行机上确认；如果执行机也卡，需要单独排查，与本单无关。
  - 点击通知打开面板、通知上的操作按钮都不在本单范围内。

## 基线

main · 3b8a92a0daa3bca2bce2cbd44516a7af1d2fbdfb

## 代码分支与提交

auto-harness/cf2ad407259a5703beff9d7845358ee0-code · 5301ae090e06e20f7bd47aefa334832d8592adea

https://github.com/zero7room/task-pulse/compare/3b8a92a0daa3bca2bce2cbd44516a7af1d2fbdfb...5301ae090e06e20f7bd47aefa334832d8592adea

## diffstat

```
 README.md                                        | 10 +++
 Sources/TaskPulse/NotificationFooter.swift       | 26 +++++++
 Sources/TaskPulse/PanelView.swift                |  1 +
 Sources/TaskPulse/TaskPulseApp.swift             |  5 +-
 Sources/TaskPulse/WaitingNotifier.swift          | 80 +++++++++++++++++++++
 Sources/TaskPulseCore/Notifications.swift        | 91 ++++++++++++++++++++++++
 Sources/taskpulse-check/NotificationChecks.swift | 74 +++++++++++++++++++
 Sources/taskpulse-check/ReadmeChecks.swift       |  5 ++
 Sources/taskpulse-check/main.swift               |  1 +
 docs/todo/006_notifications/design.md            | 57 +++++++++++++++
 docs/todo/README.md                              |  1 +
 11 files changed, 350 insertions(+), 1 deletion(-)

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
index 0000000..1fe16ac
--- /dev/null
+++ b/Sources/TaskPulse/WaitingNotifier.swift
@@ -0,0 +1,80 @@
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
index 0000000..19ebdcf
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
+发送层（`Sources/TaskPulse/WaitingNotifier.swift`）只由 `AppDelegate` 创建，`--snapshot` 和检查程序都不会构造它。没有 bundle 标识时不触碰 `UNUserNotificationCenter`；第一次有通知要发时才请求授权，授权期间产生的通知排队，授权后一并发出，被拒绝则丢弃。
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
+- 2026-11-26　新增 Core 通知判定与去重状态、发送层 `WaitingNotifier`、面板底部开关和 README「「等你确认」通知」一节；新增 14 项检查（`NotificationChecks.swift` 13 项、README 1 项）；make lint 通过，make check 在本机工作树中停在 `taskpulsekit-check` 未跑完，检查数待执行机记录。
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

["make", "check"] · 退出码 124

```
swift build --package-path Apple/TaskPulseKit
Building for debugging...
[0/7] Write sources
[1/7] Write taskpulsekit-check-entitlement.plist
[1/7] Write sources
[3/7] Write swift-version--1AB21518FC5DEDBE.txt
[5/14] Compiling TaskPulseKit Feed.swift
[6/14] Compiling TaskPulseKit Pairing.swift
[7/14] Compiling TaskPulseKit Protocol.swift
[8/14] Emitting module TaskPulseKit
[9/14] Compiling TaskPulseKit Display.swift
[10/14] Compiling TaskPulseKit Client.swift
[11/14] Compiling TaskPulseKit Discovery.swift
[12/16] Emitting module taskpulsekit_check
[13/16] Compiling taskpulsekit_check main.swift
[13/16] Write Objects.LinkFileList
[14/16] Linking taskpulsekit-check
[15/16] Applying taskpulsekit-check
Build complete! (30.59s)
Apple/TaskPulseKit/.build/debug/taskpulsekit-check
```

["make", "lint"] · 退出码 0

```
swift build -Xswiftc -warnings-as-errors
Building for debugging...
[0/14] Write sources
[2/14] Write TaskPulse-entitlement.plist
[3/14] Write sources
[6/14] Write taskpulse-check-entitlement.plist
[7/14] Write swift-version--1AB21518FC5DEDBE.txt
[9/34] Compiling TaskPulseCore JSONLines.swift
[10/34] Compiling TaskPulseCore LockOwner.swift
[11/34] Compiling TaskPulseCore Notifications.swift
[12/34] Compiling TaskPulseCore RolloutCatalog.swift
[13/35] Compiling TaskPulseCore TaskManagement.swift
[14/35] Compiling TaskPulseCore Snapshot.swift
[15/35] Compiling TaskPulseCore RolloutEvent.swift
[16/35] Emitting module TaskPulseCore
[17/35] Compiling TaskPulseCore ClaudeSession.swift
[18/35] Compiling TaskPulseCore DisplayText.swift
[19/35] Compiling TaskPulseCore ThreadState.swift
[20/35] Compiling TaskPulseCore TaskSummary.swift
[21/35] Compiling TaskPulseCore SessionCaches.swift
[22/35] Compiling TaskPulseCore ToolCall.swift
[23/35] Compiling TaskPulseKit Feed.swift
[24/35] Compiling TaskPulseKit Protocol.swift
[25/35] Compiling TaskPulseKit Pairing.swift
[26/35] Compiling TaskPulseKit Display.swift
[27/35] Emitting module TaskPulseKit
[28/35] Compiling TaskPulseKit Client.swift
[29/35] Compiling TaskPulseKit Discovery.swift
[30/40] Compiling TaskPulseLAN PairingAuthority.swift
[31/40] Compiling TaskPulseLAN LocalNetwork.swift
[32/40] Compiling TaskPulseLAN LANServer.swift
[33/40] Compiling TaskPulseLAN HTTP.swift
[34/40] Emitting module TaskPulseLAN
[35/68] Compiling taskpulse_check NotificationChecks.swift
[36/68] Compiling taskpulse_check ClaudeChecks.swift
[37/68] Compiling taskpulse_check ManagementChecks.swift
[38/68] Compiling taskpulse_check LANChecks.swift
[39/68] Emitting module taskpulse_check
[40/68] Compiling taskpulse_check main.swift
[41/68] Compiling taskpulse_check PerfChecks.swift
[42/68] Compiling taskpulse_check ReadmeChecks.swift
[43/68] Compiling taskpulse_check ReviewChecks.swift
[43/68] Write Objects.LinkFileList
[44/68] Linking taskpulse-check
[45/68] Applying taskpulse-check
[47/68] Compiling TaskPulse ClaudeCollector.swift
[48/68] Compiling TaskPulse Collector.swift
[49/69] Emitting module TaskPulse
[50/69] Compiling TaskPulse WaitingNotifier.swift
[51/69] Compiling TaskPulse RolloutCatalog.swift
[52/69] Compiling TaskPulse TaskControl.swift
[53/69] Compiling TaskPulse DaemonClient.swift
[54/69] Compiling TaskPulse LANService.swift
[55/69] Compiling TaskPulse Launcher.swift
[56/69] Compiling TaskPulse LockScanner.swift
[57/69] Compiling TaskPulse PanelActions.swift
[58/69] Compiling TaskPulse PanelView.swift
[59/69] Compiling TaskPulse NotificationFooter.swift
[60/69] Compiling TaskPulse PairingFooter.swift
[61/69] Compiling TaskPulse TaskPulseApp.swift
[62/69] Compiling TaskPulse PanelInteraction.swift
[63/69] Compiling TaskPulse PanelPreview.swift
[64/69] Compiling TaskPulse PulseStrip.swift
[65/69] Compiling TaskPulse TaskRowView.swift
[66/69] Compiling TaskPulse Theme.swift
[66/69] Write Objects.LinkFileList
[67/69] Linking TaskPulse
[68/69] Applying TaskPulse
Build complete! (56.14s)
swift build --package-path Apple/TaskPulseKit -Xswiftc -warnings-as-errors
[0/1] Planning build
Building for debugging...
[0/4] Write swift-version--1AB21518FC5DEDBE.txt
[2/11] Compiling TaskPulseKit Client.swift
[3/11] Compiling TaskPulseKit Protocol.swift
[4/11] Compiling TaskPulseKit Feed.swift
[5/11] Compiling TaskPulseKit Pairing.swift
[6/11] Compiling TaskPulseKit Display.swift
[7/11] Emitting module TaskPulseKit
[8/11] Compiling TaskPulseKit Discovery.swift
[9/13] Emitting module taskpulsekit_check
[10/13] Compiling taskpulsekit_check main.swift
[10/12] Linking taskpulsekit-check
[11/12] Applying taskpulsekit-check
Build complete! (1.38s)
```
