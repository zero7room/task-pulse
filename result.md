# 编码结果

## Agent 总结

改动已在这台机器上重建并验证：`make check` 退出码 0，共 364 PASS、0 FAIL；`make lint` 退出码 0。没有提交。

## 超时原因
我没能确认执行机上超时的原因，下面是查到的情况：

- **不是新检查导致的**：执行机的输出停在 `Apple/TaskPulseKit/.build/debug/taskpulsekit-check` 这一行命令回显之后。Makefile 先跑 kit-check，跑完才执行 `swift build` 和 `.build/debug/taskpulse-check`，而这两条命令的回显都没出现，说明执行机上主程序还没启动，`DesignDocChecks` 根本没有运行。
- **最可疑的是 kit-check**：`taskpulsekit-check` 的输出写进管道时会整块缓冲，所以卡在它内部时一行也看不到。它会访问钥匙串；本机钥匙串不可写，直接打印「SKIP 钥匙串不可写，跳过配对记录存取」。如果执行机上钥匙串在等授权弹窗，就会一直卡住。这只是推测，没有证实，而且按约束我不能改 `Apple/`。
- **你列的几处疑点都已排除**：
  - 解析是 `for line in …` 逐行走一遍，不用手动推进索引，不会死循环。
  - 正则不跨行，不会严重回溯。
  - 只读 `docs/todo/` 下一层和 `Sources/taskpulse-check/` 下一层，不递归，也不碰 `.build`。
  - 夹具放在 `scratch/design-docs`，用完删除，不读输入。
  - 编译没有错误，也不会重试构建。
- **本机耗时**：在基线上跑 `make check`，全量冷构建加运行约 1.5 分钟（kit 30 秒，主包 66 秒），正常结束。加上本次改动后增量运行也正常结束。

## 改了什么
1. **新增 `Sources/taskpulse-check/DesignDocChecks.swift`**，在 `main.swift` 的 `try checkSteps(scratch)` 后面加一行 `try checkDesignDocs(scratch)`。它扫描 `docs/todo/*/design.md` 的「已知不足」「后续（本期未做）」两节，每条要满足下面二者之一：
   - 写了「已解决」，并用「」引用一个检查名，这个名字能在 `Sources/taskpulse-check/*.swift` 的 `check("…")` 里找到；
   - 写了「接受，不做」，后面去掉标点和空白后还有理由。
2. **处置 15 条**：002 第 87-91 行、003 第 81-85 行、004 第 131-135 行，都在原文后追加「**接受，不做**：理由」，原意不变。004 第一条保持原样，它引用的 6 个检查名都存在，真实文档检查能通过，所以没有停下。
3. **004「进展」追加一行**：2026-11-26，新增 7 项检查，`make check` 364 项通过。364 是本次实际运行的数字（基线 357 加新增 7）。

## 检查名称与结果（7 项全部 PASS）
- 「docs/todo 各 design.md 的「已知不足」「后续（本期未做）」每条都已处置：已解决并引用存在的检查名，或接受，不做并写理由」
- 「处置检查读到 002、003、004 的待处置条目共 16 条以上，解析没有漏读」
- 「夹具：已解决引用存在的检查名（含删除线、嵌套「」）与接受，不做写了理由（含续行）时无违规，其他小节不扫描」
- 「夹具：缺少处置的条目判失败」
- 「夹具：已解决但引用的检查名不存在时判失败」
- 「夹具：已解决但没有用「」括起检查名时判失败」
- 「夹具：接受，不做后没有理由时判失败（只有标点、空白或在行尾）」

在基线文档上，第一项本来会失败：15 条都没有处置。我没有把文档改回去单独跑一遍来演示。

改动的文件：`Sources/taskpulse-check/DesignDocChecks.swift`（新增）、`Sources/taskpulse-check/main.swift`，以及 002、003、004 三份 `design.md`。没有动产品代码、`Apple/` 和 `Makefile`。

## 已知不足
- 执行机超时的原因没有找到。如果执行机上还是卡在 kit-check，需要执行机方面查钥匙串授权或调整超时设置，这超出了本单范围。
- 004 进展里之前那行写的 312 已经过时（本次基线就是 357），我没有改那一行。
- 以后如果 design.md 新增了需要处置的小节，或者改用别的标题，要同步更新 `designDocDispositionSections`。

