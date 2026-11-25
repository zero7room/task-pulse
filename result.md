# 编码结果

## Agent 总结

这次返工已完成。本机 `make check` 和 `make lint` 都正常跑完，退出码均为 0，共 273 项检查通过，没有超时。

## 改了什么

开工时工作树停在 base f5b3150，上一版的两份文档不在里面，所以这次是重建。`git status` 显示改动只有两处：`docs/todo/README.md` 被修改，新建了 `docs/todo/005_panel_hierarchy/` 目录，里面只有 `design.md`。Sources、Makefile、Apple 目录和 001–004 的文档都没有动。

**`docs/todo/005_panel_hierarchy/design.md`**
- **目标、完成信号、起步计划**：格式与 001–004 一致，另有一节「现状」。现状写的是：排序目前在 `Collector.swift` 里；「可能被遗忘」只改状态灯，不改位置；「异常中断」区不属于这三组。
- **分组与顺序**：从上到下依次是「等你确认 → 可能被遗忘 → 运行中」，命中第一组即停。
  - **等你确认**：依据 `TaskRow.waiting`，来源是 `Turn.waitingForInput`、`DaemonStatus.approvals/userInput` 和 Claude 的 `status == "waiting"`。组内排序键：`lastEventAt` 升序 → `startedAt` → `threadId`。
  - **可能被遗忘**：依据 `TaskRow.orphanReasons`，具体判据是 `TaskManagement.orphanReasons`、`HostFacts.parentPID/hasTerminal/terminalAttached`、`quietLimit` 和 `takenOver`。已退出的中断记录（`InterruptedRow`）不进这一组。排序键与上一组相同。
  - **运行中**：`startedAt` → `threadId`。
  - 排序只用记录里的时间，同样的数据每次排出的顺序相同。分组类型 `PanelGroup` 标为待新增。
  - 文中引用的 Core 名称都用 Grep 在 `Sources/TaskPulseCore` 里核实过。
- **行内字段表（10 项）和展开区字段表（8 项）**：列为字段名、中文含义、Codex 来源、Claude 来源、现状（现有或待新增）。
- **最近步骤**：
  - 最多 20 条，只收本轮，每条带本地时刻 `HH:mm:ss`。
  - 摘要截短：命令和过程说明截到 60 字，结果摘要截到 80 字。
  - 不显示完整输出、补丁正文、`content`、`old_string`/`new_string`、推理内容、附件等大字段。
  - 只放内存：不落盘，不写 `actions.log`，不推送到手机，也不进 `--snapshot` 的输出。
- **不显示的内容**：不估算进度和剩余时间，不显示 token、费用和限额。所有文字时长都经过 `durationText(minutes:)`。
- **进展**：写了一行「新增 0 项检查，make check 273 项通过」。

**`docs/todo/README.md`**：表末加了一行 `| 005 | [面板信息层级](005_panel_hierarchy/design.md) |`。

## 验证

| 命令 | 结果 |
| --- | --- |
| `make check` | 退出码 0。`taskpulse-check` 273 项通过、0 失败，不少于 253；另有 `taskpulsekit-check` 22 项通过、1 项因钥匙串不可写而跳过，`check-workflow.py` 11 项通过 |
| `make lint` | 退出码 0，开启「警告即错误」后编译通过 |

## 已知不足

- **执行机超时的原因没有查明。** 本机这次 `make check` 编译约 30 秒加 63 秒，检查随后正常跑完。我没有在 base 上单独计时对比，所以不能断定执行机上的 124 一定与改动无关。不过两次改动都只涉及 Markdown，不参与编译和检查。如果执行机仍然超时，建议在 base 上原样跑一次 `make check` 对比耗时。
- **两处核对没有用命令完成。** `git diff --stat` 和带重定向的计时命令需要审批，没有跑成。改动范围是用 `git status` 核对的；退出码是根据工具没有报错推断的，不是 `echo $?` 打印出来的。
- **README 没有改。** 这一单只写设计，用户能看到的行为没有变化。

## 基线

main · f5b31509714ef1b0cd6735ad102b1432347e1a9d

## 代码分支与提交

auto-harness/c74fa27187948d7c5b5a536563de55e5-code · 8a8e9230890e1386804b2436d4d59563588dddda

https://github.com/zero7room/task-pulse/compare/f5b31509714ef1b0cd6735ad102b1432347e1a9d...8a8e9230890e1386804b2436d4d59563588dddda

## diffstat

