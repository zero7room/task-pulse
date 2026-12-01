# TaskPulse 长期项目目标（v2：全链路闭环的多代理控制台）

状态：已达成（2026-12-01）  
制定日期：2026-12-01  
负责角色：SuperAgent（自主规划、按节奏产出小需求、并行调度独立工作区子 Agent、验证合入主分支并同步更新本机应用）

## 目标陈述

TaskPulse 让在同一台 Mac 上并行运行多个 Codex、Claude Code 与 Antigravity 任务的开发者，无需盯终端即可掌控全局：
- 看一眼菜单栏，就知道三端代理有几项在跑、哪项在等确认；
- 四类关键时刻（等你确认、可能被遗忘、本轮结束、异常中断）都有克制、独立可关的系统通知，点击通知直接打开面板并聚焦对应任务；
- 三端代理（Codex、Claude Code、Antigravity）在活动观测、异常中断识别、坏输入防护与自动化检查上口径一致；
- 任务众多时可一键搜索和筛选「需关注」任务；点开详情能看到最近记录时间、会话信息与本轮步骤；打开只读终端可按类型筛选与关键字检索；
- TaskPulse 自身轻到察觉不到，采集严格只读、不估算进度、不破坏安全规则，每次合入 `main` 后自动验证并同步更新本机运行的 `build/TaskPulse.app`。

## 成功标准（全部达成即终止迭代）

| 编号 | 成功标准 | 当前状态 | 对应需求 / 证据 |
| --- | --- | --- | --- |
| C1 | `scripts/check-workflow.py` 在交互式终端（TTY）下稳定通过；Antigravity 支持 10 分钟异常中断检测与缓存回收；新增 `AGYChecks.swift` 覆盖轮询、子代理、等待/取消、异常中断与坏输入 | met | 008 已放行（`AGYChecks.swift` 16 项 + `check-workflow.py` TTY 隔离与 `AGYInterruptedProbe` 全绿） |
| C2 | 系统通知补齐四类：「等你确认」「可能被遗忘」「本轮结束」「异常中断」，均默认开启、独立可关、边沿触发去重、启动不补发；面板底部紧凑展示四类开关与中文无障碍标签；Core 纯函数检查全覆盖 | met | 009 已放行（`NotificationChecks.swift` 48 项全绿，`NotificationFooter` 2×2 开关） |
| C3 | 详情区补齐 005 设计的 `lastEvent`（最近记录距今多久，经 `durationText` 格式化）与会话标识快捷复制，补齐详情交互按钮的中文无障碍标签，并有 Core 检查覆盖 | met | 010 已放行（`DetailChecks.swift` 13 项全绿，`TaskDetailView` 补齐「最近」与「会话」行） |
| C4 | 只读终端支持按消息类型（输入/回复/工具/输出/状态）筛选与关键字搜索，纯 Core 逻辑实现、零额外磁盘读取、不破坏自动跟随与回到底部，有检查覆盖 | met | 011 已放行（`ConsoleChecks.swift` 19 项全绿，`ConsoleFilter` 零额外读取） |
| C5 | 任务面板支持实时搜索（`/` 或 `⌘F` 聚焦，`Esc` 清空）与「仅看需关注」筛选，保留匹配子代理的父级上下文，不改变菜单栏计数且面板收起时不增加开销，有检查覆盖 | met | 012 已放行（`FilterChecks.swift` 14 项 + `BoardChecks` 键盘筛选检查全绿） |
| C6 | 点击系统通知横幅可唤起 TaskPulse 面板并直达对应任务（若任务仍在列表则自动选中展开，若已结束则打开面板），解析逻辑放在 Core 并有检查覆盖 | met | 013 已放行（`NotificationChecks.swift` 56 项全绿，`didReceive` + `openTask` 闭环） |
| C7 | 全量质量门禁与文档对齐：`README.md` 同步全部新行为（且不含禁用词）、`docs/todo/` 全部 `design.md` 通过 `DesignDocChecks`、`make check`（检查数高于基线 477）与 `make lint` 全绿，且本机 `build/TaskPulse.app` 已同步重启为最新主分支版本 | met | 014 已放行（`ReadmeChecks` 15 项 + `DesignDocChecks` 7 项 + 全量 `make check` / `make lint` 全绿，本机 `build/TaskPulse.app` 已同步） |

## 约束与不做

- 只在本机与局域网内工作：不加遥测、不访问外网、不引入第三方依赖，仅使用系统框架。
- 采集保持严格只读，不写入 Codex、Claude Code 或 Antigravity 的任何文件；不估算进度或剩余时间。
- 不在 `README.md` 中写入费用和限额相关字样（保持 `ReadmeChecks` 通过）。
- 不放宽 004 安全规则（不结束共享宿主、只对本人进程发信号、防 PID 复用、结束需二次确认、操作落日志）。
- 不修改 `Apple/TaskPulseiOS` 和 `Apple/TaskPulseWatch`；`Apple/TaskPulseKit` 若有改动须保持向后兼容并通过 `make kit-check`。
- 不删除、不放宽已有检查；`--snapshot` 与检查程序绝不触碰 `UNUserNotificationCenter`。

## 协作与节奏控制规则（参考 auto-harness 054 / 055）

1. **自增序号**：沿用 `docs/todo/NNN_主题/design.md`，从 `008` 起递增，索引统一维护于 `docs/todo/README.md`。
2. **节奏上限**：未完成/待执行的已产出小需求总数 **不超过 3 个**；每完成一波并合入主分支后，再结合真实进展校准方向并产出下一波（≤ 3 个）。
3. **并发上限**：最多 **3 个子 Agent 同时运行**，每个子 Agent 使用独立工作区（`Workspace: "share"`）和独立特性分支，且同波次子任务声明互不冲突的文件修改范围（`touches`）。
4. **合入队列与本机同步**：每个子任务完成后，由 SuperAgent 依次在主仓库变基至 `main`、运行 `make check` 与 `make lint` 验证通过后快进合入 `main`，随后执行 `make app` 并平滑重启本机运行的 `build/TaskPulse.app` 同步更新。
5. **停止条件**：所有成功标准（C1–C7）均达到 `met` 且具备实测验证证据后停止迭代并输出最终验收报告。