## 设计决定
- **「已解决」的判定**：只要求至少一个「」里的内容是真实检查名。004 第一条的「」里还引用了界面文案，比如「不计数」，不能要求每个都是检查名。
- **嵌套「」**：按最外层截取，因为已有的检查名里就带「」，例如「41 个字符的标题保留前 40 个字符并加「…」」。
- **检查名从源码现读**：正则 `\bcheck\(\s*"…"` 允许名字换到下一行。这一轮多排除了字符串里的换行，避免一次匹配跨好几行。用插值拼出来的名字跳过。夹具里的源码用 `"check" + "("` 拼出来，这样扫描真实源码时不会把假名字读进去。
- **列表项解析**：`- ` 开头算新条目，缩进行算续行，空行跳过；遇到不缩进的段落或标题就结束当前条目。
- **处置理由**：这些条目都要写代码才能解决，或者受安全规则、真机条件限制，所以一律写「接受，不做」。三份文档里都没有在途需求跟进，理由里写明了「目前没有在途需求跟进」。
- **未决**：执行机超时的根因，需要执行机侧确认。

## 基线

main · c76ec9c117089f701defaed73437b4c1d88bb57c

## 代码分支与提交

auto-harness/25aa00b13c65cd0ad4c4c50d7302230b-code · 299557eb57c3c1ddab5dfe3228390f577c57d540

https://github.com/zero7room/task-pulse/compare/c76ec9c117089f701defaed73437b4c1d88bb57c...299557eb57c3c1ddab5dfe3228390f577c57d540

## diffstat

```
 Sources/taskpulse-check/DesignDocChecks.swift | 163 ++++++++++++++++++++++++++
 Sources/taskpulse-check/main.swift            |   1 +
 docs/todo/002_lan_companion/design.md         |  10 +-
 docs/todo/003_claude_monitor/design.md        |  10 +-
 docs/todo/004_task_management/design.md       |  11 +-
 5 files changed, 180 insertions(+), 15 deletions(-)

```

## diff

