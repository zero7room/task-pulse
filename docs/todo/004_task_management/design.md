# 004 任务管理与孤岛治理

**目标**　面板上每一项任务都能看出它是否可能被遗忘，并且能就地中断、结束或打开它所在的窗口，不再出现「终端关了、任务还在后台偷偷跑、删不掉也取消不了」的孤岛。

**完成信号**　关掉一个正在跑或正在等审批的终端窗口，面板在 2 秒内给这一项标出原因（例如「没有找到这个目录的 Codex 终端，窗口已关闭，任务仍在后台守护进程里运行」）；点「中断」或「结束」后，本轮写入 `turn_aborted` 或进程退出，它启动的命令一并结束，计数随之下降，面板显示操作结果，`actions.log` 多一行记录。

**起步计划**　先用一次性测试任务实测每种托管方式对中断、结束信号的真实反应（已完成，见「实测」），再在 Core 中写可注入时间和进程事实的孤岛判定，最后实现操作执行与安全校验，并用真实测试任务逐项走查。

## 起因

负责人看到一个停在审批上 20 分钟没人管的任务。2026-11-22 复现：默认启动的交互式终端由 app-server 守护进程托管，关掉终端窗口（TUI 进程收到 SIGHUP 退出）后，守护进程里这条线程照样 `active`，审批请求一直挂着（`{"type":"active","activeFlags":["waitingOnApproval"]}`），正在跑的命令也继续跑。终端已经没了，用户既看不到它，也没有入口取消它。这就是孤岛。

## 什么是孤岛

孤岛是**还在运行、但已经没有人能看到或操作它的任务**。面板不替用户下结论，只在有证据时把「可能被遗忘」的原因写出来，由用户决定中断还是结束。每条原因都对应一条可复核的证据：

| 判据 | 证据 | 适用 | 原因文字 |
| --- | --- | --- | --- |
| 本轮已由别的进程接手 | 同一轮次先后由两个不同 PID 持锁（记忆保留一天，覆盖中间失锁的那段）；或持锁进程的启动时间晚于本轮 `started_at` 2 秒以上 | Codex 全部托管方式 | 本轮由已退出的进程发起，现在的进程只是重新打开了对话，本轮实际已停止 |
| 启动方已退出 | 托管进程的父进程是 launchd（`ppid == 1`），说明启动它的终端或指挥程序已经没了 | `codex exec`、TUI 自托管终端、Claude | 启动它的终端或程序已退出，进程已被系统收养（父进程为 launchd） |
| 自托管终端没有控制终端 | 进程标志没有 `PROC_FLAG_CONTROLT` | TUI 自托管终端 | 交互式终端已经没有控制终端，窗口可能已关闭 |
| 守护进程线程没有终端 | 本机没有任何「有控制终端、不持线程锁、无 `exec`/`app-server` 子命令」的 codex 进程的工作目录（`-C`/`--cd` 优先）与线程目录相同，也没有进程参数里带这个线程 id（`codex resume <id>`） | 守护进程托管 | 没有找到这个目录的 Codex 终端，窗口已关闭，任务仍在后台守护进程里运行 |
| 等你确认太久 | 等待中，且最近一条记录距今 ≥ 10 分钟（审批不写 rollout，最近一条记录就是发起审批的工具调用） | 全部 | 等你确认已 N 分钟 |
| 长时间没有新记录 | 不在等待，最近一条记录距今 ≥ 30 分钟 | 全部 | N 分钟没有新记录 |

取舍：

