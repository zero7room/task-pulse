# 编码结果

## Agent 总结

## 总结

时长文字现在由 TaskPulseCore 里唯一一个函数生成，所有显示「N 分钟」的地方都改成调用它。`make check` 共 253 项通过、0 失败（taskpulse-check；另外 TaskPulseKit 的 22 项和 check-workflow 也都通过），`make lint` 也通过。

**分支与提交**：当前是游离 HEAD（不在任何分支上），基于 `main` 的 `3334415`。改动没有提交，按约定由执行机提交，所以还没有新的提交哈希。

### 改了什么
- **新增函数** `Sources/TaskPulseCore/DisplayText.swift`：`public func durationText(minutes: Int) -> String`。
  - 不足 60 分钟写「N 分钟」。
  - 满 60 分钟写「X 小时 Y 分钟」；Y 为 0 时只写「X 小时」。
  - 传入的分钟数由调用方按原来的方式向下取整，函数本身不再取整。
- **改为调用该函数的四个文件**：
  - `TaskManagement.swift`：「等你确认已 …」「…没有新记录」。
  - `TaskSummary.swift`（Codex）和 `ClaudeSession.swift`（Claude）：「· …无新记录」。
  - `PanelView.swift`：异常中断区的「…前」。这处是相对时间，不在需求点名的例子里，但它也是「N 分钟」式的时长显示，按验收第 3 条一并改了。
- **没有改动**：阈值（10 分钟、30 分钟、120 秒）、计时口径、界面布局、TaskPulseLAN、Apple/TaskPulseKit。
- **diff 摘要**：8 个源码文件，+21/−6。另外更新了 `README.md`，以及 001、003、004 三份 design.md 的「进展」各追加一行。
- **核对**：在 `Sources` 里搜索 `) 分钟`，只剩新函数里的两处。

### 为什么
原来的写法在超过一小时后会显示「66 分钟」这样的数字，不好读。改成统一入口后格式一致，以后也只需要改一处。

### 怎样验证
新增 4 项检查：
1. `时长文字：59、60、66、120、125 分钟依次为「59 分钟」「1 小时」「1 小时 6 分钟」「2 小时」「2 小时 5 分钟」`
2. `无新记录满一小时的孤岛原因按小时显示`（正好 60 分钟显示「1 小时没有新记录」，65.98 分钟向下取整为「1 小时 5 分钟没有新记录」）
3. `Codex 静默满一小时按小时显示，零分钟省略`（含 2 小时 4 分钟与 2 小时 5 分钟的边界）
4. `Claude 静默超过一小时按「小时 分钟」注明`

更新了 1 项原有检查：`等待中的任务不按无新记录提示` 的期望值，从「等你确认已 66 分钟」改为「等你确认已 1 小时 6 分钟」。阈值相关的原有检查（10 分钟、30 分钟、120 秒、向下取整）没改，仍然通过。

### 已知不足
- 异常中断区的「…前」只在 `PanelView` 里，没有单独的检查覆盖；而且这一区 10 分钟后就会移出，实际不会显示到小时。
- `PanelPreview.swift` 里的预览示例是固定文字，都不到 60 分钟，所以没改。
- iPhone/Watch 端（TaskPulseKit）只是取出 Mac 端传来的文字，按要求没有改动。
- 没有启动真实应用看界面，只验证了文字。

## 基线

main · 33344155d239cba16b40d81fb439e76dd4417058

## 代码分支与提交

auto-harness/7cac55c9b9f9d790b2a513d4460d5c9c-code · 06cfda8b5cf3786db864840e247b2d4a2c1cf1ff

https://github.com/zero7room/task-pulse/compare/33344155d239cba16b40d81fb439e76dd4417058...06cfda8b5cf3786db864840e247b2d4a2c1cf1ff

## diffstat

```
 README.md                                      | 2 +-
 Sources/TaskPulse/PanelView.swift              | 2 +-
 Sources/TaskPulseCore/ClaudeSession.swift      | 2 +-
 Sources/TaskPulseCore/DisplayText.swift        | 7 +++++++
 Sources/TaskPulseCore/TaskManagement.swift     | 4 ++--
 Sources/TaskPulseCore/TaskSummary.swift        | 2 +-
 Sources/taskpulse-check/ClaudeChecks.swift     | 1 +
 Sources/taskpulse-check/ManagementChecks.swift | 6 +++++-
 Sources/taskpulse-check/ReviewChecks.swift     | 3 +++
 docs/todo/001_codex_menu_bar/design.md         | 1 +
 docs/todo/003_claude_monitor/design.md         | 1 +
 docs/todo/004_task_management/design.md        | 1 +
 12 files changed, 25 insertions(+), 7 deletions(-)

```

