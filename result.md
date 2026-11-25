# 编码结果

## Agent 总结

`make check` 也同样返回退出码 126，Bash 工具在这个环境里一条命令都执行不了（包括 `pwd`）。我没有绕过沙箱去运行，所以两条验证命令都**没有跑**。

## 改动

改了这 4 个文件，都在任务单范围内，没碰运行时代码、Makefile 和 `Apple/` 下的代码。

1. **`README.md`**：保留原有的 4 段，新增 6 节：
   - **计数口径**：分 Codex 和 Claude Code 两个小节，各写哪些计入菜单栏数字、哪些不计。
   - **等待与读不到时的显示**：「等你确认」，2 分钟和 30 分钟无新记录的提示，以及读不到审批或会话记录时显示什么、为什么。
   - **孤岛原因**：6 条原因各是什么意思，以及在面板里怎么看。
   - **中断与结束任务**：每种托管方式能用哪些操作，二次确认的方式，以及三条安全规则（不结束共享宿主、只对本人进程发信号、防 PID 复用）。
   - **手机配对与局域网**：怎么配对、重置配对和关闭局域网。
   - **操作日志**：`~/Library/Logs/TaskPulse/actions.log`，以及每行的字段。
2. **新增 `Sources/taskpulse-check/ReadmeChecks.swift`**：读仓库里的 `README.md`（路径和 `Fixtures/` 一样从仓库根算出，不读家目录），按标题切出各节，共 9 项 `check`。内容是：两种代理的口径各占一节、残留轮次的写法、等待提示、读不到时的文案、孤岛原因、中断与结束的规则、配对和关闭局域网、日志位置，最后断言 README 里没有「费用」和「限额」。
3. **`main.swift`**：在 `do` 块末尾加了 `try checkReadme()`。
4. **`docs/todo/001_codex_menu_bar/design.md`**：「进展」追加了一行，写明新增 9 项检查。因为 make check 没跑，这一行写的是「make check 待验证」，不是「N 项通过」。

## 和任务单不一致的地方，需要你决定

任务单要求写「桌面端接手的残留轮次不计入」，但代码实际上**仍然计入**：
- `TaskSummary.count` 直接取 `tasks.count`；
- `TaskManagement.annotate` 只给这一行加上原因，不把它从列表里去掉；
- 004 的「已知不足」第一条也写明了目前仍计数。

本单不能改运行时代码，所以 README 按实际行为写：「目前仍计入数字，并在这一行标出原因」。如果 TaskPulse 是后来才启动的，要等 30 分钟没有新记录才会提示。检查断言的也是这个写法。要真正做到不计入，需要另开一单改 Core。

## 每节界面字符串的来源

| 节 | 来源文件 |
| --- | --- |
| 计数口径 | `TaskPulseCore/TaskSummary.swift`（「进程已退出，未正常结束」）、`TaskManagement.swift`（接手原因）、`PanelView.swift`（「异常中断」「不计入数量，10 分钟后移出」）、`ClaudeSession.swift`；口径依据 001、003 的 design.md |
| 等待与读不到 | `TaskSummary.swift`、`ClaudeSession.swift`（等你确认、无新记录）、`Snapshot.swift`（底部说明、「?」「2?」）、`TaskRowView.swift`（「回到终端窗口确认后继续」「此任务的命令审批状态无法读取」）、`PanelView.swift`（「读不到会话记录」、读取权限提示） |
| 孤岛原因 | `TaskManagement.swift` 的 `orphanReasons`、`TaskRowView.swift`（「可能被遗忘 · …，另有 N 条」）、`PanelView.swift`（「N 项可能被遗忘」） |
| 中断与结束 | `TaskManagement.swift`（`controls`、`signalRefusal`）、`PanelInteraction.swift`（按钮名和快捷键，⌘↩ 才确认）、`TaskRowView.swift`（`TerminateConfirm`）、`TaskControl.swift`（结果文案） |
| 配对与局域网 | `PairingFooter.swift`、`LANService.swift`（`lanEnabled`、`TASKPULSE_LAN_PORT`）、002 design.md |
| 操作日志 | `TaskControl.swift`（日志路径和 `write` 的字段） |