- 共享宿主（桌面 app-server、守护进程）的父进程和控制终端不作判据，它们本来就是长驻后台进程。
- `codex exec` 没有控制终端是常态，不作判据；它被 launchd 收养才算启动方已退出。由 launchd 任务直接启动的 `exec` 也会命中这一条，原因文字写的是事实（父进程为 launchd），用户能自己判断。
- 「没有终端」只在找不到任何匹配终端时成立。同目录另开了一个终端会让这条判据失效（漏报），但不会误报正在用的任务。
- 交互式终端的窗口关闭后 TUI 会收到 SIGHUP 并立即退出（实测），所以「自托管终端没有控制终端」很少命中；关窗后真正留下来的是守护进程里的线程，由「守护进程线程没有终端」覆盖。
- 时间阈值沿用负责人提出的 10 分钟和 30 分钟。长命令（大型构建、`sleep`）也会超过 30 分钟没有新记录，所以这条只是提示，不自动操作。

## 每种托管方式的操作

| 托管方式 | 中断 `interrupt` | 结束 `terminate`（界面二次确认） | 打开 `reveal` |
| --- | --- | --- | --- |
| 客户端（桌面端） | 不提供：线程在桌面私有的 stdio app-server 里，外部没有入口 | 不提供：结束 app-server 会影响所有对话 | `open codex://threads/<threadId>` |
| 守护进程托管的终端 | `turn/interrupt`（threadId + turnId），对话保留，守护进程不动 | `turn/interrupt` 加 `thread/backgroundTerminals/clean`：结束本轮并清理这条对话留在后台的命令，对话保留，守护进程和其他对话不动 | 不提供：找不到可靠对应的终端窗口 |
| `codex exec` | SIGINT：exec 写入 `turn_aborted`、停掉它的命令后退出 | 先 SIGINT 等 10 秒；未退出再 SIGTERM，5 秒后 SIGKILL；最后清理遗留子进程 | 不提供 |
| TUI 自托管终端（带 `-c` 启动） | 不提供：SIGINT 会直接杀死 TUI，不写 `turn_aborted`，命令变成孤儿 | SIGTERM，5 秒后 SIGKILL；然后清理遗留子进程 | 不提供 |
| Claude Code（003 采集，pid 为 Claude 进程） | 不提供：没有实测确认安全的中断方式 | SIGTERM，5 秒后 SIGKILL；然后清理遗留子进程 | 不提供：无法可靠定位终端窗口 |

不知道托管进程（pid 为空）时不提供任何信号类操作。

「结束」对守护进程线程的含义是「结束这项任务」而不是「结束宿主进程」：宿主是共享的，绝不结束。这是对 `TaskControl.terminate` 注释的唯一扩展，界面确认框的文字应写「结束本轮并清理它的后台命令，对话保留」。

**遗留子进程清理**　Codex 的工具命令运行在独立的进程组里（实测 `sleep` 的 pgid 与 codex 不同），宿主被 SIGTERM/SIGINT 杀掉后它们会被 launchd 收养继续运行，正是新的孤岛。所以「结束」在发信号**之前**先记下托管进程的全部后代（同一用户、启动时间不早于托管进程，按 PID+启动时间标识），宿主退出后对仍在运行的后代依次 SIGTERM，2 秒后 SIGKILL。

## 安全规则

1. **绝不结束共享宿主**：可执行文件在 `ChatGPT.app`/`Codex.app` 内、在 `app-server-daemon` 包内，或参数含 `app-server` 的进程，一律拒绝发信号。守护进程线程只走 JSON-RPC，不发信号。
2. **只对本人的 codex/claude 进程发信号**：uid 必须等于当前用户；Codex 任务的可执行文件名须含 `codex`，Claude 任务的路径须含 `claude`；拒绝 PID ≤ 1 和 TaskPulse 自己。
3. **防 PID 复用**：采集时记录每行托管进程的 PID 与启动时间（精确到微秒，`Collector.host(of:)`）；点击时重新读取，PID 或启动时间任一不同即拒绝。Codex 任务还要求该进程此刻仍持有 `<threadId>.lock`。
4. **结束须二次确认**：界面负责确认框；`perform` 里再校验一次该行的 `controls` 确实包含这个操作，以及以上全部规则。
5. **每次操作都留痕**：`~/Library/Logs/TaskPulse/actions.log` 每次一行，制表符分隔：时间、操作、对象（agent/托管方式、线程 id、pid）、`ok`/`refused`、结果文字。
6. **采集仍只读**：写请求（`turn/interrupt`、`thread/backgroundTerminals/clean`）只在用户点击后对那一个线程发送一次，001 的只读约定已相应更新。

