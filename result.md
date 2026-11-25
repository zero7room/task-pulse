# 编码结果

## Agent 总结

任务标题超过 40 个字符时，现在保留前 40 个字符并在末尾加「…」；不超过 40 个字符的原样显示。`make check`（257 PASS，0 FAIL，另有 `check-workflow.py` 的检查全部通过）和 `make lint` 都已通过。

## 改了什么
- **`Sources/TaskPulseCore/DisplayText.swift`**：`String.taskTitle` 最后一步原来直接截成 40 个字符，现在改为复用已有的 `shortened(to: 40)`。取首行、去掉 `#>-*` 前缀和首尾空白这些步骤没有动，所以长度是在清理之后才判断的。
- **`Sources/taskpulse-check/main.swift`**：新增 4 项检查，并更新 1 条旧检查（见下）。
- **`Fixtures/turn-steps.jsonl`**：更新 1 条旧期望（见下）。

## 原有期望的更新
旧期望都是按「截成 40 个字符、不加省略号」写的，新规则下末尾多一个「…」，共改了两条：
1. `main.swift`：原检查「索引标题清除嵌套标记和首尾空白，再按字符截短」，输入是 `### ` 加 41 个「苗」。期望从 40 个「苗」改成 40 个「苗」+「…」，名称改为「…再按字符截短并加省略号」。
2. `Fixtures/turn-steps.jsonl` 第 23 行：原检查「本轮首条消息先去除标题标记和空白，再截四十字」，输入首行去掉前缀后超过 40 个字符。期望的 `title` 末尾加「…」，名称改为「…再截四十字加省略号」。

**需要你知道：** 第 2 条改的是 Fixtures 里的样例文件，超出了本单「只改标题规则文件和检查文件」的范围。但这条期望不改就会失败，所以我还是改了。

## 怎样验证
新增的检查项（都通过 `TaskSummary.collect` 的索引标题走一遍实际流程）：
- 恰好 40 个字符的标题原样返回，不加省略号
- 41 个字符的标题保留前 40 个字符并加「…」
- 多行标题只取首行再截短
- 带「# 」前缀的标题先去前缀再判断长度

## 已知不足
- `README.md` 里没有提到标题截短，按本单的改动范围也没有在 `docs/todo` 里补「进展」。如果需要，可以后续在 001 号需求文档里补一行。
- 末尾的「…」也算显示长度，所以长标题最多显示 41 个字符。界面布局没有改，界面上看起来是否合适没有专门检查。
- 结束前跑 `git status` 需要授权，没有执行，改动的文件是按我自己的编辑记录列出的。

## 基线

main · 06cfda8b5cf3786db864840e247b2d4a2c1cf1ff

## 代码分支与提交

auto-harness/6f67a5accdfa0e2f366b863488d3e170-code · 0a0c626d917905c2f0799d77d418e3dfb4b23f57

https://github.com/zero7room/task-pulse/compare/06cfda8b5cf3786db864840e247b2d4a2c1cf1ff...0a0c626d917905c2f0799d77d418e3dfb4b23f57

## diffstat

```
 Fixtures/turn-steps.jsonl               |  2 +-
 Sources/TaskPulseCore/DisplayText.swift |  2 +-
 Sources/taskpulse-check/main.swift      | 10 +++++++++-
 3 files changed, 11 insertions(+), 3 deletions(-)

```

## diff

