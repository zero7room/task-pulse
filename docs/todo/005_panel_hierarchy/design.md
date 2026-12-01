# 005 面板信息层级

**目标**　打开面板后，先看到需要自己处理的任务，再看到可能被遗忘的任务，最后才是正常运行的任务；行内只放判断「要不要现在管它」所需的字段，其余内容放进展开区。展开区新增「最近步骤」，让用户不切回终端也能知道这一轮最近做了什么。本文档是面板信息层级的唯一设计依据：后续的 Core 展示模型检查（标准 4）和步骤时间线（标准 5、6）都以它为准。

**完成信号**　面板里同时有等审批、被标为可能被遗忘和正常运行的任务时，三组按「等你确认 → 可能被遗忘 → 运行中」从上到下排列，组内顺序符合下文的排序键，且不随采集轮次跳动；展开任意一行，能看到这一轮最多 20 条带时间的最近步骤，每条一行，不含完整输出；分组、排序和步骤摘要都由 `TaskPulseCore` 的展示模型给出，`TaskRowView` 只负责渲染；`taskpulse-check` 覆盖分组判定、组内排序、步骤上限、截短与不显示字段，`make check`、`make lint` 通过。

**起步计划**　先写本文档，核实引用的 Core 名称，并逐项标出现有或待新增（本单）。再在 Core 中新增展示模型，把分组、组内排序、行内与展开区字段从 `Collector.swift` 和 `TaskRowView.swift` 移进 Core，并补齐检查（标准 4）。最后分别为 Codex 和 Claude 在现有增量读取器里收集最近步骤（标准 5、6），复用同一次读取，不增加读取的字节数；读取字节数用 `PerfChecks.swift` 里已有的计数方式断言。

## 现状

- 排序在 `TaskPulse/Collector.swift` 合并 Codex 与 Claude 两个列表时完成：`waiting` 为真的排在前面，其余按 `startedAt`、`threadId` 升序。`TaskSummary.collect` 与 `ClaudeSummary.collect` 各自也按同样的规则排序。
- 「可能被遗忘」目前只影响状态灯（`TaskRowView.swift` 的 `RowPhase.orphan`）和行内提示，不影响位置。被遗忘的任务可能排在一串正常任务中间。
- 「异常中断」区（`InterruptedRow`，进程已退出、未正常结束）单独显示在任务列表下方，不计入数量，10 分钟后移出。它不属于本文的三组，位置和规则都不变。
- 展开区目前有：可能被遗忘的全部原因、活动、目录、进程、审批状态无法读取的提示，以及操作按钮。没有步骤历史。

## 分组与顺序

每个 `TaskRow` 只属于一组，按下表从上到下判定，命中第一条即停止。分组只决定位置，不改变数量统计：三组都计入面板顶部的任务数量。

| 顺序 | 分组 | 判定依据 | 组内排序键 |
| --- | --- | --- | --- |
| 1 | 等你确认 | `TaskRow.waiting == true`。来源：Codex 为 `Turn.waitingForInput`（`request_user_input` 工具调用），或守护进程托管时 `DaemonStatus.approvals`、`DaemonStatus.userInput` 含该线程；Claude 为会话记录 `status == "waiting"`（`ClaudeSessionRecord.status`，原因见 `waitingFor`）。同时带 `orphanReasons` 的任务（例如「等你确认已 N 分钟」）仍留在本组，原因照常显示。 | `lastEventAt` 升序（等得最久的在上；审批不写记录，最近一条记录就是发起等待的那条），再按 `startedAt` 升序，最后按 `threadId` 升序 |
| 2 | 可能被遗忘 | 不在等待，且 `TaskRow.orphanReasons` 非空。原因由 `TaskManagement.orphanReasons` 给出（004 的孤岛判据）：本轮已由别的进程接手（`takenOver`）、启动方已退出（`HostFacts.parentPID == 1`）、自托管终端没有控制终端（`HostFacts.hasTerminal == false`）、守护进程线程没有终端（`HostFacts.terminalAttached == false`），以及不在等待时距最近一条记录满 `TaskManagement.quietLimit`（30 分钟）。进程已退出的中断记录（`InterruptedRow`）不进入本组，仍在「异常中断」区。 | `lastEventAt` 升序（最久没有新记录的在上），再按 `startedAt` 升序，最后按 `threadId` 升序 |
| 3 | 运行中 | 其余任务：不在等待，`orphanReasons` 为空。包括满 2 分钟没有新记录、但不足 30 分钟的任务，它们在行内显示「N 分钟无新记录」，不单独成组 | `startedAt` 升序（与现有顺序一致），再按 `threadId` 升序 |

