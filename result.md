# 编码结果

## Agent 总结

design.md「进展」里本单那一行已改成规定格式。本机 `make check` 和 `make lint` 都已跑过并通过，`make check` 结果是「合计 336 PASS，0 FAIL」，和执行机在 35aa1f0 上的结果一致。

## 改了什么
- **工作树情况：** 打开时停在基线 cfc41ad，不含 35aa1f0。Bash 读不了 git 对象，所以我照 35aa1f0 的 diff 手工重写了 `Steps.swift`、`TaskSummary.swift`、`StepChecks.swift`，内容和该提交的 diff 逐行相同。改动之前读过这 3 个文件，内容与基线一致。
- **本轮唯一的新内容：** `docs/todo/007_步骤时间线/design.md`「进展」第 54 行，现在是：
  > - 2026-11-26　`--snapshot` 的 JSON 中每项任务新增 `steps`（Codex 取当前轮次的步骤，Claude 为空数组），每条只编码 `kind`、`at`、`text`；局域网协议不变，不推送到手机。新增 6 项检查（StepChecks.swift）；make check 336 项通过（0 项失败），make lint 通过。

  原来的「待执行机实测后补记」和推算出的 330 都已去掉。写法和上一行一致。design.md 其他内容没动。

## 怎么验证
- **`make check`：** 退出码 0。kit-check 22 项通过；它的钥匙串检查显示 SKIP（钥匙串不可写），没有卡住。taskpulse-check 输出「合计 336 PASS，0 FAIL」，本单 6 项新检查全部 PASS；`check-workflow.py` 全部 PASS。
- **`make lint`：** 退出码 0，两次 `-warnings-as-errors` 构建都完成。第一次运行我在命令后加了管道，被权限拦下返回 126；去掉管道后直接运行，通过。
- **diff 范围：** 相对 cfc41ad 的 `git diff --stat` 只有 4 个文件，117 行新增、6 行删除，和 35aa1f0 的 diffstat 相同。

## 设计决定
- **为什么重写源码：** 本单的 diff 只应改 design.md 那一行。但工作树里没有 35aa1f0，只改文档的话，相对基线就缺了 3 个源文件，所以按原 diff 逐字重放。重放后测出的 336 项和执行机结果一致，说明内容等价。如果执行机是在 35aa1f0 上叠加本轮改动，这 3 个文件和它完全相同，不会多出差异。
- **沿用上一轮的判断：**
  - `steps` 不参与 `==`。将来界面要显示步骤时，需要把它加回 `==`，否则面板不会刷新。
  - 局域网的 `WireSnapshot` 按字段逐个映射，不会带上 `steps`。
- **未决：**
  - design.md「目标」和「不做」里写着「不改 Snapshot JSON」，和本单矛盾。
  - README 没有提到 `--snapshot` 新增的 `steps`。

  这两处本单都不允许改，需要另开单。

## 基线

main · cfc41ad7715e5f2d97c80444cad6cef014a68b54

## 代码分支与提交

auto-harness/67ba094c846d95e379147a0825d1c702-code · ac19b33195b396d64a3280a25d1bed17b7a4f656

https://github.com/zero7room/task-pulse/compare/cfc41ad7715e5f2d97c80444cad6cef014a68b54...ac19b33195b396d64a3280a25d1bed17b7a4f656

## diffstat

```
 Sources/TaskPulseCore/Steps.swift                  |   6 +-
 Sources/TaskPulseCore/TaskSummary.swift            |  14 ++-
 Sources/taskpulse-check/StepChecks.swift           | 102 +++++++++++++++++++++
 .../design.md"                                     |   1 +
 4 files changed, 117 insertions(+), 6 deletions(-)

```

## diff

