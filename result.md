# 编码结果

## Agent 总结

我写好了两份文档，但 `make check` 和 `make lint` 都没能运行，所以「两条命令退出码为 0、检查数不少于 253」这条验收标准还没核实。原因是这里的 shell 每条命令都返回退出码 126，连 `echo hi` 也一样；改用不走沙箱的方式又需要审批，没有拿到。

## 改了什么

**1. 新建 `docs/todo/005_panel_hierarchy/design.md`**

- **目标、完成信号、起步计划**：格式与 001–004 一致。起步计划写明这份文档是后续标准 4（Core 展示模型检查）和标准 5、6（步骤时间线）的依据。
- **现状**：记录了一个问题：目前的排序写在 `TaskPulse/Collector.swift` 里，不在 Core；被遗忘的任务只改变状态灯颜色，可能夹在正常任务中间。「异常中断」区保持原样，不属于这三组。
- **分组与顺序**：从上到下依次是「等你确认 → 可能被遗忘 → 运行中」，命中第一组即停。
  - **等你确认**：依据 `TaskRow.waiting`，来源是 `DaemonStatus.approvals/userInput`、`Turn.waitingForInput` 和 Claude 的 `status == "waiting"`。组内按 `lastEventAt` 升序，等得最久的在上。
  - **可能被遗忘**：依据 `TaskRow.orphanReasons` 和 004 的各条判据。组内同样按 `lastEventAt` 升序。
  - **运行中**：沿用现有的 `startedAt` 升序。
  - 三组都以 `threadId` 作最后的排序键。排序只看记录里的时间，所以同样的数据每次排出的顺序相同，面板不会每 2 秒跳一次。分组用的类型 `PanelGroup` 标为待新增。
- **行内字段表（10 项）和展开区字段表（8 项）**：列为字段名、中文含义、Codex 来源、Claude 来源、现状。比如 `quiet` 标为「现有：拼在 activity 末尾，待新增：拆成独立字段」，`group`、`lastEvent`、`recentSteps` 标为待新增。
- **最近步骤**：
  - 最多 20 条，只收本轮，新一轮开始时清空。
  - 每条显示本地时刻 `HH:mm:ss`。
  - 共五类：工具调用、命令（截到 60 字）、修改的文件、过程说明（截到 60 字）、结果摘要（取第一个非空行，截到 80 字）。
  - 明确不读也不显示：完整输出、补丁正文、`Write` 的 content、`old_string/new_string`、推理内容、图片和附件等大字段。
  - 只放内存，不写盘，不写 `actions.log`，不推送到手机（不进 `TaskRow` 的编码，TaskPulseKit 不变），也不进 `--snapshot` 的输出。
- **不显示的内容**：不估算进度、剩余时间，不显示 token、费用、限额。所有文字时长都经过 `durationText(minutes:)`。行首计时用的是 `elapsedText` 的时钟格式，步骤时间是本地时刻，两者都不是文字时长，文中也写明了这一点。
- 文中引用的 Core 名称都在 `Sources/TaskPulseCore` 里核实过，不存在的标为「待新增」。

**2. `docs/todo/README.md`**：在表末加了 `| 005 | [面板信息层级](005_panel_hierarchy/design.md) |`。

只改了这两个文件，没有动 Sources、Makefile、Apple 目录，也没有动 001–004。因为 git 命令同样跑不了，这一点是按我实际做过的修改说的，没有用 `git diff` 核对。

## 验证

| 检查 | 结果 |
| --- | --- |
| `make check` | **没有运行**，原因见开头 |
| `make lint` | **没有运行**，原因同上 |
| `git diff` 只涉及两个文件 | 没有用命令核对 |

## 已知不足

- 「进展」一节按惯例写了「新增 0 项检查」，但还没填「make check N 项通过」，因为没跑出数字。跑完 `make check` 后需要补上，按 004 的最新记录预计是 253 项。
- 这次只改了文档，按理不会影响检查结果，但我没有核实，需要能用 shell 的环境（或批准不走沙箱的命令）来跑 `make check`、`make lint` 和 `git diff --stat`。
- 本单只写设计，界面行为没有变，所以 README 没有改；等后续标准实现时再同步更新。

## 基线

