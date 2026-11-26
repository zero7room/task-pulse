# 007 步骤时间线

**目标**　为每项 Codex 任务的当前轮次在内存里保留最近 N 条步骤（N 为常量，当前 12，不超过 20），供后续展开详情时显示「这一轮刚做了什么」。步骤分五类：工具调用、命令、修改的文件、过程说明、结果摘要；每条带记录时间戳和截短后的单行文本。本单只做 `TaskPulseCore` 里的数据与规则，不改界面、Snapshot JSON 和局域网协议，不做 Claude 一侧。

**完成信号**　`Turn.steps` 按发生先后给出最多 `StepBuffer.capacity` 条步骤；命令、过程说明和结果摘要都不超过 `Step.textLimit`（80）个字符，结果摘要只含退出码和第一行内容；调用结果到达后对应的调用步骤仍在；`task_started` 的 id 变化或本轮结束时缓冲区清空。`taskpulse-check` 的 `StepChecks.swift` 用 `Fixtures/steps.jsonl` 和临时目录里追加的记录覆盖上述行为；`make check`、`make lint` 通过。

**起步计划**　先在 Core 新增 `Steps.swift`（`StepKind`、`Step`、`StepBuffer`、截短与摘要规则），再让 `ToolCall` 给出步骤种类与原文、`RolloutEvent.output` 带上结果摘要，最后在 `ThreadState.consume` 里追加步骤并写检查。

## 要解决的问题与用户路径

现在每行只显示一句「正在执行：make check」之类的当前动作；调用结果一到，这条调用就从 `calls` 里删掉，用户回到面板时看不到刚才跑过什么、结果如何。后续的展开详情需要一段最近步骤。本单先把这段数据在 Core 里攒好，界面接入另开一单。

## 方案

比较了两种做法：

- A. 从 `calls` 推导步骤。`calls` 只保存未完成的调用，结果一到就删除，也不含过程说明和结果，推导不出完整时间线。
- B. 在 `Turn` 上另放一个固定容量的环形缓冲区，`consume` 每遇到相关记录追加一条，与 `calls` 互不影响。选用 B：内存上限固定，新轮次创建新的 `Turn` 时缓冲区自然为空，本轮结束 `turn` 置空时一起丢弃。

## 数据结构与接口

| 名称 | 说明 |
| --- | --- |
| `StepKind` | `toolCall` 工具调用、`command` 命令、`fileChange` 修改的文件、`commentary` 过程说明、`result` 结果摘要 |
| `Step` | `kind`、`at`（记录的 timestamp，缺省时用文件修改时间）、`text`（单行，最多 `Step.textLimit` = 80 个字符，超出时末尾为「…」） |
| `StepBuffer` | 容量 `StepBuffer.capacity` = 12；`items` 按先后返回，满后覆盖最旧的一条 |
| `Turn.steps` | 当前轮次的步骤，只读 |

追加规则（`ThreadState.consume`）：

- `function_call` / `custom_tool_call`：能取出命令行的记为「命令」，文本是完整命令行再截短；含 `apply_patch` 的记为「修改的文件」，文本是补丁里 Add/Update/Delete File 的路径，用「、」连接；其余记为「工具调用」，文本是工具名（`exec` 内嵌调用时列出内嵌工具名）。
- `*_call_output`：记为「结果摘要」。只看输出前 4096 个字符：有 `Process exited with code N` / `Exit code: N` 或旧格式 `metadata.exit_code` 时写「退出码 N」，再接第一行内容；跳过 `Chunk ID:`、`Wall time:` 等元信息行。输出字段格式不认识时仍记一条「无输出」，并照常结束该调用。
- commentary：与现有的过程说明同一句话（`commentarySentence`）。Codex 会把同一句以事件和消息各写一次，与上一条过程说明相同的不重复记。

## 状态

| 状态 | 缓冲区 |
| --- | --- |
| 新轮次刚开始 | 空 |
| 同一 id 的 `task_started` 重复出现 | 保持不变 |
| 步骤超过 N 条 | 只留最近 N 条 |
| 长命令、长过程说明、长输出 | 截到 80 个字符；结果摘要不含其余行 |
| 本轮结束（`task_complete`、`turn_aborted`） | 随轮次一并丢弃 |

## 不做

- 界面显示、Snapshot JSON 字段、局域网协议与手机端。
- 落盘或推送：步骤只在内存里。
- Claude Code 一侧的步骤。

## 进展

- 2026-11-26　新增 Core 步骤类型与环形缓冲区，`ThreadState.consume` 按 rollout 记录追加步骤；新增 18 项检查（StepChecks.swift）和夹具 `Fixtures/steps.jsonl`；make check 324 项通过（0 项失败），make lint 通过。
- 2026-11-26　Claude 一侧接入步骤缓冲区：`ClaudeTurn.steps` 由 `ClaudeTranscript.consume` 追加（tool_use 记工具调用，Bash 记命令，Edit、MultiEdit、Write、NotebookEdit 只记文件名；助手 text 记过程说明；tool_result 用 `StepText.resultSummary` 记结果摘要；时间取 timestamp，缺省用文件修改时间）；轮次 id 变化或 turn_duration 时清空，结束后不再追加；新增 20 项检查（ClaudeStepChecks.swift）和夹具 `Fixtures/claude-steps.jsonl`；make check 377 项通过（0 项失败），make lint 通过。
- 2026-11-26　`--snapshot` JSON 的每个任务行新增 `steps`：`Step` 只编码 `kind`、`at`、`text`，Codex 行取当前轮次的 `Turn.steps`，Claude 行固定输出 `"steps": []`；局域网 `WireSnapshot` 不带步骤。在 StepChecks.swift 现有函数中新增 6 项检查（临时目录夹具，由 `TASKPULSE_CODEX_HOME`、`TASKPULSE_CLAUDE_HOME` 指向）；make check 336 项通过（0 项失败），make lint 通过。
