# 编码结果

## Agent 总结

我把 `docs/todo/001_codex_menu_bar/design.md` 里 2026-11-26 那条进展改成了执行机实测的结果。`make check` 和 `make lint` 都已在本机跑过，退出码都是 0，通过数仍是 292。

**改了什么**
- 删掉了"本单执行环境无法运行命令……待执行机运行 `make check` 后补记"这句。
- 换成："make check 292 项通过，make lint 通过。增量轮实测：60 个会话读取 0 字节、约 0.0046 秒；耗时阈值 0.25 秒，不小于实测值的 5 倍。"原句已写明新增 10 项检查，这里保留，句式沿用前几条。

**为什么**
上一单的环境跑不了命令，这条进展里还留着待补记的内容。现在按执行机给出的证据补上：292 PASS、0 FAIL，增量轮 0 字节、0.004575167 秒，lint 退出码 0。

**怎么验证**
- `make check`：退出码 0，taskpulse-check「合计 292 PASS，0 FAIL」，`check-workflow.py` 也全部通过。这次本机测得增量轮 0 字节、0.0032 秒，0.25 秒的阈值仍远大于实测值的 5 倍。
- `make lint`：退出码 0，在 `-warnings-as-errors` 下主包和 `Apple/TaskPulseKit` 都编译通过。
- `git diff --stat`：只改了 `design.md` 的 1 行（增 1 删 1）。代码、检查、阈值、README 和 Makefile 都没动，没有删除或放宽任何检查。

**已知不足**
文档里写的约 0.0046 秒是执行机的实测值，本机这次测得 0.0032 秒，增量轮耗时每次运行会有波动。改动未提交。

## 基线

auto-harness/3e3f094f57ca0533191fe45dd7028dfe-code · ffd53b6e53089e20d18be02cc2e5ccf5acc8fe77

## 代码分支与提交

auto-harness/3c63231671056a0a120ed5198b929822-code · 3b8a92a0daa3bca2bce2cbd44516a7af1d2fbdfb

https://github.com/zero7room/task-pulse/compare/ffd53b6e53089e20d18be02cc2e5ccf5acc8fe77...3b8a92a0daa3bca2bce2cbd44516a7af1d2fbdfb

## diffstat

```
 docs/todo/001_codex_menu_bar/design.md | 2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)

```

## diff

```diff
diff --git a/docs/todo/001_codex_menu_bar/design.md b/docs/todo/001_codex_menu_bar/design.md
index d73924e..878db59 100644
--- a/docs/todo/001_codex_menu_bar/design.md
+++ b/docs/todo/001_codex_menu_bar/design.md
@@ -158,4 +158,4 @@
 - 2026-11-25　README 补齐已上线的用户可见行为：Codex 与 Claude Code 分开的计数口径（桌面端接手的残留轮次目前仍计入数字，面板标出原因）、等你确认与 2/30 分钟无新记录提示、读不到审批或记录时的文案、孤岛原因及查看方法、中断与结束的条件和安全规则、手机配对/重置/关闭局域网、操作日志位置；新增 `ReadmeChecks.swift` 9 项检查；make check 266 项通过。
 - 2026-11-25　Core 读取器加只读的累计读取字节计数：`LineCursor`、`RolloutReader`、`ThreadNames`、`ClaudeTranscriptReader` 的 `bytesRead` 覆盖所有 FileHandle 读取（含冷启动回扫和 readLine），读取逻辑和偏移不变；新增 `PerfChecks.swift` 7 项检查（Codex rollout、Claude 会话记录、thread names 无变化读 0 字节、追加 N 字节恰读 N 字节，以及冷启动读取计入计数）；make check 273 项通过。
 - 2026-11-25　`PerfChecks.swift` 新增 50 MB 冷启动检查 `checkColdStartPerf`，共 9 项（Codex 4 项、Claude 4 项、合成文件读完即删除 1 项，Claude 部分见 003 同日条目）；make check 282 项通过，make lint 通过。合成文件写在 `.build` 下的临时目录，`TASKPULSE_CODEX_HOME`/`TASKPULSE_CLAUDE_HOME` 指向该目录，读完即删除；读取量通过 `RolloutReader.bytesRead` 断言，并断言识别出最后一轮的 turn id 和起点。Codex 实测：开始事件靠近尾部时读取 3178882 字节、约 0.0006 秒，靠近开头时读取 105973217 字节、约 0.124 秒（一次倒序回扫加一次正向回放）；读取上限分别为 4 MiB 和 104 MiB；耗时阈值尾部 2 秒、开头 20 秒，均不小于实测值的 5 倍。Core 读取算法未改。
-- 2026-11-26　两个采集器的会话缓存移入 Core：`RolloutCatalog` 迁到 `TaskPulseCore`，新增 `CodexSessions`（rollout 读取器、14 天目录索引、thread names）和 `ClaudeSessions`（会话记录、对话读取器），`Collector`/`ClaudeCollector` 只调用它们，并给各缓存及 `TaskSummary`/`ClaudeSummary` 的中断记录加只读元素数接口。补一条清理规则：已失去锁的 Codex 线程，rollout 文件被删除后，下一轮即丢弃其读取器（原先会作为中断行留到 10 分钟后）。`PerfChecks.swift` 新增 `checkSessionCaches` 10 项检查：`.build` 下临时目录合成 30 个 Codex rollout 和 30 个 Claude 会话，冷启动一轮、无变化增量轮（断言读 0 字节、耗时低于 0.25 秒）、各缓存不超过会话数，删除 10 个会话后断言对应条目清除、各缓存不超过 20，合成文件用完即删除。本单执行环境无法运行命令，增量轮实测耗时和 make check 通过数待执行机运行 `make check` 后补记。
+- 2026-11-26　两个采集器的会话缓存移入 Core：`RolloutCatalog` 迁到 `TaskPulseCore`，新增 `CodexSessions`（rollout 读取器、14 天目录索引、thread names）和 `ClaudeSessions`（会话记录、对话读取器），`Collector`/`ClaudeCollector` 只调用它们，并给各缓存及 `TaskSummary`/`ClaudeSummary` 的中断记录加只读元素数接口。补一条清理规则：已失去锁的 Codex 线程，rollout 文件被删除后，下一轮即丢弃其读取器（原先会作为中断行留到 10 分钟后）。`PerfChecks.swift` 新增 `checkSessionCaches` 10 项检查：`.build` 下临时目录合成 30 个 Codex rollout 和 30 个 Claude 会话，冷启动一轮、无变化增量轮（断言读 0 字节、耗时低于 0.25 秒）、各缓存不超过会话数，删除 10 个会话后断言对应条目清除、各缓存不超过 20，合成文件用完即删除；make check 292 项通过，make lint 通过。增量轮实测：60 个会话读取 0 字节、约 0.0046 秒；耗时阈值 0.25 秒，不小于实测值的 5 倍。

```

