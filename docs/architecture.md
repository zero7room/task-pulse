# TaskPulse 架构与协议说明

TaskPulse 是一个零第三方依赖的原生 Swift / SwiftUI / AppKit 工程，面向 macOS 14+（主应用）以及 iOS 17+ / watchOS 10+（局域网伴侣端）。

## 模块结构

```text
task-pulse/
├── Package.swift                 # macOS 主包定义（Swift 5.9+）
├── Sources/
│   ├── TaskPulseCore/            # 纯逻辑与模型层：会话解析、状态归类、通知边沿、筛选、额度模型
│   ├── TaskPulseLAN/             # 局域网只读 HTTP/SSE 服务、Bonjour 广播与配对令牌鉴权
│   ├── TaskPulse/                # macOS 菜单栏应用：进程与锁扫描、采集调度、任务控制、SwiftUI 面板
│   └── taskpulse-check/          # 自动化核心逻辑、协议、性能与文档契约校验套件
├── Apple/
│   ├── TaskPulseKit/             # 跨端共享 Swift 包（macOS / iOS / watchOS）：协议模型、Bonjour 发现、SSE 客户端
│   ├── TaskPulseiOS/             # iPhone 局域网伴侣端（SwiftUI）
│   ├── TaskPulseWatch/           # Apple Watch 独立伴侣端（SwiftUI）
│   ├── Shared/                   # iOS / watchOS 共享主题与计时组件
│   └── project.yml               # XcodeGen 工程描述
├── Fixtures/                     # 合成测试夹具（JSONL）
└── scripts/
    ├── Info.plist                # macOS 应用包清单
    ├── claude-statusline.py      # Claude Code 状态栏只读转发与本地上下文/额度缓存脚本
    ├── check-workflow.py         # 端到端隔离工作流校验脚本
    ├── lan-e2e.sh                # 运行中应用的局域网 Bonjour + HTTP + SSE 端到端校验
    └── checks/                   # 进程缓存、面板交互、采集器与状态栏专项校验
```

## 采集与只读边界

1. **严格只读采集**：`Collector` 与 `ClaudeCollector` 仅读取各代理的本地只读状态，不向 Codex、Claude Code 或 Antigravity 的会话目录写入任何内容：
   - **Codex**：通过 `libproc` 核对进程持有的线程锁，结合 `~/.codex/sessions` 的增量 JSONL 读取器（`RolloutReader`）和可选的本地 app-server 守护进程 Unix Socket 读取审批状态。
   - **Claude Code**：读取 `~/.claude/sessions/<pid>.json` 在线记录并校验进程真实启动时间，结合项目转录文件与子代理旁支记录，以及可选的状态栏私有缓存（`~/Library/Caches/local.taskpulse/claude-context`）。
   - **Antigravity**：只读访问 `~/.gemini/antigravity`（桌面端）与 `~/.gemini/antigravity-cli`（CLI）的 SQLite WAL 数据库、`presence/*.lock` 锁主进程以及对话转录日志。
2. **面板隐藏零 UI 开销**：面板关闭时，后台每 2 秒仅执行轻量增量采集，用于更新菜单栏计数、通知边沿与局域网推送；面板视图模型、系统性能采样、只读终端跟踪与供应商额度轮询均在面板收起后立即停止。
3. **操作安全护栏**：`TaskActions` / `TaskManagement` 在发出任何中断或终止信号前，均强制执行：
   - 拒绝向共享宿主进程（桌面端、app-server 守护进程）发信号；
   - 仅允许向当前用户拥有的目标代理进程发信号；
   - 核对进程号（PID）与精确启动时间，防止 PID 复用误杀；
   - 终止类操作强制二次确认，并记录审计日志至 `~/Library/Logs/TaskPulse/actions.log`。

## 局域网协议与安全边界

macOS 主应用通过 `TaskPulseLAN` 在局域网暴露只读 HTTP + SSE 服务，并通过 Bonjour 广播 `_taskpulse._tcp`（默认端口 `47821`，可通过环境变量 `TASKPULSE_LAN_PORT` 覆盖，也可通过 `defaults write local.taskpulse lanEnabled -bool false` 关闭）。

### 接口清单

| 路径 | 鉴权 | 说明 |
| --- | --- | --- |
| `GET /v1/info` | 无（仅限回环与局域网地址） | 返回本机名称、协议版本等基础发现信息 |
| `POST /v1/pair` | 6 位配对码 | 校验配对码后签发 43 位随机 Bearer Token（服务端仅存摘要） |
| `GET /v1/snapshot` | `Authorization: Bearer <token>` | 获取当前主会话只读快照（首轮采集完成前返回 `503`） |
| `GET /v1/stream` | `Authorization: Bearer <token>` | Server-Sent Events（SSE）实时快照流与心跳 |

### 安全约束

- **仅限本地网络**：服务端校验对端来源，拒绝公网与 CGNAT 来源（返回 `403`）。
- **只读接口**：除 `/v1/pair` 外拒绝一切写入方法（返回 `405`），不暴露远程中断或终止能力。
- **最小信息暴露**：局域网快照仅包含主会话状态，不包含进程号（`pid`）、操作列表（`controls`）、完整家目录路径（`cwd` 仅保留目录名，正文中的家目录前缀折叠为 `~`）或供应商额度信息。
- **配对限速与一键吊销**：每 60 秒最多允许 5 次错误配对；在 Mac 面板底部重置配对码后会立即生成新码并吊销全部已签发 Token。
- **传输说明**：当前局域网服务使用明文 HTTP，请仅在可信的家庭或办公局域网内启用；不需要手机/手表端时建议关闭局域网服务。