以上校验集中在 `TaskManagement.signalRefusal`（Core，纯函数），`TaskController.verify` 只负责读取实时进程信息后调用它，所以 `taskpulse-check` 能覆盖每一条规则。

## 实现

| 位置 | 内容 |
| --- | --- |
| `TaskPulseCore/TaskManagement.swift` | `HostFacts`（启动时间、父进程、控制终端、守护进程线程是否有终端）、`TerminalClient`（守护进程的 TUI 客户端及目录匹配）、`TaskManagement.annotate/orphanReasons/controls`、`ProcessCheck` 与 `signalRefusal` |
| `TaskPulseCore/LockOwner.swift` | `LockOwner.facts` |
| `TaskPulse/LockScanner.swift` | 从已读取的 `proc_bsdinfo` 填 `facts`；收集不持锁的 TUI 客户端（目录、参数）；`LockScanner.facts(pid:)` 供 Claude 行使用 |
| `TaskPulse/Collector.swift` | `manage`：给 Codex 行填 pid 与事实，给 Claude 行补事实，记录 PID+启动时间，调用 `annotate` |
| `TaskPulse/DaemonClient.swift` | 抽出 `Session`；新增 `stop(threadId:turnId:cleanBackground:)`，先确认线程仍为 `active`，再发 `turn/interrupt`（可选 `thread/backgroundTerminals/clean`），轮询到不再 `active`，最长 6 秒 |
| `TaskPulse/TaskControl.swift` | `TaskActions`（可观察：`lastResult`、`pending`；`panelActions`）、`TaskController`（执行与日志）、`LiveProcess`（PID+启动时间标识的进程、后代、持锁检查） |
| `TaskPulse/TaskPulseApp.swift` | `Monitor.collector` 公开；AppDelegate 创建 `TaskActions` 并注入 `.environment(\.panelActions, …)` 与 `.environment(actions)` |

**给界面的接口**

- 行上显示 `row.controls` 里的按钮，`row.orphanReasons` 非空时显示原因（第一条最强）。
- 点击调用 `@Environment(\.panelActions) var actions` 的 `actions.perform(control, row)`；`terminate` 先弹确认框。操作在后台队列执行，不阻塞界面。
- 结果：`@Environment(TaskActions.self) private var taskActions: TaskActions?`（用可选形式，预览渲染时没有注入）。`taskActions?.lastResult` 是最近一次结果（`succeeded`、`message` 一行中文、`threadId`、`at`）；`taskActions?.pending.contains(row.id)` 为真时该行按钮应禁用并显示进行中。
- 操作成功后，任务会在下一次采集（≤ 2 秒）从列表消失或进入异常中断区，不需要界面主动刷新。

## 实测（2026-11-22，Codex CLI 0.167.2，守护进程 0.171.0，Claude Code 2.1.330）

所有测试任务都在 `/tmp/tp004` 下用一次性提示启动，未触碰负责人的任务。