```
 docs/todo/005_panel_hierarchy/design.md | 103 ++++++++++++++++++++++++++++++++
 docs/todo/README.md                     |   1 +
 2 files changed, 104 insertions(+)

```

## diff

```diff
diff --git a/docs/todo/005_panel_hierarchy/design.md b/docs/todo/005_panel_hierarchy/design.md
new file mode 100644
index 0000000..84a58ef
--- /dev/null
+++ b/docs/todo/005_panel_hierarchy/design.md
@@ -0,0 +1,103 @@
+# 005 面板信息层级
+
+**目标**　打开面板后，先看到需要自己处理的任务，再看到可能被遗忘的任务，最后才是正常运行的任务；行内只放判断「要不要现在管它」所需的字段，其余内容放进展开区。展开区新增「最近步骤」，让用户不切回终端也能知道这一轮最近做了什么。本文档是面板信息层级的唯一设计依据：后续的 Core 展示模型检查（标准 4）和步骤时间线（标准 5、6）都以它为准。
+
+**完成信号**　面板里同时有等审批、被标为可能被遗忘和正常运行的任务时，三组按「等你确认 → 可能被遗忘 → 运行中」从上到下排列，组内顺序符合下文的排序键，且不随采集轮次跳动；展开任意一行，能看到这一轮最多 20 条带时间的最近步骤，每条一行，不含完整输出；分组、排序和步骤摘要都由 `TaskPulseCore` 的展示模型给出，`TaskRowView` 只负责渲染；`taskpulse-check` 覆盖分组判定、组内排序、步骤上限、截短与不显示字段，`make check`、`make lint` 通过。
+
+**起步计划**　先写本文档，核实引用的 Core 名称，并逐项标出现有或待新增（本单）。再在 Core 中新增展示模型，把分组、组内排序、行内与展开区字段从 `Collector.swift` 和 `TaskRowView.swift` 移进 Core，并补齐检查（标准 4）。最后分别为 Codex 和 Claude 在现有增量读取器里收集最近步骤（标准 5、6），复用同一次读取，不增加读取的字节数；读取字节数用 `PerfChecks.swift` 里已有的计数方式断言。
+
+## 现状
+
+- 排序在 `TaskPulse/Collector.swift` 合并 Codex 与 Claude 两个列表时完成：`waiting` 为真的排在前面，其余按 `startedAt`、`threadId` 升序。`TaskSummary.collect` 与 `ClaudeSummary.collect` 各自也按同样的规则排序。
+- 「可能被遗忘」目前只影响状态灯（`TaskRowView.swift` 的 `RowPhase.orphan`）和行内提示，不影响位置。被遗忘的任务可能排在一串正常任务中间。
+- 「异常中断」区（`InterruptedRow`，进程已退出、未正常结束）单独显示在任务列表下方，不计入数量，10 分钟后移出。它不属于本文的三组，位置和规则都不变。
+- 展开区目前有：可能被遗忘的全部原因、活动、目录、进程、审批状态无法读取的提示，以及操作按钮。没有步骤历史。
+
+## 分组与顺序
+
+每个 `TaskRow` 只属于一组，按下表从上到下判定，命中第一条即停止。分组只决定位置，不改变数量统计：三组都计入面板顶部的任务数量。
+
+| 顺序 | 分组 | 判定依据 | 组内排序键 |
+| --- | --- | --- | --- |
+| 1 | 等你确认 | `TaskRow.waiting == true`。来源：Codex 为 `Turn.waitingForInput`（`request_user_input` 工具调用），或守护进程托管时 `DaemonStatus.approvals`、`DaemonStatus.userInput` 含该线程；Claude 为会话记录 `status == "waiting"`（`ClaudeSessionRecord.status`，原因见 `waitingFor`）。同时带 `orphanReasons` 的任务（例如「等你确认已 N 分钟」）仍留在本组，原因照常显示。 | `lastEventAt` 升序（等得最久的在上；审批不写记录，最近一条记录就是发起等待的那条），再按 `startedAt` 升序，最后按 `threadId` 升序 |
+| 2 | 可能被遗忘 | 不在等待，且 `TaskRow.orphanReasons` 非空。原因由 `TaskManagement.orphanReasons` 给出（004 的孤岛判据）：本轮已由别的进程接手（`takenOver`）、启动方已退出（`HostFacts.parentPID == 1`）、自托管终端没有控制终端（`HostFacts.hasTerminal == false`）、守护进程线程没有终端（`HostFacts.terminalAttached == false`），以及不在等待时距最近一条记录满 `TaskManagement.quietLimit`（30 分钟）。进程已退出的中断记录（`InterruptedRow`）不进入本组，仍在「异常中断」区。 | `lastEventAt` 升序（最久没有新记录的在上），再按 `startedAt` 升序，最后按 `threadId` 升序 |
+| 3 | 运行中 | 其余任务：不在等待，`orphanReasons` 为空。包括满 2 分钟没有新记录、但不足 30 分钟的任务，它们在行内显示「N 分钟无新记录」，不单独成组 | `startedAt` 升序（与现有顺序一致），再按 `threadId` 升序 |
+
+说明：
+
+- 排序键只用记录里的时间（`lastEventAt`、`startedAt`）和 `threadId`，不使用采集时刻。同一份输入在任意时刻排出的顺序相同，面板不会每 2 秒跳动一次。
+- Codex 与 Claude 的任务不分开排，合并后统一按上表分组。
+- 阈值沿用 004 的 10 分钟（`TaskManagement.waitingLimit`）、30 分钟（`TaskManagement.quietLimit`）和行内「无新记录」的 2 分钟，本文不改动。
+- 组标题：组里有任务时才显示，文字为「等你确认 N」「可能被遗忘 N」「运行中 N」。只有「运行中」一组时不显示组标题，与现在的样子一致。
+- 待新增（标准 4）：Core 中新增分组枚举（暂名 `PanelGroup`：`waiting`、`forgotten`、`running`）和统一的排序函数，`Collector.swift`、`TaskSummary.collect`、`ClaudeSummary.collect` 改用它；`TaskRowView.swift` 中 `RowPhase` 的判定移入 Core。
+
+## 行内字段
+
+行内字段始终可见，只回答三个问题：这是哪项任务、现在在做什么、需不需要我管。
+
+| 字段名 | 中文含义 | Codex 来源 | Claude 来源 | 现状 |
+| --- | --- | --- | --- | --- |
+| `agent` | 代理（Codex 或 Claude，用文字图标区分） | 固定为 `codex` | 固定为 `claude` | 现有：`TaskRow.agent` |
+| `title` | 任务标题，单行，截短到 40 字符 | 线程名称（`titles`），否则本轮第一条用户消息 `Turn.userTitle`、`messageFallback`，否则「目录 · id 前 8 位」 | 自定义标题 `custom-title`，否则用户命名的 `record.name`，否则 `ai-title`，否则本轮提示词首行 `ClaudeTurn.promptTitle`，否则「目录 · id 前 8 位」 | 现有：`TaskRow.title` |
+| `elapsed` | 本轮已用时，时钟格式 `m:ss` 或 `h:mm:ss` | 本轮 `task_started` 的 `started_at`（`Turn.startedAt`） | 开启本轮的用户记录时间（`ClaudeTurn.startedAt`），没有记录时用 `statusUpdatedAt` | 现有：`TaskRow.startedAt`，由 `elapsedText` 格式化 |
+| `source` | 托管方式（客户端、终端、exec 等） | `LockOwner.hosting` 的 `Hosting.source` | `ClaudeSessionRecord.surface` | 现有：`TaskRow.source`，行内去掉重复的代理名 |
+| `directory` | 工作目录的最后一级 | 线程元数据 `ThreadMetadata.cwd` | 会话记录 `ClaudeSessionRecord.cwd` | 现有：由 `TaskRow.cwd` 在界面里取最后一级；待新增：移入 Core 展示模型 |
+| `activity` | 当前活动，单行，命令截短到 60 字符 | `Turn.activity`：最后一个未结束的工具调用（`ToolCall.command`、`ToolCall.label`），否则过程说明 `commentary` | 最后一个未结束的工具（`ClaudeTool.activity`），否则过程说明 `commentary`；等待时取 `waitingFor` | 现有：`TaskRow.activity` |
+| `quiet` | 「N 分钟无新记录」，不在等待且距最近一条记录满 2 分钟时显示 | `now - Turn.lastEventAt` | `now - ClaudeTurn.lastEventAt` | 现有：拼在 `TaskRow.activity` 末尾，界面再拆开；待新增：作为展示模型的独立字段 |
+| `group` | 所属分组，决定位置和状态灯 | 见「分组与顺序」 | 见「分组与顺序」 | 待新增：`PanelGroup`，取代界面里的 `RowPhase` 判定 |
+| `waitingHint` | 等你确认时的去处提示：「回到客户端回应后继续」或「回到终端窗口确认后继续」 | `TaskRow.hosting` | `TaskRow.hosting`（由 `surface` 给出） | 现有：写在 `TaskRowView.swift`；待新增：移入 Core 展示模型 |
+| `forgottenHint` | 可能被遗忘的第一条原因，另有几条时写「另有 N 条」 | `TaskRow.orphanReasons` | `TaskRow.orphanReasons` | 现有：文字在 `TaskRowView.swift` 中拼接；待新增：移入 Core 展示模型 |
+
+## 展开区字段
+
+点开一行后显示。展开区只追加信息，不重复行内已经完整显示的内容。
+
+| 字段名 | 中文含义 | Codex 来源 | Claude 来源 | 现状 |
+| --- | --- | --- | --- | --- |
+| `orphanReasons` | 可能被遗忘的全部原因，证据最强的在前 | `TaskManagement.orphanReasons` | `TaskManagement.orphanReasons` | 现有 |
+| `activity` | 当前活动全文，最多 3 行 | 同行内 | 同行内 | 现有 |
+| `cwd` | 完整工作目录，家目录写成 `~` | `ThreadMetadata.cwd` | `ClaudeSessionRecord.cwd` | 现有 |
+| `process` | 托管进程「PID · 托管方式」 | 持锁进程 `LockOwner.pid` | 会话记录 `ClaudeSessionRecord.pid` | 现有：`TaskRow.pid`；不知道进程时不显示 |
+| `approvalReadable` | 「此任务的命令审批状态无法读取」提示 | 守护进程已连接或为 `codex exec` 时可读 | 始终可读 | 现有：`TaskRow.approvalReadable` |
+| `lastEvent` | 最近一条记录距今多久，例如「3 分钟前有新记录」 | `Turn.lastEventAt` | `ClaudeTurn.lastEventAt` | 待新增：文字经过 `durationText` |
+| `recentSteps` | 最近步骤，见下节 | rollout 记录 | transcript 记录 | 待新增（标准 5、6） |
+| `controls` | 可用操作：打开、中断、结束（结束需二次确认） | `TaskManagement.controls` | `TaskManagement.controls` | 现有：`TaskRow.controls`，规则与 004 相同 |
+
+## 最近步骤
+
+展开区单列「最近步骤」，按时间先后排列，最新的在最下面。
+
+**范围**　只收当前这一轮的步骤；新的一轮开始时清空。最多保留 20 条（N ≤ 20），超出时丢弃最早的。冷启动时读取器本来就从本轮开始处重放（Codex 从最后一个 `task_started` 开始，Claude 从最后一个带 `turnPosition` 的用户记录开始），步骤随这次重放一并收集，不另外读文件。Claude 的子代理记录（`isSidechain`）不计入，与现有规则一致。
+
+**每条的内容**　一行：时间 + 类型 + 摘要。时间取该条记录自己的时间戳，显示为本地时刻 `HH:mm:ss`；记录没有时间戳时用文件修改时间，与现有 `lastEventAt` 的口径相同。
+
+| 类型 | 摘要 | Codex 来源 | Claude 来源 | 现状 |
+| --- | --- | --- | --- | --- |
+| 工具调用 | 工具的中文名称，例如「启动子代理」「等待工具输出」 | `function_call`、`custom_tool_call` 的 `name`，名称映射沿用 `ToolCall.label` | assistant 消息里的 `tool_use` 块，映射沿用 `ClaudeTool` | 映射现有；保留历史待新增 |
+| 命令 | 命令首行，截短到 60 字符 | `ToolCall.command`（已截短到 60，heredoc 只保留到 `<<` 标记） | `Bash`、`PowerShell` 的 `input.command`，同样经 `ToolCall` 处理 | 截短规则现有；保留历史待新增 |
+| 修改的文件 | 相对工作目录的路径，截短到 60 字符，一次修改多个文件时写「等 N 个文件」 | `apply_patch` 输入里的 `*** Add File:`、`*** Update File:`、`*** Delete File:` 行，只读路径 | `Edit`、`MultiEdit`、`Write`、`NotebookEdit` 的 `file_path`、`notebook_path` | Claude 的路径字段现有；Codex 的路径解析待新增 |
+| 过程说明 | 第一句，截短到 60 字符 | `phase == "commentary"` 的助手消息，经 `commentarySentence` | assistant 消息的文本块，经 `commentarySentence` | 现有（只保留最后一条）；保留历史待新增 |
+| 结果摘要 | 成功或失败，加输出第一个非空行，截短到 80 字符；读不到时只写「已完成」 | `function_call_output`、`custom_tool_call_output`，按 `call_id` 对应到调用；目前只解出 `call_id` | user 消息里的 `tool_result` 块，按 `tool_use_id` 对应；`is_error` 为真时写失败 | 待新增 |
+
+**不显示的字段**　步骤只显示上表的短摘要，以下内容一律不读进步骤、不显示：
+
+- 工具的完整输出；结果摘要只取第一个非空行，超出部分丢弃，不保留原文。
+- 补丁正文和文件内容：`apply_patch` 除文件路径外的内容，`Write` 的 `content`，`Edit` 的 `old_string`、`new_string`。
+- 大字段和敏感字段：推理内容（`reasoning`、`encrypted_content`）、图片和附件数据、`attachment`、`file-history`、`api-request` 等记录（Claude 读取器已按前缀跳过），以及工具输入里命令、路径、说明以外的参数。
+- 超出截短长度的命令和说明；截短处写「…」。
+
+**存放**　步骤只放在内存里，跟随读取器的状态，进程退出即消失：
+
+- 不落盘，不写入 `actions.log`，也不写入 Codex 和 Claude 的任何文件。
+- 不推送到手机和手表：不进入 `TaskRow` 的编码输出，不进入局域网接口，`Apple/TaskPulseKit` 的协议不变。也不进入 `--snapshot` 的输出。
+- 任务从面板消失后（结束、中断、进程退出且移出异常中断区），它的步骤随之丢弃。
+
+## 不显示的内容
+
+- 不估算进度，不估算剩余时间，不显示完成百分比。
+- 不显示 token、费用和限额，这些交给 CodexBar 这类现有工具。
+- 所有用文字表达的时长（「N 分钟无新记录」「等你确认已 N 分钟」「N 分钟前有新记录」）都经过 `durationText(minutes:)`：不足 60 分钟写「N 分钟」，满 60 分钟写「X 小时 Y 分钟」，Y 为 0 时只写「X 小时」，分钟数由调用方向下取整。行首计时沿用 `elapsedText` 的时钟格式，步骤时间是本地时刻，都不是文字时长。
+
+## 进展
+
+- 2026-11-25　立项，写成本设计文档：分组与顺序、行内与展开区字段表、最近步骤、不显示的内容。只改文档，不改代码，新增 0 项检查，make check 273 项通过。
diff --git a/docs/todo/README.md b/docs/todo/README.md
index bb759e8..26e22d4 100644
--- a/docs/todo/README.md
+++ b/docs/todo/README.md
@@ -8,3 +8,4 @@
 | 002 | [iPhone 与 Apple Watch 在局域网内查看 Mac 上的任务](002_lan_companion/design.md) |
 | 003 | [同时监控本机 Claude Code 的任务](003_claude_monitor/design.md) |
 | 004 | [任务管理与孤岛治理](004_task_management/design.md) |
+| 005 | [面板信息层级](005_panel_hierarchy/design.md) |

```