```diff
diff --git a/Fixtures/turn-steps.jsonl b/Fixtures/turn-steps.jsonl
index c28387d..2275e58 100644
--- a/Fixtures/turn-steps.jsonl
+++ b/Fixtures/turn-steps.jsonl
@@ -20,7 +20,7 @@
 {"label":"同一轮中断即移出","activity":"","event":{"type":"event_msg","payload":{"type":"turn_aborted","turn_id":"summer"}},"count":0}
 {"label":"新轮清空调用与说明并重新计时","activity":"进行中","event":{"type":"event_msg","payload":{"type":"task_started","turn_id":"autumn","started_at":190}},"startedAt":190,"elapsedSeconds":10}
 {"label":"前轮迟到的完成事件无效","activity":"进行中","event":{"type":"event_msg","payload":{"type":"task_complete","turn_id":"summer"}}}
-{"label":"本轮首条消息先去除标题标记和空白，再截四十字","activity":"进行中","event":{"type":"event_msg","payload":{"type":"user_message","message":"  > ### - *   花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花\n新的一行"}},"title":"花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花"}
+{"label":"本轮首条消息先去除标题标记和空白，再截四十字加省略号","activity":"进行中","event":{"type":"event_msg","payload":{"type":"user_message","message":"  > ### - *   花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花\n新的一行"}},"title":"花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花花…"}
 {"label":"过程说明合并换行、制表与连续空白，去成对反引号","activity":"检查 苗床 与 水量","event":{"type":"event_msg","payload":{"type":"agent_message","phase":"commentary","message":" \n检查\t`苗床`  与\n``水量``  "}}}
 {"label":"过程说明保留孤立反引号","activity":"修复 ` 的显示","event":{"type":"event_msg","payload":{"type":"agent_message","phase":"commentary","message":"修复 ` 的显示"}}}
 {"label":"跨行配对反引号只去标记","activity":"第一行 第二行","event":{"type":"event_msg","payload":{"type":"agent_message","phase":"commentary","message":"`第一行\n第二行`"}}}
diff --git a/Sources/TaskPulseCore/DisplayText.swift b/Sources/TaskPulseCore/DisplayText.swift
index 183a355..e0c670b 100644
--- a/Sources/TaskPulseCore/DisplayText.swift
+++ b/Sources/TaskPulseCore/DisplayText.swift
@@ -12,7 +12,7 @@ extension String {
         let text = trimmingCharacters(in: .whitespacesAndNewlines)
         let firstLine = text.prefix { !$0.isNewline }
         let title = firstLine.drop { $0.isWhitespace || "#>-*".contains($0) }
-        return String(title.trimmingCharacters(in: .whitespaces).prefix(40))
+        return title.trimmingCharacters(in: .whitespaces).shortened(to: 40)
     }
 
     var singleLineActivity: String {
diff --git a/Sources/taskpulse-check/main.swift b/Sources/taskpulse-check/main.swift
index c7975cc..944cda7 100644
--- a/Sources/taskpulse-check/main.swift
+++ b/Sources/taskpulse-check/main.swift
@@ -52,7 +52,15 @@ func checkSummary() throws {
     check("线程名取索引最后一条", both.tasks.map(\.title) == ["新花历", "温室检查"])
     let cleaned = summary.collect(states: states, owners: owners, daemon: online,
                                   titles: [a: " \t > ## - * 花期记录 \t ", b: "### " + String(repeating: "苗", count: 41)], now: 200)
-    check("索引标题清除嵌套标记和首尾空白，再按字符截短", cleaned.tasks.map(\.title) == ["花期记录", String(repeating: "苗", count: 40)])
+    check("索引标题清除嵌套标记和首尾空白，再按字符截短并加省略号", cleaned.tasks.map(\.title) == ["花期记录", String(repeating: "苗", count: 40) + "…"])
+    func indexTitle(_ raw: String) -> String? {
+        summary.collect(states: states, owners: owners, daemon: online, titles: [a: raw], now: 200).tasks.first?.title
+    }
+    let forty = String(repeating: "苗", count: 40)
+    check("恰好 40 个字符的标题原样返回，不加省略号", indexTitle(forty) == forty)
+    check("41 个字符的标题保留前 40 个字符并加「…」", indexTitle(forty + "芽") == forty + "…")
+    check("多行标题只取首行再截短", indexTitle(forty + "芽\n第二行") == forty + "…" && indexTitle("短标题\n" + forty + "芽") == "短标题")
+    check("带「# 」前缀的标题先去前缀再判断长度", indexTitle("# " + forty) == forty && indexTitle("## " + forty + "芽") == forty + "…")
     let emptyName = summary.collect(states: states, owners: owners, daemon: online, titles: [a: " > ### "], now: 200)
     check("纯标记线程名回退到用户消息", emptyName.tasks.first?.title == "核对春季花期")
     check("测试子进程不增加计数", both.count == 2 && both.tasks.last?.activity == "正在运行测试：make check")

```

