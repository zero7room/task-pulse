# 编码结果

## Agent 总结

PanelWork 已加好，App 的 `onSnapshotChange` 和 `LivePanel` 现在都按它的计划决定做哪些事。`make check` 和 `make lint` 都通过了，用户可见行为没变。

**验证结果**
- `make check`：通过。一共 393 项 PASS、0 FAIL，其中 9 项是新增的；改完 design.md 后又跑了一遍，结果相同。kit-check 22 项通过（钥匙串那项照旧跳过），`check-workflow.py` 也全部 PASS。
- `make lint`：通过，两次带 warnings-as-errors 的构建都完成了。
- 退出码我拿不到具体数字：这个环境里普通 shell 一直返回 126，后来只能在沙箱外跑命令，而带 `$?` 的写法被拒了。两次都完整跑完、没有报错。
- `git diff --stat` 没跑成，`git status` 需要授权、没有执行。按我的编辑记录，改动只涉及验收标准里列的 5 个文件，提交前请以执行机的 `git diff --stat` 为准。

## 改了什么
1. **新增 `Sources/TaskPulseCore/PanelWork.swift`**
   - `PanelWork.plan(panelVisible:)`：面板收起时，不调整窗口、不构建展示模型；局域网推送和通知判定无论面板开关都执行。
   - `PanelWork.perform(plan, action)`：按固定顺序执行计划里的项：局域网 → 通知 → 展示模型 → 窗口。
   - `PanelWorkTally`：记录每一项实际执行了几次，供检查注入使用。
2. **`TaskPulseApp.swift`**
   - `onSnapshotChange` 改为经 `PanelWork.perform` 分派。收起时不再排队调用 `refit()`，局域网和通知的调用顺序和原来一样。
   - `LivePanel` 根据计划里的 `buildPanelModel` 决定是否渲染 `PanelView`。
   - `present()` 没有改，展开时照旧调用一次 `panel.fit()`。
3. **新增 `PanelWorkChecks.swift`**，并在 `main.swift` 的 do 块末尾注册 `checkPanelWork()`。9 项检查：
   - 面板收起时不调整窗口、不构建展示模型
   - 面板收起时仍推送局域网并判定通知
   - 面板展开时调整窗口并构建展示模型
   - 面板展开时同样推送局域网并判定通知
   - 执行顺序为局域网、通知、展示模型、窗口
   - 收起状态连续 10 轮快照变化：展示模型与窗口调整均为 0 次
   - 收起状态连续 10 轮快照变化：局域网推送与通知判定各 10 次
   - 展开后下一轮窗口调整恰好 1 次，展示模型构建 1 次
   - 全部关闭的计划不执行任何工作项（坏输入）
4. **005 design.md「进展」**追加了一行：日期、改动、新增 9 项检查、make check 393 项通过。

**已知不足**
- 检查只验证计划和计数，没有覆盖 AppKit 里真实的 `panel.fit` 调用次数。这类调用在检查程序里跑不了，App 端靠的是“每项都只经 `PanelWork.perform` 分派”这一点。
- 测试补强要求的“先写一个改动前会失败的用例”这一步没有单独演示：PanelWork 是新加的类型，改动前这些检查连编译都过不了。

## 设计决定
- **工作项用枚举**：`PanelWorkItem` 的声明顺序就是执行顺序，`perform` 把每一项交给调用方的闭包。App 和检查共用同一个分派入口，检查里只注入计数器，不会碰窗口、局域网或系统通知。
- **`buildPanelModel` 在 `onSnapshotChange` 里不做事**：展示模型实际是 SwiftUI 在 `PanelView` 里构建的，所以真正的开关在 `LivePanel`，两处都读同一个计划。
- **`refit()` 原有的 `panel.isVisible` 判断保留了**：`show()` 会先把 `panelVisible` 设为真，下一轮才调用 `present()`，中间可能夹着一轮快照变化，这个判断能防止在这段时间里提前调整窗口。
- **“展开后下一轮恰好 1 次”的建模方式**：检查里用一轮 `panelVisible: true` 的快照来模拟，`present()` 那一次没有计入。未决问题：要不要给 `present()` 也加一个计划项，比如 `opened` 触发？我目前的看法是不加，免得超出本单范围。