说明：

- 排序键只用记录里的时间（`lastEventAt`、`startedAt`）和 `threadId`，不使用采集时刻。同一份输入在任意时刻排出的顺序相同，面板不会每 2 秒跳动一次。
- Codex 与 Claude 的任务不分开排，合并后统一按上表分组。
- 阈值沿用 004 的 10 分钟（`TaskManagement.waitingLimit`）、30 分钟（`TaskManagement.quietLimit`）和行内「无新记录」的 2 分钟，本文不改动。
- 组标题：组里有任务时才显示，文字为「等你确认 N」「可能被遗忘 N」「运行中 N」。只有「运行中」一组时不显示组标题，与现在的样子一致。
- 现有（标准 4）：`TaskPulseCore/PanelModel.swift` 的分组枚举 `PanelGroup`（`waiting`、`forgotten`、`running`）、组内排序 `PanelGroup.precedes` 和 `PanelModel`（分组、排序、组标题）。`PanelView.swift` 按 `PanelModel.sections` 渲染，键盘选择也按这个顺序；`TaskRowView.swift` 不再有 `RowPhase`，状态灯颜色按 `PanelGroup` 映射。`Collector.swift`、`TaskSummary.collect`、`ClaudeSummary.collect` 仍保留原有排序（不影响面板，面板会重新排），留待后续单改为复用。

## 行内字段

行内字段始终可见，只回答三个问题：这是哪项任务、现在在做什么、需不需要我管。

| 字段名 | 中文含义 | Codex 来源 | Claude 来源 | 现状 |
| --- | --- | --- | --- | --- |
| `agent` | 代理（Codex 或 Claude，用文字图标区分） | 固定为 `codex` | 固定为 `claude` | 现有：`TaskRow.agent` |
| `title` | 任务标题，单行，截短到 40 字符 | 线程名称（`titles`），否则本轮第一条用户消息 `Turn.userTitle`、`messageFallback`，否则「目录 · id 前 8 位」 | 自定义标题 `custom-title`，否则用户命名的 `record.name`，否则 `ai-title`，否则本轮提示词首行 `ClaudeTurn.promptTitle`，否则「目录 · id 前 8 位」 | 现有：`TaskRow.title` |
| `elapsed` | 本轮已用时，时钟格式 `m:ss` 或 `h:mm:ss` | 本轮 `task_started` 的 `started_at`（`Turn.startedAt`） | 开启本轮的用户记录时间（`ClaudeTurn.startedAt`），没有记录时用 `statusUpdatedAt` | 现有：`TaskRow.startedAt`，由 `elapsedText` 格式化 |
| `source` | 托管方式（客户端、终端、exec 等） | `LockOwner.hosting` 的 `Hosting.source` | `ClaudeSessionRecord.surface` | 现有：`TaskRow.source`，行内去掉重复的代理名 |
| `directory` | 工作目录的最后一级 | 线程元数据 `ThreadMetadata.cwd` | 会话记录 `ClaudeSessionRecord.cwd` | 现有：`PanelRow.directory` |
| `activity` | 当前活动，单行，命令截短到 60 字符 | `Turn.activity`：最后一个未结束的工具调用（`ToolCall.command`、`ToolCall.label`），否则过程说明 `commentary` | 最后一个未结束的工具（`ClaudeTool.activity`），否则过程说明 `commentary`；等待时取 `waitingFor` | 现有：`TaskRow.activity` |
| `contextUsage` | 当前窗口用量，可用时显示百分比进度条 | rollout 最近的 `token_count` 数值和窗口容量 | 官方状态栏报告的百分比，会话记录可补充输入 token 数 | 现有，详情显示可用的原始用量 |
| `quiet` | 「N 分钟无新记录」，不在等待且距最近一条记录满 2 分钟时显示 | `now - Turn.lastEventAt` | `now - ClaudeTurn.lastEventAt` | 现有：`PanelRow.quiet`（按 `now - lastEventAt` 计算，经 `durationText`）；`PanelRow.activity` 去掉采集时拼在 `TaskRow.activity` 末尾的同一提示 |
| `group` | 所属分组，决定位置和状态灯 | 见「分组与顺序」 | 见「分组与顺序」 | 现有：`PanelRow.group`（`PanelGroup`），已取代界面里的 `RowPhase` 判定 |
| `waitingHint` | 等你确认时的去处提示：「回到客户端回应后继续」或「回到终端窗口确认后继续」 | `TaskRow.hosting` | `TaskRow.hosting`（由 `surface` 给出） | 现有：`PanelRow.waitingHint` |
| `forgottenHint` | 可能被遗忘的第一条原因，另有几条时写「另有 N 条」 | `TaskRow.orphanReasons` | `TaskRow.orphanReasons` | 现有：`PanelRow.forgottenHint`（行内不再加「可能被遗忘 · 」前缀，由图标和组标题表明） |