## 验证结果和已知不足

- **`make check`：没有运行**，Bash 返回退出码 126，没有检查数。预期是 253 + 9 = 262 项。
- **`make lint`：没有运行**，原因同上。
- 新检查只人工对照过：每个断言的关键词都在对应节里找到了。Swift 能否编译、检查能否通过，都还没确认。可能出问题的地方是检查程序里引用了 `main.swift` 的全局变量 `fixtures`。
- 请在能执行命令的环境里跑 `make check` 和 `make lint`。通过后，把 001 进展行里的「make check 待验证」改成「make check N 项通过」。

## 基线

main · 0a0c626d917905c2f0799d77d418e3dfb4b23f57

## 代码分支与提交

auto-harness/0b962cc7f5716a090ad93b80d47ed554-code · caace223ab455dc1e6270374eb4c5fc7ff539529

https://github.com/zero7room/task-pulse/compare/0a0c626d917905c2f0799d77d418e3dfb4b23f57...caace223ab455dc1e6270374eb4c5fc7ff539529

## diffstat

```
 README.md                                  | 103 ++++++++++++++++++++++++++++-
 Sources/taskpulse-check/ReadmeChecks.swift |  64 ++++++++++++++++++
 Sources/taskpulse-check/main.swift         |   1 +
 docs/todo/001_codex_menu_bar/design.md     |   1 +
 4 files changed, 168 insertions(+), 1 deletion(-)

```

## diff

