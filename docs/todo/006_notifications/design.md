# 006 「等你确认」通知

**目标**　任务从运行变为「等你确认」时发一条系统通知，让用户不必盯着菜单栏也能及时回去批准或回答。同一次等待只通知一次，启动时已在等待的任务不通知，面板底部有开关，默认开启。本单只做「等你确认」一类；本轮结束、异常中断、孤岛三类通知留给后续单，复用本单的去重状态。

**完成信号**　打包运行的 TaskPulse.app 中，一项任务进入等待时收到 1 条中文通知，正文含任务标题；持续等待不重复通知，处理后再次进入等待再通知 1 次；关闭开关后不再通知。判定全部由 `TaskPulseCore` 的纯函数给出，`taskpulse-check` 的 `NotificationChecks.swift` 覆盖上述行为和去重状态的清理；`--snapshot` 与检查程序不调用 `UNUserNotificationCenter`；`make check`、`make lint` 通过。

**起步计划**　先在 Core 新增 `NotificationState`（按通知种类记录上一轮条件成立的线程）和 `NotificationRules.waiting`，写检查；再在 TaskPulse 新增发送层 `WaitingNotifier`，在每次发布快照时调用；最后在面板底部加开关，更新 README。

## 用户路径

1. 用户在终端或客户端里开着若干任务，TaskPulse 在菜单栏运行。
2. 某项任务开始等命令审批或回答提问 → 采集轮次（2 秒）发现 `waiting` 由假变真 → 发通知「等你确认」/「「标题」需要你确认后才能继续」。
3. 第一次要发通知时，系统弹出授权请求；拒绝后不再发，面板底部改写「系统设置里已关闭 TaskPulse 的通知」。
4. 用户在面板底部关闭「任务等你确认时发通知」开关后，不再收到通知。

## 方案

比较了两种去重方式：

- A. 记住「已通知过的线程」，直到线程消失才清除。实现简单，但同一线程第二次进入等待时不会再通知，与验收要求不符。
- B. 记住「上一轮条件成立的线程」，只在由不成立变为成立的那一轮通知（边沿触发）。选用 B：重复进入等待能再次通知，状态只含本轮成立的线程，天然不超过本轮任务数。

数据结构与接口（`Sources/TaskPulseCore/Notifications.swift`）：

| 名称 | 说明 |
| --- | --- |
| `NotificationKind` | 通知种类，本单只有 `waiting`；后续三类加在这里 |
| `NotificationInput` | 一项任务的 `threadId`、`waiting`、`title`，可由 `TaskRow` 构造 |
| `PulseNotification` | 要发的通知：种类、线程、标题、正文；`identifier` 为「种类.线程」，重复时替换通知中心里的旧条目 |
| `NotificationState` | `baselined`（是否已过第一轮）和按种类分桶的线程集合；`rising(_:current:)` 返回本轮新成立的线程并丢弃消失的线程 |
| `NotificationRules.waiting(previous:tasks:enabled:)` | 一轮判定，返回通知列表和新状态 |
| `NotificationRules.enabled(_:)` | 由 UserDefaults 原值得出开关，非布尔值和缺省都算开启 |
| `NotificationRules.canDeliver(bundleIdentifier:)` | bundle 标识为空或全空白时为假 |

开关关闭时状态照常推进：重新打开开关后，关闭期间已在等待的任务不会补发。

发送层（`Sources/TaskPulse/WaitingNotifier.swift`）只由 `AppDelegate` 创建，`--snapshot` 和检查程序都不会构造它；检查程序也不链接 TaskPulse 目标和 UserNotifications。没有 bundle 标识时不触碰 `UNUserNotificationCenter`；第一次有通知要发时才请求授权，授权期间产生的通知排队，授权后一并发出，被拒绝则丢弃。

## 界面状态

| 状态 | 显示 |
| --- | --- |
| 打包运行、已授权或未询问 | 底部一行「任务等你确认时发通知」加开关 |
| 授权被拒绝 | 同一行改写「系统设置里已关闭 TaskPulse 的通知」，开关保留 |
| 未打包（无 bundle 标识）、预览渲染 | 不显示这一行 |
| 长标题 | 标题沿用 Core 已截短的 40 个字符；空白标题写「未命名任务」 |
| 大量任务同时进入等待 | 每项各发 1 条，标识互不相同，系统通知中心负责合并显示 |

## 不做

- 本轮结束、异常中断、孤岛三类通知。
- 通知上的操作按钮、点击通知打开面板。
- 推送到手机。

## 进展

- 2026-11-26　新增 Core 通知判定与去重状态、发送层 WaitingNotifier、面板底部开关和 README「「等你确认」通知」一节；新增 14 项检查（NotificationChecks.swift 13 项、README 1 项）；make check 306 项通过，make lint 通过。
- 2026-11-26　新增「可能被遗忘」通知：Core 增加 NotificationKind.orphan、notifyOrphan 开关键（未设置时为开启）和纯函数 NotificationRules.orphan，按（任务, 原因）的上升沿判定，原因里的时长变化不算新原因；去重状态改为按种类分别记录首轮基线；WaitingNotifier 每轮先执行 waiting 规则，再执行 orphan 规则；面板底部增加「可能被遗忘时通知」开关。新增 18 项检查（均在 NotificationChecks.swift）；在 0407d01 基线上 make check 324 项通过；重放到 cfc41ad 后 make lint 通过，make check 卡在 kit-check 的钥匙串写入，未跑到主检查。