## 展开区字段

点开一行后显示。展开区只追加信息，不重复行内已经完整显示的内容。

| 字段名 | 中文含义 | Codex 来源 | Claude 来源 | 现状 |
| --- | --- | --- | --- | --- |
| `orphanReasons` | 可能被遗忘的全部原因，证据最强的在前 | `TaskManagement.orphanReasons` | `TaskManagement.orphanReasons` | 现有 |
| `activity` | 当前活动全文，最多 3 行 | 同行内 | 同行内 | 现有 |
| `cwd` | 完整工作目录，家目录写成 `~` | `ThreadMetadata.cwd` | `ClaudeSessionRecord.cwd` | 现有 |
| `process` | 托管进程「PID · 托管方式」 | 持锁进程 `LockOwner.pid` | 会话记录 `ClaudeSessionRecord.pid` | 现有：`TaskRow.pid`；不知道进程时不显示 |
| `approvalReadable` | 「此任务的命令审批状态无法读取」提示 | 守护进程已连接或为 `codex exec` 时可读 | 始终可读 | 现有：`TaskRow.approvalReadable` |
| `lastEvent` | 最近一条记录距今多久，例如「3 分钟前有新记录」 | `Turn.lastEventAt` | `ClaudeTurn.lastEventAt` | 现有：`PanelRow.lastEvent`，详情卡片实时刷新，文字经过 `durationText` |
| `recentSteps` | 本轮活动，默认展示最近六条，可切到同轮更早的记录 | rollout 记录 | transcript 记录 | 现有，随采集快照刷新 |
| `controls` | 可用操作：打开、中断、结束（结束需二次确认） | `TaskManagement.controls` | `TaskManagement.controls` | 现有：`TaskRow.controls`，规则与 004 相同 |

## 最近步骤

展开区单列「最近步骤」，按时间先后排列，最新的在最下面。

**范围**　只收当前这一轮的步骤；新的一轮开始时清空。最多保留 20 条（N ≤ 20），超出时丢弃最早的。冷启动时读取器本来就从本轮开始处重放（Codex 从最后一个 `task_started` 开始，Claude 从最后一个带 `turnPosition` 的用户记录开始），步骤随这次重放一并收集，不另外读文件。Claude 的子代理记录（`isSidechain`）不计入，与现有规则一致。

**每条的内容**　一行：时间 + 类型 + 摘要。时间取该条记录自己的时间戳，显示为本地时刻 `HH:mm:ss`；记录没有时间戳时用文件修改时间，与现有 `lastEventAt` 的口径相同。

| 类型 | 摘要 | Codex 来源 | Claude 来源 | 现状 |
| --- | --- | --- | --- | --- |
| 工具调用 | 工具的中文名称，例如「启动子代理」「等待工具输出」 | `function_call`、`custom_tool_call` 的 `name`，名称映射沿用 `ToolCall.label` | assistant 消息里的 `tool_use` 块，映射沿用 `ClaudeTool` | 映射现有；保留历史待新增 |
| 命令 | 命令首行，截短到 60 字符 | `ToolCall.command`（已截短到 60，heredoc 只保留到 `<<` 标记） | `Bash`、`PowerShell` 的 `input.command`，同样经 `ToolCall` 处理 | 截短规则现有；保留历史待新增 |
| 修改的文件 | 相对工作目录的路径，截短到 60 字符，一次修改多个文件时写「等 N 个文件」 | `apply_patch` 输入里的 `*** Add File:`、`*** Update File:`、`*** Delete File:` 行，只读路径 | `Edit`、`MultiEdit`、`Write`、`NotebookEdit` 的 `file_path`、`notebook_path` | Claude 的路径字段现有；Codex 的路径解析待新增 |
| 过程说明 | 第一句，截短到 60 字符 | `phase == "commentary"` 的助手消息，经 `commentarySentence` | assistant 消息的文本块，经 `commentarySentence` | 现有（只保留最后一条）；保留历史待新增 |
| 结果摘要 | 成功或失败，加输出第一个非空行，截短到 80 字符；读不到时只写「已完成」 | `function_call_output`、`custom_tool_call_output`，按 `call_id` 对应到调用；目前只解出 `call_id` | user 消息里的 `tool_result` 块，按 `tool_use_id` 对应；`is_error` 为真时写失败 | 待新增 |

**不显示的字段**　步骤只显示上表的短摘要，以下内容一律不读进步骤、不显示：