## 基线

main · 45e27efaa3bc53a855ca8813c3994f6f8f14304f

## 代码分支与提交

auto-harness/357dd8494355cd9602605603177d3638-code · 8debf64a535c716691a289c55d1bcdf49a668b06

https://github.com/zero7room/task-pulse/compare/45e27efaa3bc53a855ca8813c3994f6f8f14304f...8debf64a535c716691a289c55d1bcdf49a668b06

## diffstat

```
 Sources/TaskPulse/TaskPulseApp.swift          | 18 +++++--
 Sources/TaskPulseCore/PanelWork.swift         | 67 +++++++++++++++++++++++++++
 Sources/taskpulse-check/PanelWorkChecks.swift | 31 +++++++++++++
 Sources/taskpulse-check/main.swift            |  1 +
 docs/todo/005_panel_hierarchy/design.md       |  1 +
 5 files changed, 113 insertions(+), 5 deletions(-)

```

## diff

```diff
diff --git a/Sources/TaskPulse/TaskPulseApp.swift b/Sources/TaskPulse/TaskPulseApp.swift
index 98902ae..7d10ebd 100644
--- a/Sources/TaskPulse/TaskPulseApp.swift
+++ b/Sources/TaskPulse/TaskPulseApp.swift
@@ -62,7 +62,7 @@ import TaskPulseCore
 private struct LivePanel: View {
     let monitor: Monitor
     var body: some View {
-        if monitor.panelVisible {
+        if PanelWork.plan(panelVisible: monitor.panelVisible).buildPanelModel {
             if let demo = PanelPreview.liveDemo { PanelView(snapshot: demo.snapshot, pulses: demo.pulses) }
             else { PanelView(snapshot: monitor.snapshot, pulses: monitor.pulses) }
         } else {
@@ -109,10 +109,18 @@ final class AppDelegate: NSObject, NSApplicationDelegate {
         lan = LANService()
         lan?.update(monitor.snapshot)
         monitor.onSnapshotChange = { [weak self] in
-            self?.lan?.update(self?.monitor.snapshot)
-            self?.notifier.update(self?.monitor.snapshot)
-            // Grow or shrink with the task list while keeping the top edge under the menu bar.
-            DispatchQueue.main.async { self?.refit() }
+            guard let self else { return }
+            // 005: a hidden panel skips its model and window work; LAN and notifications always run.
+            PanelWork.perform(PanelWork.plan(panelVisible: monitor.panelVisible)) { item in
+                switch item {
+                case .pushLAN: self.lan?.update(self.monitor.snapshot)
+                case .evaluateNotifications: self.notifier.update(self.monitor.snapshot)
+                // LivePanel builds the model from the observed snapshot under the same plan.
+                case .buildPanelModel: break
+                // Grow or shrink with the task list while keeping the top edge under the menu bar.
+                case .fitWindow: DispatchQueue.main.async { [weak self] in self?.refit() }
+                }
+            }
         }
 
         panel = GlassPanel(content: LivePanel(monitor: monitor).environment(lan).environment(notifier)
diff --git a/Sources/TaskPulseCore/PanelWork.swift b/Sources/TaskPulseCore/PanelWork.swift
new file mode 100644
index 0000000..b8909f6
--- /dev/null
+++ b/Sources/TaskPulseCore/PanelWork.swift
@@ -0,0 +1,67 @@
+/// 005: what one snapshot change does, depending on whether the panel is on screen.
+/// A hidden panel renders nothing, so building its model and fitting its window are skipped;
+/// the LAN push and the notification decision run every round regardless of the panel.
+
+/// One piece of work done after a snapshot change. Cases are listed in execution order.
+public enum PanelWorkItem: String, CaseIterable, Sendable {
+    /// Push the snapshot to the LAN service (iPhone and Apple Watch).
+    case pushLAN
+    /// Let the notifier decide whether a "等你确认" notification is due.
+    case evaluateNotifications
+    /// Build the panel's display model (`PanelModel`) for rendering.
+    case buildPanelModel
+    /// Resize the panel window to its content.
+    case fitWindow
+}
+
+/// Which work items run this round.
+public struct PanelWorkPlan: Equatable, Sendable {
+    public var fitWindow: Bool
+    public var buildPanelModel: Bool
+    public var pushLAN: Bool
+    public var evaluateNotifications: Bool
+
+    public init(fitWindow: Bool, buildPanelModel: Bool, pushLAN: Bool, evaluateNotifications: Bool) {
+        self.fitWindow = fitWindow
+        self.buildPanelModel = buildPanelModel
+        self.pushLAN = pushLAN
+        self.evaluateNotifications = evaluateNotifications
+    }
+
+    public func includes(_ item: PanelWorkItem) -> Bool {
+        switch item {
+        case .pushLAN: pushLAN
+        case .evaluateNotifications: evaluateNotifications
+        case .buildPanelModel: buildPanelModel
+        case .fitWindow: fitWindow
+        }
+    }
+
+    /// Included items in execution order.
+    public var items: [PanelWorkItem] { PanelWorkItem.allCases.filter(includes) }
+}
+
+public enum PanelWork {
+    /// Plan for one snapshot change.
+    public static func plan(panelVisible: Bool) -> PanelWorkPlan {
+        PanelWorkPlan(fitWindow: panelVisible, buildPanelModel: panelVisible,
+                      pushLAN: true, evaluateNotifications: true)
+    }
+
+    /// Runs `action` once for every included item, in `PanelWorkItem` order.
+    public static func perform(_ plan: PanelWorkPlan, _ action: (PanelWorkItem) -> Void) {
+        for item in plan.items { action(item) }
+    }
+}
+
+/// Counts how often each work item actually ran. Inject it into `PanelWork.perform`'s action
+/// to observe the plan without touching the window, the LAN service or notifications.
+public struct PanelWorkTally: Equatable, Sendable {
+    public private(set) var counts: [PanelWorkItem: Int] = [:]
+
+    public init() {}
+
+    public mutating func record(_ item: PanelWorkItem) { counts[item, default: 0] += 1 }
+
+    public func count(_ item: PanelWorkItem) -> Int { counts[item] ?? 0 }
+}
diff --git a/Sources/taskpulse-check/PanelWorkChecks.swift b/Sources/taskpulse-check/PanelWorkChecks.swift
new file mode 100644
index 0000000..36739d4
--- /dev/null
+++ b/Sources/taskpulse-check/PanelWorkChecks.swift
@@ -0,0 +1,31 @@
+import Foundation
+import TaskPulseCore
+
+/// 005: per-round work plan after a snapshot change, hidden versus shown panel.
+/// Only a tally is injected: no window, LAN service or system notification is touched.
+func checkPanelWork() {
+    let hidden = PanelWork.plan(panelVisible: false)
+    let shown = PanelWork.plan(panelVisible: true)
+    check("面板收起时不调整窗口、不构建展示模型", !hidden.fitWindow && !hidden.buildPanelModel)
+    check("面板收起时仍推送局域网并判定通知", hidden.pushLAN && hidden.evaluateNotifications)
+    check("面板展开时调整窗口并构建展示模型", shown.fitWindow && shown.buildPanelModel)
+    check("面板展开时同样推送局域网并判定通知", shown.pushLAN && shown.evaluateNotifications)
+    check("执行顺序为局域网、通知、展示模型、窗口", shown.items == [.pushLAN, .evaluateNotifications, .buildPanelModel, .fitWindow]
+          && hidden.items == [.pushLAN, .evaluateNotifications])
+
+    var tally = PanelWorkTally()
+    func snapshotRound(visible: Bool) { PanelWork.perform(PanelWork.plan(panelVisible: visible)) { tally.record($0) } }
+    for _ in 0..<10 { snapshotRound(visible: false) }
+    check("收起状态连续 10 轮快照变化：展示模型与窗口调整均为 0 次",
+          tally.count(.buildPanelModel) == 0 && tally.count(.fitWindow) == 0)
+    check("收起状态连续 10 轮快照变化：局域网推送与通知判定各 10 次",
+          tally.count(.pushLAN) == 10 && tally.count(.evaluateNotifications) == 10)
+    snapshotRound(visible: true)
+    check("展开后下一轮窗口调整恰好 1 次，展示模型构建 1 次",
+          tally.count(.fitWindow) == 1 && tally.count(.buildPanelModel) == 1
+          && tally.count(.pushLAN) == 11 && tally.count(.evaluateNotifications) == 11)
+
+    var empty = PanelWorkTally()
+    PanelWork.perform(PanelWorkPlan(fitWindow: false, buildPanelModel: false, pushLAN: false, evaluateNotifications: false)) { empty.record($0) }
+    check("全部关闭的计划不执行任何工作项", empty == PanelWorkTally() && PanelWorkItem.allCases.allSatisfy { empty.count($0) == 0 })
+}
diff --git a/Sources/taskpulse-check/main.swift b/Sources/taskpulse-check/main.swift
index 45eaded..9d7fa21 100644
--- a/Sources/taskpulse-check/main.swift
+++ b/Sources/taskpulse-check/main.swift
@@ -295,6 +295,7 @@ do {
     try checkSteps(scratch)
     try checkDesignDocs(scratch)
     try checkClaudeSteps(scratch)
+    checkPanelWork()
 } catch { print("FAIL 读取合成夹具（\(error)）"); failed += 1 }
 print("合计 \(passed) PASS，\(failed) FAIL")
 exit(failed == 0 ? 0 : 1)
diff --git a/docs/todo/005_panel_hierarchy/design.md b/docs/todo/005_panel_hierarchy/design.md
index 4a04e62..3c75546 100644
--- a/docs/todo/005_panel_hierarchy/design.md
+++ b/docs/todo/005_panel_hierarchy/design.md
@@ -102,3 +102,4 @@
 
 - 2026-11-25　立项，写成本设计文档：分组与顺序、行内与展开区字段表、最近步骤、不显示的内容。只改文档，不改代码，新增 0 项检查，make check 273 项通过。
 - 2026-11-26　新增 `TaskPulseCore/PanelModel.swift`（`PanelGroup`、分组与组内稳定排序、组标题、行内字段 `directory`、`quiet`、`waitingHint`、`forgottenHint`）；`PanelView` 按分组渲染并显示组标题，`TaskRowView` 删去 `RowPhase` 判定和提示拼接。新增 27 项检查（`checkPanelModel`），make check 357 项通过。
+- 2026-11-26　新增 `TaskPulseCore/PanelWork.swift`（`PanelWork.plan(panelVisible:)` 给出每轮快照变化后的工作计划，`PanelWork.perform` 按计划执行，`PanelWorkTally` 统计次数）；`TaskPulseApp.swift` 的 `onSnapshotChange` 与 `LivePanel` 改按计划执行：面板收起时跳过窗口调整和展示模型构建，局域网推送与通知判定每轮照常执行，用户可见行为不变。新增 9 项检查（`checkPanelWork`），make check 393 项通过。

```

