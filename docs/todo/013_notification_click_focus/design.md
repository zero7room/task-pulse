# 013 点击系统通知唤醒面板并直达对应任务

状态：已放行

**目标**　补齐系统通知的交互闭环：当用户点击 TaskPulse 发出的任意系统通知横幅（等你确认、可能被遗忘、本轮结束、异常中断）时，自动打开 TaskPulse 面板并直接选中展开对应任务（若任务仍在当前列表中）；若任务已结束或已消失，则打开面板展示最新状态而不报错。

**完成信号**　`TaskPulseCore/Notifications.swift` 新增纯函数 `NotificationRules.targetThreadId(userInfo:identifier:)` 与 `threadIdKey` 常量；`WaitingNotifier` 在发送通知时写入 `userInfo`，并在初始化（且 `available == true`）时即注册 `UNUserNotificationCenter.current().delegate = self`，实现 `userNotificationCenter(_:didReceive:withCompletionHandler:)` 回调 `onOpenTask`；`AppDelegate` 收到回调后打开面板并聚焦/展开对应任务（`selected` 与 `expanded` 设为目标 `threadId`，清除 `confirming` 与 `consoleID`）；`NotificationChecks.swift` 新增检查覆盖全部 4 类通知标识解析、含点号/斜杠的 `threadId`、`userInfo` 优先与非法输入容错；`make check`、`make lint` 通过。

**起步计划**　先在 `Sources/TaskPulseCore/Notifications.swift` 新增 `threadIdKey` 与 `targetThreadId(userInfo:identifier:)` 纯函数；再更新 `Sources/TaskPulse/WaitingNotifier.swift` 写入 `userInfo`、提前绑定 delegate 并实现 `didReceive`；接着在 `Sources/TaskPulse/TaskPulseApp.swift` 接入 `notifier.onOpenTask` 唤起面板与定位任务；最后在 `Sources/taskpulse-check/NotificationChecks.swift` 补充测试。

## 改动范围（touches）

- `Sources/TaskPulseCore/Notifications.swift`
- `Sources/TaskPulse/WaitingNotifier.swift`
- `Sources/TaskPulse/TaskPulseApp.swift`
- `Sources/taskpulse-check/NotificationChecks.swift`
- `docs/todo/013_notification_click_focus/design.md`

## 设计要点

1. **Core 点击目标解析（`Notifications.swift`）**：
   - 新增 `package static let threadIdKey = "threadId"`。
   - 新增纯函数：
     ```swift
     package static func targetThreadId(userInfo: [AnyHashable: Any], identifier: String) -> String?
     ```
     规则：
     - 优先读取 `userInfo[threadIdKey] as? String`，去空白非空则直接返回。
     - 否则解析 `identifier`（格式为 `"\(kind.rawValue).\(threadId)"`）：找到第一个 `"."`，前缀必须是合法的 `NotificationKind(rawValue:)`，后缀非空（且非全空白）则返回后缀（完整保留 `threadId` 中可能包含的点号、斜杠如 `agy/uuid`、`claude/id`）。
     - 两者均无效则返回 `nil`。
2. **发送与点击回调（`WaitingNotifier.swift`）**：
   - 新增 `var onOpenTask: ((String) -> Void)?`。
   - `init` 中若 `available == true`，立即设置 `UNUserNotificationCenter.current().delegate = self`（注意：`available` 依赖 `NotificationRules.canDeliver(bundleIdentifier:)`，因此 `--snapshot` 和 `taskpulse-check` 依然绝不会触碰 `UNUserNotificationCenter`！）。
   - `deliver()` 中构造 `UNMutableNotificationContent` 时设置 `content.userInfo = [NotificationRules.threadIdKey: note.threadId]`。
   - 实现 `userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void)`：
     - 仅在 `response.actionIdentifier == UNNotificationDefaultActionIdentifier` 时触发（忽略用户点「关闭/清除」）。
     - 用 `NotificationRules.targetThreadId(userInfo: response.notification.request.content.userInfo, identifier: response.notification.request.identifier)` 取出 `threadId`，切回主队列调用 `self.onOpenTask?(threadId)`。
     - 务必调用 `completionHandler()`。
3. **面板唤起与聚焦（`TaskPulseApp.swift`）**：
   - 在 `AppDelegate.applicationDidFinishLaunching` 中绑定 `notifier.onOpenTask = { [weak self] threadId in self?.openTask(threadId) }`。
   - 新增 `private func openTask(_ threadId: String)`：
     - 先调用 `show()` 打开面板（若面板已打开则通过 `present()` 或前置确保可见）。
     - 检查 `let tasks = (PanelPreview.liveDemo?.snapshot ?? monitor.snapshot)?.tasks ?? []`：
       - 若存在 `tasks.contains(where: { $0.threadId == threadId })`，则设置：
         - `monitor.panelInteraction.confirming = nil`
         - `monitor.panelInteraction.consoleID = nil`
         - `monitor.panelInteraction.selected = threadId`
         - `monitor.panelInteraction.expanded = threadId`
       - 若该任务已结束（例如点击「本轮结束」或「异常中断」通知时任务已离开活动列表），不设置无效的 `expanded`，面板直接停留在总览视图展示最新列表和异常中断区。
4. **检查（`NotificationChecks.swift`）**：
   - 保留现有全部 48 项检查，新增至少 8 项检查覆盖：`userInfo` 优先提取、`userInfo` 缺失/空白时回退解析 `identifier`、四种 `NotificationKind`（`waiting`/`orphan`/`completed`/`interrupted`）均能还原、含斜杠与点号的 `threadId`（如 `agy-desktop/a.b.c`）无损还原、未知前缀/无点号/空后缀返回 `nil`、`PulseNotification.identifier` 往返解析一致。

## 不做

- 不在通知上添加内联操作按钮（如直接从通知批准或结束进程，仍需回到面板或原终端确认以守住安全规则）。
- 不修改局域网协议或手机端。

## 进展

- 2026-12-01　立项，纳入 Wave 2 并发执行。
- 2026-12-01　完成 `NotificationRules.threadIdKey` / `targetThreadId(userInfo:identifier:)`、`WaitingNotifier` 写入 `userInfo` + 启动期绑定 `delegate` + `didReceive` 回调、`AppDelegate.openTask(_:)` 唤起面板与聚焦展开、以及 `NotificationChecks.swift` 新增 8 项点击目标解析检查（共 56 项检查在沙箱内全部通过，`TaskPulseCore` 与 `TaskPulse` 全目标 `swiftc -warnings-as-errors` 零警告通过）。