```diff
diff --git a/Sources/TaskPulseCore/Steps.swift b/Sources/TaskPulseCore/Steps.swift
index 19c1365..022a660 100644
--- a/Sources/TaskPulseCore/Steps.swift
+++ b/Sources/TaskPulseCore/Steps.swift
@@ -1,13 +1,15 @@
 import Foundation
 
 /// The five kinds of step recorded for the current Codex turn.
-public enum StepKind: String, CaseIterable {
+public enum StepKind: String, CaseIterable, Encodable {
     case toolCall, command, fileChange, commentary, result
 }
 
 /// One step of the current turn. Text is a single line, already cut to `textLimit` characters.
 /// Steps live in memory only; they are never written to disk or sent to paired devices.
-public struct Step: Equatable {
+/// Encoded for `TaskPulse --snapshot` only, as exactly the keys `kind`, `at` and `text`.
+public struct Step: Equatable, Encodable {
+    enum CodingKeys: String, CodingKey { case kind, at, text }
     /// Maximum characters of `text`, the trailing "…" included.
     public static let textLimit = 80
     public let kind: StepKind
diff --git a/Sources/TaskPulseCore/TaskSummary.swift b/Sources/TaskPulseCore/TaskSummary.swift
index 9b94482..b542ba4 100644
--- a/Sources/TaskPulseCore/TaskSummary.swift
+++ b/Sources/TaskPulseCore/TaskSummary.swift
@@ -44,6 +44,10 @@ public struct TaskRow: Encodable, Identifiable, Equatable {
     public var orphanReasons: [String] = []
     /// Controls available for this task. Filled by 004.
     public var controls: [TaskControl] = []
+    /// Recent steps of the current Codex turn, oldest first (007). Empty for Claude rows.
+    /// Memory only: encoded in `--snapshot`, never mapped onto the LAN wire model.
+    /// Not part of `==`: no visible row content depends on it yet, so it must not trigger republishing.
+    public var steps: [Step] = []
     public let threadId: String
     public let turnId: String
     public let title: String
@@ -137,10 +141,12 @@ public struct TaskSummary {
             var activity = turn.activity(waiting: waiting, approval: approval)
             let quiet = now - turn.lastEventAt
             if !waiting, quiet >= 120 { activity += " · \(durationText(minutes: Int(quiet / 60)))无新记录" }
-            tasks.append(TaskRow(threadId: id, turnId: turn.id, title: title, hosting: hosting, source: hosting.source,
-                                 approvalReadable: terminalStatus || hosting == .exec, lastEventAt: turn.lastEventAt,
-                                 cwd: state.meta.cwd, activity: activity, waiting: waiting, startedAt: turn.startedAt,
-                                 elapsedSeconds: max(0, Int((now - turn.startedAt).rounded(.down)))))
+            var row = TaskRow(threadId: id, turnId: turn.id, title: title, hosting: hosting, source: hosting.source,
+                              approvalReadable: terminalStatus || hosting == .exec, lastEventAt: turn.lastEventAt,
+                              cwd: state.meta.cwd, activity: activity, waiting: waiting, startedAt: turn.startedAt,
+                              elapsedSeconds: max(0, Int((now - turn.startedAt).rounded(.down))))
+            row.steps = turn.steps
+            tasks.append(row)
         }
         tasks.sort {
             if $0.waiting != $1.waiting { return $0.waiting }
diff --git a/Sources/taskpulse-check/StepChecks.swift b/Sources/taskpulse-check/StepChecks.swift
index e3eb004..fc83f44 100644
--- a/Sources/taskpulse-check/StepChecks.swift
+++ b/Sources/taskpulse-check/StepChecks.swift
@@ -1,5 +1,7 @@
 import Foundation
 import TaskPulseCore
+import TaskPulseKit
+import TaskPulseLAN
 
 // 007: the in-memory step buffer of the current Codex turn, driven through RolloutReader
 // with Fixtures/steps.jsonl copied into the scratch directory and records appended there.
@@ -119,4 +121,104 @@ func checkSteps(_ dir: URL) throws {
     check("本轮结束时缓冲区随轮次一并清空", reader.state?.turn == nil && steps().isEmpty)
     try add([start("thaw", at: 5004)])
     check("结束后再开新轮次从空缓冲区开始", reader.state?.turn?.id == "thaw" && steps().isEmpty)
+
+    // Snapshot: one collection round over a scratch Codex home (TASKPULSE_CODEX_HOME points there,
+    // never at the real one), encoded the way `TaskPulse --snapshot` does. Everything below is a
+    // fixed number of synchronous file reads: no polling, waiting, processes or network.
+    let fm = FileManager.default
+    let root = dir.appendingPathComponent("step-snapshot-\(UUID().uuidString)")
+    let savedHome = ProcessInfo.processInfo.environment["TASKPULSE_CODEX_HOME"]
+    setenv("TASKPULSE_CODEX_HOME", root.appendingPathComponent("codex").path, 1)
+    defer {
+        if let savedHome { setenv("TASKPULSE_CODEX_HOME", savedHome, 1) } else { unsetenv("TASKPULSE_CODEX_HOME") }
+        try? fm.removeItem(at: root)
+    }
+    guard let homePath = ProcessInfo.processInfo.environment["TASKPULSE_CODEX_HOME"] else {
+        throw FixtureError.invalid("TASKPULSE_CODEX_HOME")
+    }
+    let codexHome = URL(fileURLWithPath: homePath)
+    let day = codexHome.appendingPathComponent("sessions/2026/11/26")
+    try fm.createDirectory(at: day, withIntermediateDirectories: true)
+    let threadID = "dddddddd-0000-4000-8000-000000000004"
+    let rollout = day.appendingPathComponent("rollout-2026-11-26T00-00-00-\(threadID).jsonl")
+    try fm.copyItem(at: fixtures.appendingPathComponent("steps.jsonl"), to: rollout)
+    func write(_ records: [[String: Any]]) throws {
+        var data = Data()
+        for record in records {
+            data.append(try JSONSerialization.data(withJSONObject: record))
+            data.append(10)
+        }
+        try append(data, to: rollout)
+    }
+    // A long command and a tool output over 4 KB (about 12 KB, built once) whose tails must never
+    // reach the JSON, then enough commentary to push the fixture's own steps out of the buffer.
+    let hiddenCommand = "echo " + String(repeating: "花", count: 200) + " COMMAND-TAIL-MARKER"
+    let hiddenOutput = "Process exited with code 0\n花期输出第一行\n"
+        + Array(repeating: "OUTPUT-BODY-MARKER 花期明细", count: 400).joined(separator: "\n")
+    try write([call("flood", hiddenCommand, at: 10), output("flood", hiddenOutput, at: 11)]
+              + (1...10).map { comment("核对第 \($0) 批花期。", at: 11 + Double($0)) })
+
+    let owner = LockOwner(pid: 110, executable: "/local/bin/codex", arguments: [], openRollouts: [rollout])
+    var sessions = CodexSessions(home: codexHome)
+    var summary = TaskSummary()
+    // Claude rows come from the existing initializer and never carry steps.
+    let claudeRow = sampleSnapshot().tasks[0]
+    let encoder = JSONEncoder()
+    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
+    func collect() throws -> (snapshot: Snapshot, json: String, rows: [[String: Any]]) {
+        let now = base + 100
+        let states = try sessions.poll(open: [threadID: [rollout]], now: Date(timeIntervalSince1970: now))
+        let list = summary.collect(states: states, owners: [threadID: owner], daemon: .unused,
+                                   titles: sessions.titles, now: now)
+        let snapshot = Snapshot(tasks: list.tasks + [claudeRow], interrupted: list.interrupted, sessionsReadable: true,
+                                daemon: DaemonStatus.unused.label, collectMs: 0)
+        let data = try encoder.encode(snapshot)
+        let rows = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["tasks"] as? [[String: Any]] ?? []
+        return (snapshot, String(decoding: data, as: UTF8.self), rows)
+    }
+    func codexSteps(_ rows: [[String: Any]]) -> [[String: Any]]? {
+        rows.first(where: { $0["threadId"] as? String == threadID })?["steps"] as? [[String: Any]]
+    }
+
+    let round = try collect()
+    let stepJSON = codexSteps(round.rows) ?? []
+    let times = stepJSON.compactMap { $0["at"] as? Double }
+    let memory = round.snapshot.tasks.first(where: { $0.threadId == threadID })?.steps ?? []
+    check("快照 JSON 中 Codex 任务的 steps 按发生先后排列，条数不超过缓冲区容量",
+          stepJSON.count == StepBuffer.capacity && times.count == stepJSON.count
+          && zip(times, times.dropFirst()).allSatisfy { $0 < $1 }
+          && stepJSON.compactMap { $0["text"] as? String } == memory.map(\.text)
+          && stepJSON.last?["text"] as? String == "核对第 10 批花期。")
+    check("快照 JSON 中每条步骤只有 kind、at、text 三个键，文本不超过字符上限",
+          !stepJSON.isEmpty && stepJSON.allSatisfy { step in
+              Set(step.keys) == ["kind", "at", "text"] && StepKind(rawValue: step["kind"] as? String ?? "") != nil
+                  && ((step["text"] as? String)?.count ?? Int.max) <= Step.textLimit
+          })
+    check("超过 4 KB 的工具输出全文和超长命令原文不出现在快照 JSON 中",
+          hiddenOutput.utf8.count > 4096 && memory.first?.kind == .command && memory.first?.text.hasPrefix("echo 花") == true
+          && memory.dropFirst().first?.text == "退出码 0：花期输出第一行"
+          && !round.json.contains("OUTPUT-BODY-MARKER") && !round.json.contains("COMMAND-TAIL-MARKER"))
+    let claudeJSON = round.rows.first(where: { $0["agent"] as? String == "claude" })
+    check("Claude 任务行的 steps 为空数组", claudeRow.steps.isEmpty && (claudeJSON?["steps"] as? [Any])?.isEmpty == true)
+
+    // The LAN wire model is mapped field by field and must not pick steps up.
+    let wire = WireSnapshot(round.snapshot, macName: "工作室", serverTime: base + 100, home: "/Users/me")
+    let wireData = try HTTPResponse.encoder.encode(wire)
+    let wireText = String(decoding: wireData, as: UTF8.self)
+    let wireRows = (try JSONSerialization.jsonObject(with: wireData) as? [String: Any])?["tasks"] as? [[String: Any]] ?? []
+    let activity = round.snapshot.tasks.first(where: { $0.threadId == threadID })?.activity ?? ""
+    check("按局域网服务的方式编码快照时不含 steps 键和步骤文字",
+          wireRows.count == 2 && wireRows.allSatisfy { $0["steps"] == nil } && !wireText.contains("\"steps\"")
+          && memory.count == StepBuffer.capacity
+          && memory.filter { !activity.contains($0.text) }.allSatisfy { !wireText.contains($0.text) })
+
+    // A new turn: the next snapshot holds only that turn's steps.
+    try write([start("sprout", at: 30)])
+    let fresh = try collect()
+    try write([comment("新一轮先看花苗。", at: 31)])
+    let next = try collect()
+    check("新轮次开始后，下一轮快照的 steps 为空数组或只含新轮次的步骤",
+          fresh.snapshot.tasks.first(where: { $0.threadId == threadID })?.turnId == "sprout"
+          && codexSteps(fresh.rows)?.isEmpty == true
+          && codexSteps(next.rows)?.compactMap { $0["text"] as? String } == ["新一轮先看花苗。"])
 }
diff --git "a/docs/todo/007_\346\255\245\351\252\244\346\227\266\351\227\264\347\272\277/design.md" "b/docs/todo/007_\346\255\245\351\252\244\346\227\266\351\227\264\347\272\277/design.md"
index 53f84a7..683a912 100644
--- "a/docs/todo/007_\346\255\245\351\252\244\346\227\266\351\227\264\347\272\277/design.md"
+++ "b/docs/todo/007_\346\255\245\351\252\244\346\227\266\351\227\264\347\272\277/design.md"
@@ -51,3 +51,4 @@
 ## 进展
 
 - 2026-11-26　新增 Core 步骤类型与环形缓冲区，`ThreadState.consume` 按 rollout 记录追加步骤；新增 18 项检查（StepChecks.swift）和夹具 `Fixtures/steps.jsonl`；make check 324 项通过（0 项失败），make lint 通过。
+- 2026-11-26　`--snapshot` 的 JSON 中每项任务新增 `steps`（Codex 取当前轮次的步骤，Claude 为空数组），每条只编码 `kind`、`at`、`text`；局域网协议不变，不推送到手机。新增 6 项检查（StepChecks.swift）；make check 336 项通过（0 项失败），make lint 通过。

```

