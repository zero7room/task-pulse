# 003 同时监控本机 Claude Code 的任务

**目标**　负责人原话：「现在是只能检测 codex，增加可以监控 Claude 的进程任务」。菜单栏数字改为 Codex 与 Claude Code 正在运行的任务总数；点开后 Claude 的任务和 Codex 的一样能认出是哪项、在做什么、这一轮跑了多久、是否在等你确认。

**完成信号**　本机同时开着几个 Claude Code 会话：正在干活的计入数字，空闲的不计；一个会话弹出工具权限请求时显示「等你确认」并置顶；一次 `claude -p` 运行期间计数加一，结束后消失；`TaskPulse --snapshot` 与独立的只读真值脚本逐项一致。

**起步计划**　先用本机真实会话和 Claude Code 2.1.330 的实现核实数据来源（已完成，见下），再在 `TaskPulseCore` 写可测的解析与计数规则，最后在采集里合并，并用真实会话和临时配置目录里的探针会话对照。

## 数据来源（2026-11-22 在本机核实，Claude Code 2.1.330）

调研方式：只读 `~/.claude` 下的文件；会话状态的写法与取值从 Claude Code 可执行文件里的字符串核对；需要动手触发的场景（权限请求、`-p` 运行、被杀进程）用 `CLAUDE_CONFIG_DIR=/tmp/ccprobe` 的临时配置目录另起探针会话，没有写入 `~/.claude`，也没有向 `/tmp/cc-socks` 的套接字发消息。

| 要读的信息 | 来源 | 实测结论 |
| --- | --- | --- |
| 有哪些会话在跑 | `~/.claude/sessions/<pid>.json`（会话自己写的在线记录） | 交互式终端和 `claude -p` 都会写，字段有 `pid`、`sessionId`、`cwd`、`startedAt`(ms)、`procStart`、`kind`、`entrypoint`、`name`/`nameSource`、`status`、`waitingFor`、`statusUpdatedAt`。正常退出时删除；`SIGKILL` 和 `SIGTERM` 实测都会留下旧文件 |
| 进程还是不是它 | `procStart` 对比内核进程起始时间 | `procStart` 是 `LC_ALL=C TZ=UTC ps -o lstart=` 的输出（例「Sun Nov 22 00:39:16 2026」，本机时间 08:39:16 +08），Claude 自己也用它防 PID 复用。我们用 libproc 的 `pbi_start_tvsec` 比对，秒级一致才算存活 |
| 是否在干活 | 在线记录的 `status` | 取值只有 `busy`、`waiting`、`shell`、`idle`。代码里：主循环在跑**或**有后台代理（Agent/工作流/队友）在跑 → `busy`；空闲但有后台 Bash → `shell`；需要用户 → `waiting`。实测：一轮结束时 `teaching-design` 会话从 `busy` 变 `shell`（后台有长驻 shell），指挥会话一轮结束后因 3 个后台子代理仍为 `busy` |
| 等你确认 | 在线记录的 `waitingFor` | 探针会话弹出 Bash 权限框时实测为 `status=waiting, waitingFor="permission prompt"`，批准后回到 `idle`。代码里其他取值：`input needed`（AskUserQuestion 等提问）、`sandbox request`、`worker request`、`goal proposal`、`dialog open`（本地菜单如 `/model`，空闲时也会出现） |
| 对话记录 | `~/.claude/projects/<cwd 中非字母数字字符换成 ->/<sessionId>.jsonl` | 目录名按 UTF-16 单元替换，超过 200 字符时加哈希后缀；找不到时按会话 id 在 `projects/*/` 下查找。单个文件可达 180 MB，大头是 `api-request-blob` 和工具结果 |
| 本轮起点 | 对话记录中带 `turnPosition` 的用户记录 | 每轮开头一条 `type=user` 记录带 `turnPosition{promptIndex, turnIndex}`；人工输入（`origin.kind=human`）、任务通知（`task-notification`）、其他会话发来的消息（`peer`）都会开新一轮，轮中插入的消息不会。本机 24 个对话、288 轮核对：用 `turn_duration` 记录的结束时间减 `durationMs` 反推的起点与此一致（中位差 −13 ms）；不一致的 23 轮是 `durationMs` 扣除了等权限的时间，或从更早的人工输入算起 |
| 本轮结束 | `type=system, subtype=turn_duration` | 交互式会话每轮结束写一条，带 `pendingBackgroundAgentCount`。`claude -p` 不写，所以「是否在跑」不靠它，只用来说明「本轮已结束，等后台子代理」 |
| 当前活动 | 主链 `assistant` 记录里尚无 `tool_result` 的 `tool_use`，或最近一句文字 | 自动放行的工具在执行**前**就写入记录（实测 `sleep 15` 运行中可读到）；需要权限的工具在批准**前**不写入，所以等权限时读不到具体命令 |
| 标题 | `custom-title`（/rename）、在线记录的 `name`、`ai-title`、本轮人工输入 | `ai-title` 会不定期重写到文件尾；在线记录的 `name` 多为目录派生名（`task-pulse-86`，`nameSource=derived`），Claude 自己也不拿它当标题 |
| 子代理 | `projects/<dir>/<sessionId>/subagents/agent-*.jsonl` | 子代理和后台代理在主进程内运行，**没有**自己的在线记录；主记录里的侧链行带 `isSidechain=true` |
| 来源 | 在线记录的 `kind` 与 `entrypoint` | `claude -p` 实测为 `kind=interactive, entrypoint=sdk-cli`；交互终端为 `cli`。Claude 自己的分类：`kind≠interactive` 是后台，`claude-desktop`/`local-agent` 是桌面，`claude-vscode` 是 VS Code，其余是终端 |

