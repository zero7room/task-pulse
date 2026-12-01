# 008 Antigravity 异常中断检测、单元测试与工作流 TTY 隔离

状态：已放行

**目标**　让 Antigravity 会话监控在可靠性与自动化验证上与 Codex、Claude Code 对齐：修复 `scripts/check-workflow.py` 在交互式终端（TTY）下运行时因子进程继承控制终端导致 `hosting` 误判的问题；为 `AGYSessions` 增加 10 分钟异常中断检测与缓存回收；新增 `Sources/taskpulse-check/AGYChecks.swift` 覆盖核心状态流转与坏输入。

**完成信号**　在带 TTY 的终端执行 `make check` 与 `make lint` 全部通过；当 Antigravity 活动会话在数据库仍为 `RUNNING`/`BUSY`/`CANCELING` 时宿主进程意外退出（锁消失），`AGYSessions.poll` 将其纳入 `interrupted`（`agent == .agy`，原因沿用「进程已退出，未正常结束」），保留 10 分钟后移出，宿主重新持锁或会话回到 `IDLE` 时立即清除；`AGYChecks.swift` 至少新增 12 项检查覆盖正常轮询、子代理、等待/取消、异常中断、坏输入与缓存回收。

**起步计划**　先修复 `scripts/check-workflow.py` 中 `helper` 与 `desktop_helper` 启动参数（`start_new_session=True`）；再重构 `AGYSessions.poll` 返回 `TaskList`（含 `tasks` 与 `interrupted`）并参考 `TaskSummary` 实现 10 分钟异常中断追踪与缓存清理；接着在 `Collector.swift` 合并 `agy` 的 `interrupted` 列表；最后新增 `Sources/taskpulse-check/AGYChecks.swift` 并在 `main.swift` 注册。

## 改动范围（touches）

- `scripts/check-workflow.py`
- `Sources/TaskPulseCore/AGYSessions.swift`
- `Sources/TaskPulse/Collector.swift`
- `Sources/taskpulse-check/AGYChecks.swift`（新增）
- `Sources/taskpulse-check/main.swift`（末尾追加注册调用）
- `docs/todo/008_agy_interrupted_and_checks/design.md`

## 设计要点

1. **TTY 隔离（`scripts/check-workflow.py`）**：
   - 模拟 CLI 无终端进程 `helper` 启动时传入 `start_new_session=True`，确保即使在交互式终端中运行 `make check`，`PROC_FLAG_CONTROLT` 也不被继承，`hosting` 稳定判定为 `exec`。
2. **Antigravity 异常中断（`AGYSessions.swift`）**：
   - 在 `AGYSessions` 内部维护活跃主会话记录（`seen`）与中断记录（`losses: [String: InterruptedRow]`），并在每轮清理已经结束或超过 10 分钟（600 秒）的条目，确保缓存元素数有界。
   - 当某条主会话（非子代理）在上一轮曾被某个宿主持有、本轮数据库状态仍为活动（`RUNNING`/`BUSY`/`CANCELING` 或 `not_fully_idle = 1`）但 `hosts` 中已无持锁进程时，生成 `InterruptedRow(threadId: threadPrefix + id, turnId: ..., title: ..., interruptedAt: now, agent: .agy)`，在 600 秒内返回于 `interrupted`。
   - 一旦会话回到 `IDLE`、`killed = 1`、数据库记录消失、或宿主重新持锁，立即从 `losses` 移除。
   - `AGYSessions.poll` 返回 `TaskList`（含 `tasks` 与 `interrupted`），`Collector.swift` 将各客户端的 `interrupted` 一并归入 `Snapshot.interrupted` 并按 `(interruptedAt, threadId)` 降序排序。
3. **单元测试（`AGYChecks.swift`）**：
   - 使用临时 SQLite 数据库与合成 `transcript.jsonl`，覆盖：
     - 正常主会话与子代理识别（含 `includingSubagents: false` 过滤）、标题提取（`<USER_REQUEST>` 与回退）
     - `WAITING` 状态、取消状态 `CANCELING`、多宿主同对话处理
     - 宿主退出后进入 `interrupted`、10 分钟内保留、满 10 分钟移出、重新持锁或回到 `IDLE` 立即清除
     - 子代理宿主消失不产生主列表异常中断
     - 坏输入：非法 UUID、损坏/截断的 `transcript.jsonl`、缺失数据库返回空、不可读路径抛错
     - 缓存回收：会话结束后 `transcripts` 与中断状态不再增长

## 不做

- 不修改 Antigravity 桌面端或 CLI 的任何本地文件。
- 不为 Antigravity 增加中断或结束进程的发信号操作（仍保持只读监听）。
- 不修改局域网协议或手机端。

## 进展

- 2026-12-01　立项，纳入 Wave 1 并发执行。
- 2026-12-01　完成 `scripts/check-workflow.py` TTY 隔离（`start_new_session=True`）与 `AGYInterruptedProbe` 实测、`AGYSessions.poll` 返回 `TaskList` 及 10 分钟异常中断检测与缓存回收、`Collector.swift` 中断合并、以及 `AGYChecks.swift` 16 项单元测试并注册到 `main.swift`。