```diff
diff --git a/README.md b/README.md
index c4ef6cc..6a4bbe7 100644
--- a/README.md
+++ b/README.md
@@ -4,6 +4,107 @@
 
 启动后会弹出一次面板。图标首次出现在菜单栏右侧系统图标旁；想换位置，按住 ⌘ 拖动即可，位置会被记住。任何时候按 ⌃⌥⌘T 都能打开或收起面板，图标被刘海挡住时会改为在右上角弹出浮动面板。重复打开 TaskPulse 只会弹出面板，不会再开一份。
 
-菜单栏数字是正在运行的 Codex 任务数。出现举手图标时，有任务等你确认。点开可看任务标题、来源、项目目录、当前活动和本轮耗时。两分钟没有新记录时，活动旁会标出时长，任务仍计数。不足一小时写「N 分钟」，满一小时写「X 小时 Y 分钟」（整点只写「X 小时」）。
+菜单栏数字是正在运行的 Codex 和 Claude Code 任务总数。出现举手图标时，有任务等你确认。点开可看任务标题、来源、项目目录、当前活动和本轮耗时。两分钟没有新记录时，活动旁会标出时长，任务仍计数。不足一小时写「N 分钟」，满一小时写「X 小时 Y 分钟」（整点只写「X 小时」）。
 
 客户端任务和带 `-c` 启动的自托管终端任务都读不到命令审批，需回原窗口查看。没有会话记录的临时对话不计数。TaskPulse 不估算进度或剩余时间。
+
+## 计数口径
+
+### Codex
+
+计入菜单栏数字的，是同时满足以下两条的线程：
+
+- 会话记录里最后一轮已经开始，还没有结束或被中断；
+- 有一个仍在运行的 codex 进程持有这条线程的锁。
+
+计入的有：客户端（桌面端）任务、终端任务、`codex exec` 任务，以及自动化、语音对话和代理创建的线程。同一目录里的两条线程分别计数。
+
+不计入的有：
+
+- 子代理和自动审批评审，它们属于主任务内部；
+- 测试命令等工具子进程，它们不持有线程锁；
+- 没有会话记录的临时对话；
+- 进程已退出、但没有写下结束事件的轮次。这类轮次放进面板底部的「异常中断」区，标「进程已退出，未正常结束」，10 分钟后移出。
+
+桌面端接手的残留轮次：一轮在终端里被杀掉、没有写下结束事件，之后又在桌面端打开这条对话时，桌面端会持有线程锁，这一项目前仍计入数字。TaskPulse 在运行期间看到同一轮换了托管进程，会在这一行标出原因「本轮由已退出的进程发起，现在的进程只是重新打开了对话，本轮实际已停止」；如果 TaskPulse 是之后才启动的，要等 30 分钟没有新记录后才会提示。
+
+### Claude Code
+
+计入菜单栏数字的，是 `~/.claude/sessions` 里状态为「在干活」或「等你确认」、且进程仍是记录里那一个的会话，包括交互式终端会话和 `claude -p` 运行。
+
+不计入的有：
+
+- 空闲的会话，以及只剩后台 Bash 命令的会话；
+- 预启动但还没有接任务的后台工作进程；
+- 子代理、后台代理，它们在主会话进程内运行，主会话按一项计；
+- 空闲时开着本地菜单（如 `/model`）的会话；
+- 进程已退出或进程号已被别的进程占用、但记录仍显示在干活的会话。它们同样进入「异常中断」区，10 分钟后移出。
+
+## 等待与读不到时的显示
+
+- **等你确认**　任务在等你批准命令或回答提问时，这一行置顶，活动写「等你确认」，菜单栏图标换成举手图标，任务继续计数、继续计时。Codex 终端任务写「等你确认：运行 …」；Claude 写「等你确认：工具权限」「等你确认：回答提问」或「等你确认：沙箱请求」。行内提示「回到终端窗口确认后继续」（客户端任务为「回到客户端回应后继续」）。
+- **2 分钟无新记录**　任务不在等待，且最近一条记录距今满 2 分钟时，活动后注明「N 分钟无新记录」，任务仍计数。
+- **30 分钟无新记录**　满 30 分钟时，这一行标为「可能被遗忘」，原因写「N 分钟没有新记录」。长构建或 `sleep` 这类命令也会出现这条提示，它只是提醒，不会自动操作。
+- **审批读不到**　以下情况读不到命令审批，这些任务不会显示「等你确认」，面板底部各写一行说明：
+  - 「客户端任务的命令审批无法读取」：桌面端的审批在桌面端内部处理，外部读不到；
+  - 「带 -c 启动的终端任务审批无法读取」：带 `-c` 启动时终端自己托管线程，不经过守护进程；
+  - 「终端审批状态不可读」：连不上 Codex 的 app-server 守护进程，此时计数照常。
+
+  展开这类任务的详情，会看到「此任务的命令审批状态无法读取」。
+- **会话记录读不到**　`~/.codex/sessions` 读不到时，菜单栏数字改为「?」，面板写「读不到会话记录」，并提示检查 `~/.codex/sessions` 的读取权限，恢复后会自动继续。`~/.claude/sessions` 读不到时只影响 Claude：菜单栏显示已知数字加问号（如「2?」），面板底部写「Claude 会话状态不可读」。
+
+## 孤岛原因
+
+孤岛是还在运行、但已经没有人能看到或操作的任务。TaskPulse 不替你下结论，只在有证据时把原因写出来：
+
+| 原因文字 | 含义 |
+| --- | --- |
+| 本轮由已退出的进程发起，现在的进程只是重新打开了对话，本轮实际已停止 | 这一轮原来的 Codex 进程已经退出，现在持锁的是后来重新打开对话的进程（例如桌面端） |
+| 启动它的终端或程序已退出，进程已被系统收养（父进程为 launchd） | `codex exec`、带 `-c` 启动的终端或 Claude 进程的启动方已经不在了 |
+| 交互式终端已经没有控制终端，窗口可能已关闭 | 带 `-c` 启动的 Codex 终端失去了控制终端 |
+| 没有找到这个目录的 Codex 终端，窗口已关闭，任务仍在后台守护进程里运行 | 守护进程托管的线程找不到对应的终端；同一目录另开着终端时不会出现这条 |
+| 等你确认已 N 分钟 | 等你确认已满 10 分钟 |
+| N 分钟没有新记录 | 不在等待，且满 30 分钟没有新记录 |
+
+在面板中查看：
+
+- 有原因的行多一行「可能被遗忘 · 第一条原因」，有多条时后面写「另有 N 条」；面板顶部写「N 项可能被遗忘」。
+- 点这一行，或用 ↑↓ 选中后按 ↩ 或空格，展开详情，可看到全部原因、完整活动文字、完整目录和进程号。
+
+## 中断与结束任务
+
+展开一行或把鼠标移到行上，会出现这项任务可用的操作：
+
+| 托管方式 | 中断本轮（⌘.） | 结束（⌘⌫） | 打开所在窗口（⌘O） |
+| --- | --- | --- | --- |
+| Codex 客户端 | 不提供 | 不提供 | 在 Codex 客户端打开这条对话 |
+| Codex 守护进程托管的终端 | 中断本轮，对话保留；本轮启动的后台命令可能仍在运行 | 结束本轮，并清理这条对话留在后台的命令；对话保留，守护进程不动 | 不提供 |
+| `codex exec` | 发中断信号，exec 记下中断后退出 | 先发中断信号等 10 秒，未退出再结束进程，最后清理遗留的子进程 | 不提供 |
+| 带 `-c` 启动的 Codex 终端 | 不提供 | 结束进程，5 秒内未退出则强制结束，再清理遗留的子进程 | 不提供 |
+| Claude Code | 不提供 | 结束进程，5 秒内未退出则强制结束，再清理遗留的子进程 | 不提供 |
+
+不知道托管进程时，不提供任何发信号的操作。
+
+**二次确认**　点「结束进程」后，行内会展开确认，写明进程号、所属代理和来源、哪一项任务的这一轮会中止且无法撤销；同一进程还托管其他任务时一并说明。回车不会确认，要点「结束进程」按钮或按 ⌘↩；点「取消」或按 Esc 放弃。
+
+每次操作前都会重新校验，不满足就拒绝并显示原因：
+
+- **不结束共享宿主**：桌面端和 app-server 守护进程是共享宿主，结束它们会影响其他对话，TaskPulse 一律拒绝向它们发信号。守护进程托管的任务只通过守护进程请求中断或结束本轮。
+- **只对本人进程发信号**：进程必须属于当前用户，Codex 任务的可执行文件名须含 codex，Claude 任务的路径须含 claude；系统进程和 TaskPulse 自己都会被拒绝。
+- **防 PID 复用**：TaskPulse 记录了每个托管进程的进程号和启动时间，点击时重新读取，任一不同就拒绝（「进程号已被其他进程复用」）；Codex 任务还要求这个进程此刻仍持有这条线程的锁。
+
+操作在后台执行，结果在面板上显示一行，例如「已结束「…」：进程已退出」或「未能结束「…」：…」。成功后，任务会在下一次采集（2 秒内）从列表消失或进入异常中断区。
+
+## 手机配对与局域网
+
+Mac 上的 TaskPulse 在局域网内提供只读服务，供 iPhone 和 Apple Watch 查看任务，不提供任何写操作，也不返回进程号。
+
+- **配对**　面板底部一行写「手机/手表配对码 123 456」。在同一 Wi-Fi 下打开 iPhone 应用，选中这台 Mac，输入这 6 位配对码即可。手表从 iPhone 同步配对，不需要再输入。配对码保存在本机，Mac 重启后不变。
+- **重置配对**　点配对码旁的重置按钮（悬停提示「换一个配对码，已配对的手机和手表需要重新配对」），会生成新的配对码，并吊销所有已配对设备。
+- **关闭局域网**　在终端执行 `defaults write local.taskpulse lanEnabled -bool false`，然后重启 TaskPulse，局域网服务不再启动，面板底部也不再显示配对码。改回 `true` 或删除这项设置即可重新打开。
+- 服务只接受本机回环和局域网地址，每 60 秒最多允许 5 次错误配对。端口优先使用 47821，可用环境变量 `TASKPULSE_LAN_PORT` 修改。端口不可用时，底部改写「手机/手表连接未启动：端口不可用」。
+- 服务只走 HTTP，不加密：同一局域网内能抓包的人可以看到任务标题和 token。iPhone 与手表应用的安装见 [Apple/README.md](Apple/README.md)。
+
+## 操作日志
+
+每次中断、结束或打开操作（包括被拒绝的）都会在 `~/Library/Logs/TaskPulse/actions.log` 追加一行，用制表符分隔：时间、操作、对象（代理/托管方式、线程 id、进程号）、`ok` 或 `refused`、结果文字。采集本身只读，不写入 Codex 和 Claude 的任何文件。
diff --git a/Sources/taskpulse-check/ReadmeChecks.swift b/Sources/taskpulse-check/ReadmeChecks.swift
new file mode 100644
index 0000000..79dbdbb
--- /dev/null
+++ b/Sources/taskpulse-check/ReadmeChecks.swift
@@ -0,0 +1,64 @@
+import Foundation
+
+/// README sections that describe shipped, user-visible behavior. The README is read from the
+/// repository (next to Fixtures/), never from the user's home directory.
+func checkReadme() throws {
+    let url = fixtures.deletingLastPathComponent().appendingPathComponent("README.md")
+    let text = try String(contentsOf: url, encoding: .utf8)
+
+    /// Body of a heading up to the next heading of the same or higher level; empty when missing.
+    func section(_ heading: String) -> String {
+        let lines = text.components(separatedBy: "\n")
+        guard let start = lines.firstIndex(of: heading) else { return "" }
+        let level = heading.prefix { $0 == "#" }.count
+        var body = [String]()
+        for line in lines[(start + 1)...] {
+            let hashes = line.prefix { $0 == "#" }.count
+            if hashes > 0, hashes <= level, line.dropFirst(hashes).hasPrefix(" ") { break }
+            body.append(line)
+        }
+        return body.joined(separator: "\n")
+    }
+    func has(_ body: String, _ words: [String]) -> Bool {
+        !body.isEmpty && words.allSatisfy { body.contains($0) }
+    }
+
+    let counting = section("## 计数口径")
+    let codex = section("### Codex")
+    let claude = section("### Claude Code")
+    check("README 计数口径分 Codex 与 Claude Code 两节，各写计入与不计入",
+          has(counting, ["### Codex", "### Claude Code"])
+          && has(codex, ["计入", "不计入", "子代理", "临时对话", "异常中断", "10 分钟"])
+          && has(claude, ["计入", "不计入", "~/.claude/sessions", "claude -p", "空闲"]))
+    check("README 写明桌面端接手的残留轮次目前仍计入数字，并可在面板看到原因",
+          has(codex, ["桌面端接手的残留轮次", "仍计入数字",
+                      "本轮由已退出的进程发起，现在的进程只是重新打开了对话，本轮实际已停止"]))
+
+    let waiting = section("## 等待与读不到时的显示")
+    check("README 说明等你确认、2 分钟与 30 分钟无新记录的提示",
+          has(waiting, ["等你确认", "举手图标", "2 分钟", "无新记录", "30 分钟", "没有新记录"]))
+    check("README 列出读不到审批或会话记录时的显示文案",
+          has(waiting, ["客户端任务的命令审批无法读取", "带 -c 启动的终端任务审批无法读取", "终端审批状态不可读",
+                        "此任务的命令审批状态无法读取", "读不到会话记录", "「?」", "Claude 会话状态不可读"]))
+
+    let orphans = section("## 孤岛原因")
+    check("README 逐条解释孤岛原因并说明在面板中怎么查看",
+          has(orphans, ["本轮由已退出的进程发起", "启动它的终端或程序已退出，进程已被系统收养（父进程为 launchd）",
+                        "交互式终端已经没有控制终端，窗口可能已关闭",
+                        "没有找到这个目录的 Codex 终端，窗口已关闭，任务仍在后台守护进程里运行",
+                        "等你确认已 N 分钟", "N 分钟没有新记录", "可能被遗忘", "展开详情"]))
+
+    let control = section("## 中断与结束任务")
+    check("README 说明中断与结束的条件、二次确认和安全规则",
+          has(control, ["中断本轮", "结束进程", "二次确认", "⌘↩", "共享宿主", "本人进程", "当前用户",
+                        "PID 复用", "启动时间", "守护进程"]))
+
+    let lan = section("## 手机配对与局域网")
+    check("README 说明手机配对、重置配对和关闭局域网的方法",
+          has(lan, ["手机/手表配对码", "配对码", "重置", "吊销所有已配对设备",
+                    "defaults write local.taskpulse lanEnabled -bool false"]))
+
+    let log = section("## 操作日志")
+    check("README 写明操作日志的文件位置", has(log, ["~/Library/Logs/TaskPulse/actions.log", "refused"]))
+    check("README 不写费用和限额", !text.contains("费用") && !text.contains("限额"))
+}
diff --git a/Sources/taskpulse-check/main.swift b/Sources/taskpulse-check/main.swift
index 944cda7..db6f8fd 100644
--- a/Sources/taskpulse-check/main.swift
+++ b/Sources/taskpulse-check/main.swift
@@ -287,6 +287,7 @@ do {
     checkRoutes()
     try checkServer()
     if CommandLine.arguments.contains("--bonjour") { try MainActor.assumeIsolated { try checkBonjour() } }
+    try checkReadme()
 } catch { print("FAIL 读取合成夹具（\(error)）"); failed += 1 }
 print("合计 \(passed) PASS，\(failed) FAIL")
 exit(failed == 0 ? 0 : 1)
diff --git a/docs/todo/001_codex_menu_bar/design.md b/docs/todo/001_codex_menu_bar/design.md
index 20346d8..451f05e 100644
--- a/docs/todo/001_codex_menu_bar/design.md
+++ b/docs/todo/001_codex_menu_bar/design.md
@@ -155,3 +155,4 @@
 - 2026-11-22　指挥会话统一验收（002 局域网端、003 Claude 监控、004 任务管理、界面第三轮及三处返修合并后）：`make lint` 通过，`make check` 249 项全部通过；Claude 快照与 `scripts/claude-truth.py` 逐项一致（3 个会话的状态、计数、本轮起点全部相同）；局域网服务无 token、假 token 均返回 401，写操作返回 405，Bonjour 可发现；静默部署后实测：面板打开 30 秒 CPU 0.72 秒（约 2.4%），收起后稳定期 90 秒 0.47 秒（约 0.5%）；打开面板前后前台应用均为 iTerm2，不抢焦点。设计图见 `shots/ui-v3-*.png`。待负责人实机确认：展开详情时不再闪烁（由界面线程修复，指挥会话无屏幕录制权限，无法逐帧核对）。
 - 2026-11-22　负责人反馈：「有的时候会这样」，截图中窗口比内容高，内容被顶到上方，只露出底栏，下面是空白。指挥会话判断原因：窗口高度在 `layout()` 过程中被修改，AppKit 不保证按新尺寸再排一次版，画面停在旧排版上；另外弹出时内容还没渲染就先测量了。修复（`GlassPanel`/`AppDelegate`）：内容固定按自身理想高度测量（`fixedSize`），上报值不会回显窗口高度；每次改完窗口尺寸都强制重新排版，在排版过程中就推迟到这一轮结束后再做；每次快照刷新时自愈核对窗口、宿主视图和内容三者的高度；弹出时先打开内容，下一轮运行循环再测量和定位。实测：连续开关 5 次，上沿均为 y=39，高度 390–394，跟随内容变化，`make check` 249 项通过。
 - 2026-11-25　「N 分钟无新记录」和异常中断区的「N 分钟前」满 60 分钟后改写为「X 小时 Y 分钟」（Y 为 0 时只写「X 小时」），统一由 Core 的 `durationText(minutes:)` 生成，详见 004 进展同日条目。
+- 2026-11-25　README 补齐已上线的用户可见行为：Codex 与 Claude Code 分开的计数口径（桌面端接手的残留轮次目前仍计入数字，面板标出原因）、等你确认与 2/30 分钟无新记录提示、读不到审批或记录时的文案、孤岛原因及查看方法、中断与结束的条件和安全规则、手机配对/重置/关闭局域网、操作日志位置；新增 `ReadmeChecks.swift` 9 项检查；make check 待验证。

```

