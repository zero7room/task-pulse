# 编码结果

## Agent 总结

我没有改任何文件，这一单还没完成：这个工作树的版本不对，而我的 git 命令都被拦下了，没法切到正确的提交。

## 发生了什么

- **工作树停在旧基线 0407d01**，不是 4430de6。`Sources/taskpulse-check/` 里没有 cfc41ad 带进来的 `StepChecks.swift`；`Sources/TaskPulseCore/Notifications.swift` 里没有 `orphan` 规则；`design.md` 的「进展」只有第 57 行，没有本单追加的那一行。
- **git 命令都要审批**：`git log`、`git status`、`git rev-parse HEAD` 都返回 "requires approval"。文件工具被限定在工作树内，也读不到 `.git` 指向的 HEAD 文件。
- 所以我没法把工作树切到 4430de6，也就没法只改那一行。
- 我也没有照上一轮的 diff 手工重做改动：这样改完缺 cfc41ad 的基线改动，做不到「其余文件与 4430de6 一致」，而本单要求代码和检查都不动。
- 没有运行 `make check` 和 `make lint`，也没有提交。

## 需要协调方做的

1. 允许我在工作树里执行 git 命令（`git checkout 4430de6`、`git status`、`git diff`），或者直接把工作树换成 4430de6。
2. 处理好之后我只改那一行，再重跑 `make check` 和 `make lint`。
3. 是否提交需要定一下：本单要求「改完提交」，但标准交付规则写的是不提交、由执行机记录。我默认不提交。

## 准备换上的这一行

把 4430de6 中 `docs/todo/006_notifications/design.md` 第 58 行整行换成：

```
- 2026-11-26　新增「可能被遗忘」通知：Core 增加 NotificationKind.orphan、notifyOrphan 开关键（未设置时为开启）和纯函数 NotificationRules.orphan，按（任务, 原因）的上升沿判定，原因里的时长变化不算新原因；去重状态改为按种类分别记录首轮基线；WaitingNotifier 每轮先执行 waiting 规则，再执行 orphan 规则；面板底部增加「可能被遗忘时通知」开关。新增 18 项检查（均在 NotificationChecks.swift）；make check 348 项通过，make lint 通过。
```

348 项是执行机上的结果。

## 设计决定

- **改法**：照约定的格式写「日期、改了什么、新增几项检查、make check N 项通过」，改动描述保留原样。去掉了 0407d01、324 项、重放、kit-check 钥匙串、未跑到主检查这些说法。
- **不手工重做改动**：只要工作树的基线不对，手工照搬 diff 的结果就不可能和 4430de6 一致，所以宁可先停下来。
- **待定**：一是 git 权限或工作树版本，二是要不要提交。

## 基线

main · 0407d01c6415f742d2e45ec70f20f09e9a9f064e

## 代码分支与提交

auto-harness/a77b7ecbf3a747a60bfa521e1fd10384-code · 80c4d75d99b6a66cc88ee451333bb7b44392ddf8

https://github.com/zero7room/task-pulse/compare/0407d01c6415f742d2e45ec70f20f09e9a9f064e...80c4d75d99b6a66cc88ee451333bb7b44392ddf8

## diffstat

```
无改动
```

## diff

```diff

```

## 技能

起步：std-coding、std-testing

执行中加载：无

## 执行机独立验证

["make", "check"] · 退出码 0