| 场景 | 操作 | 实测结果 |
| --- | --- | --- |
| `codex exec` 运行 `sleep 300` | `kill -INT` | 约 5 秒后写入 `turn_aborted`（`reason: interrupted`）并退出，`sleep` 一并结束 |
| `codex exec` 运行 `sleep 301` | `kill -TERM` | 立即退出，**不写** `turn_aborted`，`sleep 301` 被 launchd 收养继续运行（孤岛） |
| TUI 自托管（`-c`）运行 `sleep 303` | `kill -INT` | TUI 立即退出，**不写** `turn_aborted`，`sleep 303` 成为孤儿 |
| 守护进程托管的 TUI 运行 `sleep 302` | 关窗（`kill -HUP` TUI） | TUI 退出，线程在守护进程里仍 `active`，`sleep 302` 继续由守护进程运行 |
| 同上 | `turn/interrupt` | 返回 `{}`，写入 `turn_aborted`，线程变 `idle`；**`sleep 302` 仍在运行**（Codex 设计：「Any running unified exec processes may still be running in the background」） |
| 同上 | `thread/backgroundTerminals/clean` | 返回 `{}`，`sleep 302` 结束 |
| 守护进程托管的 TUI 等审批时关窗（负责人遇到的情形） | `turn/interrupt` | 关窗后线程一直 `waitingOnApproval`；中断后写入 `turn_aborted`、变 `idle`，命令未执行 |
| `claude -p` 前台运行等待脚本 | `kill -TERM` | Claude 退出并带走自己的 shell 与 `sleep` |
| 桌面端 | `open codex://threads/<id>` | ChatGPT 切到前台（`lsappinfo front` 由「微信」变为「ChatGPT」），桌面 app-server 随即打开该线程的锁和 rollout，说明打开的是这条对话 |
| 守护进程空闲线程 | 无 | 没有订阅者的空闲线程约 40 秒后被卸载，相关 MCP 进程随之退出 |

通过 TaskPulse 自己的代码（把 `TaskControl.swift`、`Collector.swift` 等与 Core 一起编译成测试程序，先采集，再按目录选行调用 `TaskController.perform`）走查：

```
ROW …dcea… codex exec pid=80828 controls=[interrupt, terminate] reasons=["启动它的终端或程序已退出，进程已被系统收养（父进程为 launchd）"]
RESULT ok=true 5.1s 已中断「请只运行一条 shell 命令：sleep 305，…」：codex exec 记录了中断并退出
RESULT ok=true 5.7s 已结束「请只运行一条 shell 命令：sleep 306，…」：codex exec 记录了中断并退出
ROW …a2e3… codex terminal pid=82330 controls=[terminate] reasons=[]
RESULT ok=true 0.4s 已结束「运行 sleep 307」：进程已退出；另结束了 3 个遗留的子进程
ROW …ae50… codex daemon pid=47005 controls=[interrupt, terminate] reasons=[]          ← 终端还开着
ROW …ae50… codex daemon pid=47005 … reasons=["没有找到这个目录的 Codex 终端，窗口已关闭，任务仍在后台守护进程里运行"]   ← 关窗后
RESULT ok=true 0.0s 已结束「执行 sleep 308」：已结束本轮，并清理了这条对话留在后台的命令；对话保留
RESULT ok=true 0.0s 已中断「运行 touch approval-probe.txt」：已中断本轮，对话保留；…   ← 等审批时中断，终端显示 Conversation interrupted，文件未创建
ROW 186be992… claude exec pid=91297 controls=[terminate] reasons=["启动它的终端或程序已退出，进程已被系统收养（父进程为 launchd）"]
RESULT ok=true 1.0s 已结束「请用 Bash 工具前台运行 ./wait304.sh…」：进程已退出      ← claude -p 及其 sleep 全部结束
VERIFY refused: 这是共享的 Codex 宿主进程，结束它会影响其他对话      ← 把桌面行伪装成 exec 只做校验，不发信号
VERIFY refused: 任务信息已过期，请等面板刷新后再试                  ← 换成另一个 PID
```

## 验收