main · f5b31509714ef1b0cd6735ad102b1432347e1a9d

## 代码分支与提交

auto-harness/100409dc84ffb1274920739ad54d84d7-code · a3504f7f4c6d9a37d6d49fa3512152b524be696b

https://github.com/zero7room/task-pulse/compare/f5b31509714ef1b0cd6735ad102b1432347e1a9d...a3504f7f4c6d9a37d6d49fa3512152b524be696b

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
index 0000000..87a3baf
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
+| 1 | 等你确认 | `TaskRow.waiting == true`。来源：Codex 为 `Turn.waitingForInput`（`request_user_input` 工具调用），或守护进程托管时 `DaemonStatus.approvals`、`DaemonStatus.userInput` 含该线程；Claude 为会话记录 `status == "waiting"`（`ClaudeSessionRecord.status`，原因见 `waitingFor`）。同时带 `orphanReasons` 的任务（例如「等你确认已 N 分钟」）仍留在本组，原因照常显示。 | `lastEventAt` 升序（等得最久的在上，审批不写记录，最近一条记录就是发起等待的那条），再按 `startedAt` 升序，最后按 `threadId` 升序 |
+| 2 | 可能被遗忘 | 不在等待，且 `TaskRow.orphanReasons` 非空。原因由 `TaskManagement.orphanReasons` 给出（004 的孤岛判据）：本轮已由别的进程接手、启动方已退出（`HostFacts.parentPID == 1`）、自托管终端没有控制终端（`HostFacts.hasTerminal == false`）、守护进程线程没有终端（`HostFacts.terminalAttached == false`），以及不在等待时距最近一条记录满 `TaskManagement.quietLimit`（30 分钟） | `lastEventAt` 升序（最久没有新记录的在上），再按 `startedAt` 升序，最后按 `threadId` 升序 |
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
+| `source` | 托管方式（客户端、终端、exec 等） | `LockOwner.hosting` 的 `Hosting.source` | `ClaudeSessionRecord.surface`（`kind`、`entrypoint`） | 现有：`TaskRow.source`，行内去掉重复的代理名 |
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
+- 所有用文字表达的时长（「N 分钟无新记录」「等你确认已 N 分钟」「N 分钟前有新记录」「N 分钟前」）都经过 `durationText(minutes:)`：不足 60 分钟写「N 分钟」，满 60 分钟写「X 小时 Y 分钟」，Y 为 0 时只写「X 小时」，分钟数由调用方向下取整。行首计时沿用 `elapsedText` 的时钟格式，步骤时间是本地时刻，都不是文字时长。
+
+## 进展
+
+- 2026-11-25　立项，写成本设计文档：分组与顺序、行内与展开区字段表、最近步骤、不显示的内容。只改文档，不改代码，新增 0 项检查。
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

["make", "check"] · 退出码 124

```
swift build --package-path Apple/TaskPulseKit
Building for debugging...
[0/7] Write sources
[1/7] Write taskpulsekit-check-entitlement.plist
[2/7] Write sources
[3/7] Write swift-version--1AB21518FC5DEDBE.txt
[5/14] Compiling TaskPulseKit Pairing.swift
[6/14] Compiling TaskPulseKit Protocol.swift
[7/14] Compiling TaskPulseKit Feed.swift
[8/14] Compiling TaskPulseKit Display.swift
[9/14] Compiling TaskPulseKit Client.swift
[10/14] Compiling TaskPulseKit Discovery.swift
[11/14] Emitting module TaskPulseKit
[12/16] Compiling taskpulsekit_check main.swift
[13/16] Emitting module taskpulsekit_check
[13/16] Write Objects.LinkFileList
[14/16] Linking taskpulsekit-check
[15/16] Applying taskpulsekit-check
Build complete! (29.35s)
Apple/TaskPulseKit/.build/debug/taskpulsekit-check
```

["make", "lint"] · 退出码 0