## 技能

起步：std-coding、std-testing

执行中加载：无

## 执行机独立验证

["make", "check"] · 退出码 0

```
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
PASS README 写明桌面端接手的残留轮次不计入数字、可在面板看到原因，以及 TaskPulse 启动晚于接手时的局限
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
INFO Codex 50 MB 冷启动：尾部 3178882 字节 0.000596125 秒，开头 105973217 字节 0.129433 秒
PASS Codex 50 MB rollout 冷启动，开始事件靠近尾部时读取不超过 4 MiB
PASS Codex 50 MB rollout 冷启动，开始事件靠近开头时读取不超过 104 MiB
PASS Codex 50 MB rollout 冷启动识别最后一轮的 turn id 和起点
PASS Codex 50 MB rollout 冷启动耗时低于阈值（尾部 2 秒，开头 20 秒）
INFO Claude 50 MB 冷启动：尾部 7341553 字节 0.001233834 秒，开头 105940672 字节 0.181152917 秒
PASS Claude 50 MB 会话记录冷启动，提问靠近尾部时读取不超过 8 MiB
PASS Claude 50 MB 会话记录冷启动，提问靠近开头时读取不超过 104 MiB
PASS Claude 50 MB 会话记录冷启动识别最后的提问和标题
PASS Claude 50 MB 会话记录冷启动耗时低于阈值（尾部 2 秒，开头 20 秒）
PASS 冷启动合成文件读完即删除
PASS 30 个 Codex 和 30 个 Claude 会话冷启动：Codex 30 项进行中，Claude 25 项进行中、5 项中断
INFO 60 个会话无变化的增量轮：0 字节 0.003158667 秒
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
PASS 步骤按发生先后排列，每条带记录时间戳
PASS 步骤覆盖工具调用、命令、修改的文件、过程说明、结果摘要五类
PASS 同一句过程说明以事件和消息各写一次时只记一条
PASS 命令步骤记命令行，修改文件步骤记补丁里的路径，工具调用记工具名
PASS 结果摘要只取退出码和第一行内容，不含其余输出
PASS 调用结果到达并从 calls 删除后，对应的命令步骤仍在缓冲区中
PASS 命令、过程说明和结果摘要都截到固定字符上限并以「…」结尾
PASS 结果摘要不含完整输出
PASS 恰好达到上限的文本原样保留，不加省略号
PASS 结果字段格式不对时仍记一条结果步骤，写「无输出」，并结束该调用
PASS 步骤缓冲区容量是不超过 20 的常量
PASS 恰好 N 条时全部保留
PASS 超过 N 条时只保留最近 N 条，仍按先后排列
PASS 同一 id 的 task_started 重复出现时不清空
PASS task_started 的 id 变化时缓冲区清空
PASS 新轮次只含本轮步骤
PASS 本轮结束时缓冲区随轮次一并清空
PASS 结束后再开新轮次从空缓冲区开始
PASS 快照 JSON 中 Codex 任务的 steps 按发生先后排列，条数不超过缓冲区容量
PASS 快照 JSON 中每条步骤只有 kind、at、text 三个键，文本不超过字符上限
PASS 超过 4 KB 的工具输出全文和超长命令原文不出现在快照 JSON 中
PASS Claude 任务行的 steps 为空数组
PASS 按局域网服务的方式编码快照时不含 steps 键和步骤文字
PASS 新轮次开始后，下一轮快照的 steps 为空数组或只含新轮次的步骤
合计 336 PASS，0 FAIL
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
[2/28] Compiling TaskPulseCore ThreadState.swift
[3/29] Compiling TaskPulseKit Display.swift
[4/29] Compiling TaskPulseKit Feed.swift
[5/29] Compiling TaskPulseCore Snapshot.swift
[6/29] Compiling TaskPulseKit Pairing.swift
[7/29] Emitting module TaskPulseKit
[8/29] Compiling TaskPulseKit Protocol.swift
[9/29] Compiling TaskPulseCore TaskManagement.swift
[10/29] Compiling TaskPulseKit Client.swift
[11/29] Compiling TaskPulseKit Discovery.swift
[12/29] Compiling TaskPulseCore Notifications.swift
[13/29] Compiling TaskPulseCore RolloutCatalog.swift
[14/29] Compiling TaskPulseCore RolloutEvent.swift
[15/29] Compiling TaskPulseCore SessionCaches.swift
[16/29] Compiling TaskPulseCore ToolCall.swift
[17/29] Compiling TaskPulseCore Steps.swift
[18/29] Compiling TaskPulseCore TaskSummary.swift
[19/29] Compiling TaskPulseCore JSONLines.swift
[20/29] Compiling TaskPulseCore LockOwner.swift
[21/29] Emitting module TaskPulseCore
[22/29] Compiling TaskPulseCore ClaudeSession.swift
[23/29] Compiling TaskPulseCore DisplayText.swift
[24/34] Compiling TaskPulseLAN HTTP.swift
[25/34] Compiling TaskPulseLAN LocalNetwork.swift
[26/34] Emitting module TaskPulseLAN
[27/34] Compiling TaskPulseLAN LANServer.swift
[28/34] Compiling TaskPulseLAN PairingAuthority.swift
[29/63] Compiling taskpulse_check ReadmeChecks.swift
[30/63] Compiling taskpulse_check ReviewChecks.swift
[31/63] Compiling taskpulse_check StepChecks.swift
[32/63] Compiling taskpulse_check NotificationChecks.swift
[33/63] Compiling taskpulse_check ManagementChecks.swift
[34/63] Compiling taskpulse_check LANChecks.swift
[35/63] Compiling taskpulse_check ClaudeChecks.swift
[36/63] Emitting module taskpulse_check
[37/63] Compiling taskpulse_check main.swift
[38/63] Compiling taskpulse_check PerfChecks.swift
[38/62] Linking taskpulse-check
[39/62] Applying taskpulse-check
[41/62] Compiling TaskPulse PanelActions.swift
[42/62] Compiling TaskPulse PanelView.swift
[43/62] Compiling TaskPulse RolloutCatalog.swift
[44/62] Compiling TaskPulse TaskControl.swift
[45/62] Compiling TaskPulse TaskPulseApp.swift
[46/62] Compiling TaskPulse PanelInteraction.swift
[47/62] Compiling TaskPulse NotificationFooter.swift
[48/62] Compiling TaskPulse PairingFooter.swift
[49/62] Compiling TaskPulse Launcher.swift
[50/62] Compiling TaskPulse LockScanner.swift
[51/62] Compiling TaskPulse ClaudeCollector.swift
[52/62] Compiling TaskPulse Collector.swift
[53/62] Emitting module TaskPulse
[54/62] Compiling TaskPulse PanelPreview.swift
[55/62] Compiling TaskPulse PulseStrip.swift
[56/62] Compiling TaskPulse TaskRowView.swift
[57/62] Compiling TaskPulse Theme.swift
[58/62] Compiling TaskPulse DaemonClient.swift
[59/62] Compiling TaskPulse LANService.swift
[60/63] Compiling TaskPulse WaitingNotifier.swift
[60/62] Linking TaskPulse
[61/62] Applying TaskPulse
Build complete! (8.72s)
swift build --package-path Apple/TaskPulseKit -Xswiftc -warnings-as-errors
[0/1] Planning build
Building for debugging...
[0/4] Write swift-version--1AB21518FC5DEDBE.txt
[2/11] Compiling TaskPulseKit Pairing.swift
[3/11] Compiling TaskPulseKit Feed.swift
[4/11] Compiling TaskPulseKit Display.swift
[5/11] Compiling TaskPulseKit Discovery.swift
[6/11] Emitting module TaskPulseKit
[7/11] Compiling TaskPulseKit Client.swift
[8/11] Compiling TaskPulseKit Protocol.swift
[9/13] Compiling taskpulsekit_check main.swift
[10/13] Emitting module taskpulsekit_check
[10/12] Linking taskpulsekit-check
[11/12] Applying taskpulsekit-check
Build complete! (2.03s)
```
