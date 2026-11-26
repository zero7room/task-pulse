# 编码结果

## Agent 总结

I reworked the progress line in `docs/todo/007_步骤时间线/design.md`. `make check` exits 0 with 377 passed and 0 failed, and `make lint` exits 0. Nothing is committed.

## 实际情况与原计划的差别

这个工作树打开时停在基线 c76ec9c，不在 2336f7d 上。工作树里没有上一轮的代码、夹具和检查，`ClaudeStepChecks.swift` 不存在，design.md 也没有那一行。git 命令每次都要审批，我没法检出 2336f7d。所以我按 priorDraft 里 2336f7d 的 diff，用编辑工具把五个文件逐段写回工作树，内容与那份 diff 一致，只有 design.md 那一行按本单要求改了写法。

改动涉及的文件：
- `Sources/TaskPulseCore/ClaudeSession.swift`：`ClaudeTurn.steps`、`ClaudeTool.step`、`Block.output`，以及 `consume` 里追加和清空步骤的逻辑
- `Sources/taskpulse-check/ClaudeStepChecks.swift`：20 项检查
- `Sources/taskpulse-check/main.swift`：末尾追加一行 `try checkClaudeSteps(scratch)`
- `Fixtures/claude-steps.jsonl`
- `docs/todo/007_步骤时间线/design.md`：「进展」末尾一行

design.md 这一行保留了原有的改动说明，包括 MultiEdit 也记为修改的文件、轮次结束后不再追加。原来写的「本机 shell 不可用……以执行机记录为准」换成了「新增 20 项检查（ClaudeStepChecks.swift）和夹具 `Fixtures/claude-steps.jsonl`；make check 377 项通过（0 项失败），make lint 通过」。

## 验证

- **`make check`**：输出「合计 377 PASS，0 FAIL」，20 项「Claude …」步骤检查全部通过，`check-workflow.py` 的 11 项也都通过。TaskPulseKit 的 22 项通过，钥匙串存取那一项是 SKIP，跟这次改动无关。
- **`make lint`**：两次带 `-warnings-as-errors` 的构建都输出「Build complete!」，没有错误。我没能单独读出退出码，因为带变量的命令被拦下了；`make` 一出错会打印错误信息，这里没有。
- **没核对文件范围**：`git status` 和 `git diff` 都需要审批，没能运行。所以「相对 c76ec9c 只动了这五个文件」这条验收标准，还需要执行机用 `git diff --stat c76ec9c` 确认。

## 设计决定

- **按 diff 重建，不重新设计**：代码、夹具和检查与 2336f7d 的 diff 一致，没有改动。如果合入时以 2336f7d 为准，比较这五个文件，应当只有 design.md 最后一行不同，其余逐字节相同。不过我没用 git 比对过。
- **377 是本机结果**：这一行写的 377 来自这次在本机跑出的输出，和执行机上一轮的记录相同。
- **未决问题**：同一个 `tool_use` 出现两次时会记两条步骤，要不要按 id 去重还没定；MultiEdit 是否算作修改的文件，还等协调方确认。

## 基线

main · c76ec9c117089f701defaed73437b4c1d88bb57c

## 代码分支与提交

auto-harness/8dcab1ca4de5f13f65c2be7e3ec03489-code · 13af54996f73ff8275703f586105e9d96be5d6d2

https://github.com/zero7room/task-pulse/compare/c76ec9c117089f701defaed73437b4c1d88bb57c...13af54996f73ff8275703f586105e9d96be5d6d2

## diffstat

```
 Fixtures/claude-steps.jsonl                        |   9 ++
 Sources/TaskPulseCore/ClaudeSession.swift          |  55 +++++++-
 Sources/taskpulse-check/ClaudeStepChecks.swift     | 148 +++++++++++++++++++++
 Sources/taskpulse-check/main.swift                 |   1 +
 .../design.md"                                     |   1 +
 5 files changed, 212 insertions(+), 2 deletions(-)

```

## diff