## diff

```diff
diff --git a/README.md b/README.md
index b900093..c4ef6cc 100644
--- a/README.md
+++ b/README.md
@@ -4,6 +4,6 @@
 
 启动后会弹出一次面板。图标首次出现在菜单栏右侧系统图标旁；想换位置，按住 ⌘ 拖动即可，位置会被记住。任何时候按 ⌃⌥⌘T 都能打开或收起面板，图标被刘海挡住时会改为在右上角弹出浮动面板。重复打开 TaskPulse 只会弹出面板，不会再开一份。
 
-菜单栏数字是正在运行的 Codex 任务数。出现举手图标时，有任务等你确认。点开可看任务标题、来源、项目目录、当前活动和本轮耗时。两分钟没有新记录时，活动旁会标出时长，任务仍计数。
+菜单栏数字是正在运行的 Codex 任务数。出现举手图标时，有任务等你确认。点开可看任务标题、来源、项目目录、当前活动和本轮耗时。两分钟没有新记录时，活动旁会标出时长，任务仍计数。不足一小时写「N 分钟」，满一小时写「X 小时 Y 分钟」（整点只写「X 小时」）。
 
 客户端任务和带 `-c` 启动的自托管终端任务都读不到命令审批，需回原窗口查看。没有会话记录的临时对话不计数。TaskPulse 不估算进度或剩余时间。
diff --git a/Sources/TaskPulse/PanelView.swift b/Sources/TaskPulse/PanelView.swift
index ee2826f..09aef56 100644
--- a/Sources/TaskPulse/PanelView.swift
+++ b/Sources/TaskPulse/PanelView.swift
@@ -213,7 +213,7 @@ struct PanelView: View {
     }
 
     private func ago(_ seconds: TimeInterval) -> String {
-        seconds < 60 ? "刚刚" : "\(Int(seconds / 60)) 分钟前"
+        seconds < 60 ? "刚刚" : "\(durationText(minutes: Int(seconds / 60)))前"
     }
 
     // MARK: Footer
diff --git a/Sources/TaskPulseCore/ClaudeSession.swift b/Sources/TaskPulseCore/ClaudeSession.swift
index d203414..37bfbc6 100644
--- a/Sources/TaskPulseCore/ClaudeSession.swift
+++ b/Sources/TaskPulseCore/ClaudeSession.swift
@@ -456,7 +456,7 @@ public struct ClaudeSummary {
             } else {
                 activity = turn?.tools.last?.activity ?? turn?.commentary ?? "进行中"
                 let quiet = now - lastEventAt
-                if turn != nil, quiet >= 120 { activity += " · \(Int(quiet / 60)) 分钟无新记录" }
+                if turn != nil, quiet >= 120 { activity += " · \(durationText(minutes: Int(quiet / 60)))无新记录" }
             }
             let surface = record.surface
             var row = TaskRow(threadId: record.sessionId, turnId: turnID, title: title, hosting: surface.hosting,
diff --git a/Sources/TaskPulseCore/DisplayText.swift b/Sources/TaskPulseCore/DisplayText.swift
index ba7a8f5..183a355 100644
--- a/Sources/TaskPulseCore/DisplayText.swift
+++ b/Sources/TaskPulseCore/DisplayText.swift
@@ -1,5 +1,12 @@
 import Foundation
 
+/// The single place that words a duration. `minutes` is already rounded down by the caller.
+public func durationText(minutes: Int) -> String {
+    if minutes < 60 { return "\(minutes) 分钟" }
+    let hours = minutes / 60, rest = minutes % 60
+    return rest == 0 ? "\(hours) 小时" : "\(hours) 小时 \(rest) 分钟"
+}
+
 extension String {
     var taskTitle: String {
         let text = trimmingCharacters(in: .whitespacesAndNewlines)
diff --git a/Sources/TaskPulseCore/TaskManagement.swift b/Sources/TaskPulseCore/TaskManagement.swift
index 5adb034..25a9cef 100644
--- a/Sources/TaskPulseCore/TaskManagement.swift
+++ b/Sources/TaskPulseCore/TaskManagement.swift
@@ -109,9 +109,9 @@ public struct TaskManagement {
         }
         let quiet = now - row.lastEventAt
         if row.waiting, quiet >= waitingLimit {
-            reasons.append("等你确认已 \(Int(quiet / 60)) 分钟")
+            reasons.append("等你确认已 \(durationText(minutes: Int(quiet / 60)))")
         } else if !row.waiting, quiet >= quietLimit {
-            reasons.append("\(Int(quiet / 60)) 分钟没有新记录")
+            reasons.append("\(durationText(minutes: Int(quiet / 60)))没有新记录")
         }
         return reasons
     }
diff --git a/Sources/TaskPulseCore/TaskSummary.swift b/Sources/TaskPulseCore/TaskSummary.swift
index 22ea923..9013da3 100644
--- a/Sources/TaskPulseCore/TaskSummary.swift
+++ b/Sources/TaskPulseCore/TaskSummary.swift
@@ -133,7 +133,7 @@ public struct TaskSummary {
             let waiting = turn.waitingForInput || approval || (terminalStatus && daemon.userInput.contains(id))
             var activity = turn.activity(waiting: waiting, approval: approval)
             let quiet = now - turn.lastEventAt
-            if !waiting, quiet >= 120 { activity += " · \(Int(quiet / 60)) 分钟无新记录" }
+            if !waiting, quiet >= 120 { activity += " · \(durationText(minutes: Int(quiet / 60)))无新记录" }
             tasks.append(TaskRow(threadId: id, turnId: turn.id, title: title, hosting: hosting, source: hosting.source,
                                  approvalReadable: terminalStatus || hosting == .exec, lastEventAt: turn.lastEventAt,
                                  cwd: state.meta.cwd, activity: activity, waiting: waiting, startedAt: turn.startedAt,
diff --git a/Sources/taskpulse-check/ClaudeChecks.swift b/Sources/taskpulse-check/ClaudeChecks.swift
index b6c85f4..1145ff3 100644
--- a/Sources/taskpulse-check/ClaudeChecks.swift
+++ b/Sources/taskpulse-check/ClaudeChecks.swift
@@ -117,6 +117,7 @@ func checkClaude(_ dir: URL) throws {
     check("Claude 通知开启新一轮，从新起点计时", row?.startedAt == 1100 && row?.turnId == "1/3" && row?.elapsedSeconds == 30)
     check("Claude 非人工输入不作标题，回退到目录与短 id", row?.title == "花园 x · c1aude00")
     check("Claude 两分钟无新记录时注明", rows([record("busy")], now: 1225).tasks.first?.activity == "进行中 · 2 分钟无新记录")
+    check("Claude 静默超过一小时按「小时 分钟」注明", rows([record("busy")], now: 5100).tasks.first?.activity == "进行中 · 1 小时 6 分钟无新记录")
 
     // Title order: custom title, user-set name, AI title, prompt.
     try add([try line(["type": "ai-title", "aiTitle": "花园巡检", "sessionId": session])])
diff --git a/Sources/taskpulse-check/ManagementChecks.swift b/Sources/taskpulse-check/ManagementChecks.swift
index 2059aec..e33821e 100644
--- a/Sources/taskpulse-check/ManagementChecks.swift
+++ b/Sources/taskpulse-check/ManagementChecks.swift
@@ -24,7 +24,11 @@ func checkManagement() {
           && reasons(row(.daemon, waiting: true), now: 1600) == ["等你确认已 10 分钟"])
     check("不在等待且满 30 分钟无新记录才提示", reasons(row(.client), now: 2799).isEmpty
           && reasons(row(.client), now: 2800) == ["30 分钟没有新记录"])
-    check("等待中的任务不按无新记录提示", reasons(row(.daemon, waiting: true), now: 5000) == ["等你确认已 66 分钟"])
+    check("等待中的任务不按无新记录提示", reasons(row(.daemon, waiting: true), now: 5000) == ["等你确认已 1 小时 6 分钟"])
+    check("时长文字：59、60、66、120、125 分钟依次为「59 分钟」「1 小时」「1 小时 6 分钟」「2 小时」「2 小时 5 分钟」",
+          [59, 60, 66, 120, 125].map { durationText(minutes: $0) } == ["59 分钟", "1 小时", "1 小时 6 分钟", "2 小时", "2 小时 5 分钟"])
+    check("无新记录满一小时的孤岛原因按小时显示", reasons(row(.client), now: 4600) == ["1 小时没有新记录"]
+          && reasons(row(.client), now: 4959) == ["1 小时 5 分钟没有新记录"])
     let adopted = HostFacts(startedAt: 800, parentPID: 1, hasTerminal: false)
     check("exec 父进程为 launchd 时提示启动方已退出",
           reasons(row(.exec), adopted).first?.hasPrefix("启动它的终端或程序已退出") == true)
diff --git a/Sources/taskpulse-check/ReviewChecks.swift b/Sources/taskpulse-check/ReviewChecks.swift
index 6a1ee53..ff996a9 100644
--- a/Sources/taskpulse-check/ReviewChecks.swift
+++ b/Sources/taskpulse-check/ReviewChecks.swift
@@ -52,6 +52,9 @@ func checkQuietTurns(_ dir: URL) throws {
     check("119.999 秒没有静默提示", try row(at: 240.124).activity == "正在核对。")
     check("恰好 120 秒追加提示且继续计数", try row(at: 240.125).activity == "正在核对。 · 2 分钟无新记录")
     check("分钟向下取整", try row(at: 359.99).activity.hasSuffix(" · 3 分钟无新记录"))
+    check("Codex 静默满一小时按小时显示，零分钟省略", try row(at: 3720.125).activity == "正在核对。 · 1 小时无新记录"
+          && row(at: 7620.124).activity == "正在核对。 · 2 小时 4 分钟无新记录"
+          && row(at: 7620.125).activity == "正在核对。 · 2 小时 5 分钟无新记录")
     check("等待状态抑制静默提示", try row(at: 1000, waiting: true).activity == "等你确认")
     try record("agent_message", ["phase": "commentary", "message": "::a\n\n  ::b"], stamp: "1970-01-01T00:05:59Z")
     check("全是指令时保留上次过程说明，新记录清除静默提示", try row(at: 360).activity == "正在核对。")
diff --git a/docs/todo/001_codex_menu_bar/design.md b/docs/todo/001_codex_menu_bar/design.md
index cec126d..20346d8 100644
--- a/docs/todo/001_codex_menu_bar/design.md
+++ b/docs/todo/001_codex_menu_bar/design.md
@@ -154,3 +154,4 @@
   复核：`make lint`、`make check` 通过。
 - 2026-11-22　指挥会话统一验收（002 局域网端、003 Claude 监控、004 任务管理、界面第三轮及三处返修合并后）：`make lint` 通过，`make check` 249 项全部通过；Claude 快照与 `scripts/claude-truth.py` 逐项一致（3 个会话的状态、计数、本轮起点全部相同）；局域网服务无 token、假 token 均返回 401，写操作返回 405，Bonjour 可发现；静默部署后实测：面板打开 30 秒 CPU 0.72 秒（约 2.4%），收起后稳定期 90 秒 0.47 秒（约 0.5%）；打开面板前后前台应用均为 iTerm2，不抢焦点。设计图见 `shots/ui-v3-*.png`。待负责人实机确认：展开详情时不再闪烁（由界面线程修复，指挥会话无屏幕录制权限，无法逐帧核对）。
 - 2026-11-22　负责人反馈：「有的时候会这样」，截图中窗口比内容高，内容被顶到上方，只露出底栏，下面是空白。指挥会话判断原因：窗口高度在 `layout()` 过程中被修改，AppKit 不保证按新尺寸再排一次版，画面停在旧排版上；另外弹出时内容还没渲染就先测量了。修复（`GlassPanel`/`AppDelegate`）：内容固定按自身理想高度测量（`fixedSize`），上报值不会回显窗口高度；每次改完窗口尺寸都强制重新排版，在排版过程中就推迟到这一轮结束后再做；每次快照刷新时自愈核对窗口、宿主视图和内容三者的高度；弹出时先打开内容，下一轮运行循环再测量和定位。实测：连续开关 5 次，上沿均为 y=39，高度 390–394，跟随内容变化，`make check` 249 项通过。
+- 2026-11-25　「N 分钟无新记录」和异常中断区的「N 分钟前」满 60 分钟后改写为「X 小时 Y 分钟」（Y 为 0 时只写「X 小时」），统一由 Core 的 `durationText(minutes:)` 生成，详见 004 进展同日条目。
diff --git a/docs/todo/003_claude_monitor/design.md b/docs/todo/003_claude_monitor/design.md
index f276cc5..5dca7ab 100644
--- a/docs/todo/003_claude_monitor/design.md
+++ b/docs/todo/003_claude_monitor/design.md
@@ -73,6 +73,7 @@
 
   此前 03:22 一次：指挥会话本轮已结束但有 3 个后台子代理，快照为「正在等待 3 个后台子代理」并计一项；auto-harness 为 `idle` 不计；另有一个真实 `claude -p` 运行显示为「Claude · 终端 · print」，起点一致。
 - 2026-11-22　探针会话对照（`CLAUDE_CONFIG_DIR=/tmp/ccprobe`，快照用 `TASKPULSE_CLAUDE_HOME=/tmp/ccprobe`）：交互会话弹 Bash 权限框时快照为「等你确认：工具权限」、`waiting=true`；批准后变 `idle` 并移除；同时跑一个 `claude -p` 执行 `sleep 12`，两行并存且起点与真值一致；`SIGKILL` 掉 `-p` 进程后记录仍为 `busy`，快照不计数并列入异常中断；伪造一条 pid 指向存活的非 Claude 进程、`procStart` 不符的记录，同样不计数。
+- 2026-11-25　Claude 行的「N 分钟无新记录」满 60 分钟后写成「X 小时 Y 分钟无新记录」，与 Codex 共用 `durationText(minutes:)`，新增检查「Claude 静默超过一小时按「小时 分钟」注明」。
 
 ## 已知不足
 
diff --git a/docs/todo/004_task_management/design.md b/docs/todo/004_task_management/design.md
index c05dc7d..2670205 100644
--- a/docs/todo/004_task_management/design.md
+++ b/docs/todo/004_task_management/design.md
@@ -137,3 +137,4 @@ VERIFY refused: 任务信息已过期，请等面板刷新后再试
 ## 进展
 
 - 2026-11-22　立项并完成首版。实测各托管方式的信号与守护进程请求（见「实测」）；Core 中加入孤岛判定、控制项与信号安全校验；实现 `TaskControl.swift`、`DaemonClient.stop`、LockScanner 的进程事实与终端客户端、Collector 填充与 AppDelegate 注入；001 的只读约定改为「采集只读，用户点击后才发送单次操作」。`taskpulse-check` 新增 004 断言（每条孤岛判据及其边界、每种托管方式的控制项、PID 复用、共享宿主、非本人进程、非 codex/claude、不再持锁）。测试进程已全部清理（`ps` 中没有 `/tmp/tp004` 相关进程，守护进程已卸载全部测试线程）。遗留一项显示：深链实测时桌面端打开了测试线程 `01a20135…`（`/tmp/tp004/tui3dir`，其上一轮被 SIGINT 杀死、没有结束事件），桌面 app-server 一直持有它的锁，面板因此显示一条客户端任务，没有任何进程在跑；它会在桌面端释放该线程（如重启桌面端）后消失，见「已知不足」第一条。`make lint` 通过，`make check` 249 项通过。
+- 2026-11-25　时长文字统一：Core 新增 `durationText(minutes:)`（不足 60 分钟写「N 分钟」，满 60 分钟写「X 小时 Y 分钟」，Y 为 0 时只写「X 小时」），「等你确认已 …」「…没有新记录」、001/003 的「…无新记录」和异常中断区的「…前」都改用它；阈值、计时口径与向下取整不变。`taskpulse-check` 新增 4 项，原「等你确认已 66 分钟」改为「等你确认已 1 小时 6 分钟」；`make lint` 通过，`make check` 253 项通过。

```