```
swift build -Xswiftc -warnings-as-errors
Building for debugging...
[0/14] Write sources
[0/14] Write taskpulse-check-entitlement.plist
[4/14] Write sources
[5/14] Write TaskPulse-entitlement.plist
[6/14] Write sources
[7/14] Write swift-version--1AB21518FC5DEDBE.txt
[9/31] Emitting module TaskPulseCore
[10/32] Emitting module TaskPulseKit
[11/32] Compiling TaskPulseCore DisplayText.swift
[12/32] Compiling TaskPulseCore LockOwner.swift
[13/32] Compiling TaskPulseCore ToolCall.swift
[14/32] Compiling TaskPulseCore ThreadState.swift
[15/32] Compiling TaskPulseKit Display.swift
[16/32] Compiling TaskPulseCore RolloutEvent.swift
[17/32] Compiling TaskPulseCore JSONLines.swift
[18/32] Compiling TaskPulseCore Snapshot.swift
[19/32] Compiling TaskPulseCore TaskSummary.swift
[20/32] Compiling TaskPulseCore TaskManagement.swift
[21/32] Compiling TaskPulseKit Pairing.swift
[22/32] Compiling TaskPulseKit Feed.swift
[23/32] Compiling TaskPulseKit Protocol.swift
[24/32] Compiling TaskPulseCore ClaudeSession.swift
[25/32] Compiling TaskPulseKit Client.swift
[26/32] Compiling TaskPulseKit Discovery.swift
[27/37] Compiling TaskPulseLAN LocalNetwork.swift
[28/37] Compiling TaskPulseLAN PairingAuthority.swift
[29/37] Compiling TaskPulseLAN HTTP.swift
[30/37] Compiling TaskPulseLAN LANServer.swift
[31/37] Emitting module TaskPulseLAN
[32/62] Compiling taskpulse_check ClaudeChecks.swift
[33/62] Compiling taskpulse_check ReadmeChecks.swift
[34/62] Compiling taskpulse_check main.swift
[35/62] Compiling taskpulse_check ManagementChecks.swift
[36/62] Compiling taskpulse_check PerfChecks.swift
[37/62] Emitting module taskpulse_check
[38/62] Compiling taskpulse_check ReviewChecks.swift
[39/62] Compiling taskpulse_check LANChecks.swift
[39/62] Write Objects.LinkFileList
[40/62] Linking taskpulse-check
[41/62] Applying taskpulse-check
[43/62] Compiling TaskPulse DaemonClient.swift
[44/62] Compiling TaskPulse LANService.swift
[45/63] Compiling TaskPulse PulseStrip.swift
[46/63] Compiling TaskPulse Theme.swift
[47/63] Compiling TaskPulse Launcher.swift
[48/63] Compiling TaskPulse LockScanner.swift
[49/63] Emitting module TaskPulse
[50/63] Compiling TaskPulse ClaudeCollector.swift
[51/63] Compiling TaskPulse Collector.swift
[52/63] Compiling TaskPulse PanelInteraction.swift
[53/63] Compiling TaskPulse PanelPreview.swift
[54/63] Compiling TaskPulse TaskControl.swift
[55/63] Compiling TaskPulse TaskPulseApp.swift
[56/63] Compiling TaskPulse PairingFooter.swift
[57/63] Compiling TaskPulse PanelActions.swift
[58/63] Compiling TaskPulse PanelView.swift
[59/63] Compiling TaskPulse RolloutCatalog.swift
[60/63] Compiling TaskPulse TaskRowView.swift
[60/63] Write Objects.LinkFileList
[61/63] Linking TaskPulse
[62/63] Applying TaskPulse
Build complete! (49.64s)
swift build --package-path Apple/TaskPulseKit -Xswiftc -warnings-as-errors
[0/1] Planning build
Building for debugging...
[0/4] Write swift-version--1AB21518FC5DEDBE.txt
[2/11] Compiling TaskPulseKit Protocol.swift
[3/11] Compiling TaskPulseKit Pairing.swift
[4/11] Compiling TaskPulseKit Feed.swift
[5/11] Compiling TaskPulseKit Display.swift
[6/11] Emitting module TaskPulseKit
[7/11] Compiling TaskPulseKit Client.swift
[8/11] Compiling TaskPulseKit Discovery.swift
[9/13] Compiling taskpulsekit_check main.swift
[10/13] Emitting module taskpulsekit_check
[10/12] Linking taskpulsekit-check
[11/12] Applying taskpulsekit-check
Build complete! (1.29s)
```