```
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
PASS README 说明「等你确认」通知的时机、启动不通知和面板开关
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
INFO Codex 50 MB 冷启动：尾部 3178882 字节 0.000631583 秒，开头 105973217 字节 0.131921167 秒
PASS Codex 50 MB rollout 冷启动，开始事件靠近尾部时读取不超过 4 MiB
PASS Codex 50 MB rollout 冷启动，开始事件靠近开头时读取不超过 104 MiB
PASS Codex 50 MB rollout 冷启动识别最后一轮的 turn id 和起点
PASS Codex 50 MB rollout 冷启动耗时低于阈值（尾部 2 秒，开头 20 秒）
INFO Claude 50 MB 冷启动：尾部 7341553 字节 0.001155792 秒，开头 105940672 字节 0.181822958 秒
PASS Claude 50 MB 会话记录冷启动，提问靠近尾部时读取不超过 8 MiB
PASS Claude 50 MB 会话记录冷启动，提问靠近开头时读取不超过 104 MiB
PASS Claude 50 MB 会话记录冷启动识别最后的提问和标题
PASS Claude 50 MB 会话记录冷启动耗时低于阈值（尾部 2 秒，开头 20 秒）
PASS 冷启动合成文件读完即删除
PASS 30 个 Codex 和 30 个 Claude 会话冷启动：Codex 30 项进行中，Claude 25 项进行中、5 项中断
INFO 60 个会话无变化的增量轮：0 字节 0.003616209 秒
PASS 60 个会话无变化的增量轮读取 0 字节，结果与冷启动相同
PASS 60 个会话无变化的增量轮耗时低于 0.25 秒
PASS Codex 缓存不超过会话数：读取器、目录文件、目录候选、标题、中断记录都不超过 30，日期目录不超过 14
PASS Claude 缓存不超过会话数：会话记录、对话读取器、中断记录都不超过 30
PASS 删除 10 个 Codex 会话后，对应的读取器和标题已清除
PASS 删除 10 个 Claude 会话后，对应的会话记录、对话读取器和中断记录已清除
PASS 删除 10 个会话后，两边各缓存元素数都不超过 20
PASS 删除后 Codex 15 项进行中、5 项仅失去锁的显示为中断，Claude 20 项进行中
PASS 缓存检查的合成文件用完即删除
PASS 线程从未等待变为等待时恰好发 1 条通知，文案为中文并含任务标题
PASS 持续等待的后续轮次不再通知，退出等待后再次进入时再发 1 条
PASS 启动第一轮已在等待的任务不通知，之后持续等待也不补发
PASS 第一轮没有任务时只建立基线，下一轮新出现的等待任务照常通知
PASS 开关关闭时任何轮次都不通知
PASS 关闭期间已在等待的任务，打开开关后不补发，之后重新进入等待才通知
PASS 通知开关默认开启，存为关闭后读出关闭，非布尔值按开启处理
PASS 消失的线程在下一轮从去重状态清除，状态元素数不超过本轮任务数
PASS 线程消失后再以等待状态出现时视为新进入，发 1 条
PASS 坏输入：空白标题用「未命名任务」，同一线程重复出现只发 1 条
PASS 同一轮 200 项同时进入等待各发 1 条，按任务顺序，标识互不相同
PASS 只有 bundle 标识不为空时才允许调用系统通知
PASS 检查程序没有 bundle 标识，不会触发系统通知
合计 306 PASS，0 FAIL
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
[2/27] Compiling TaskPulseCore ThreadState.swift
[3/28] Emitting module TaskPulseCore
[4/28] Compiling TaskPulseCore RolloutEvent.swift
[5/28] Compiling TaskPulseCore Snapshot.swift
[6/28] Compiling TaskPulseCore TaskManagement.swift
[7/28] Compiling TaskPulseCore Notifications.swift
[8/28] Compiling TaskPulseCore RolloutCatalog.swift
[9/28] Compiling TaskPulseKit Pairing.swift
[10/28] Compiling TaskPulseKit Protocol.swift
[11/28] Compiling TaskPulseCore SessionCaches.swift
[12/28] Compiling TaskPulseKit Feed.swift
[13/28] Compiling TaskPulseKit Client.swift
[14/28] Compiling TaskPulseKit Display.swift
[15/28] Emitting module TaskPulseKit
[16/28] Compiling TaskPulseKit Discovery.swift
[17/28] Compiling TaskPulseCore ToolCall.swift
[18/28] Compiling TaskPulseCore TaskSummary.swift
[19/28] Compiling TaskPulseCore JSONLines.swift
[20/28] Compiling TaskPulseCore LockOwner.swift
[21/28] Compiling TaskPulseCore ClaudeSession.swift
[22/28] Compiling TaskPulseCore DisplayText.swift
[23/33] Compiling TaskPulseLAN LocalNetwork.swift
[24/33] Compiling TaskPulseLAN PairingAuthority.swift
[25/33] Emitting module TaskPulseLAN
[26/33] Compiling TaskPulseLAN HTTP.swift
[27/33] Compiling TaskPulseLAN LANServer.swift
[28/61] Compiling TaskPulse PanelPreview.swift
[29/61] Compiling TaskPulse PulseStrip.swift
[30/62] Emitting module TaskPulse
[31/62] Compiling TaskPulse RolloutCatalog.swift
[32/62] Compiling TaskPulse TaskControl.swift
[33/62] Compiling TaskPulse Launcher.swift
[34/62] Compiling TaskPulse LockScanner.swift
[35/62] Compiling TaskPulse ClaudeCollector.swift
[36/62] Compiling TaskPulse Collector.swift
[37/62] Compiling TaskPulse DaemonClient.swift
[38/62] Compiling TaskPulse LANService.swift
[39/62] Compiling TaskPulse WaitingNotifier.swift
[40/62] Compiling taskpulse_check ReadmeChecks.swift
[41/62] Compiling taskpulse_check ReviewChecks.swift
[42/62] Compiling taskpulse_check PerfChecks.swift
[43/62] Compiling taskpulse_check LANChecks.swift
[44/62] Compiling taskpulse_check NotificationChecks.swift
[45/62] Compiling taskpulse_check ManagementChecks.swift
[46/62] Emitting module taskpulse_check
[47/62] Compiling taskpulse_check ClaudeChecks.swift
[48/62] Compiling taskpulse_check main.swift
[49/61] Compiling TaskPulse NotificationFooter.swift
[50/61] Compiling TaskPulse PairingFooter.swift
[51/61] Compiling TaskPulse PanelActions.swift
[52/61] Compiling TaskPulse PanelView.swift
[53/61] Compiling TaskPulse TaskPulseApp.swift
[54/61] Compiling TaskPulse PanelInteraction.swift
[54/61] Linking taskpulse-check
[55/61] Applying taskpulse-check
[57/61] Compiling TaskPulse TaskRowView.swift
[58/61] Compiling TaskPulse Theme.swift
[58/60] Linking TaskPulse
[59/60] Applying TaskPulse
Build complete! (5.40s)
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
Build complete! (1.38s)
```