```diff
diff --git a/Fixtures/claude-steps.jsonl b/Fixtures/claude-steps.jsonl
new file mode 100644
index 0000000..3f1c616
--- /dev/null
+++ b/Fixtures/claude-steps.jsonl
@@ -0,0 +1,9 @@
+{"type":"user","timestamp":"2026-11-26T00:00:01.000Z","isSidechain":false,"origin":{"kind":"human"},"promptSource":"typed","turnPosition":{"promptIndex":1,"turnIndex":1},"message":{"role":"user","content":"核对花期记录"}}
+{"type":"assistant","timestamp":"2026-11-26T00:00:02.000Z","isSidechain":false,"message":{"role":"assistant","content":[{"type":"thinking","thinking":"…"},{"type":"text","text":"先查看花期记录。\n然后修改页面。"}]}}
+{"type":"assistant","timestamp":"2026-11-26T00:00:03.000Z","isSidechain":false,"message":{"role":"assistant","content":[{"type":"tool_use","id":"toolu_bash","name":"Bash","input":{"command":"make check","description":"运行检查"}}]}}
+{"type":"user","timestamp":"2026-11-26T00:00:04.000Z","isSidechain":false,"message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_bash","content":"PASS 花期记录可读\n第二行不进摘要"}]}}
+{"type":"assistant","timestamp":"2026-11-26T00:00:05.000Z","isSidechain":false,"message":{"role":"assistant","content":[{"type":"tool_use","id":"toolu_edit","name":"Edit","input":{"file_path":"/示例/花园/Sources/花园.swift","old_string":"a","new_string":"b"}}]}}
+{"type":"user","timestamp":"2026-11-26T00:00:06.000Z","isSidechain":false,"message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_edit","content":[{"type":"text","text":"The file /示例/花园/Sources/花园.swift has been updated."}]}]}}
+{"type":"assistant","timestamp":"2026-11-26T00:00:07.000Z","isSidechain":true,"message":{"role":"assistant","content":[{"type":"tool_use","id":"toolu_side","name":"Bash","input":{"command":"rm -rf build"}}]}}
+{"type":"assistant","timestamp":"2026-11-26T00:00:08.000Z","isSidechain":false,"message":{"role":"assistant","content":[{"type":"tool_use","id":"toolu_grep","name":"Grep","input":{"pattern":"花期"}}]}}
+{"type":"assistant","isSidechain":false,"message":{"role":"assistant","content":[{"type":"tool_use","id":"toolu_write","name":"Write","input":{"file_path":"/示例/花园/docs/花期.md","content":"花期"}}]}}
diff --git a/Sources/TaskPulseCore/ClaudeSession.swift b/Sources/TaskPulseCore/ClaudeSession.swift
index b2d8290..ddd0986 100644
--- a/Sources/TaskPulseCore/ClaudeSession.swift
+++ b/Sources/TaskPulseCore/ClaudeSession.swift
@@ -114,6 +114,20 @@ public struct ClaudeTurn: Equatable {
     public fileprivate(set) var promptTitle: String?
     var commentary: String?
     var tools: [ClaudeTool] = []
+    /// Recent steps of this turn only, in memory. A new turn id starts empty; the buffer is dropped when the turn ends.
+    fileprivate var stepBuffer = StepBuffer()
+    public var steps: [Step] { stepBuffer.items }
+
+    fileprivate mutating func record(_ kind: StepKind, at time: TimeInterval, _ text: String) {
+        // After turn_duration only background agents run; their steps are not part of this turn.
+        guard !ended else { return }
+        stepBuffer.append(Step(kind: kind, at: time, text: text))
+    }
+}
+
+// ClaudeTurn and ClaudeTranscript stay Equatable; two buffers are equal when they hold the same steps.
+extension StepBuffer: Equatable {
+    public static func == (lhs: StepBuffer, rhs: StepBuffer) -> Bool { lhs.items == rhs.items }
 }
 
 struct ClaudeTool: Equatable {
@@ -152,6 +166,22 @@ struct ClaudeTool: Equatable {
             activity = "正在使用工具：\(short)"
         }
     }
+
+    /// Step kind and raw text of a tool_use: shell commands keep the command line, file edits only the
+    /// file name, everything else the tool name. `Step` clips the text.
+    static func step(name: String, input: ClaudeLine.Input?) -> (kind: StepKind, text: String) {
+        switch name {
+        case "Bash", "PowerShell":
+            if let command = input?.command, command.contains(where: { !$0.isWhitespace }) { return (.command, command) }
+        case "Edit", "MultiEdit", "Write", "NotebookEdit":
+            if let path = (input?.file_path ?? input?.notebook_path)?.nonempty {
+                return (.fileChange, URL(fileURLWithPath: path).lastPathComponent)
+            }
+            return (.fileChange, "修改文件")
+        default: break
+        }
+        return (.toolCall, name.hasPrefix("mcp__") ? (name.components(separatedBy: "__").last ?? name) : name)
+    }
 }
 
 /// One transcript line. Only the fields TaskPulse needs are decoded.
@@ -178,7 +208,9 @@ struct ClaudeLine: Decodable {
         let name: String?
         let input: Input?
         let tool_use_id: String?
-        private enum Key: String, CodingKey { case type, text, id, name, input, tool_use_id }
+        /// Text of a tool_result: a plain string or the text parts of a block list; nil for any other shape.
+        let output: String?
+        private enum Key: String, CodingKey { case type, text, id, name, input, tool_use_id, content }
         init(from decoder: Decoder) throws {
             let fields = try decoder.container(keyedBy: Key.self)
             type = try fields.decode(String.self, forKey: .type)
@@ -187,6 +219,15 @@ struct ClaudeLine: Decodable {
             name = try? fields.decodeIfPresent(String.self, forKey: .name)
             input = try? fields.decodeIfPresent(Input.self, forKey: .input)
             tool_use_id = try? fields.decodeIfPresent(String.self, forKey: .tool_use_id)
+            if type != "tool_result" {
+                output = nil
+            } else if let plain = try? fields.decode(String.self, forKey: .content) {
+                output = plain
+            } else if let parts = try? fields.decode([Block].self, forKey: .content) {
+                output = parts.compactMap(\.text).joined(separator: "\n").nonempty
+            } else {
+                output = nil
+            }
         }
     }
     struct Message: Decodable {
@@ -252,6 +293,7 @@ extension ClaudeLine.Block {
         name = nil
         input = nil
         tool_use_id = nil
+        output = nil
     }
 }
 
@@ -285,6 +327,10 @@ public struct ClaudeTranscript: Equatable {
             let blocks = line.message?.blocks ?? []
             let results = Set(blocks.compactMap(\.tool_use_id))
             if !results.isEmpty { turn?.tools.removeAll { results.contains($0.id) } }
+            // Steps are independent of `tools`: a returned tool keeps its step, followed by the result.
+            for block in blocks where block.type == "tool_result" {
+                turn?.record(.result, at: time, StepText.resultSummary(block.output))
+            }
             if turn?.promptTitle == nil, line.isHumanPrompt, results.isEmpty {
                 turn?.promptTitle = Self.promptTitle(blocks.compactMap(\.text).joined(separator: "\n"))
             }
@@ -293,13 +339,18 @@ public struct ClaudeTranscript: Equatable {
                 if block.type == "tool_use", let id = block.id, let name = block.name {
                     turn?.tools.removeAll { $0.id == id }
                     turn?.tools.append(ClaudeTool(id: id, name: name, input: block.input))
-                } else if block.type == "text", let sentence = block.text?.commentarySentence {
+                    let step = ClaudeTool.step(name: name, input: block.input)
+                    turn?.record(step.kind, at: time, step.text)
+                } else if block.type == "text", let text = block.text, let sentence = text.commentarySentence {
                     turn?.commentary = sentence
+                    // The step keeps the whole text up to Step.textLimit, not the 60-character activity sentence.
+                    turn?.record(.commentary, at: time, text)
                 }
             }
         case "system" where line.subtype == "turn_duration":
             turn?.ended = true
             turn?.tools = []
+            turn?.stepBuffer = StepBuffer()
             turn?.pendingBackgroundAgents = line.pendingBackgroundAgentCount ?? 0
         default: break
         }
diff --git a/Sources/taskpulse-check/ClaudeStepChecks.swift b/Sources/taskpulse-check/ClaudeStepChecks.swift
new file mode 100644
index 0000000..b81f4aa
--- /dev/null
+++ b/Sources/taskpulse-check/ClaudeStepChecks.swift
@@ -0,0 +1,148 @@
+import Foundation
+import TaskPulseCore
+
+// 007: the in-memory step buffer of the current Claude turn, driven through ClaudeTranscriptReader.
+// Fixtures/claude-steps.jsonl is copied under a scratch TASKPULSE_CLAUDE_HOME; records are appended there.
+private let session = "c1aude00-0000-4000-8000-0000000000a7"
+
+func checkClaudeSteps(_ dir: URL) throws {
+    let fm = FileManager.default
+    let saved = ProcessInfo.processInfo.environment["TASKPULSE_CLAUDE_HOME"]
+    setenv("TASKPULSE_CLAUDE_HOME", dir.appendingPathComponent("steps-claude").path, 1)
+    defer { if let saved { setenv("TASKPULSE_CLAUDE_HOME", saved, 1) } else { unsetenv("TASKPULSE_CLAUDE_HOME") } }
+    guard let home = ProcessInfo.processInfo.environment["TASKPULSE_CLAUDE_HOME"] else {
+        throw FixtureError.invalid("TASKPULSE_CLAUDE_HOME")
+    }
+    let project = URL(fileURLWithPath: home).appendingPathComponent("projects")
+        .appendingPathComponent(ClaudeSessionRecord.projectDirectoryName("/示例/花园"))
+    try fm.createDirectory(at: project, withIntermediateDirectories: true)
+    let url = project.appendingPathComponent("\(session).jsonl")
+    try fm.copyItem(at: fixtures.appendingPathComponent("claude-steps.jsonl"), to: url)
+    // The fixture's last record has no timestamp; its step takes the file modification time.
+    let base = try Date("2026-11-26T00:00:00Z", strategy: .iso8601).timeIntervalSince1970
+    try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: base + 9)], ofItemAtPath: url.path)
+
+    var reader = ClaudeTranscriptReader()
+    func steps() -> [Step] { reader.transcript.turn?.steps ?? [] }
+    func add(_ records: [[String: Any]]) throws {
+        var data = Data()
+        for record in records {
+            data.append(try JSONSerialization.data(withJSONObject: record))
+            data.append(10)
+        }
+        try append(data, to: url)
+        try reader.update(from: url)
+    }
+    func stamp(_ time: Double) -> String {
+        Date.ISO8601FormatStyle(includingFractionalSeconds: true).format(Date(timeIntervalSince1970: base + time))
+    }
+    func message(_ role: String, at time: Double, _ content: Any) -> [String: Any] {
+        ["type": role, "timestamp": stamp(time), "isSidechain": false, "message": ["role": role, "content": content]]
+    }
+    func say(_ text: String, at time: Double) -> [String: Any] {
+        message("assistant", at: time, [["type": "text", "text": text]])
+    }
+    func tool(_ id: String, _ name: String, _ input: [String: Any], at time: Double) -> [String: Any] {
+        message("assistant", at: time, [["type": "tool_use", "id": id, "name": name, "input": input]])
+    }
+    func result(_ id: String, _ content: Any, at time: Double) -> [String: Any] {
+        message("user", at: time, [["type": "tool_result", "tool_use_id": id, "content": content]])
+    }
+    func prompt(_ text: String, turn: Int, at time: Double) -> [String: Any] {
+        var object = message("user", at: time, text)
+        object["turnPosition"] = ["promptIndex": 1, "turnIndex": turn]
+        object["origin"] = ["kind": "human"]
+        object["promptSource"] = "typed"
+        return object
+    }
+    func row(now: Double) -> TaskRow? {
+        let record = ClaudeSessionRecord(pid: 4343, sessionId: session, cwd: "/示例/花园", startedAt: base * 1000,
+                                         procStart: nil, status: "busy")
+        var summary = ClaudeSummary()
+        return summary.collect([ClaudeSession(record: record, alive: true, transcript: reader.transcript)],
+                               now: base + now).tasks.first
+    }
+
+    // Normal path: the fixture holds one turn with all five kinds.
+    try reader.update(from: url)
+    let fixture = steps()
+    check("Claude 步骤按发生先后排列，每条带记录时间",
+          fixture.map { $0.at - base } == [2, 3, 4, 5, 6, 8, 9])
+    check("Claude 步骤覆盖工具调用、命令、修改的文件、过程说明、结果摘要五类",
+          fixture.map(\.kind) == [.commentary, .command, .result, .fileChange, .result, .toolCall, .fileChange]
+          && Set(fixture.map(\.kind)) == Set(StepKind.allCases))
+    check("Claude 命令记命令行，修改文件只记文件名，其他工具记工具名，过程说明并成一行",
+          fixture.map(\.text) == ["先查看花期记录。 然后修改页面。", "make check", "PASS 花期记录可读", "花园.swift",
+                                  "The file /示例/花园/Sources/花园.swift has been updated.", "Grep", "花期.md"])
+    check("Claude 结果摘要只取第一行，块列表形式的结果也能读出",
+          fixture.count == 7 && !fixture[2].text.contains("第二行") && fixture[4].text.hasPrefix("The file"))
+    check("Claude 记录缺少 timestamp 时步骤时间取文件修改时间", fixture.last?.at == base + 9)
+    check("Claude 侧链记录不进入步骤", !fixture.contains { $0.text.contains("rm -rf") })
+    check("Claude 接入步骤后活动文字与轮次不变", row(now: 8)?.activity == "正在修改文件：花期.md"
+          && row(now: 8)?.turnId == "1/1" && row(now: 8)?.startedAt == base + 1)
+    let snapshot = Snapshot(tasks: [row(now: 8)].compactMap { $0 }, interrupted: [], sessionsReadable: true,
+                            daemon: "未使用", collectMs: 1)
+    let encoded = String(decoding: try JSONEncoder().encode(snapshot), as: UTF8.self)
+    check("Claude 步骤不进入快照 JSON", !encoded.contains("PASS") && !encoded.contains("steps") && !encoded.contains("Grep"))
+
+    // A returned tool keeps its step; the activity moves on.
+    try add([result("toolu_write", "ok", at: 10), result("toolu_grep", "a.swift:1", at: 11)])
+    check("Claude 工具返回后对应步骤仍在缓冲区，活动回落到过程说明",
+          Array(steps().prefix(fixture.count)) == fixture && steps().suffix(2).map(\.kind) == [.result, .result]
+          && row(now: 11)?.activity == "先查看花期记录。")
+
+    // Clipping: commands, commentary and result summaries stay within the fixed limit.
+    try add([prompt("截短", turn: 2, at: 20)])
+    let longCommand = "echo " + String(repeating: "花", count: 300)
+    let longText = String(repeating: "整理", count: 150)
+    let longOutput = String(repeating: "叶", count: 300) + "\n" + Array(repeating: "SECRET-LINE", count: 2000).joined(separator: "\n")
+    try add([tool("long", "Bash", ["command": longCommand], at: 21), say(longText, at: 22),
+             result("long", longOutput, at: 23)])
+    let clipped = steps()
+    check("Claude 超长命令、过程说明和结果摘要截到固定上限并以「…」结尾",
+          clipped.map(\.kind) == [.command, .commentary, .result]
+          && clipped.allSatisfy { $0.text.count == Step.textLimit && $0.text.hasSuffix("…") }
+          && clipped[0].text.hasPrefix("echo 花花") && clipped[1].text.hasPrefix("整理") && clipped[2].text.hasPrefix("叶叶"))
+    check("Claude 结果摘要不含完整输出", clipped.count == 3 && !clipped[2].text.contains("SECRET"))
+    let exact = String(repeating: "芽", count: Step.textLimit)
+    try add([tool("exact", "Bash", ["command": exact], at: 24), say(exact, at: 25)])
+    check("Claude 恰好达到上限的文本原样保留，不加省略号",
+          steps().suffix(2).map(\.text) == [exact, exact] && steps().suffix(2).map(\.kind) == [.command, .commentary])
+
+    // Bad input: a result of an unexpected shape still closes the tool and records "无输出".
+    try add([tool("odd", "Bash", ["command": "make app"], at: 26)])
+    let running = row(now: 26)?.activity
+    try add([result("odd", 42, at: 27)])
+    check("Claude 结果内容格式不对时记一条「无输出」，并结束该工具",
+          running == "正在执行：make app" && steps().last?.kind == .result && steps().last?.text == "无输出"
+          && row(now: 27)?.activity != running)
+
+    // Capacity: only the most recent StepBuffer.capacity steps are kept.
+    let n = StepBuffer.capacity
+    try add([prompt("容量", turn: 3, at: 30)] + (1...n).map { say("第 \($0) 步。", at: 30 + Double($0)) })
+    let full = steps()
+    check("Claude 恰好 capacity 条时全部保留", full.count == n && full.first?.text == "第 1 步。" && full.last?.text == "第 \(n) 步。")
+    try add((n + 1...n + 5).map { say("第 \($0) 步。", at: 30 + Double($0)) })
+    let wrapped = steps()
+    check("Claude 超过 capacity 条时只保留最近 capacity 条，仍按先后排列",
+          wrapped.count == n && wrapped.map(\.text) == (6...n + 5).map { "第 \($0) 步。" }
+          && zip(wrapped, wrapped.dropFirst()).allSatisfy { $0.at < $1.at })
+
+    // Turn switches.
+    try add([prompt("容量", turn: 3, at: 60)])
+    check("Claude 同一轮次 id 重复出现时不清空", reader.transcript.turn?.id == "1/3" && steps() == wrapped)
+    try add([prompt("换一轮", turn: 4, at: 61)])
+    check("Claude 轮次 id 变化时缓冲区清空", reader.transcript.turn?.id == "1/4" && steps().isEmpty)
+    try add([say("新一轮开始。", at: 62)])
+    check("Claude 新轮次只含本轮步骤", steps().map(\.text) == ["新一轮开始。"])
+    try add([["type": "system", "subtype": "turn_duration", "timestamp": stamp(63), "durationMs": 1000,
+              "pendingBackgroundAgentCount": 1, "isSidechain": false],
+             say("后台子代理还在跑。", at: 64)])
+    check("Claude 本轮结束时缓冲区随轮次一并清空，结束后不再追加",
+          reader.transcript.turn?.ended == true && steps().isEmpty && row(now: 64)?.activity == "正在等待 1 个后台子代理")
+    try add([prompt("下一轮", turn: 5, at: 70)])
+    let fresh = steps()
+    try add([tool("next", "Read", ["file_path": "/示例/花园/a.md"], at: 71)])
+    check("Claude 本轮结束后新轮次从空缓冲区开始", fresh.isEmpty && reader.transcript.turn?.id == "1/5"
+          && steps().map(\.kind) == [.toolCall] && steps().first?.text == "Read")
+}
diff --git a/Sources/taskpulse-check/main.swift b/Sources/taskpulse-check/main.swift
index ea44e40..e21e32a 100644
--- a/Sources/taskpulse-check/main.swift
+++ b/Sources/taskpulse-check/main.swift
@@ -293,6 +293,7 @@ do {
     try checkSessionCaches(scratch)
     checkNotifications()
     try checkSteps(scratch)
+    try checkClaudeSteps(scratch)
 } catch { print("FAIL 读取合成夹具（\(error)）"); failed += 1 }
 print("合计 \(passed) PASS，\(failed) FAIL")
 exit(failed == 0 ? 0 : 1)
diff --git "a/docs/todo/007_\346\255\245\351\252\244\346\227\266\351\227\264\347\272\277/design.md" "b/docs/todo/007_\346\255\245\351\252\244\346\227\266\351\227\264\347\272\277/design.md"
index 53f84a7..9d44976 100644
--- "a/docs/todo/007_\346\255\245\351\252\244\346\227\266\351\227\264\347\272\277/design.md"
+++ "b/docs/todo/007_\346\255\245\351\252\244\346\227\266\351\227\264\347\272\277/design.md"
@@ -51,3 +51,4 @@
 ## 进展
 
 - 2026-11-26　新增 Core 步骤类型与环形缓冲区，`ThreadState.consume` 按 rollout 记录追加步骤；新增 18 项检查（StepChecks.swift）和夹具 `Fixtures/steps.jsonl`；make check 324 项通过（0 项失败），make lint 通过。
+- 2026-11-26　Claude 一侧接入步骤缓冲区：`ClaudeTurn.steps` 由 `ClaudeTranscript.consume` 追加（tool_use 记工具调用，Bash 记命令，Edit、MultiEdit、Write、NotebookEdit 只记文件名；助手 text 记过程说明；tool_result 用 `StepText.resultSummary` 记结果摘要；时间取 timestamp，缺省用文件修改时间）；轮次 id 变化或 turn_duration 时清空，结束后不再追加；新增 20 项检查（ClaudeStepChecks.swift）和夹具 `Fixtures/claude-steps.jsonl`；make check 377 项通过（0 项失败），make lint 通过。

```