## 执行机独立验证

["make", "check"] · 退出码 0

```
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
合计 266 PASS，0 FAIL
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
[3/25] Compiling TaskPulseCore DisplayText.swift
[4/25] Compiling TaskPulseCore ThreadState.swift
[5/25] Emitting module TaskPulseCore
[6/25] Compiling TaskPulseCore RolloutEvent.swift
[7/25] Compiling TaskPulseKit Pairing.swift
[8/25] Compiling TaskPulseKit Feed.swift
[9/25] Compiling TaskPulseKit Protocol.swift
[10/25] Compiling TaskPulseCore Snapshot.swift
[11/25] Compiling TaskPulseCore TaskManagement.swift
[12/25] Emitting module TaskPulseKit
[13/25] Compiling TaskPulseKit Client.swift
[14/25] Compiling TaskPulseKit Display.swift
[15/25] Compiling TaskPulseKit Discovery.swift
[16/25] Compiling TaskPulseCore ToolCall.swift
[17/25] Compiling TaskPulseCore TaskSummary.swift
[18/25] Compiling TaskPulseCore JSONLines.swift
[19/25] Compiling TaskPulseCore ClaudeSession.swift
[20/30] Compiling TaskPulseLAN LocalNetwork.swift
[21/30] Compiling TaskPulseLAN PairingAuthority.swift
[22/30] Compiling TaskPulseLAN HTTP.swift
[23/30] Emitting module TaskPulseLAN
[24/30] Compiling TaskPulseLAN LANServer.swift
[25/54] Compiling TaskPulse PulseStrip.swift
[26/55] Emitting module TaskPulse
[27/55] Compiling TaskPulse Theme.swift
[28/55] Compiling TaskPulse PanelInteraction.swift
[29/55] Compiling TaskPulse PanelPreview.swift
[30/55] Compiling TaskPulse Launcher.swift
[31/55] Compiling TaskPulse LockScanner.swift
[32/55] Compiling TaskPulse ClaudeCollector.swift
[33/55] Compiling TaskPulse Collector.swift
[34/55] Compiling TaskPulse DaemonClient.swift
[35/55] Compiling TaskPulse LANService.swift
[36/55] Compiling TaskPulse PanelView.swift
[37/55] Compiling TaskPulse RolloutCatalog.swift
[38/55] Compiling TaskPulse PairingFooter.swift
[39/55] Compiling TaskPulse PanelActions.swift
[40/55] Compiling taskpulse_check main.swift
[41/55] Compiling taskpulse_check ClaudeChecks.swift
[42/55] Emitting module taskpulse_check
[43/55] Compiling taskpulse_check ReviewChecks.swift
[44/55] Compiling taskpulse_check ReadmeChecks.swift
[45/55] Compiling taskpulse_check ManagementChecks.swift
[46/55] Compiling taskpulse_check LANChecks.swift
[47/54] Compiling TaskPulse TaskControl.swift
[48/54] Compiling TaskPulse TaskPulseApp.swift
[48/54] Linking taskpulse-check
[49/54] Applying taskpulse-check
[51/54] Compiling TaskPulse TaskRowView.swift
[51/53] Linking TaskPulse
[52/53] Applying TaskPulse
Build complete! (4.45s)
swift build --package-path Apple/TaskPulseKit -Xswiftc -warnings-as-errors
[0/1] Planning build
Building for debugging...
[0/4] Write swift-version--1AB21518FC5DEDBE.txt
[2/11] Compiling TaskPulseKit Display.swift
[3/11] Emitting module TaskPulseKit
[4/11] Compiling TaskPulseKit Client.swift
[5/11] Compiling TaskPulseKit Discovery.swift
[6/11] Compiling TaskPulseKit Pairing.swift
[7/11] Compiling TaskPulseKit Protocol.swift
[8/11] Compiling TaskPulseKit Feed.swift
[9/13] Compiling taskpulsekit_check main.swift
[10/13] Emitting module taskpulsekit_check
[10/12] Linking taskpulsekit-check
[11/12] Applying taskpulsekit-check
Build complete! (1.22s)
```