## 执行机独立验证

["make", "check"] · 退出码 0

```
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
PASS Codex rollout 冷启动回扫的读取计入字节计数
PASS Codex rollout 无变化时，一轮读取 0 字节
PASS Codex rollout 追加 N 字节后，这一轮读取恰好 N 字节
PASS Claude 会话记录无变化时，读取 0 字节
PASS Claude 会话记录追加 N 字节后，读取恰好 N 字节
PASS thread names 无变化时，读取 0 字节
PASS thread names 追加 N 字节后，读取恰好 N 字节
INFO Codex 50 MB 冷启动：尾部 3178882 字节 0.000711375 秒，开头 105973217 字节 0.1281045 秒
PASS Codex 50 MB rollout 冷启动，开始事件靠近尾部时读取不超过 4 MiB
PASS Codex 50 MB rollout 冷启动，开始事件靠近开头时读取不超过 104 MiB
PASS Codex 50 MB rollout 冷启动识别最后一轮的 turn id 和起点
PASS Codex 50 MB rollout 冷启动耗时低于阈值（尾部 2 秒，开头 20 秒）
INFO Claude 50 MB 冷启动：尾部 7341553 字节 0.001360375 秒，开头 105940672 字节 0.178722042 秒
PASS Claude 50 MB 会话记录冷启动，提问靠近尾部时读取不超过 8 MiB
PASS Claude 50 MB 会话记录冷启动，提问靠近开头时读取不超过 104 MiB
PASS Claude 50 MB 会话记录冷启动识别最后的提问和标题
PASS Claude 50 MB 会话记录冷启动耗时低于阈值（尾部 2 秒，开头 20 秒）
PASS 冷启动合成文件读完即删除
PASS 30 个 Codex 和 30 个 Claude 会话冷启动：Codex 30 项进行中，Claude 25 项进行中、5 项中断
INFO 60 个会话无变化的增量轮：0 字节 0.002990916 秒
PASS 60 个会话无变化的增量轮读取 0 字节，结果与冷启动相同
PASS 60 个会话无变化的增量轮耗时低于 0.25 秒
PASS Codex 缓存不超过会话数：读取器、目录文件、目录候选、标题、中断记录都不超过 30，日期目录不超过 14
PASS Claude 缓存不超过会话数：会话记录、对话读取器、中断记录都不超过 30
PASS 删除 10 个 Codex 会话后，对应的读取器和标题已清除
PASS 删除 10 个 Claude 会话后，对应的会话记录、对话读取器和中断记录已清除
PASS 删除 10 个会话后，两边各缓存元素数都不超过 20
PASS 删除后 Codex 15 项进行中、5 项仅失去锁的显示为中断，Claude 20 项进行中
PASS 缓存检查的合成文件用完即删除
合计 292 PASS，0 FAIL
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
[2/26] Compiling TaskPulseCore RolloutEvent.swift
[3/27] Compiling TaskPulseCore RolloutCatalog.swift
[4/27] Compiling TaskPulseCore ThreadState.swift
[5/27] Compiling TaskPulseCore TaskManagement.swift
[6/27] Compiling TaskPulseCore Snapshot.swift
[7/27] Compiling TaskPulseCore SessionCaches.swift
[8/27] Compiling TaskPulseKit Feed.swift
[9/27] Compiling TaskPulseKit Protocol.swift
[10/27] Compiling TaskPulseKit Display.swift
[11/27] Compiling TaskPulseKit Pairing.swift
[12/27] Compiling TaskPulseKit Client.swift
[13/27] Emitting module TaskPulseKit
[14/27] Compiling TaskPulseKit Discovery.swift
[15/27] Compiling TaskPulseCore ToolCall.swift
[16/27] Compiling TaskPulseCore TaskSummary.swift
[17/27] Compiling TaskPulseCore JSONLines.swift
[18/27] Compiling TaskPulseCore LockOwner.swift
[19/27] Emitting module TaskPulseCore
[20/27] Compiling TaskPulseCore ClaudeSession.swift
[21/27] Compiling TaskPulseCore DisplayText.swift
[22/32] Compiling TaskPulseLAN PairingAuthority.swift
[23/32] Compiling TaskPulseLAN LocalNetwork.swift
[24/32] Compiling TaskPulseLAN LANServer.swift
[25/32] Compiling TaskPulseLAN HTTP.swift
[26/32] Emitting module TaskPulseLAN
[27/57] Compiling TaskPulse PulseStrip.swift
[28/58] Compiling TaskPulse PairingFooter.swift
[29/58] Compiling TaskPulse PanelActions.swift
[30/58] Compiling TaskPulse ClaudeCollector.swift
[31/58] Compiling TaskPulse Collector.swift
[32/58] Compiling TaskPulse Theme.swift
[33/58] Emitting module TaskPulse
[34/58] Compiling TaskPulse PanelInteraction.swift
[35/58] Compiling TaskPulse PanelPreview.swift
[36/58] Compiling TaskPulse Launcher.swift
[37/58] Compiling TaskPulse LockScanner.swift
[38/58] Compiling TaskPulse DaemonClient.swift
[39/58] Compiling TaskPulse LANService.swift
[40/58] Compiling TaskPulse PanelView.swift
[41/58] Compiling TaskPulse RolloutCatalog.swift
[42/58] Compiling taskpulse_check PerfChecks.swift
[43/58] Compiling taskpulse_check ReadmeChecks.swift
[44/58] Compiling taskpulse_check ManagementChecks.swift
[45/58] Emitting module taskpulse_check
[46/58] Compiling taskpulse_check ClaudeChecks.swift
[47/58] Compiling taskpulse_check LANChecks.swift
[48/58] Compiling taskpulse_check ReviewChecks.swift
[49/58] Compiling taskpulse_check main.swift
[50/57] Compiling TaskPulse TaskControl.swift
[51/57] Compiling TaskPulse TaskPulseApp.swift
[51/57] Linking taskpulse-check
[52/57] Applying taskpulse-check
[54/57] Compiling TaskPulse TaskRowView.swift
[54/56] Linking TaskPulse
[55/56] Applying TaskPulse
Build complete! (5.03s)
swift build --package-path Apple/TaskPulseKit -Xswiftc -warnings-as-errors
[0/1] Planning build
Building for debugging...
[0/4] Write swift-version--1AB21518FC5DEDBE.txt
[2/11] Compiling TaskPulseKit Protocol.swift
[3/11] Compiling TaskPulseKit Feed.swift
[4/11] Compiling TaskPulseKit Pairing.swift
[5/11] Compiling TaskPulseKit Display.swift
[6/11] Emitting module TaskPulseKit
[7/11] Compiling TaskPulseKit Client.swift
[8/11] Compiling TaskPulseKit Discovery.swift
[9/13] Emitting module taskpulsekit_check
[10/13] Compiling taskpulsekit_check main.swift
[10/12] Linking taskpulsekit-check
[11/12] Applying taskpulsekit-check
Build complete! (1.20s)
```
