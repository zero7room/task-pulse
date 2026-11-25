# 编码结果

## Agent 总结

更正：`make check` 后来在后台跑完了，退出码 0，本机结果是 **266 PASS、0 FAIL**。上次说本机没跑完、没拿到 PASS 数，这一点现在不成立了。

**改了什么**：只改了一行，`docs/todo/001_codex_menu_bar/design.md` 第 158 行「进展」末尾的「make check 待验证」改成了「make check 266 项通过」。同一行里的「新增 `ReadmeChecks.swift` 9 项检查」和「残留轮次目前仍计入数字」的写法都没动。`git diff --stat` 显示只有这个文件变了，1 行增、1 行删。README.md、ReadmeChecks.swift、main.swift、运行时代码、`Apple/` 和 Makefile 都没碰。

**为什么改**：项目约定要求进展行写明「make check N 项通过」。原来的「待验证」和执行机记录（266 PASS、0 FAIL）对不上。

**验证结果**
- **`make check`：通过。** 退出码 0，合计 266 PASS、0 FAIL，和执行机记录一致，所以进展行里的 266 是对的。9 项 README 检查都通过了；输出里没有 FAIL 行，`check-workflow.py` 也包含在这个退出码 0 里。
- **`make lint`：通过。** 主包和 `Apple/TaskPulseKit` 两次 `-warnings-as-errors` 构建都没有报错。

这一单只改文档，没有行为变化，所以没有新增检查。

**已知不足**：kit-check 那一步（`taskpulsekit-check`）在本机跑了超过 10 分钟，最后还是通过了，但我不知道它为什么这么慢。如果别的环境也这样，`make check` 可能会超时。

## 基线

auto-harness/0b962cc7f5716a090ad93b80d47ed554-code · caace223ab455dc1e6270374eb4c5fc7ff539529

## 代码分支与提交

auto-harness/18f4bb8bb7f5e326af1ab03a8d2a8aad-code · df1f482dc9e17c11acd324db6e797fc70a837c96

https://github.com/zero7room/task-pulse/compare/caace223ab455dc1e6270374eb4c5fc7ff539529...df1f482dc9e17c11acd324db6e797fc70a837c96

## diffstat

```
 docs/todo/001_codex_menu_bar/design.md | 2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)

```

## diff