```diff
diff --git a/Sources/taskpulse-check/DesignDocChecks.swift b/Sources/taskpulse-check/DesignDocChecks.swift
new file mode 100644
index 0000000..307fde7
--- /dev/null
+++ b/Sources/taskpulse-check/DesignDocChecks.swift
@@ -0,0 +1,163 @@
+import Foundation
+
+/// Sections of docs/todo/*/design.md whose list items must each carry a disposition.
+let designDocDispositionSections: Set<String> = ["## 已知不足", "## 后续（本期未做）"]
+
+/// Every literal name passed to `check` in the Swift files of `dir` (not recursive). Names built
+/// with string interpolation are skipped because they cannot be quoted verbatim in a document.
+func designDocCheckNames(in dir: URL) throws -> Set<String> {
+    let regex = try NSRegularExpression(pattern: #"\bcheck\(\s*"((?:[^"\\\n]|\\.)*)""#)
+    var names = Set<String>()
+    let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
+    for file in files where file.pathExtension == "swift" {
+        let text = try String(contentsOf: file, encoding: .utf8)
+        let range = NSRange(text.startIndex..., in: text)
+        for match in regex.matches(in: text, range: range) {
+            guard let r = Range(match.range(at: 1), in: text) else { continue }
+            let raw = String(text[r])
+            if raw.contains("\\(") { continue }
+            names.insert(raw.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\"))
+        }
+    }
+    return names
+}
+
+/// List items (with their indented continuation lines) under the disposition sections of one document.
+func designDocDispositionItems(_ text: String) -> [String] {
+    var items = [String]()
+    var inSection = false
+    var current: String?
+    func flush() { if let item = current { items.append(item) }; current = nil }
+    for line in text.components(separatedBy: "\n") {
+        if line.hasPrefix("# ") || line.hasPrefix("## ") {
+            flush()
+            inSection = designDocDispositionSections.contains(line.trimmingCharacters(in: .whitespaces))
+            continue
+        }
+        guard inSection else { continue }
+        if line.hasPrefix("- ") || line.hasPrefix("* ") {
+            flush()
+            current = String(line.dropFirst(2))
+        } else if line.trimmingCharacters(in: .whitespaces).isEmpty {
+            continue
+        } else if line.first?.isWhitespace == true, let item = current {
+            current = item + " " + line.trimmingCharacters(in: .whitespaces)
+        } else {
+            flush()
+        }
+    }
+    flush()
+    return items
+}
+
+/// Top-level 「…」 spans; nested quotes stay inside the outer span so check names that contain 「」 still match.
+func designDocQuoted(_ text: String) -> [String] {
+    var spans = [String]()
+    var depth = 0
+    var buffer = ""
+    for ch in text {
+        if ch == "「" {
+            if depth > 0 { buffer.append(ch) }
+            depth += 1
+        } else if ch == "」", depth > 0 {
+            depth -= 1
+            if depth == 0 { spans.append(buffer); buffer = "" } else { buffer.append(ch) }
+        } else if depth > 0 {
+            buffer.append(ch)
+        }
+    }
+    return spans
+}
+
+/// Why an item fails, or nil when it is resolved with an existing check name or accepted with a reason.
+func designDocViolation(_ item: String, checkNames: Set<String>) -> String? {
+    if item.contains("已解决"), designDocQuoted(item).contains(where: { checkNames.contains($0) }) { return nil }
+    if let accepted = item.range(of: "接受，不做") {
+        let filler = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "*_~：:，,。.、;；-—（）()"))
+        let reason = item[accepted.upperBound...].unicodeScalars.filter { !filler.contains($0) }
+        if !reason.isEmpty { return nil }
+        return "「接受，不做」后没有理由"
+    }
+    if item.contains("已解决") { return "「已解决」没有引用存在的检查名" }
+    return "缺少处置"
+}
+
+/// Violations across docs/todo/*/design.md under `todo`, each as "目录：原因：条目开头".
+func designDocViolations(todo: URL, checkNames: Set<String>) throws -> (items: Int, violations: [String]) {
+    let fm = FileManager.default
+    var count = 0
+    var violations = [String]()
+    let dirs = try fm.contentsOfDirectory(at: todo, includingPropertiesForKeys: nil)
+        .sorted { $0.lastPathComponent < $1.lastPathComponent }
+    for dir in dirs {
+        let doc = dir.appendingPathComponent("design.md")
+        guard fm.fileExists(atPath: doc.path) else { continue }
+        for item in designDocDispositionItems(try String(contentsOf: doc, encoding: .utf8)) {
+            count += 1
+            if let reason = designDocViolation(item, checkNames: checkNames) {
+                violations.append("\(dir.lastPathComponent)：\(reason)：\(item.prefix(40))")
+            }
+        }
+    }
+    return (count, violations)
+}
+
+func checkDesignDocs(_ scratch: URL) throws {
+    let fm = FileManager.default
+    let root = fixtures.deletingLastPathComponent()
+    let names = try designDocCheckNames(in: root.appendingPathComponent("Sources/taskpulse-check"))
+    let real = try designDocViolations(todo: root.appendingPathComponent("docs/todo"), checkNames: names)
+    for line in real.violations { print("  待处置 \(line)") }
+    check("docs/todo 各 design.md 的「已知不足」「后续（本期未做）」每条都已处置：已解决并引用存在的检查名，或接受，不做并写理由",
+          real.violations.isEmpty)
+    check("处置检查读到 002、003、004 的待处置条目共 16 条以上，解析没有漏读", real.items >= 16)
+
+    // Synthetic repository: one Sources directory and one docs/todo document per case.
+    let base = scratch.appendingPathComponent("design-docs")
+    let sources = base.appendingPathComponent("Sources")
+    try fm.createDirectory(at: sources, withIntermediateDirectories: true)
+    defer { try? fm.removeItem(at: base) }
+    // Built from pieces so the real-source scan does not pick these names up from this file.
+    let call = "check" + "("
+    let fixtureSource = [call + #""夹具检查一", true)"#,
+                         call + "\n    " + #""夹具检查「嵌套」二", true)"#,
+                         call + #""夹具 \(index) 插值", true)"#].joined(separator: "\n")
+    try Data(fixtureSource.utf8).write(to: sources.appendingPathComponent("FixtureChecks.swift"))
+    let fixtureNames = try designDocCheckNames(in: sources)
+    func run(_ name: String, _ body: String) throws -> (items: Int, violations: [String]) {
+        let todo = base.appendingPathComponent(name)
+        let dir = todo.appendingPathComponent("001_夹具")
+        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
+        try Data("# 夹具\n\n\(body)\n".utf8).write(to: dir.appendingPathComponent("design.md"))
+        return try designDocViolations(todo: todo, checkNames: fixtureNames)
+    }
+
+    let good = try run("good", """
+        ## 已知不足
+
+        - ~~旧问题~~ **已解决（2026-11-26）**：检查：「夹具检查一」。
+        - 嵌套名称的问题。已解决，见「夹具检查「嵌套」二」。
+        - 续行的问题，
+          第二行写明 **接受，不做**：系统不提供这项信息。
+
+        ## 后续（本期未做）
+
+        - 远程功能。接受，不做：需要负责人确认。
+
+        ## 进展
+
+        - 进展里的条目不需要处置。
+        """)
+    check("夹具：已解决引用存在的检查名（含删除线、嵌套「」）与接受，不做写了理由（含续行）时无违规，其他小节不扫描",
+          good.items == 4 && good.violations.isEmpty && fixtureNames.count == 2)
+    let missing = try run("missing", "## 已知不足\n\n- 只写了问题，没有处置。\n- 另一条。接受，不做：理由齐全。")
+    check("夹具：缺少处置的条目判失败", missing.violations.count == 1 && missing.violations[0].contains("缺少处置"))
+    let unknown = try run("unknown", "## 后续（本期未做）\n\n- ~~旧问题~~ **已解决**：检查：「不存在的检查」「夹具」。")
+    check("夹具：已解决但引用的检查名不存在时判失败",
+          unknown.violations.count == 1 && unknown.violations[0].contains("没有引用存在的检查名"))
+    let unquoted = try run("unquoted", "## 已知不足\n\n- 旧问题。已解决，检查：夹具检查一。")
+    check("夹具：已解决但没有用「」括起检查名时判失败", unquoted.violations.count == 1)
+    let bare = try run("bare", "## 已知不足\n\n- 问题一。**接受，不做**。\n- 问题二。接受，不做：  \n- 问题三。接受，不做")
+    check("夹具：接受，不做后没有理由时判失败（只有标点、空白或在行尾）",
+          bare.items == 3 && bare.violations.count == 3 && bare.violations.allSatisfy { $0.contains("没有理由") })
+}
diff --git a/Sources/taskpulse-check/main.swift b/Sources/taskpulse-check/main.swift
index ea44e40..ea8e52c 100644
--- a/Sources/taskpulse-check/main.swift
+++ b/Sources/taskpulse-check/main.swift
@@ -293,6 +293,7 @@ do {
     try checkSessionCaches(scratch)
     checkNotifications()
     try checkSteps(scratch)
+    try checkDesignDocs(scratch)
 } catch { print("FAIL 读取合成夹具（\(error)）"); failed += 1 }
 print("合计 \(passed) PASS，\(failed) FAIL")
 exit(failed == 0 ? 0 : 1)
diff --git a/docs/todo/002_lan_companion/design.md b/docs/todo/002_lan_companion/design.md
index 25215b8..bffda9c 100644
--- a/docs/todo/002_lan_companion/design.md
+++ b/docs/todo/002_lan_companion/design.md
@@ -84,11 +84,11 @@ Bonjour 服务类型为 `_taskpulse._tcp`，实例名是 Mac 的电脑名。TXT
 
 ## 后续（本期未做）
 
-- **表盘复杂功能和小组件（WidgetKit）**：显示任务数，有等待时显示举手图标。需要再加一个小组件扩展目标、App Group 共享数据，并安排时间线刷新。没有真机无法验证刷新频率和耗电，所以留到下期。
-- **iPhone 锁屏实时活动**：需要 ActivityKit 和后台刷新。后台的局域网请求受系统限制，要先在真机上验证可行性。
-- **TLS 或证书固定**：见「安全」一节。
-- **远程操作**（中断、结束任务）：需要负责人另行确认。
-- 在 Mac 面板上列出已配对的设备，并能单独吊销某一台。
+- **表盘复杂功能和小组件（WidgetKit）**：显示任务数，有等待时显示举手图标。需要再加一个小组件扩展目标、App Group 共享数据，并安排时间线刷新。没有真机无法验证刷新频率和耗电，所以留到下期。**接受，不做**：要新增扩展目标和 App Group，并改动 iPhone 与手表工程；本机没有 Xcode 和真机，无法验证刷新频率和耗电。目前没有在途需求跟进。
+- **iPhone 锁屏实时活动**：需要 ActivityKit 和后台刷新。后台的局域网请求受系统限制，要先在真机上验证可行性。**接受，不做**：本机没有真机，可行性无法先行验证；目前没有在途需求跟进。
+- **TLS 或证书固定**：见「安全」一节。**接受，不做**：接口全部只读、token 可以吊销，首版接受明文传输的风险；要加 TLS 须先定证书固定方案并改配对流程和手机端。目前没有在途需求跟进。
+- **远程操作**（中断、结束任务）：需要负责人另行确认。**接受，不做**：这会放开局域网写操作（目前写请求返回 405），且须满足 004 的二次确认和操作日志规则；负责人确认前不做。
+- 在 Mac 面板上列出已配对的设备，并能单独吊销某一台。**接受，不做**：Mac 只保存 token 的摘要，没有设备名，单台吊销要改协议和面板；目前可用重置配对码一次吊销所有设备。目前没有在途需求跟进。
 
 ## 进展
 
diff --git a/docs/todo/003_claude_monitor/design.md b/docs/todo/003_claude_monitor/design.md
index f259a0d..057b9de 100644
--- a/docs/todo/003_claude_monitor/design.md
+++ b/docs/todo/003_claude_monitor/design.md
@@ -78,8 +78,8 @@
 
 ## 已知不足
 
-- 等工具权限时 Claude 还没把这次工具调用写进对话记录，只能显示「等你确认：工具权限」，读不到具体命令。
-- `shell` 状态（只剩后台 Bash）不计数。若后台命令是 Claude 正在等的构建或测试，它要等命令结束、Claude 被唤醒开新一轮后才重新计入。
-- 桌面端、VS Code、`bg` 后台会话和 Agent SDK 的来源映射按 Claude Code 自己的分类写出，本机没有这些会话，未实测。
-- 冷启动遇到很长的单轮对话（数十 MB）时首次读取会到 100 ms 量级，之后只读增量。
-- 冷启动找标题时，记录里没有 `custom-title`（多数会话如此）就会从本轮起点一直倒查到文件开头，即使本轮靠近尾部，也要读完整个前部。50 MB 冷启动检查的尾部布局特意在尾部附近放了两种标题，所以 8 MiB 上限不覆盖这种情况。
+- 等工具权限时 Claude 还没把这次工具调用写进对话记录，只能显示「等你确认：工具权限」，读不到具体命令。**接受，不做**：弹出权限框时对话记录里还没有这次工具调用，TaskPulse 只读文件，没有其他只读来源能拿到命令。
+- `shell` 状态（只剩后台 Bash）不计数。若后台命令是 Claude 正在等的构建或测试，它要等命令结束、Claude 被唤醒开新一轮后才重新计入。**接受，不做**：`shell` 状态分不出 Claude 在等的命令和与本轮无关的后台命令，计入会让空闲会话一直占着数字；Claude 开新一轮后会重新计入。
+- 桌面端、VS Code、`bg` 后台会话和 Agent SDK 的来源映射按 Claude Code 自己的分类写出，本机没有这些会话，未实测。**接受，不做**：本机没有这些会话，无法实测；映射沿用 Claude Code 自己的分类，遇到实际不符时另开需求修正。
+- 冷启动遇到很长的单轮对话（数十 MB）时首次读取会到 100 ms 量级，之后只读增量。**接受，不做**：只发生在冷启动首次读取，之后只读增量；读取量和耗时上限已由「Claude 50 MB 会话记录冷启动耗时低于阈值（尾部 2 秒，开头 20 秒）」等 50 MB 冷启动检查限住。
+- 冷启动找标题时，记录里没有 `custom-title`（多数会话如此）就会从本轮起点一直倒查到文件开头，即使本轮靠近尾部，也要读完整个前部。50 MB 冷启动检查的尾部布局特意在尾部附近放了两种标题，所以 8 MiB 上限不覆盖这种情况。**接受，不做**：缩短倒查要改 Core 的标题查找规则，属于代码改动；这只影响冷启动首次读取，最多把整份记录读一遍，之后只读增量。目前没有在途需求跟进。
diff --git a/docs/todo/004_task_management/design.md b/docs/todo/004_task_management/design.md
index b731825..02e618e 100644
--- a/docs/todo/004_task_management/design.md
+++ b/docs/todo/004_task_management/design.md
@@ -128,14 +128,15 @@ VERIFY refused: 任务信息已过期，请等面板刷新后再试
 ## 已知不足
 
 - ~~**桌面端接手的残留轮次**：一轮在 TUI 中被杀掉（没有 `turn_aborted`）后，如果桌面端打开这条对话，桌面 app-server 会持有线程锁，001 的规则会把它当作仍在运行的客户端任务。TaskPulse 正在运行时能凭「同一轮换了托管进程」标出「本轮实际已停止」；若 TaskPulse 是之后才启动的，只能等 30 分钟无新记录的提示。桌面端不会自动释放这类线程，守护进程的 `thread/archive` 也因「already has an active writer」拒绝。建议 001 后续考虑把这条判据从「提示」升级为「不计数」，由核心决策会话定。~~ **已解决（2026-11-26）**：负责人决定升级为「不计数」。带「本轮由已退出的进程发起…」原因的行（同一轮换了 PID，或托管进程启动晚于本轮 2 秒以上）由 `TaskManagement.isCounted` 判为不计数，`Snapshot.count`、菜单栏 `MenuStatus`、面板顶部数字和局域网计数共用 `Snapshot.countedTasks`；这一行仍留在任务列表里显示原因。检查：「同一轮先后由两个 PID 托管时不计入菜单栏数字和 --snapshot 的 count」「托管进程晚于本轮开始 2 秒以上时不计数，恰好 2 秒仍计数」「不计数的重新打开轮次仍留在面板列表，原因写明本轮实际已停止」「正常运行、等你确认，以及仅因父进程为 launchd、没有终端或 30 分钟无新记录而可能被遗忘的任务照常计数」「坏输入：缺少托管进程的 PID 与事实时不判为重新打开，照常计数」「Codex 会话目录夹具：终端发起的轮次被桌面端重新打开后，列表保留一行但计数为 0」。仍有的局限：TaskPulse 在接手之后才启动、且接手进程（如早已开着的桌面端）启动早于本轮时，两条证据都没有，这一项仍计数，只能等 30 分钟无新记录的提示。
-- 守护进程线程的「中断」与终端里按 Esc 一致，后台命令可能仍在运行；要彻底停掉需用「结束」。
-- 守护进程线程与终端窗口的对应靠工作目录匹配，同目录开着别的终端时不会报「没有终端」。
-- 客户端任务没有中断入口，只能打开对话后在桌面端处理。
-- Claude 没有中断，也没有打开窗口；Claude 若通过 node 启动（路径不含 claude），会被可执行文件校验拒绝。
-- 打开桌面端对话会把 ChatGPT 切到前台，这是 `codex://` 深链的行为。
+- 守护进程线程的「中断」与终端里按 Esc 一致，后台命令可能仍在运行；要彻底停掉需用「结束」。**接受，不做**：这是守护进程中断请求本身的语义；要停掉后台命令已有「结束」可用。
+- 守护进程线程与终端窗口的对应靠工作目录匹配，同目录开着别的终端时不会报「没有终端」。**接受，不做**：守护进程不提供线程与终端窗口的对应关系，只能按目录匹配；同目录有终端时少报孤岛，比误报后让用户结束仍在用的任务更安全。
+- 客户端任务没有中断入口，只能打开对话后在桌面端处理。**接受，不做**：桌面端没有可供外部调用的中断接口，向共享宿主发信号会影响其他对话，违反本需求的安全规则。
+- Claude 没有中断，也没有打开窗口；Claude 若通过 node 启动（路径不含 claude），会被可执行文件校验拒绝。**接受，不做**：Claude Code 没有可供外部调用的中断或打开接口；放宽可执行文件校验会削弱「只对 codex、claude 进程发信号」的安全规则。
+- 打开桌面端对话会把 ChatGPT 切到前台，这是 `codex://` 深链的行为。**接受，不做**：切到前台由系统打开深链时决定，TaskPulse 无法控制，且只在用户点「打开」时发生。
 
 ## 进展
 
 - 2026-11-22　立项并完成首版。实测各托管方式的信号与守护进程请求（见「实测」）；Core 中加入孤岛判定、控制项与信号安全校验；实现 `TaskControl.swift`、`DaemonClient.stop`、LockScanner 的进程事实与终端客户端、Collector 填充与 AppDelegate 注入；001 的只读约定改为「采集只读，用户点击后才发送单次操作」。`taskpulse-check` 新增 004 断言（每条孤岛判据及其边界、每种托管方式的控制项、PID 复用、共享宿主、非本人进程、非 codex/claude、不再持锁）。测试进程已全部清理（`ps` 中没有 `/tmp/tp004` 相关进程，守护进程已卸载全部测试线程）。遗留一项显示：深链实测时桌面端打开了测试线程 `01a20135…`（`/tmp/tp004/tui3dir`，其上一轮被 SIGINT 杀死、没有结束事件），桌面 app-server 一直持有它的锁，面板因此显示一条客户端任务，没有任何进程在跑；它会在桌面端释放该线程（如重启桌面端）后消失，见「已知不足」第一条。`make lint` 通过，`make check` 249 项通过。
 - 2026-11-25　时长文字统一：Core 新增 `durationText(minutes:)`（不足 60 分钟写「N 分钟」，满 60 分钟写「X 小时 Y 分钟」，Y 为 0 时只写「X 小时」），「等你确认已 …」「…没有新记录」、001/003 的「…无新记录」和异常中断区的「…前」都改用它；阈值、计时口径与向下取整不变。`taskpulse-check` 新增 4 项，原「等你确认已 66 分钟」改为「等你确认已 1 小时 6 分钟」；`make lint` 通过，`make check` 253 项通过。
 - 2026-11-26　「已知不足」第一条改为不计数：Core 新增 `TaskManagement.reopenedReason`、`TaskManagement.isCounted` 与 `Snapshot.countedTasks`，`--snapshot` 的 `count`、菜单栏数字与无障碍文字、面板顶部数字和局域网 `count`/`waitingCount` 都不再计入带「本轮由已退出的进程发起…」原因的行，这一行仍留在任务列表里；判据（换 PID、托管进程晚于本轮 2 秒以上）与 10、30 分钟阈值不变。README「计数口径」改写并写明 TaskPulse 启动晚于接手时的局限，ReadmeChecks 对应断言随之更新。`ManagementChecks` 新增 6 项；`make lint` 通过，`make check` 312 项通过。