## 技能

起步：std-coding、std-testing

执行中加载：无

## 执行机独立验证

["make", "check"] · 退出码 0

```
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
INFO Codex 50 MB 冷启动：尾部 3178882 字节 0.000725708 秒，开头 105973217 字节 0.124192792 秒
PASS Codex 50 MB rollout 冷启动，开始事件靠近尾部时读取不超过 4 MiB
PASS Codex 50 MB rollout 冷启动，开始事件靠近开头时读取不超过 104 MiB
PASS Codex 50 MB rollout 冷启动识别最后一轮的 turn id 和起点
PASS Codex 50 MB rollout 冷启动耗时低于阈值（尾部 2 秒，开头 20 秒）
INFO Claude 50 MB 冷启动：尾部 7341553 字节 0.001172334 秒，开头 105940672 字节 0.176861583 秒
PASS Claude 50 MB 会话记录冷启动，提问靠近尾部时读取不超过 8 MiB
PASS Claude 50 MB 会话记录冷启动，提问靠近开头时读取不超过 104 MiB
PASS Claude 50 MB 会话记录冷启动识别最后的提问和标题
PASS Claude 50 MB 会话记录冷启动耗时低于阈值（尾部 2 秒，开头 20 秒）
PASS 冷启动合成文件读完即删除
PASS 30 个 Codex 和 30 个 Claude 会话冷启动：Codex 30 项进行中，Claude 25 项进行中、5 项中断
INFO 60 个会话无变化的增量轮：0 字节 0.003495 秒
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
PASS docs/todo 各 design.md 的「已知不足」「后续（本期未做）」每条都已处置：已解决并引用存在的检查名，或接受，不做并写理由
PASS 处置检查读到 002、003、004 的待处置条目共 16 条以上，解析没有漏读
PASS 夹具：已解决引用存在的检查名（含删除线、嵌套「」）与接受，不做写了理由（含续行）时无违规，其他小节不扫描
PASS 夹具：缺少处置的条目判失败
PASS 夹具：已解决但引用的检查名不存在时判失败
PASS 夹具：已解决但没有用「」括起检查名时判失败
PASS 夹具：接受，不做后没有理由时判失败（只有标点、空白或在行尾）
PASS Claude 步骤按发生先后排列，每条带记录时间
PASS Claude 步骤覆盖工具调用、命令、修改的文件、过程说明、结果摘要五类
PASS Claude 命令记命令行，修改文件只记文件名，其他工具记工具名，过程说明并成一行
PASS Claude 结果摘要只取第一行，块列表形式的结果也能读出
PASS Claude 记录缺少 timestamp 时步骤时间取文件修改时间
PASS Claude 侧链记录不进入步骤
PASS Claude 接入步骤后活动文字与轮次不变
PASS Claude 步骤不进入快照 JSON
PASS Claude 工具返回后对应步骤仍在缓冲区，活动回落到过程说明
PASS Claude 超长命令、过程说明和结果摘要截到固定上限并以「…」结尾
PASS Claude 结果摘要不含完整输出
PASS Claude 恰好达到上限的文本原样保留，不加省略号
PASS Claude 结果内容格式不对时记一条「无输出」，并结束该工具
PASS Claude 恰好 capacity 条时全部保留
PASS Claude 超过 capacity 条时只保留最近 capacity 条，仍按先后排列
PASS Claude 同一轮次 id 重复出现时不清空
PASS Claude 轮次 id 变化时缓冲区清空
PASS Claude 新轮次只含本轮步骤
PASS Claude 本轮结束时缓冲区随轮次一并清空，结束后不再追加
PASS Claude 本轮结束后新轮次从空缓冲区开始
PASS 面板收起时不调整窗口、不构建展示模型
PASS 面板收起时仍推送局域网并判定通知
PASS 面板展开时调整窗口并构建展示模型
PASS 面板展开时同样推送局域网并判定通知
PASS 执行顺序为局域网、通知、展示模型、窗口
PASS 收起状态连续 10 轮快照变化：展示模型与窗口调整均为 0 次
PASS 收起状态连续 10 轮快照变化：局域网推送与通知判定各 10 次
PASS 展开后下一轮窗口调整恰好 1 次，展示模型构建 1 次
PASS 全部关闭的计划不执行任何工作项
合计 393 PASS，0 FAIL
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
[2/30] Compiling TaskPulseCore ThreadState.swift
[3/31] Emitting module TaskPulseCore
[4/31] Compiling TaskPulseCore PanelWork.swift
[5/31] Compiling TaskPulseCore RolloutCatalog.swift
[6/31] Compiling TaskPulseCore Notifications.swift
[7/31] Compiling TaskPulseCore PanelModel.swift
[8/31] Compiling TaskPulseKit Pairing.swift
[9/31] Compiling TaskPulseKit Display.swift
[10/31] Compiling TaskPulseKit Discovery.swift
[11/31] Compiling TaskPulseKit Client.swift
[12/31] Emitting module TaskPulseKit
[13/31] Compiling TaskPulseCore TaskManagement.swift
[14/31] Compiling TaskPulseKit Protocol.swift
[15/31] Compiling TaskPulseKit Feed.swift
[16/31] Compiling TaskPulseCore Snapshot.swift
[17/31] Compiling TaskPulseCore Steps.swift
[18/31] Compiling TaskPulseCore ToolCall.swift
[19/31] Compiling TaskPulseCore TaskSummary.swift
[20/31] Compiling TaskPulseCore RolloutEvent.swift
[21/31] Compiling TaskPulseCore SessionCaches.swift
[22/31] Compiling TaskPulseCore JSONLines.swift
[23/31] Compiling TaskPulseCore LockOwner.swift
[24/31] Compiling TaskPulseCore ClaudeSession.swift
[25/31] Compiling TaskPulseCore DisplayText.swift
[26/36] Compiling TaskPulseLAN PairingAuthority.swift
[27/36] Compiling TaskPulseLAN LANServer.swift
[28/36] Compiling TaskPulseLAN HTTP.swift
[29/36] Compiling TaskPulseLAN LocalNetwork.swift
[30/36] Emitting module TaskPulseLAN
[31/67] Compiling TaskPulse ClaudeCollector.swift
[32/67] Compiling TaskPulse Collector.swift
[33/68] Compiling TaskPulse NotificationFooter.swift
[34/68] Compiling TaskPulse PairingFooter.swift
[35/68] Emitting module TaskPulse
[36/68] Compiling TaskPulse WaitingNotifier.swift
[37/68] Compiling TaskPulse Launcher.swift
[38/68] Compiling TaskPulse LockScanner.swift
[39/68] Compiling TaskPulse RolloutCatalog.swift
[40/68] Compiling TaskPulse TaskControl.swift
[41/68] Compiling TaskPulse DaemonClient.swift
[42/68] Compiling TaskPulse LANService.swift
[43/68] Compiling TaskPulse TaskPulseApp.swift
[44/68] Compiling TaskPulse PanelInteraction.swift
[45/68] Compiling taskpulse_check PerfChecks.swift
[46/68] Compiling taskpulse_check PanelWorkChecks.swift
[47/68] Compiling taskpulse_check StepChecks.swift
[48/68] Compiling taskpulse_check ReviewChecks.swift
[49/68] Compiling taskpulse_check ReadmeChecks.swift
[50/68] Compiling taskpulse_check ManagementChecks.swift
[51/68] Emitting module taskpulse_check
[56/68] Compiling taskpulse_check NotificationChecks.swift
[57/69] Compiling TaskPulse PanelActions.swift
[58/69] Compiling TaskPulse PanelView.swift
[59/69] Compiling taskpulse_check main.swift
[59/68] Linking taskpulse-check
[60/68] Applying taskpulse-check
[62/68] Compiling TaskPulse PanelPreview.swift
[63/68] Compiling TaskPulse PulseStrip.swift
[64/68] Compiling TaskPulse TaskRowView.swift
[65/68] Compiling TaskPulse Theme.swift
[65/67] Linking TaskPulse
[66/67] Applying TaskPulse
Build complete! (4.94s)
swift build --package-path Apple/TaskPulseKit -Xswiftc -warnings-as-errors
[0/1] Planning build
Building for debugging...
[0/4] Write swift-version--1AB21518FC5DEDBE.txt
[2/11] Compiling TaskPulseKit Pairing.swift
[3/11] Compiling TaskPulseKit Display.swift
[4/11] Compiling TaskPulseKit Feed.swift
[5/11] Compiling TaskPulseKit Discovery.swift
[6/11] Compiling TaskPulseKit Client.swift
[7/11] Emitting module TaskPulseKit
[8/11] Compiling TaskPulseKit Protocol.swift
[9/13] Emitting module taskpulsekit_check
[10/13] Compiling taskpulsekit_check main.swift
[10/12] Linking taskpulsekit-check
[11/12] Applying taskpulsekit-check
Build complete! (1.15s)
```