不采用的来源：`/tmp/cc-socks/<pid>.sock`，因为那是会话间消息通道，发消息会打扰会话；进程列表里的 `claude` 进程，因为看不出是否在干活；`turn_duration` 作为运行判定，因为 `-p` 运行不写。

## 数量、活动和耗时怎么算

- **计数范围**　一个在线记录算一个会话。计入 `kind` 为 `interactive` 或 `bg` 的会话，含 `claude -p` 与 Agent SDK 运行；不计 `spare`（预启动未认领的后台工作进程）、`daemon`、`daemon-worker`。子代理、后台代理、队友都在主会话进程内，没有自己的记录，天然不另计；主会话因它们而 `busy` 时，按一项计。
- **正在运行**　同时满足：`status` 为 `busy` 或 `waiting`；`pid` 存活且内核起始时间与 `procStart` 同一秒（没有 `procStart` 时退化为进程不晚于记录创建）。`shell`（只剩后台 Bash，可能是长驻的开发服务器）和 `idle` 不计。
- **进程已退出但记录仍为 busy/waiting**　不计数，进入「异常中断」区 10 分钟，标「进程已退出，未正常结束」。PID 被别的进程复用时同样处理。
- **等你确认**　`status=waiting` 即等待，置顶，继续计数。活动文字按 `waitingFor`：`permission prompt` →「等你确认：工具权限」，`input needed` →「等你确认：回答提问」，`sandbox request` →「等你确认：沙箱请求」，其余「等你确认」。例外：`waitingFor=dialog open` 且对话记录显示本轮已结束（或读不到记录）时，是空闲会话开着本地菜单，不计数。
- **本轮起点与已用时**　从本轮开头那条带 `turnPosition` 的用户记录的时间算起，含等待确认的时间。同一轮有多条同位置记录时取最早一条。任务通知开启的新一轮从通知时间重新计时。读不到对话记录时退化为 `statusUpdatedAt`。
- **活动文字**　优先级：等你确认 → 本轮已结束但会话仍 `busy`：「正在等待 N 个后台子代理」（N 取 `turn_duration.pendingBackgroundAgentCount`，为 0 时写「后台任务进行中」）→ 尚未返回的工具：Bash 写「正在执行：命令」，命令含测试关键词时写「正在运行测试：命令」（与 Codex 同一套截短与识别规则），Edit/Write 写「正在修改文件：文件名」，Read 写「正在读取：文件名」，Grep/Glob「正在搜索代码」，Agent「正在运行子代理：描述」，WebSearch/WebFetch「正在查资料」，其他「正在使用工具：名称」→ 最近一句文字说明 →「进行中」。本轮进行中且最近一条记录距今满 2 分钟时注明「N 分钟无新记录」。不估算进度。
- **标题**　`/rename` 的自定义标题 → 用户或其他会话给的会话名（`nameSource` 为空、`user`、`peer`）→ Claude 生成的 `ai-title` → 本轮第一条人工输入的第一行（去掉 `[Image #N]` 和 `<pasted_content>` 一类包裹行，截 40 字）→「目录名 · 短 id」。任务通知和会话间消息不作标题。
- **来源与托管**　`kind=bg`：「Claude · 后台」；桌面：「Claude · 桌面」（hosting=client）；VS Code：「Claude · VS Code」（client）；`sdk-cli`：「Claude · 终端 · print」（exec）；`sdk-ts`/`sdk-py`：「Claude · SDK」（exec）；其余「Claude · 终端」（terminal）。Claude 的等待状态都能读到，`approvalReadable` 恒为 true，Codex 的审批限制脚注只看 Codex 行。
- **排序**　与 Codex 合并后统一排序：等待置顶，其余按开始时间。
- **读不到时**　`~/.claude/sessions` 不存在视为没有 Claude 会话；存在但不可读时只影响 Claude：快照 `claudeReadable=false`、`count=null`，菜单栏显示已知数字加问号（如「2?」，没有已知任务时为「?」），面板底部注明「Claude 会话状态不可读」。Codex 会话目录不可读的处理不变（菜单栏只显示「?」）。

