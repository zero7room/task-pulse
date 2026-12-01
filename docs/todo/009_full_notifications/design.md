# 009 完整四类系统通知：本轮结束与异常中断

状态：已放行

**目标**　补齐 006 与长期目标中规划的其余两类系统通知——「本轮结束」与「异常中断」，使 TaskPulse 具备完整的四类通知能力（等你确认、可能被遗忘、本轮结束、异常中断），每类均默认开启、可单独关闭、边沿触发去重且启动时不补发历史事件。

**完成信号**　`TaskPulseCore/Notifications.swift` 支持 `waiting`、`orphan`、`completed`、`interrupted` 四类通知规则及对应 `UserDefaults` 开关键；任务正常结束（上一轮在运行、本轮离开运行列表且未进入异常中断区）触发「本轮结束」通知；任务新进入 `interrupted` 列表触发「异常中断」通知；已异常中断的任务不会同时误发「本轮结束」；`WaitingNotifier` 与 `NotificationFooter` 接入全部四类通知与独立开关（均带中文无障碍标签）；`NotificationChecks.swift` 覆盖全部新增规则、去重、基线与开关行为；`make check`、`make lint` 通过。

**起步计划**　先扩展 `TaskPulseCore/Notifications.swift`（新增 `.completed`、`.interrupted`、状态跟踪与两条纯函数规则），再更新 `WaitingNotifier.swift` 与 `NotificationFooter.swift`，最后在 `NotificationChecks.swift` 补充完整检查。

## 改动范围（touches）

- `Sources/TaskPulseCore/Notifications.swift`
- `Sources/TaskPulse/WaitingNotifier.swift`
- `Sources/TaskPulse/NotificationFooter.swift`
- `Sources/taskpulse-check/NotificationChecks.swift`
- `docs/todo/009_full_notifications/design.md`

## 设计要点

1. **Core 规则（`Notifications.swift`）**：
   - `NotificationKind` 新增 `.completed` 与 `.interrupted`。
   - `NotificationRules` 新增开关键：`completedKey = "notifyCompleted"`、`interruptedKey = "notifyInterrupted"`（未设置时默认开启，沿用 `NotificationRules.enabled(_:)`）。
   - **本轮结束（`NotificationRules.completed`）**：
     - 签名：`completed(previous: NotificationState, tasks: [NotificationInput], interruptedThreadIds: Set<String>, enabled: Bool) -> (notifications: [PulseNotification], state: NotificationState)`
     - 需要在 `NotificationState` 中按线程记住上一轮活跃的 `(threadId -> (turnId / title))`（不破坏原有 `baselined`、`count`、`active` 语义及已有检查！注意检查 `NotificationChecks.swift` 对 `state.count` 的断言，确保已有 `waiting`/`orphan` 单独调用时的 `state.count` 断言不受影响）。
     - 首轮只建立基线（不发通知）。后续轮次中：若某线程在上一轮处于活跃列表，本轮不再活跃、且不在 `interruptedThreadIds` 中，则发 1 条通知：标题「本轮结束」，正文「「任务标题」已完成本轮」。
     - 若同一线程在同一状态里切换了 `turnId`（可选：如果 `NotificationInput` 带可选 `turnId: String? = nil`，默认 `nil` 兼容旧构造，且 `init(_ row: TaskRow)` 填入 `row.turnId`），当非空 `turnId` 变化且原轮未中断时也可判定上一轮结束；最关键的是从活跃列表正常消失且未中断必须触发，且同一结束事件只触发一次。
     - 开关关闭期间仍照常推进状态，重新打开后不补发历史结束。
   - **异常中断（`NotificationRules.interrupted`）**：
     - 签名：`interrupted(previous: NotificationState, rows: [InterruptedRow], enabled: Bool) -> (notifications: [PulseNotification], state: NotificationState)`
     - 复用 `state.rising(.interrupted, current: ...)`，key 为 `"\(row.threadId)\u{1F}\(row.turnId)"`（同线程新轮次再次中断能再次通知，持续停留在 10 分钟中断区不重复通知）。
     - 首轮只建立基线（启动时已在中断区的任务不补发）。新进入中断区时发 1 条通知：标题「异常中断」，正文「「任务标题」：\(row.reason)」。
2. **发送层与界面（`WaitingNotifier.swift` & `NotificationFooter.swift`）**：
   - `WaitingNotifier` 新增 `completedEnabled`、`interruptedEnabled`（读写 `UserDefaults`），在 `update(_:)` 中按 `waiting` -> `orphan` -> `completed` -> `interrupted` 顺序依次求值（基于 `snapshot.mainSessions`）。
   - 注意：当 `snapshot` 中 `sessionsReadable` / `claudeReadable` / `agyReadable` 对应来源暂时不可读时，避免因读取失败导致假性「本轮结束」（可传入 `allReadable` 或在来源不可读时暂停判定消失，或仅在 `snapshot.count != nil` 时判定 `completed` 消失，同时不丢弃旧活跃基线，避免抖动误报！）。
   - `NotificationFooter` 采用紧凑清晰的 2×2 网格或紧凑开关组展示四个开关：「等你确认」「可能被遗忘」「本轮结束」「异常中断」，避免底部过高，每个开关提供明确的中文 `.accessibilityLabel`。

## 不做

- 不做点击通知跳转（留给后续单 013）。
- 不推送通知到手机或手表。
- 不在 `--snapshot` 或 `taskpulse-check` 中调用 `UNUserNotificationCenter`。

## 进展

- 2026-12-01　立项，纳入 Wave 1 并发执行。
- 2026-12-01　完成 009 实现：Core 扩展 `NotificationKind`（新增 `.completed` / `.interrupted`）、`NotificationInput.turnId`、`NotificationState` 活跃任务跟踪（兼容原有 `count`/`active` 断言并保持内存有界）与 `NotificationRules.completed` / `NotificationRules.interrupted`（含 `notifyCompleted` / `notifyInterrupted` 键、源不可读防误报、异常中断排重与 `turnId` 切换判定）；`WaitingNotifier` 接入四类开关并按 `waiting` → `orphan` → `completed` → `interrupted` 顺序求值；`NotificationFooter` 更新为 2×2 紧凑四开关布局并补齐中文无障碍标签；`NotificationChecks.swift` 保留全部已有检查并新增 18 项检查（10 项本轮结束 + 8 项异常中断及四类联跑）。待主控合并队列统一执行 `make check` 与 `make lint` 验收。