| 在真实 Mac 上操作 | 预期结果 |
| --- | --- |
| 默认启动终端任务，运行长命令后关掉窗口 | 2 秒内该行显示「没有找到这个目录的 Codex 终端…」，按钮有中断和结束 |
| 点「结束」并确认 | 本轮写入 `turn_aborted`，长命令结束，计数下降，面板显示成功结果，`actions.log` 多一行 |
| 终端任务等审批时关窗，点「中断」 | 写入 `turn_aborted`，命令未执行，计数下降 |
| 后台启动 `codex exec` 后关掉启动它的终端 | 该行显示「启动它的终端或程序已退出…」；点「中断」后 10 秒内退出 |
| 带 `-c` 启动的终端任务点「结束」 | 进程和它启动的命令全部结束，`ps` 里没有遗留 |
| 客户端任务点「打开」 | ChatGPT 切到前台并打开这条对话 |
| 等审批超过 10 分钟 / 30 分钟无新记录 | 分别显示对应原因 |
| `make lint`、`make check` | 通过，包含 004 的全部断言 |

## 已知不足

- ~~**桌面端接手的残留轮次**：一轮在 TUI 中被杀掉（没有 `turn_aborted`）后，如果桌面端打开这条对话，桌面 app-server 会持有线程锁，001 的规则会把它当作仍在运行的客户端任务。TaskPulse 正在运行时能凭「同一轮换了托管进程」标出「本轮实际已停止」；若 TaskPulse 是之后才启动的，只能等 30 分钟无新记录的提示。桌面端不会自动释放这类线程，守护进程的 `thread/archive` 也因「already has an active writer」拒绝。建议 001 后续考虑把这条判据从「提示」升级为「不计数」，由核心决策会话定。~~ **已解决（2026-11-26）**：负责人决定升级为「不计数」。带「本轮由已退出的进程发起…」原因的行（同一轮换了 PID，或托管进程启动晚于本轮 2 秒以上）由 `TaskManagement.isCounted` 判为不计数，`Snapshot.count`、菜单栏 `MenuStatus`、面板顶部数字和局域网计数共用 `Snapshot.countedTasks`；这一行仍留在任务列表里显示原因。检查：「同一轮先后由两个 PID 托管时不计入菜单栏数字和 --snapshot 的 count」「托管进程晚于本轮开始 2 秒以上时不计数，恰好 2 秒仍计数」「不计数的重新打开轮次仍留在面板列表，原因写明本轮实际已停止」「正常运行、等你确认，以及仅因父进程为 launchd、没有终端或 30 分钟无新记录而可能被遗忘的任务照常计数」「坏输入：缺少托管进程的 PID 与事实时不判为重新打开，照常计数」「Codex 会话目录夹具：终端发起的轮次被桌面端重新打开后，列表保留一行但计数为 0」。仍有的局限：TaskPulse 在接手之后才启动、且接手进程（如早已开着的桌面端）启动早于本轮时，两条证据都没有，这一项仍计数，只能等 30 分钟无新记录的提示。
- 守护进程线程的「中断」与终端里按 Esc 一致，后台命令可能仍在运行；要彻底停掉需用「结束」。**接受，不做**：这是守护进程中断请求本身的语义；要停掉后台命令已有「结束」可用。
- 守护进程线程与终端窗口的对应靠工作目录匹配，同目录开着别的终端时不会报「没有终端」。**接受，不做**：守护进程不提供线程与终端窗口的对应关系，只能按目录匹配；同目录有终端时少报孤岛，比误报后让用户结束仍在用的任务更安全。
- 客户端任务没有中断入口，只能打开对话后在桌面端处理。**接受，不做**：桌面端没有可供外部调用的中断接口，向共享宿主发信号会影响其他对话，违反本需求的安全规则。
- Claude 没有中断，也没有打开窗口；Claude 若通过 node 启动（路径不含 claude），会被可执行文件校验拒绝。**接受，不做**：Claude Code 没有可供外部调用的中断或打开接口；放宽可执行文件校验会削弱「只对 codex、claude 进程发信号」的安全规则。
- 打开桌面端对话会把 ChatGPT 切到前台，这是 `codex://` 深链的行为。**接受，不做**：切到前台由系统打开深链时决定，TaskPulse 无法控制，且只在用户点「打开」时发生。

## 进展