## 实现

- `TaskPulseCore/ClaudeSession.swift`（纯逻辑）：在线记录解码与 `procStart` 比对、对话记录行解析、`ClaudeTranscriptReader`（冷启动从文件尾按块向前找最后一轮的开头，并补读此前最近的 `ai-title`/`custom-title`；之后只读新增字节；跳过 `api-request*` 等大块记账行）、`ClaudeSummary`（计数、等待、活动、标题、异常中断）。
- `TaskPulse/ClaudeCollector.swift`：每轮列一次 `sessions` 目录；记录文件按 inode/大小/修改时间缓存，变了才重读；用 `proc_pidinfo` 取进程起始时间；只对 `busy`/`waiting` 的会话读对话记录，阅读器按会话保留，记录消失才丢弃。`TASKPULSE_CLAUDE_HOME`（其次 `CLAUDE_CONFIG_DIR`）可改目录，验收与检查脚本用它指向临时目录。
- `Collector.collect()` 合并两路任务并统一排序；`Snapshot` 新增 `claudeReadable`；`InterruptedRow` 新增 `agent`（默认 codex）；`MenuStatus` 无障碍文字改为「运行中的任务 N 项（Codex a 项，Claude b 项），其中 M 项等你确认」，只列出非零的一类。
- `--snapshot` 每项带 `agent`，Claude 行带 `pid`（Claude 进程号）。
- 每轮开销：常驻采集时 Claude 部分 0.7–0.9 ms（有新记录时约 6 ms）；冷启动约 100 ms，主要花在 180 MB 的对话记录上向前查找。

## 验收

| 操作 | 预期结果 |
| --- | --- |
| 本机有多个 Claude Code 会话，部分在干活、部分空闲 | `--snapshot` 中 Claude 行与 `scripts/claude-truth.py`（用 `ps` 校验进程、全量扫描对话记录）逐项一致：会话、pid、是否计数、是否等待、本轮起点 |
| 一个会话弹出工具权限框 | 该行「等你确认：工具权限」并置顶，计数不变；批准后恢复 |
| 运行一次 `claude -p` | 运行期间多一行「Claude · 终端 · print」，结束后消失 |
| 杀掉正在跑的 Claude 进程，或让 PID 被别的进程占用 | 不计数，进入异常中断区，10 分钟后消失 |
| 主会话派出子代理或后台子代理 | 数字不增加；前台子代理显示「正在运行子代理」，后台子代理显示「正在等待 N 个后台子代理」 |
| `~/.claude/sessions` 不可读 | Codex 计数照常，菜单栏数字带「?」，底部注明 Claude 会话状态不可读 |
| `make lint`、`make check` | 全部通过 |

## 进展

- 2026-11-22　立项并完成首轮实现（Claude 子线程）。调研结论见「数据来源」；规则见上。
- 2026-11-22　检查：`make lint` 通过；`make check` 249 项通过，其中新增 Claude 断言 37 项（合成夹具，覆盖运行中、空闲/shell/spare/daemon、权限与提问等待、空闲菜单不计、PID 复用与无 procStart、子代理与侧链不计、后台子代理、本轮起点与通知开新轮、活动文字、标题优先级、冷启动跨 4 MB 回找与正文同名标记、增量读取、来源、目录名、菜单栏数字与无障碍文字、不可读状态、快照字段）。`scripts/check-workflow.py` 与 `CollectorChecks` 改为把 `TASKPULSE_CLAUDE_HOME` 指向临时目录，避免读到本机真实会话。
- 2026-11-22　本机对照（真实会话，03:27:48 UTC）：

  | 会话 | pid | status | 计数 | 真值起点 | 快照起点 | 轮次 |
  | --- | --- | --- | --- | --- | --- | --- |
  | 0354425f（指挥会话） | 78045 | busy | 是 | 1795317963.783 | 1795317963.783 | 9/16 进行中 |
  | aaffeff8（teaching-design） | 80920 | busy | 是 | 1795317689.178 | 1795317689.178 | 27/81 进行中 |
  | f6e7692a（auto-harness） | 98400 | busy | 是 | 1795317998.917 | 1795317998.917 | 32/40 进行中 |

  此前 03:22 一次：指挥会话本轮已结束但有 3 个后台子代理，快照为「正在等待 3 个后台子代理」并计一项；auto-harness 为 `idle` 不计；另有一个真实 `claude -p` 运行显示为「Claude · 终端 · print」，起点一致。