- 工具的完整输出；结果摘要只取第一个非空行，超出部分丢弃，不保留原文。
- 补丁正文和文件内容：`apply_patch` 除文件路径外的内容，`Write` 的 `content`，`Edit` 的 `old_string`、`new_string`。
- 大字段和敏感字段：推理内容（`reasoning`、`encrypted_content`）、图片和附件数据、`attachment`、`file-history`、`api-request` 等记录（Claude 读取器已按前缀跳过），以及工具输入里命令、路径、说明以外的参数。
- 超出截短长度的命令和说明；截短处写「…」。

**存放**　步骤只放在内存里，跟随读取器的状态，进程退出即消失：

- 不落盘，不写入 `actions.log`，也不写入 Codex 和 Claude 的任何文件。
- 不推送到手机和手表，`Apple/TaskPulseKit` 的协议不变。Codex 步骤还可在本地 `--snapshot` 中查看，Claude 步骤由本机面板渲染。
- 任务从面板消失后（结束、中断、进程退出且移出异常中断区），它的步骤随之丢弃。

## 不显示的内容

- 不估算进度，不估算剩余时间，不显示完成百分比。
- 上下文进度条显示窗口占用。费用和限额继续由 CodexBar 这类工具提供。
- 所有用文字表达的时长（「N 分钟无新记录」「等你确认已 N 分钟」「N 分钟前有新记录」）都经过 `durationText(minutes:)`：不足 60 分钟写「N 分钟」，满 60 分钟写「X 小时 Y 分钟」，Y 为 0 时只写「X 小时」，分钟数由调用方向下取整。行首计时沿用 `elapsedText` 的时钟格式，步骤时间是本地时刻，都不是文字时长。

## 进展

- 2026-11-25　立项，写成本设计文档：分组与顺序、行内与展开区字段表、最近步骤、不显示的内容。只改文档，不改代码，新增 0 项检查，make check 273 项通过。
- 2026-11-26　新增 `TaskPulseCore/PanelModel.swift`（`PanelGroup`、分组与组内稳定排序、组标题、行内字段 `directory`、`quiet`、`waitingHint`、`forgottenHint`）；`PanelView` 按分组渲染并显示组标题，`TaskRowView` 删去 `RowPhase` 判定和提示拼接。新增 27 项检查（`checkPanelModel`），make check 357 项通过。
- 2026-11-26　新增 `TaskPulseCore/PanelWork.swift`（`PanelWork.plan(panelVisible:)` 给出每轮快照变化后的工作计划，`PanelWork.perform` 按计划执行，`PanelWorkTally` 统计次数）；`TaskPulseApp.swift` 的 `onSnapshotChange` 与 `LivePanel` 改按计划执行：面板收起时跳过窗口调整和展示模型构建，局域网推送与通知判定每轮照常执行，用户可见行为不变。新增 9 项检查（`checkPanelWork`），make check 393 项通过。
- 2026-11-27　第二版视觉与交互（只改 Mac UI，分组和排序规则不变）。尺寸相关判断集中到 `PanelViewport`：空列收窄为 `idleLane`，余下宽度给有任务的列；三列都空时只显示一条说明；矮窗口压缩性能区。等你确认的列标题计数变为琥珀色，组标题按分组着色。方向键选中时行带描边，静止指针不抢选中。详情按 T 打开只读终端；返回列表时性能采样不再重启。终端向上滚动时暂停跟随（macOS 15+）。缩放手柄使用系统缩放光标，悬停时高亮，双击恢复自动尺寸。`scripts/checks/BoardChecks.swift` 新增列宽、指针接管与 T 键检查；`--render-preview` 新增 `board-short`、`board-wide`、`keyboard` 三张图。本条写入时尚未在本机运行 make check / make lint；仓库所有者随后复验通过。
- 2026-11-27　验收修正。行内快捷操作不再浮在行右下角：行宽不小于 `PanelViewport.inlineControlsRow`（340 点）时，内联在活动行末尾，有操作的行固定预留按钮高度；更窄时收为标题行预留槽位里的「⋯」菜单，元信息行同步留出该列。标题区改为左对齐，脉冲在右侧固定宽 `pulseWidth`。自动高度的行深计算移到 `PanelViewport.rowDepth(for:)`，应用和预览共用；空态、不可读、加载三张预览按自动尺寸渲染。新增预览 `hover-narrow`（238 点列）。本条写入时尚未运行检查。
- 2026-12-01　010 已补齐展开区 `lastEvent`（`PanelRow.lastEvent` 与详情卡片实时刷新，文字经过 `durationText`），同步更新展开区字段表现状列。
