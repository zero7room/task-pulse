# 010 详情区补齐最近记录时间、会话标识与无障碍标签

状态：已放行

**目标**　补齐 005 面板信息层级设计中明确标注「待新增」的详情字段 `lastEvent`（最近一条记录距今多久，经 `durationText` 格式化），在详情卡片增加会话标识（可一键复制），并补齐详情区与只读终端入口微按钮的中文无障碍标签。

**完成信号**　`TaskPulseCore/PanelModel.swift` 的 `PanelRow` 新增 `lastEventText: String?`（不满 1 分钟写「刚刚有新记录」，满 1 分钟写「`durationText(minutes:)`前有新记录」，`observesActivity == false` 或时间异常时正确处理）；`TaskDetailView` 的 `metadataCard` 展示「最近」（实时随时钟刷新）与「会话」（短会话 ID + 复制完整 ID 按钮）；`MicroIconButton`、`StepperButton` 与「更早 N 条」按钮均带中文 `.accessibilityLabel`；新增 `Sources/taskpulse-check/DetailChecks.swift` 覆盖全部格式与边界情况；`make check`、`make lint` 通过。

**起步计划**　先在 `TaskPulseCore/PanelModel.swift` 新增 `PanelRow.lastEventText` 及静态格式化函数 `PanelRow.recencyText(since:now:observesActivity:)`；再更新 `Sources/TaskPulse/UI/TaskRowView.swift` 中的 `TaskDetailView` 和微按钮无障碍标签；最后新增 `Sources/taskpulse-check/DetailChecks.swift` 并在 `main.swift` 注册。

## 改动范围（touches）

- `Sources/TaskPulseCore/PanelModel.swift`
- `Sources/TaskPulse/UI/TaskRowView.swift`
- `Sources/taskpulse-check/DetailChecks.swift`（新增）
- `Sources/taskpulse-check/main.swift`（末尾追加注册调用）
- `docs/todo/010_detail_actions_and_recency/design.md`

## 设计要点

1. **Core 最近记录文案（`PanelModel.swift`）**：
   - 新增 `PanelRow.recencyText(since lastEventAt: TimeInterval, now: TimeInterval, observesActivity: Bool) -> String?`：
     - `guard observesActivity, lastEventAt > 0 else { return nil }`
     - `let elapsed = max(0, now - lastEventAt)`
     - `let minutes = Int(elapsed / 60)`
     - `minutes < 1` 返回 `"刚刚有新记录"`；否则返回 `"\(durationText(minutes: minutes))前有新记录"`（如「3 分钟前有新记录」「1 小时前有新记录」「1 小时 5 分钟前有新记录」）。
   - `PanelRow` 新增属性 `public let lastEvent: String?`，在 `init(_ task: TaskRow, now: TimeInterval)` 中由 `Self.recencyText(...)` 计算，保持值语义与 `Equatable` 稳定。
   - 同时保留静态方法 `PanelRow.recencyText(...)` 供 `TaskDetailView` 内部 `Ticking` 时钟实时刷新而不重建整个 `PanelModel`。
2. **详情卡片与无障碍标签（`TaskRowView.swift`）**：
   - 在 `TaskDetailView.metadataCard` 中新增：
     - 「最近」行：当 `row.observesActivity` 时通过 `Ticking`（沿用现有 `panelNow` / `panelLive` 环境）实时展示 `PanelRow.recencyText(since: row.lastEventAt, now: now, observesActivity: row.observesActivity)`。
     - 「会话」行：展示截短的 `row.threadId`（等宽字体，完整 ID 可选中），右侧提供 `MicroIconButton` 一键复制完整 `row.threadId`（带「已复制」状态反馈）。
   - 为 `MicroIconButton`、`StepperButton`、`RecentSteps` 的「更早 N 条 / 回到最新」与「打开只读终端查看原始输出」按钮补齐 `.accessibilityLabel(Text(verbatim: ...))`。
3. **检查（`DetailChecks.swift`）**：
   - 覆盖：`0` 秒 / `59` 秒为「刚刚有新记录」；`60` 秒为「1 分钟前有新记录」；`3600` 秒为「1 小时前有新记录」；`3900` 秒为「1 小时 5 分钟前有新记录」；未来时间戳（`lastEventAt > now`）钳位为「刚刚有新记录」；`observesActivity == false` 或 `lastEventAt <= 0` 返回 `nil`；`PanelRow` 字段填充与 `PanelModel` 透传一致。

## 不做

- 不修改 `--snapshot` 的 JSON 契约，不修改局域网协议。
- 不改变任务列表行的布局和高度。

## 进展

- 2026-12-01　立项，纳入 Wave 1 并发执行。
- 2026-12-01　完成实现：`PanelRow` 新增 `lastEvent`、`recencyText(since:now:observesActivity:)` 与 `shortSessionID(_:)`；`TaskDetailView.metadataCard` 补齐基于 `Ticking` 的「最近」行与可一键复制完整 ID 的「会话」行（切换任务重置复制状态）；`MicroIconButton`、`StepperButton` 及 `RecentSteps` 按钮补齐中文 `.accessibilityLabel`；新增 `DetailChecks.swift`（13 项检查）并在 `main.swift` 注册。待主控合并后统一执行 `make check` / `make lint`。