- 2026-11-22　探针会话对照（`CLAUDE_CONFIG_DIR=/tmp/ccprobe`，快照用 `TASKPULSE_CLAUDE_HOME=/tmp/ccprobe`）：交互会话弹 Bash 权限框时快照为「等你确认：工具权限」、`waiting=true`；批准后变 `idle` 并移除；同时跑一个 `claude -p` 执行 `sleep 12`，两行并存且起点与真值一致；`SIGKILL` 掉 `-p` 进程后记录仍为 `busy`，快照不计数并列入异常中断；伪造一条 pid 指向存活的非 Claude 进程、`procStart` 不符的记录，同样不计数。
- 2026-11-25　Claude 行的「N 分钟无新记录」满 60 分钟后写成「X 小时 Y 分钟无新记录」，与 Codex 共用 `durationText(minutes:)`，新增检查「Claude 静默超过一小时按「小时 分钟」注明」。
- 2026-11-25　`PerfChecks.swift` 新增 50 MB 会话记录冷启动检查，Claude 部分 4 项（与 001 同日条目同属 `checkColdStartPerf` 的 9 项）；make check 282 项通过，make lint 通过。读取量通过 `ClaudeTranscriptReader.bytesRead` 断言，并断言识别出最后的提问（turn id 与提问首行）和标题；合成文件在 `.build` 下的临时目录，读完即删除。Claude 实测：提问靠近尾部（前一轮提问与 ai-title、custom-title 也在尾部附近）时读取 7341553 字节、约 0.0013 秒，提问靠近开头时读取 105940672 字节、约 0.179 秒；读取上限分别为 8 MiB 和 104 MiB；耗时阈值尾部 2 秒、开头 20 秒，均不小于实测值的 5 倍。
- 2026-11-26　`ClaudeChecks.swift` 新增 Claude 坏输入检查 13 项（`checkClaude` 调用的 `checkClaudeBadInput`，夹具在临时目录，`TASKPULSE_CLAUDE_HOME`、`TASKPULSE_CODEX_HOME` 指向它）：末行写到一半时不计入、补齐后解析；非 UTF-8 行冷启动与增量都跳过，结果同去掉坏行的对照夹具；4 MiB 超大单行增量轮读取恰为新增字节（上限 4 MiB + 64 KiB）、冷启动回找不超过 10 MiB（实测 9471494 字节）；转录文件、projects 下会话目录、单个会话记录、sessions 目录不可读时不崩溃，前三种按已有口径回退或不计，最后一种标为不可读且 Codex 计数不变。夹具暴露缺陷：`JSONDecoder` 会接受字符串里的非法 UTF-8，坏行被当成新一轮的提问；`ClaudeTranscriptReader` 改为先校验 UTF-8，不合法的行跳过（游标照常推进，计数口径不变）。make check 325 项通过，make lint 通过。

## 已知不足

- 等工具权限时 Claude 还没把这次工具调用写进对话记录，只能显示「等你确认：工具权限」，读不到具体命令。**接受，不做**：弹出权限框时对话记录里还没有这次工具调用，TaskPulse 只读文件，没有其他只读来源能拿到命令。
- `shell` 状态（只剩后台 Bash）不计数。若后台命令是 Claude 正在等的构建或测试，它要等命令结束、Claude 被唤醒开新一轮后才重新计入。**接受，不做**：`shell` 状态分不出 Claude 在等的命令和与本轮无关的后台命令，计入会让空闲会话一直占着数字；Claude 开新一轮后会重新计入。
- 桌面端、VS Code、`bg` 后台会话和 Agent SDK 的来源映射按 Claude Code 自己的分类写出，本机没有这些会话，未实测。**接受，不做**：本机没有这些会话，无法实测；映射沿用 Claude Code 自己的分类，遇到实际不符时另开需求修正。
- 冷启动遇到很长的单轮对话（数十 MB）时首次读取会到 100 ms 量级，之后只读增量。**接受，不做**：只发生在冷启动首次读取，之后只读增量；读取量和耗时上限已由「Claude 50 MB 会话记录冷启动耗时低于阈值（尾部 2 秒，开头 20 秒）」等 50 MB 冷启动检查限住。
- 冷启动找标题时，记录里没有 `custom-title`（多数会话如此）就会从本轮起点一直倒查到文件开头，即使本轮靠近尾部，也要读完整个前部。50 MB 冷启动检查的尾部布局特意在尾部附近放了两种标题，所以 8 MiB 上限不覆盖这种情况。**接受，不做**：缩短倒查要改 Core 的标题查找规则，属于代码改动；这只影响冷启动首次读取，最多把整份记录读一遍，之后只读增量。目前没有在途需求跟进。