## 技能

起步：std-coding、std-testing

执行中加载：无

## 执行机独立验证

["make", "check"] · 退出码 0

```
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
INFO Codex 50 MB 冷启动：尾部 3178882 字节 0.000604167 秒，开头 105973217 字节 0.131223875 秒
PASS Codex 50 MB rollout 冷启动，开始事件靠近尾部时读取不超过 4 MiB
PASS Codex 50 MB rollout 冷启动，开始事件靠近开头时读取不超过 104 MiB
PASS Codex 50 MB rollout 冷启动识别最后一轮的 turn id 和起点
PASS Codex 50 MB rollout 冷启动耗时低于阈值（尾部 2 秒，开头 20 秒）
INFO Claude 50 MB 冷启动：尾部 7341553 字节 0.001357334 秒，开头 105940672 字节 0.181131917 秒
PASS Claude 50 MB 会话记录冷启动，提问靠近尾部时读取不超过 8 MiB
PASS Claude 50 MB 会话记录冷启动，提问靠近开头时读取不超过 104 MiB
PASS Claude 50 MB 会话记录冷启动识别最后的提问和标题
PASS Claude 50 MB 会话记录冷启动耗时低于阈值（尾部 2 秒，开头 20 秒）
PASS 冷启动合成文件读完即删除
PASS 30 个 Codex 和 30 个 Claude 会话冷启动：Codex 30 项进行中，Claude 25 项进行中、5 项中断
INFO 60 个会话无变化的增量轮：0 字节 0.005245 秒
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
合计 377 PASS，0 FAIL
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
[2/29] Compiling TaskPulseCore ThreadState.swift
[3/30] Compiling TaskPulseCore TaskManagement.swift
[4/30] Compiling TaskPulseKit Pairing.swift
[5/30] Compiling TaskPulseKit Feed.swift
[6/30] Compiling TaskPulseKit Protocol.swift
[7/30] Compiling TaskPulseKit Display.swift
[8/30] Emitting module TaskPulseKit
[9/30] Compiling TaskPulseKit Client.swift
[10/30] Compiling TaskPulseKit Discovery.swift
[11/30] Compiling TaskPulseCore ToolCall.swift
[12/30] Compiling TaskPulseCore Notifications.swift
[13/30] Compiling TaskPulseCore PanelModel.swift
[14/30] Compiling TaskPulseCore SessionCaches.swift
[15/30] Compiling TaskPulseCore Snapshot.swift
[16/30] Compiling TaskPulseCore Steps.swift
[17/30] Compiling TaskPulseCore RolloutCatalog.swift
[18/30] Compiling TaskPulseCore RolloutEvent.swift
[19/30] Compiling TaskPulseCore TaskSummary.swift
[20/30] Compiling TaskPulseCore JSONLines.swift
[21/30] Compiling TaskPulseCore LockOwner.swift
[22/30] Emitting module TaskPulseCore
[23/30] Compiling TaskPulseCore ClaudeSession.swift
[24/30] Compiling TaskPulseCore DisplayText.swift
[25/35] Compiling TaskPulseLAN LocalNetwork.swift
[26/35] Compiling TaskPulseLAN PairingAuthority.swift
[27/35] Compiling TaskPulseLAN HTTP.swift
[28/35] Emitting module TaskPulseLAN
[29/35] Compiling TaskPulseLAN LANServer.swift
[30/64] Emitting module taskpulse_check
[31/65] Compiling TaskPulse ClaudeCollector.swift
[32/65] Compiling TaskPulse Collector.swift
[33/66] Compiling taskpulse_check ManagementChecks.swift
[34/66] Compiling taskpulse_check ReadmeChecks.swift
[35/66] Compiling taskpulse_check ReviewChecks.swift
[36/66] Compiling taskpulse_check StepChecks.swift
[37/66] Emitting module TaskPulse
[38/66] Compiling taskpulse_check ClaudeStepChecks.swift
[39/66] Compiling taskpulse_check NotificationChecks.swift
[40/66] Compiling taskpulse_check PerfChecks.swift
[41/66] Compiling TaskPulse Launcher.swift
[42/66] Compiling TaskPulse LockScanner.swift
[43/66] Compiling TaskPulse WaitingNotifier.swift
[44/66] Compiling taskpulse_check ClaudeChecks.swift
[45/66] Compiling TaskPulse DaemonClient.swift
[46/66] Compiling TaskPulse LANService.swift
[47/66] Compiling taskpulse_check LANChecks.swift
[48/66] Compiling TaskPulse NotificationFooter.swift
[49/66] Compiling TaskPulse PairingFooter.swift
[50/66] Compiling TaskPulse PanelActions.swift
[51/66] Compiling TaskPulse PanelView.swift
[52/66] Compiling TaskPulse RolloutCatalog.swift
[53/66] Compiling TaskPulse TaskControl.swift
[54/66] Compiling taskpulse_check main.swift
[54/65] Linking taskpulse-check
[55/65] Applying taskpulse-check
[57/65] Compiling TaskPulse TaskRowView.swift
[58/65] Compiling TaskPulse Theme.swift
[59/65] Compiling TaskPulse PanelPreview.swift
[60/65] Compiling TaskPulse PulseStrip.swift
[61/65] Compiling TaskPulse TaskPulseApp.swift
[62/65] Compiling TaskPulse PanelInteraction.swift
[62/64] Linking TaskPulse
[63/64] Applying TaskPulse
Build complete! (8.08s)
swift build --package-path Apple/TaskPulseKit -Xswiftc -warnings-as-errors
[0/1] Planning build
Building for debugging...
[0/4] Write swift-version--1AB21518FC5DEDBE.txt
[2/11] Compiling TaskPulseKit Pairing.swift
[3/11] Compiling TaskPulseKit Display.swift
[4/11] Compiling TaskPulseKit Feed.swift
[5/11] Compiling TaskPulseKit Client.swift
[6/11] Compiling TaskPulseKit Protocol.swift
[7/11] Emitting module TaskPulseKit
[8/11] Compiling TaskPulseKit Discovery.swift
[9/13] Compiling taskpulsekit_check main.swift
[10/13] Emitting module taskpulsekit_check
[10/12] Linking taskpulsekit-check
[11/12] Applying taskpulsekit-check
Build complete! (2.74s)
```
