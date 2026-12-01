# 014 文档对齐、README 行为校验与终检收口

状态：已放行

**目标**　将 008–013 新增的全部用户可见行为同步写入 `README.md` 与相关设计文档，在 `ReadmeChecks.swift` 增加对应自动化校验，更新 005 中已落地的 `lastEvent` 状态，并对全局交互控件的无障碍标签做最后一次查漏补缺，确保长期目标 C1–C7 全部有硬证据收口。

**完成信号**　`README.md` 准确描述：三列面板搜索（`/` / `⌘F`）与「仅看需关注」筛选、详情区最近记录时间与会话标识复制、只读终端按类型筛选与关键字搜索、Antigravity 10 分钟异常中断检测、完整四类系统通知（等你确认 / 可能被遗忘 / 本轮结束 / 异常中断）与点击通知直达任务，且继续严格遵守 `ReadmeChecks` 既有全部断言（不含禁用词）；`docs/todo/005_panel_hierarchy/design.md` 中 `lastEvent` 行更新为已实现状态；`Sources/taskpulse-check/ReadmeChecks.swift` 新增覆盖上述用户可见行为的检查；`make check`、`make lint` 全部通过且检查总数高于基线。

**起步计划**　先同步更新 `README.md` 与 `docs/todo/005_panel_hierarchy/design.md`；再在 `Sources/taskpulse-check/ReadmeChecks.swift` 追加新行为断言；同时抽检近期触及视图的无障碍标签完整性并记录进展。

## 改动范围（touches）

- `README.md`
- `docs/todo/005_panel_hierarchy/design.md`
- `Sources/taskpulse-check/ReadmeChecks.swift`
- `docs/todo/014_docs_sync_and_final_audit/design.md`

## 设计要点

1. **`README.md` 同步（保留所有既有检查关键词，严禁出现「费用」「限额」）**：
   - **任务面板和本机性能**：补充说明面板列表支持实时搜索（按 `/` 或 `⌘F` 聚焦搜索框，按标题、目录、活动、来源、代理或原因过滤）与「仅看需关注」一键筛选，按 `Esc` 逐层返回（终端 → 确认 → 详情 → 清空筛选 → 收起面板）；筛选不影响菜单栏和顶部总计数。补充说明详情卡片展示最近记录距今多久（「刚刚有新记录」或经 `durationText` 格式化的「N 分钟前有新记录」）与可一键复制的会话标识。
   - **会话的只读终端**：补充说明会话记录视图支持按消息类型（输入、回复、工具、输出、状态）筛选与关键字搜索，仅过滤内存中的最近 100 条记录，不产生额外磁盘读取，复制按钮复制当前可见记录。
   - **计数口径 › Antigravity**：补充说明宿主进程意外退出但数据库仍为活动状态的主会话同样进入「异常中断」区，保留 10 分钟，宿主重新持锁或对话回到空闲后立即移出。
   - **系统通知（保留 `## 「等你确认」通知` 标题及全部既有断言词句）**：保留原有「等你确认」说明与关键词，同时完整补充其余三类通知（可能被遗忘、本轮结束、异常中断）的触发口径、面板底部四项独立开关（均默认开启）以及点击系统通知横幅直接唤醒面板并定位到对应任务的行为。
2. **`docs/todo/005_panel_hierarchy/design.md`**：
   - 将展开区字段表中 `lastEvent` 的现状列从「待新增：文字经过 `durationText`」更新为「现有：`PanelRow.lastEvent`，详情卡片实时刷新，文字经过 `durationText`」，并在「进展」追加一行说明由 010 完成。
3. **`Sources/taskpulse-check/ReadmeChecks.swift`**：
   - 保留所有既有检查，新增至少 4 项检查验证 `README.md` 已同步记录：
     - 面板实时搜索（`/`、`⌘F`）与「仅看需关注」筛选及详情「最近记录 / 会话标识」；
     - 只读终端按类型筛选与关键字搜索；
     - Antigravity 异常中断 10 分钟规则；
     - 四类系统通知（等你确认、可能被遗忘、本轮结束、异常中断）与点击通知打开面板定位任务。

## 不做

- 不修改任何业务采集逻辑、安全规则、局域网协议或 iOS/watchOS 端代码。
- 不删除或放宽 `ReadmeChecks` 或 `DesignDocChecks` 的任何既有断言。

## 进展

- 2026-12-01　立项，作为 Wave 3 收口需求，完成后满足长期目标 C7。
- 2026-12-01　完成 014 文档对齐与终检收口：同步 `README.md`（面板实时搜索 `/` / `⌘F`、「仅看需关注」筛选、逐层 `Esc`、详情「最近」时间与「会话」标识复制；只读终端按类型筛选与关键字搜索；Antigravity 宿主退出 10 分钟异常中断规则；完整四类系统通知、独立开关与点击通知直达任务，保留全部既有关键词且不含禁用词）；更新 `docs/todo/005_panel_hierarchy/design.md` 的 `lastEvent` 行现状与进展；在 `Sources/taskpulse-check/ReadmeChecks.swift` 保留全部 10 项既有检查并新增 5 项行为断言；抽检 `NotificationFooter`、`PanelView`、`TaskRowView`、`SessionConsoleView` 交互控件均已具备完整中文 `.accessibilityLabel`；沙箱内 `swiftc -warnings-as-errors` 实跑 `ReadmeChecks` + `DesignDocChecks` 共 22 项全部 PASS（0 FAIL，零警告）。