## 执行机独立验证

["make", "check"] · 退出码 0

```
PASS 非系统目录的 Codex 客户端优先于 exec 参数
PASS 守护进程由包路径或独立 argv 识别
PASS TUI -c 没有子命令时是终端自托管
PASS 选项值或提示里的 exec 不是子命令
PASS 全局选项后的 exec 子命令
PASS 同一条 cli/codex-tui 记录由实际锁主区分审批能力
PASS 自托管及 exec 均忽略守护进程等待标志
PASS 客户端、TUI、exec、已连接和断线守护进程的审批可读性
PASS 仅不可读的行在 help 里提示
PASS 按出现的来源各显示一行限制
PASS 审批全可读与空列表均无脚注
PASS 无等待沿用普通图标
PASS 有任务的菜单保留数字，空闲时隐藏数字
PASS 等待图标及无障碍计数
PASS 相同快照忽略采集耗时与走秒
PASS 等待及守护进程状态变化触发发布
PASS 快照包含托管方式、审批可读性和最近记录时间
PASS 失锁的未结束轮次只进入异常中断区
PASS 退出前运行再久也从失锁时计满十分钟
PASS 满十分钟移除且不重新出现
PASS 持锁恢复后清除异常中断
PASS 计时格式
PASS 线程类别 helper
PASS 线程类别 nested
PASS 线程类别 review
PASS 线程类别 created
PASS 线程类别 voice
PASS 线程类别 unknown
PASS 清除命令后恢复进行中
PASS 最近一条过程说明
PASS 修改文件优先于过程说明
PASS 代码模式识别图像工具
PASS 等待子代理
PASS 首个双引号命令优先于其他工具
PASS 普通命令与单引号
PASS 反引号与命令六十字截断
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
合计 273 PASS，0 FAIL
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
[2/24] Compiling TaskPulseCore LockOwner.swift
[3/25] Compiling TaskPulseCore RolloutEvent.swift
[4/25] Compiling TaskPulseCore Snapshot.swift
[5/25] Compiling TaskPulseCore ThreadState.swift
[6/25] Compiling TaskPulseCore TaskManagement.swift
[7/25] Compiling TaskPulseKit Protocol.swift
[8/25] Compiling TaskPulseKit Feed.swift
[9/25] Compiling TaskPulseKit Pairing.swift
[10/25] Compiling TaskPulseKit Display.swift
[11/25] Emitting module TaskPulseKit
[12/25] Compiling TaskPulseKit Client.swift
[13/25] Compiling TaskPulseKit Discovery.swift
[14/25] Compiling TaskPulseCore ToolCall.swift
[15/25] Compiling TaskPulseCore TaskSummary.swift
[16/25] Compiling TaskPulseCore JSONLines.swift
[17/25] Compiling TaskPulseCore DisplayText.swift
[18/25] Compiling TaskPulseCore ClaudeSession.swift
[19/25] Emitting module TaskPulseCore
[20/30] Compiling TaskPulseLAN PairingAuthority.swift
[21/30] Emitting module TaskPulseLAN
[22/30] Compiling TaskPulseLAN HTTP.swift
[23/30] Compiling TaskPulseLAN LocalNetwork.swift
[24/30] Compiling TaskPulseLAN LANServer.swift
[25/55] Compiling TaskPulse PairingFooter.swift
[26/55] Compiling TaskPulse PanelActions.swift
[27/56] Compiling taskpulse_check ReviewChecks.swift
[28/56] Compiling TaskPulse PulseStrip.swift
[29/56] Compiling TaskPulse Theme.swift
[30/56] Emitting module TaskPulse
[31/56] Compiling TaskPulse PanelInteraction.swift
[32/56] Compiling TaskPulse PanelPreview.swift
[33/56] Compiling TaskPulse Launcher.swift
[34/56] Compiling TaskPulse LockScanner.swift
[35/56] Compiling TaskPulse ClaudeCollector.swift
[36/56] Compiling TaskPulse Collector.swift
[37/56] Compiling TaskPulse DaemonClient.swift
[38/56] Compiling TaskPulse LANService.swift
[39/56] Compiling taskpulse_check ReadmeChecks.swift
[40/56] Compiling taskpulse_check PerfChecks.swift
[41/56] Compiling taskpulse_check ManagementChecks.swift
[42/56] Compiling taskpulse_check LANChecks.swift
[43/56] Emitting module taskpulse_check
[44/56] Compiling taskpulse_check main.swift
[45/56] Compiling taskpulse_check ClaudeChecks.swift
[46/55] Compiling TaskPulse PanelView.swift
[47/55] Compiling TaskPulse RolloutCatalog.swift
[48/55] Compiling TaskPulse TaskControl.swift
[49/55] Compiling TaskPulse TaskPulseApp.swift
[49/55] Linking taskpulse-check
[50/55] Applying taskpulse-check
[52/55] Compiling TaskPulse TaskRowView.swift
[52/54] Linking TaskPulse
[53/54] Applying TaskPulse
Build complete! (5.25s)
swift build --package-path Apple/TaskPulseKit -Xswiftc -warnings-as-errors
[0/1] Planning build
Building for debugging...
[0/4] Write swift-version--1AB21518FC5DEDBE.txt
[2/11] Compiling TaskPulseKit Protocol.swift
[3/11] Compiling TaskPulseKit Feed.swift
[4/11] Compiling TaskPulseKit Display.swift
[5/11] Compiling TaskPulseKit Pairing.swift
[6/11] Compiling TaskPulseKit Client.swift
[7/11] Emitting module TaskPulseKit
[8/11] Compiling TaskPulseKit Discovery.swift
[9/13] Compiling taskpulsekit_check main.swift
[10/13] Emitting module taskpulsekit_check
[10/12] Linking taskpulsekit-check
[11/12] Applying taskpulsekit-check
Build complete! (1.36s)
```