## 执行机独立验证

["make", "check"] · 退出码 0

```
PASS 带「# 」前缀的标题先去前缀再判断长度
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
合计 257 PASS，0 FAIL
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
[2/24] Compiling TaskPulseCore DisplayText.swift
[3/25] Compiling TaskPulseKit Pairing.swift
[4/25] Compiling TaskPulseCore ThreadState.swift
[5/25] Emitting module TaskPulseCore
[6/25] Compiling TaskPulseCore Snapshot.swift
[7/25] Compiling TaskPulseCore RolloutEvent.swift
[8/25] Compiling TaskPulseCore LockOwner.swift
[9/25] Compiling TaskPulseCore TaskManagement.swift
[10/25] Compiling TaskPulseKit Display.swift
[11/25] Compiling TaskPulseKit Feed.swift
[12/25] Compiling TaskPulseKit Discovery.swift
[13/25] Compiling TaskPulseKit Client.swift
[14/25] Compiling TaskPulseCore ToolCall.swift
[15/25] Compiling TaskPulseKit Protocol.swift
[16/25] Emitting module TaskPulseKit
[17/25] Compiling TaskPulseCore JSONLines.swift
[18/25] Compiling TaskPulseCore TaskSummary.swift
[19/25] Compiling TaskPulseCore ClaudeSession.swift
[20/30] Compiling TaskPulseLAN PairingAuthority.swift
[21/30] Compiling TaskPulseLAN LocalNetwork.swift
[22/30] Emitting module TaskPulseLAN
[23/30] Compiling TaskPulseLAN HTTP.swift
[24/30] Compiling TaskPulseLAN LANServer.swift
[25/53] Compiling TaskPulse PulseStrip.swift
[26/54] Compiling TaskPulse Theme.swift
[27/54] Compiling TaskPulse PanelInteraction.swift
[28/54] Compiling TaskPulse PanelPreview.swift
[29/54] Emitting module TaskPulse
[30/54] Compiling TaskPulse PanelView.swift
[31/54] Compiling TaskPulse RolloutCatalog.swift
[32/54] Emitting module taskpulse_check
[33/54] Compiling taskpulse_check main.swift
[34/54] Compiling taskpulse_check ClaudeChecks.swift
[35/54] Compiling taskpulse_check ManagementChecks.swift
[36/54] Compiling taskpulse_check ReviewChecks.swift
[37/54] Compiling taskpulse_check LANChecks.swift
[38/53] Compiling TaskPulse DaemonClient.swift
[39/53] Compiling TaskPulse LANService.swift
[40/53] Compiling TaskPulse PairingFooter.swift
[41/53] Compiling TaskPulse PanelActions.swift
[42/53] Compiling TaskPulse ClaudeCollector.swift
[43/53] Compiling TaskPulse Collector.swift
[44/53] Compiling TaskPulse Launcher.swift
[45/53] Compiling TaskPulse LockScanner.swift
[46/53] Compiling TaskPulse TaskControl.swift
[47/53] Compiling TaskPulse TaskPulseApp.swift
[47/53] Linking taskpulse-check
[48/53] Applying taskpulse-check
[50/53] Compiling TaskPulse TaskRowView.swift
[50/52] Linking TaskPulse
[51/52] Applying TaskPulse
Build complete! (5.27s)
swift build --package-path Apple/TaskPulseKit -Xswiftc -warnings-as-errors
[0/1] Planning build
Building for debugging...
[0/4] Write swift-version--1AB21518FC5DEDBE.txt
[2/11] Compiling TaskPulseKit Pairing.swift
[3/11] Compiling TaskPulseKit Protocol.swift
[4/11] Compiling TaskPulseKit Feed.swift
[5/11] Compiling TaskPulseKit Display.swift
[6/11] Compiling TaskPulseKit Discovery.swift
[7/11] Compiling TaskPulseKit Client.swift
[8/11] Emitting module TaskPulseKit
[9/13] Emitting module taskpulsekit_check
[10/13] Compiling taskpulsekit_check main.swift
[10/12] Linking taskpulsekit-check
[11/12] Applying taskpulsekit-check
Build complete! (1.32s)
```