```diff
diff --git a/docs/todo/001_codex_menu_bar/design.md b/docs/todo/001_codex_menu_bar/design.md
index 451f05e..d1f27cb 100644
--- a/docs/todo/001_codex_menu_bar/design.md
+++ b/docs/todo/001_codex_menu_bar/design.md
@@ -155,4 +155,4 @@
 - 2026-11-22　指挥会话统一验收（002 局域网端、003 Claude 监控、004 任务管理、界面第三轮及三处返修合并后）：`make lint` 通过，`make check` 249 项全部通过；Claude 快照与 `scripts/claude-truth.py` 逐项一致（3 个会话的状态、计数、本轮起点全部相同）；局域网服务无 token、假 token 均返回 401，写操作返回 405，Bonjour 可发现；静默部署后实测：面板打开 30 秒 CPU 0.72 秒（约 2.4%），收起后稳定期 90 秒 0.47 秒（约 0.5%）；打开面板前后前台应用均为 iTerm2，不抢焦点。设计图见 `shots/ui-v3-*.png`。待负责人实机确认：展开详情时不再闪烁（由界面线程修复，指挥会话无屏幕录制权限，无法逐帧核对）。
 - 2026-11-22　负责人反馈：「有的时候会这样」，截图中窗口比内容高，内容被顶到上方，只露出底栏，下面是空白。指挥会话判断原因：窗口高度在 `layout()` 过程中被修改，AppKit 不保证按新尺寸再排一次版，画面停在旧排版上；另外弹出时内容还没渲染就先测量了。修复（`GlassPanel`/`AppDelegate`）：内容固定按自身理想高度测量（`fixedSize`），上报值不会回显窗口高度；每次改完窗口尺寸都强制重新排版，在排版过程中就推迟到这一轮结束后再做；每次快照刷新时自愈核对窗口、宿主视图和内容三者的高度；弹出时先打开内容，下一轮运行循环再测量和定位。实测：连续开关 5 次，上沿均为 y=39，高度 390–394，跟随内容变化，`make check` 249 项通过。
 - 2026-11-25　「N 分钟无新记录」和异常中断区的「N 分钟前」满 60 分钟后改写为「X 小时 Y 分钟」（Y 为 0 时只写「X 小时」），统一由 Core 的 `durationText(minutes:)` 生成，详见 004 进展同日条目。
-- 2026-11-25　README 补齐已上线的用户可见行为：Codex 与 Claude Code 分开的计数口径（桌面端接手的残留轮次目前仍计入数字，面板标出原因）、等你确认与 2/30 分钟无新记录提示、读不到审批或记录时的文案、孤岛原因及查看方法、中断与结束的条件和安全规则、手机配对/重置/关闭局域网、操作日志位置；新增 `ReadmeChecks.swift` 9 项检查；make check 待验证。
+- 2026-11-25　README 补齐已上线的用户可见行为：Codex 与 Claude Code 分开的计数口径（桌面端接手的残留轮次目前仍计入数字，面板标出原因）、等你确认与 2/30 分钟无新记录提示、读不到审批或记录时的文案、孤岛原因及查看方法、中断与结束的条件和安全规则、手机配对/重置/关闭局域网、操作日志位置；新增 `ReadmeChecks.swift` 9 项检查；make check 266 项通过。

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
[2/24] Compiling TaskPulseCore RolloutEvent.swift
[3/25] Compiling TaskPulseCore LockOwner.swift
[4/25] Compiling TaskPulseCore Snapshot.swift
[5/25] Compiling TaskPulseCore ThreadState.swift
[6/25] Compiling TaskPulseCore TaskManagement.swift
[7/25] Compiling TaskPulseKit Protocol.swift
[8/25] Compiling TaskPulseKit Client.swift
[9/25] Compiling TaskPulseKit Display.swift
[10/25] Compiling TaskPulseKit Pairing.swift
[11/25] Compiling TaskPulseKit Discovery.swift
[12/25] Compiling TaskPulseKit Feed.swift
[13/25] Emitting module TaskPulseKit
[14/25] Compiling TaskPulseCore JSONLines.swift
[15/25] Compiling TaskPulseCore DisplayText.swift
[16/25] Compiling TaskPulseCore TaskSummary.swift
[17/25] Compiling TaskPulseCore ToolCall.swift
[18/25] Emitting module TaskPulseCore
[19/25] Compiling TaskPulseCore ClaudeSession.swift
[20/30] Emitting module TaskPulseLAN
[21/30] Compiling TaskPulseLAN PairingAuthority.swift
[22/30] Compiling TaskPulseLAN HTTP.swift
[23/30] Compiling TaskPulseLAN LocalNetwork.swift
[24/30] Compiling TaskPulseLAN LANServer.swift
[25/54] Emitting module TaskPulse
[26/55] Compiling TaskPulse PanelInteraction.swift
[27/55] Compiling TaskPulse PanelPreview.swift
[28/55] Compiling TaskPulse Launcher.swift
[29/55] Compiling TaskPulse LockScanner.swift
[30/55] Compiling TaskPulse PairingFooter.swift
[31/55] Compiling TaskPulse PanelActions.swift
[32/55] Compiling TaskPulse DaemonClient.swift
[33/55] Compiling TaskPulse LANService.swift
[34/55] Compiling TaskPulse Theme.swift
[35/55] Emitting module taskpulse_check
[36/55] Compiling taskpulse_check LANChecks.swift
[37/55] Compiling taskpulse_check ManagementChecks.swift
[38/55] Compiling taskpulse_check main.swift
[39/55] Compiling taskpulse_check ClaudeChecks.swift
[40/55] Compiling taskpulse_check ReadmeChecks.swift
[41/55] Compiling taskpulse_check ReviewChecks.swift
[42/54] Compiling TaskPulse ClaudeCollector.swift
[43/54] Compiling TaskPulse Collector.swift
[44/54] Compiling TaskPulse PanelView.swift
[45/54] Compiling TaskPulse RolloutCatalog.swift
[46/54] Compiling TaskPulse TaskControl.swift
[47/54] Compiling TaskPulse TaskPulseApp.swift
[47/54] Linking taskpulse-check
[48/54] Applying taskpulse-check
[50/54] Compiling TaskPulse PulseStrip.swift
[51/54] Compiling TaskPulse TaskRowView.swift
[51/53] Linking TaskPulse
[52/53] Applying TaskPulse
Build complete! (4.68s)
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
Build complete! (1.25s)
```