+- 2026-11-26　新增 `DesignDocChecks.swift`：扫描 `docs/todo/*/design.md` 的「已知不足」「后续（本期未做）」，每条须标「已解决」并用「」引用 `taskpulse-check` 中存在的检查名，或写「接受，不做」并给出理由；002、003、本文各 5 条补上处置，本节第一条原样保留。新增 7 项检查（真实文档 2 项、临时目录夹具 5 项）；`make lint` 通过，`make check` 364 项通过。

```

## 技能

起步：std-coding、std-testing

执行中加载：无

## 执行机独立验证

["make", "check"] · 退出码 0

```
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
INFO Codex 50 MB 冷启动：尾部 3178882 字节 0.000623417 秒，开头 105973217 字节 0.136431208 秒
PASS Codex 50 MB rollout 冷启动，开始事件靠近尾部时读取不超过 4 MiB
PASS Codex 50 MB rollout 冷启动，开始事件靠近开头时读取不超过 104 MiB
PASS Codex 50 MB rollout 冷启动识别最后一轮的 turn id 和起点
PASS Codex 50 MB rollout 冷启动耗时低于阈值（尾部 2 秒，开头 20 秒）
INFO Claude 50 MB 冷启动：尾部 7341553 字节 0.001280541 秒，开头 105940672 字节 0.183413125 秒
PASS Claude 50 MB 会话记录冷启动，提问靠近尾部时读取不超过 8 MiB
PASS Claude 50 MB 会话记录冷启动，提问靠近开头时读取不超过 104 MiB
PASS Claude 50 MB 会话记录冷启动识别最后的提问和标题
PASS Claude 50 MB 会话记录冷启动耗时低于阈值（尾部 2 秒，开头 20 秒）
PASS 冷启动合成文件读完即删除
PASS 30 个 Codex 和 30 个 Claude 会话冷启动：Codex 30 项进行中，Claude 25 项进行中、5 项中断
INFO 60 个会话无变化的增量轮：0 字节 0.00341925 秒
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
合计 364 PASS，0 FAIL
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
[2/29] Emitting module TaskPulseCore
[3/30] Compiling TaskPulseCore ThreadState.swift
[4/30] Compiling TaskPulseCore Steps.swift
[5/30] Compiling TaskPulseCore RolloutCatalog.swift
[6/30] Compiling TaskPulseCore RolloutEvent.swift
[7/30] Compiling TaskPulseCore Notifications.swift
[8/30] Compiling TaskPulseCore PanelModel.swift
[9/30] Compiling TaskPulseKit Client.swift
[10/30] Compiling TaskPulseKit Feed.swift
[11/30] Compiling TaskPulseKit Pairing.swift
[12/30] Compiling TaskPulseKit Display.swift
[13/30] Compiling TaskPulseKit Protocol.swift
[14/30] Emitting module TaskPulseKit
[15/30] Compiling TaskPulseKit Discovery.swift
[16/30] Compiling TaskPulseCore SessionCaches.swift
[17/30] Compiling TaskPulseCore Snapshot.swift
[18/30] Compiling TaskPulseCore TaskSummary.swift
[19/30] Compiling TaskPulseCore TaskManagement.swift
[20/30] Compiling TaskPulseCore ToolCall.swift
[21/30] Compiling TaskPulseCore JSONLines.swift
[22/30] Compiling TaskPulseCore LockOwner.swift
[23/30] Compiling TaskPulseCore ClaudeSession.swift
[24/30] Compiling TaskPulseCore DisplayText.swift
[25/35] Compiling TaskPulseLAN PairingAuthority.swift
[26/35] Emitting module TaskPulseLAN
[27/35] Compiling TaskPulseLAN LocalNetwork.swift
[28/35] Compiling TaskPulseLAN HTTP.swift
[29/35] Compiling TaskPulseLAN LANServer.swift
[30/64] Compiling taskpulse_check StepChecks.swift
[31/64] Compiling taskpulse_check ReviewChecks.swift
[32/65] Compiling taskpulse_check ReadmeChecks.swift
[33/65] Compiling taskpulse_check PerfChecks.swift
[34/65] Compiling taskpulse_check NotificationChecks.swift
[35/65] Compiling taskpulse_check LANChecks.swift
[36/65] Compiling taskpulse_check ManagementChecks.swift
[37/65] Emitting module taskpulse_check
[38/65] Compiling taskpulse_check DesignDocChecks.swift
[39/65] Compiling taskpulse_check ClaudeChecks.swift
[40/65] Compiling taskpulse_check main.swift
[40/64] Linking taskpulse-check
[41/64] Applying taskpulse-check
[43/64] Emitting module TaskPulse
[44/64] Compiling TaskPulse TaskPulseApp.swift
[45/64] Compiling TaskPulse PanelInteraction.swift
[46/64] Compiling TaskPulse RolloutCatalog.swift
[47/64] Compiling TaskPulse TaskControl.swift
[48/64] Compiling TaskPulse PanelPreview.swift
[49/64] Compiling TaskPulse PulseStrip.swift
[50/64] Compiling TaskPulse PanelActions.swift
[51/64] Compiling TaskPulse PanelView.swift
[52/64] Compiling TaskPulse NotificationFooter.swift
[53/64] Compiling TaskPulse PairingFooter.swift
[54/64] Compiling TaskPulse DaemonClient.swift
[55/64] Compiling TaskPulse LANService.swift
[56/64] Compiling TaskPulse Launcher.swift
[57/64] Compiling TaskPulse LockScanner.swift
[58/64] Compiling TaskPulse TaskRowView.swift
[59/64] Compiling TaskPulse Theme.swift
[60/64] Compiling TaskPulse ClaudeCollector.swift
[61/64] Compiling TaskPulse Collector.swift
[62/65] Compiling TaskPulse WaitingNotifier.swift
[62/64] Linking TaskPulse
[63/64] Applying TaskPulse
Build complete! (5.29s)
swift build --package-path Apple/TaskPulseKit -Xswiftc -warnings-as-errors
[0/1] Planning build
Building for debugging...
[0/4] Write swift-version--1AB21518FC5DEDBE.txt
[2/11] Compiling TaskPulseKit Protocol.swift
[3/11] Compiling TaskPulseKit Display.swift
[4/11] Compiling TaskPulseKit Pairing.swift
[5/11] Compiling TaskPulseKit Feed.swift
[6/11] Emitting module TaskPulseKit
[7/11] Compiling TaskPulseKit Discovery.swift
[8/11] Compiling TaskPulseKit Client.swift
[9/13] Compiling taskpulsekit_check main.swift
[10/13] Emitting module taskpulsekit_check
[10/12] Linking taskpulsekit-check
[11/12] Applying taskpulsekit-check
Build complete! (1.27s)
```