- 2026-11-22　立项并完成首版。实测各托管方式的信号与守护进程请求（见「实测」）；Core 中加入孤岛判定、控制项与信号安全校验；实现 `TaskControl.swift`、`DaemonClient.stop`、LockScanner 的进程事实与终端客户端、Collector 填充与 AppDelegate 注入；001 的只读约定改为「采集只读，用户点击后才发送单次操作」。`taskpulse-check` 新增 004 断言（每条孤岛判据及其边界、每种托管方式的控制项、PID 复用、共享宿主、非本人进程、非 codex/claude、不再持锁）。测试进程已全部清理（`ps` 中没有 `/tmp/tp004` 相关进程，守护进程已卸载全部测试线程）。遗留一项显示：深链实测时桌面端打开了测试线程 `01a20135…`（`/tmp/tp004/tui3dir`，其上一轮被 SIGINT 杀死、没有结束事件），桌面 app-server 一直持有它的锁，面板因此显示一条客户端任务，没有任何进程在跑；它会在桌面端释放该线程（如重启桌面端）后消失，见「已知不足」第一条。`make lint` 通过，`make check` 249 项通过。
- 2026-11-25　时长文字统一：Core 新增 `durationText(minutes:)`（不足 60 分钟写「N 分钟」，满 60 分钟写「X 小时 Y 分钟」，Y 为 0 时只写「X 小时」），「等你确认已 …」「…没有新记录」、001/003 的「…无新记录」和异常中断区的「…前」都改用它；阈值、计时口径与向下取整不变。`taskpulse-check` 新增 4 项，原「等你确认已 66 分钟」改为「等你确认已 1 小时 6 分钟」；`make lint` 通过，`make check` 253 项通过。
- 2026-11-26　「已知不足」第一条改为不计数：Core 新增 `TaskManagement.reopenedReason`、`TaskManagement.isCounted` 与 `Snapshot.countedTasks`，`--snapshot` 的 `count`、菜单栏数字与无障碍文字、面板顶部数字和局域网 `count`/`waitingCount` 都不再计入带「本轮由已退出的进程发起…」原因的行，这一行仍留在任务列表里；判据（换 PID、托管进程晚于本轮 2 秒以上）与 10、30 分钟阈值不变。README「计数口径」改写并写明 TaskPulse 启动晚于接手时的局限，ReadmeChecks 对应断言随之更新。`ManagementChecks` 新增 6 项；`make lint` 通过，`make check` 312 项通过。
- 2026-11-26　新增 `DesignDocChecks.swift`：扫描 `docs/todo/*/design.md` 的「已知不足」「后续（本期未做）」，每条须标「已解决」并用「」引用 `taskpulse-check` 中存在的检查名，或写「接受，不做」并给出理由；002、003、本文各 5 条补上处置，本节第一条原样保留。新增 7 项检查（真实文档 2 项、临时目录夹具 5 项）；`make lint` 通过，`make check` 364 项通过。
- 2026-11-26　守护进程超时检查：`DaemonClient`（含 `Session`、`UnixWebSocket`）移入 `TaskPulseCore`，`status`、`stop` 的超时改为可注入参数，默认仍为 1 秒和 6 秒，`stop` 的超时文案按注入秒数生成（默认仍为「守护进程 6 秒内未确认停止」）；`poll` 到时返回 0 时改为按超时处理，此前这种情况下 `stop` 会误报「连不上终端守护进程」。`Sources/TaskPulse/DaemonClient.swift` 只留说明注释，供 `scripts/check-workflow.py` 按名编译。新增 `DaemonChecks.swift`，用 `/tmp` 下的临时 Unix socket 和后台线程冒充守护进程，覆盖接受连接但不回应、握手回应 200 或 accept 头不符、socket 路径不存在、initialize 成功后 `thread/read` 不回应，以及未连接状态交给 `TaskSummary` 后的计数与等待。新增 11 项检查；本轮工作环境无法执行命令，`make check`（预计 375 项）与 `make lint` 的结果以执行机记录为准。