## 执行机独立验证

["make", "check"] · 退出码 0

```
PASS 索引标题清除嵌套标记和首尾空白，再按字符截短
PASS 纯标记线程名回退到用户消息
PASS 测试子进程不增加计数
PASS 过程说明只取 commentary
PASS 耗时从 started_at 的秒数计算
PASS 重启保留起点和已用时
PASS 无用户消息时用目录与短 id
PASS 本轮第一条真实用户消息第一行
PASS 守护进程托管的普通终端
PASS exec 子命令来源
PASS 应用内可执行路径优先
PASS 终端审批置顶并继续计数计时
PASS 桌面私有审批不从守护进程推断
PASS 守护进程报告等待输入，保留计数
PASS 守护进程断线清除审批状态并保持计数
PASS 自定义安装目录的 ChatGPT 客户端优先于 app-server 参数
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
PASS 本轮首条消息先去除标题标记和空白，再截四十字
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
合计 253 PASS，0 FAIL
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
[2/24] Compiling TaskPulseCore ThreadState.swift
[3/25] Compiling TaskPulseCore TaskManagement.swift
[4/25] Compiling TaskPulseCore RolloutEvent.swift
[5/25] Compiling TaskPulseCore LockOwner.swift
[6/25] Compiling TaskPulseCore Snapshot.swift
[7/25] Compiling TaskPulseKit Pairing.swift
[8/25] Compiling TaskPulseKit Display.swift
[9/25] Compiling TaskPulseKit Feed.swift
[10/25] Compiling TaskPulseKit Client.swift
[11/25] Compiling TaskPulseKit Discovery.swift
[12/25] Compiling TaskPulseKit Protocol.swift
[13/25] Emitting module TaskPulseKit
[14/25] Compiling TaskPulseCore TaskSummary.swift
[15/25] Compiling TaskPulseCore ToolCall.swift
[16/25] Compiling TaskPulseCore JSONLines.swift
[17/25] Emitting module TaskPulseCore
[18/25] Compiling TaskPulseCore ClaudeSession.swift
[19/25] Compiling TaskPulseCore DisplayText.swift
[20/30] Compiling TaskPulseLAN PairingAuthority.swift
[21/30] Compiling TaskPulseLAN LocalNetwork.swift
[22/30] Compiling TaskPulseLAN HTTP.swift
[23/30] Emitting module TaskPulseLAN
[24/30] Compiling TaskPulseLAN LANServer.swift
[25/53] Compiling TaskPulse PairingFooter.swift
[26/53] Compiling TaskPulse PanelActions.swift
[27/54] Compiling TaskPulse Theme.swift
[28/54] Compiling taskpulse_check ClaudeChecks.swift
[29/54] Emitting module taskpulse_check
[30/54] Compiling taskpulse_check main.swift
[31/54] Compiling taskpulse_check LANChecks.swift
[32/54] Compiling taskpulse_check ManagementChecks.swift
[33/54] Compiling taskpulse_check ReviewChecks.swift
[34/53] Compiling TaskPulse ClaudeCollector.swift
[35/53] Compiling TaskPulse Collector.swift
[35/53] Linking taskpulse-check
[36/53] Applying taskpulse-check
[38/53] Compiling TaskPulse Launcher.swift
[39/53] Compiling TaskPulse LockScanner.swift
[40/53] Compiling TaskPulse PanelInteraction.swift
[41/53] Compiling TaskPulse PanelPreview.swift
[42/53] Compiling TaskPulse DaemonClient.swift
[43/53] Compiling TaskPulse LANService.swift
[44/53] Compiling TaskPulse TaskControl.swift
[45/53] Compiling TaskPulse TaskPulseApp.swift
[46/53] Compiling TaskPulse PanelView.swift
[47/53] Compiling TaskPulse RolloutCatalog.swift
[48/53] Compiling TaskPulse PulseStrip.swift
[49/53] Emitting module TaskPulse
[50/53] Compiling TaskPulse TaskRowView.swift
[50/52] Linking TaskPulse
[51/52] Applying TaskPulse
Build complete! (4.72s)
swift build --package-path Apple/TaskPulseKit -Xswiftc -warnings-as-errors
[0/1] Planning build
Building for debugging...
[0/4] Write swift-version--1AB21518FC5DEDBE.txt
[2/11] Compiling TaskPulseKit Pairing.swift
[3/11] Compiling TaskPulseKit Protocol.swift
[4/11] Compiling TaskPulseKit Feed.swift
[5/11] Compiling TaskPulseKit Display.swift
[6/11] Emitting module TaskPulseKit
[7/11] Compiling TaskPulseKit Client.swift
[8/11] Compiling TaskPulseKit Discovery.swift
[9/13] Compiling taskpulsekit_check main.swift
[10/13] Emitting module taskpulsekit_check
[10/12] Linking taskpulsekit-check
[11/12] Applying taskpulsekit-check
Build complete! (1.31s)
```
