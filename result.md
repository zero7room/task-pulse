# 编码结果

## Agent 总结

Codex 当前轮次的步骤缓冲区已经做完，两个验证命令都通过：`make check` 退出码 0，其中 `taskpulse-check` 共 324 项通过、0 项失败，已有的性能检查全部通过；`make lint`（警告视为错误）退出码 0。没有提交。

## 改了什么、为什么

**Core（`Sources/TaskPulseCore/`）**
- **新文件 `Steps.swift`**：
  - `StepKind` 定义五类步骤：工具调用、命令、修改的文件、过程说明、结果摘要。
  - `Step` 含种类、时间戳和文本。文本合成一行，最多 `Step.textLimit` = 80 个字符（含末尾「…」）。截短时只看前 320 个字符，长输出不会被整段复制。
  - `StepBuffer` 是环形缓冲区，容量为常量 `StepBuffer.capacity` = 12，满了覆盖最旧的一条，`items` 按先后顺序返回。
  - `StepText` 负责两件事：从补丁里取出被修改的文件路径；生成结果摘要，只看输出的前 4096 个字符，写成「退出码 N：第一行」。
- **`ToolCall.swift`**：每个调用额外记下步骤种类和未截短的原文。有命令行的记为命令，含 `apply_patch` 的记为修改的文件，其余记为工具调用（文本是工具名）。
- **`RolloutEvent.swift`**：调用结果事件现在带上结果摘要。输出字段可以是字符串、对象或文本数组；格式认不出时写「无输出」，这次调用照常结束。
- **`ThreadState.swift`**：缓冲区挂在 `Turn` 上，对外只读 `Turn.steps`，在 `consume` 里追加。它和 `calls` 分开存放，调用结果到达时只从 `calls` 删除，对应步骤保留。新的 `task_started` id 会新建 `Turn`，本轮结束时 `turn` 置空，两种情况下缓冲区都随之清空。

**检查与文档**
- 新增 `Sources/taskpulse-check/StepChecks.swift`，共 18 项，已在 `main.swift` 末尾注册。夹具是新加的 `Fixtures/steps.jsonl`，测试时复制到 `.build` 下的临时目录，后续记录追加在那里，不读本机真实会话。覆盖内容：
  - 正常路径：先后顺序、时间戳、五类齐全、各类的文本。
  - 结果到达后步骤仍在。
  - 截短：长命令、长过程说明、长输出；恰好 80 个字符时原样保留。
  - 坏输入：结果字段是数字。
  - 容量：容量常量不超过 20；恰好 N 条全部保留；超过 N 条只留最近的 N 条。
  - 轮次：同一 id 重复开始时不清空；换 id 时清空；本轮结束时清空；结束后新开的轮次从空开始。
- 新增 `docs/todo/007_步骤时间线/design.md`，「进展」一行写的是实际结果：新增 18 项检查，make check 324 项通过。`docs/todo/README.md` 表末加了 007 一行。

没有改界面、Snapshot JSON、局域网协议、`Apple/` 和 Makefile；没有删除或放宽任何已有检查。步骤只存在内存里，不落盘，也不推送到手机。

## 验证过程
- 本会话开头 Bash 一直返回退出码 126，代码是先不编译写完的；后来 Bash 恢复，两个验证命令都实际跑过。
- `make check` 的前半段（`taskpulsekit-check`）运行了十多分钟，转到后台后正常结束。
- 直接运行 `swift build`、单独运行检查程序和 `git status` 都需要审批，所以没跑，差异列表无法用 git 列出。改动的文件是：Core 里新增 `Steps.swift`、修改 `ToolCall.swift`、`RolloutEvent.swift`、`ThreadState.swift`；检查里新增 `StepChecks.swift`、修改 `main.swift`；新增 `Fixtures/steps.jsonl`；docs/todo 下新增 007 的 design.md、修改 README.md。
- 验收标准第 8 条写的范围是 TaskPulseCore、taskpulse-check 和 docs/todo，但新增的 `Fixtures/steps.jsonl` 在这个范围之外。第 5 条和项目约定都允许把夹具放在 `Fixtures/`，所以我这样放了。

## 已知不足
- 过程说明沿用面板现有的「第一句、最多 60 个字符」，所以这一类实际不会超过 61 个字符，比统一上限 80 更短。
- 同一个调用如果被重复写入（同一个 call_id 出现两次），会记两条步骤。去重只针对紧挨着的相同过程说明。
- 结果摘要靠识别 Codex 输出里的 `Process exited with code`、`Exit code:` 和旧格式里的 `metadata.exit_code` 来取退出码；格式变了就只剩第一行内容。

## 设计决定
- **缓冲区放在 `Turn` 上，不从 `calls` 推导**：`calls` 只保存还没完成的调用，结果一到就删除，推导不出完整的时间线。放在 `Turn` 上以后，新轮次和本轮结束时自然清空，不用额外写清空的代码；同一 id 重复出现时不新建 `Turn`，所以不清空。
- **容量 N = 12**：约束要求不超过 20；12 条在展开详情时大约一屏，内存也固定。
- **统一字符上限 80（含「…」）**：命令取完整命令行（去掉 heredoc 正文）再截短，不用面板那份 60 字的版本，这样所有种类都由同一个上限决定。
- **结果摘要只看输出的前 4096 个字符**，并跳过 `Chunk ID:`、`Wall time:` 这类元信息行，保证不留完整输出。
- **相同过程说明去重**：Codex 会把同一句话以事件和消息各写一次；只和上一条步骤比较，比较便宜。
- **待定**：界面怎么显示（另开一单）；需要的话，可以按 call_id 把调用和结果合成一条。

## 基线

main · 0407d01c6415f742d2e45ec70f20f09e9a9f064e

## 代码分支与提交

auto-harness/848d4c992d37189ad7c9fbd43124fe20-code · d40a9c9ac0d22a60f0085ba359f9a0263a763d36

https://github.com/zero7room/task-pulse/compare/0407d01c6415f742d2e45ec70f20f09e9a9f064e...d40a9c9ac0d22a60f0085ba359f9a0263a763d36

## diffstat

```
 Fixtures/steps.jsonl                               |  10 ++
 Sources/TaskPulseCore/RolloutEvent.swift           |  24 +++-
 Sources/TaskPulseCore/Steps.swift                  | 114 +++++++++++++++++++
 Sources/TaskPulseCore/ThreadState.swift            |  20 +++-
 Sources/TaskPulseCore/ToolCall.swift               |  13 +++
 Sources/taskpulse-check/StepChecks.swift           | 122 +++++++++++++++++++++
 Sources/taskpulse-check/main.swift                 |   1 +
 .../design.md"                                     |  53 +++++++++
 docs/todo/README.md                                |   1 +
 9 files changed, 353 insertions(+), 5 deletions(-)

```

## diff

```diff
diff --git a/Fixtures/steps.jsonl b/Fixtures/steps.jsonl
new file mode 100644
index 0000000..7f351a7
--- /dev/null
+++ b/Fixtures/steps.jsonl
@@ -0,0 +1,10 @@
+{"type":"session_meta","payload":{"id":"dddddddd-0000-4000-8000-000000000004","cwd":"/work/花园","thread_source":"user"}}
+{"timestamp":"2026-11-26T00:00:00.000Z","type":"event_msg","payload":{"type":"task_started","turn_id":"bloom","started_at":300}}
+{"timestamp":"2026-11-26T00:00:01.000Z","type":"event_msg","payload":{"type":"user_message","message":"整理花期记录"}}
+{"timestamp":"2026-11-26T00:00:02.000Z","type":"event_msg","payload":{"type":"agent_message","phase":"commentary","message":"先查看花期记录。然后再整理。"}}
+{"timestamp":"2026-11-26T00:00:02.000Z","type":"response_item","payload":{"type":"message","role":"assistant","phase":"commentary","content":[{"type":"output_text","text":"先查看花期记录。然后再整理。"}]}}
+{"timestamp":"2026-11-26T00:00:03.000Z","type":"response_item","payload":{"type":"function_call","call_id":"water","name":"exec_command","arguments":"{\"cmd\":\"make check\"}"}}
+{"timestamp":"2026-11-26T00:00:04.000Z","type":"response_item","payload":{"type":"function_call_output","call_id":"water","output":"Chunk ID: 1a2b\nWall time: 1.2 seconds\nProcess exited with code 0\nOutput:\nPASS 花期记录可读\nPASS 第二行不进摘要\n"}}
+{"timestamp":"2026-11-26T00:00:05.000Z","type":"response_item","payload":{"type":"custom_tool_call","call_id":"patch","name":"apply_patch","input":"*** Begin Patch\n*** Update File: Sources/花园.swift\n@@\n-旧\n+新\n*** Add File: docs/花期.md\n+记录\n*** End Patch\n"}}
+{"timestamp":"2026-11-26T00:00:06.000Z","type":"response_item","payload":{"type":"custom_tool_call_output","call_id":"patch","output":"{\"output\":\"Success. Updated the following files:\\nM Sources/花园.swift\\nA docs/花期.md\\n\",\"metadata\":{\"exit_code\":0,\"duration_seconds\":0.1}}"}}
+{"timestamp":"2026-11-26T00:00:07.000Z","type":"response_item","payload":{"type":"function_call","call_id":"look","name":"view_image","arguments":"{\"path\":\"/work/花园/花.png\"}"}}
diff --git a/Sources/TaskPulseCore/RolloutEvent.swift b/Sources/TaskPulseCore/RolloutEvent.swift
index eb9cfd1..334c4bf 100644
--- a/Sources/TaskPulseCore/RolloutEvent.swift
+++ b/Sources/TaskPulseCore/RolloutEvent.swift
@@ -29,11 +29,11 @@ struct RolloutRecord: Decodable {
 enum RolloutEvent: Decodable {
     case start(String, TimeInterval), end(String)
     case user(String, canonical: Bool), comment(String)
-    case call(ToolCall), output(String), ignored
+    case call(ToolCall), output(String, summary: String), ignored
 
     private enum Key: String, CodingKey {
         case type, payload, turn_id, started_at, message, item, role, phase, content, text
-        case name, input, arguments, call_id
+        case name, input, arguments, call_id, output
     }
     private typealias Fields = KeyedDecodingContainer<Key>
 
@@ -73,7 +73,9 @@ enum RolloutEvent: Decodable {
             let input = try fields.decodeIfPresent(String.self, forKey: type == "function_call" ? .arguments : .input)
             self = .call(ToolCall(id: id, name: name, input: input ?? ""))
         case ("response_item", "function_call_output"), ("response_item", "custom_tool_call_output"):
-            self = .output(try fields.decode(String.self, forKey: .call_id))
+            let id = try fields.decode(String.self, forKey: .call_id)
+            // An output of an unexpected shape still closes the call; it only loses its summary.
+            self = .output(id, summary: StepText.resultSummary(Self.outputText(fields)))
         default:
             self = .ignored
         }
@@ -92,6 +94,22 @@ enum RolloutEvent: Decodable {
         return texts.joined(separator: "\n")
     }
 
+    /// Output text as a plain string, an object with a string `content`, or a list of text parts.
+    private static func outputText(_ fields: Fields) -> String? {
+        if let text = try? fields.decode(String.self, forKey: .output) { return text }
+        if let object = try? fields.nestedContainer(keyedBy: Key.self, forKey: .output) {
+            if let text = try? object.decode(String.self, forKey: .content) { return text }
+            return try? content(object)
+        }
+        if var parts = try? fields.nestedUnkeyedContainer(forKey: .output) {
+            while !parts.isAtEnd {
+                guard let part = try? parts.nestedContainer(keyedBy: Key.self) else { return nil }
+                if let text = try? part.decodeIfPresent(String.self, forKey: .text), !text.isEmpty { return text }
+            }
+        }
+        return nil
+    }
+
     private static func commentary(_ fields: Fields, textKey: Key? = nil) throws -> Self {
         guard try fields.decodeIfPresent(String.self, forKey: .phase) == "commentary" else { return .ignored }
         let text = try textKey.map { try fields.decode(String.self, forKey: $0) } ?? content(fields, allParts: true)
diff --git a/Sources/TaskPulseCore/Steps.swift b/Sources/TaskPulseCore/Steps.swift
new file mode 100644
index 0000000..19c1365
--- /dev/null
+++ b/Sources/TaskPulseCore/Steps.swift
@@ -0,0 +1,114 @@
+import Foundation
+
+/// The five kinds of step recorded for the current Codex turn.
+public enum StepKind: String, CaseIterable {
+    case toolCall, command, fileChange, commentary, result
+}
+
+/// One step of the current turn. Text is a single line, already cut to `textLimit` characters.
+/// Steps live in memory only; they are never written to disk or sent to paired devices.
+public struct Step: Equatable {
+    /// Maximum characters of `text`, the trailing "…" included.
+    public static let textLimit = 80
+    public let kind: StepKind
+    public let at: TimeInterval
+    public let text: String
+
+    init(kind: StepKind, at: TimeInterval, text: String) {
+        self.kind = kind
+        self.at = at
+        self.text = Self.clip(text)
+    }
+
+    static func clip(_ raw: String) -> String {
+        // Look at a bounded prefix only, so a huge input never gets copied or scanned in full.
+        let window = raw.prefix(textLimit * 4)
+        let line = String(window).singleLineActivity
+        guard line.count > textLimit || window.endIndex != raw.endIndex else { return line }
+        return line.prefix(textLimit - 1) + "…"
+    }
+}
+
+/// Fixed-capacity ring buffer of the most recent steps, oldest first.
+public struct StepBuffer {
+    public static let capacity = 12
+    private var storage: [Step] = []
+    private var head = 0
+
+    public init() {}
+
+    public var count: Int { storage.count }
+
+    /// Steps in the order they happened.
+    public var items: [Step] {
+        storage.count < Self.capacity ? storage : Array(storage[head...]) + storage[..<head]
+    }
+
+    var last: Step? {
+        guard !storage.isEmpty else { return nil }
+        return storage.count < Self.capacity ? storage.last : storage[(head + Self.capacity - 1) % Self.capacity]
+    }
+
+    mutating func append(_ step: Step) {
+        if storage.count < Self.capacity {
+            storage.append(step)
+        } else {
+            storage[head] = step
+            head = (head + 1) % Self.capacity
+        }
+    }
+}
+
+enum StepText {
+    private static let patchFiles = try! NSRegularExpression(pattern:
+        #"\*\*\* (?:Add|Update|Delete) File: ([^\n\\"']+)"#)
+
+    /// Paths named in an apply_patch body, in order and without repeats.
+    static func patchedFiles(_ input: String) -> String {
+        var files = [String]()
+        patchFiles.enumerateMatches(in: input, range: NSRange(input.startIndex..., in: input)) { match, _, stop in
+            guard let match, let range = Range(match.range(at: 1), in: input) else { return }
+            let path = input[range].trimmingCharacters(in: .whitespaces)
+            if !path.isEmpty, !files.contains(path) { files.append(path) }
+            // Enough paths to fill the text limit.
+            if files.count >= 8 { stop.pointee = true }
+        }
+        return files.isEmpty ? "修改文件" : files.joined(separator: "、")
+    }
+
+    private static let exitPrefixes = ["Process exited with code ", "Exit code: ", "exit code: "]
+    private static let metaPrefixes = ["Chunk ID:", "Wall time:", "Original token count:", "Output:", "Total output lines:"]
+
+    /// A short summary of a tool output: the exit code when reported, then the first content line.
+    /// Only a bounded prefix of the output is examined; the full output is never kept.
+    static func resultSummary(_ output: String?) -> String {
+        guard var output else { return "无输出" }
+        var exit: String?
+        // Older rollouts wrap the output as {"output": "...", "metadata": {"exit_code": N}}.
+        if output.hasPrefix(#"{"output""#),
+           let object = try? JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any],
+           let inner = object["output"] as? String {
+            output = inner
+            if let code = (object["metadata"] as? [String: Any])?["exit_code"] as? Int { exit = String(code) }
+        }
+        let window = output.prefix(4096)
+        var first: String?
+        for raw in window.split(whereSeparator: \.isNewline) {
+            let line = raw.trimmingCharacters(in: .whitespaces)
+            if line.isEmpty { continue }
+            if exit == nil, let prefix = exitPrefixes.first(where: { line.hasPrefix($0) }) {
+                exit = String(line.dropFirst(prefix.count))
+                continue
+            }
+            if metaPrefixes.contains(where: { line.hasPrefix($0) }) { continue }
+            if first == nil { first = line }
+            if exit != nil, first != nil { break }
+        }
+        switch (exit, first) {
+        case let (code?, line?): return "退出码 \(code)：\(line)"
+        case let (code?, nil): return "退出码 \(code)"
+        case let (nil, line?): return line
+        default: return "无输出"
+        }
+    }
+}
diff --git a/Sources/TaskPulseCore/ThreadState.swift b/Sources/TaskPulseCore/ThreadState.swift
index 622c35d..6788616 100644
--- a/Sources/TaskPulseCore/ThreadState.swift
+++ b/Sources/TaskPulseCore/ThreadState.swift
@@ -33,6 +33,16 @@ public struct Turn {
     var messageFallback: String?
     var commentary: String?
     var calls: [ToolCall] = []
+    /// Recent steps of this turn only; a new turn starts with an empty buffer, and the buffer goes when the turn ends.
+    public fileprivate(set) var stepBuffer = StepBuffer()
+    public var steps: [Step] { stepBuffer.items }
+
+    fileprivate mutating func record(_ kind: StepKind, at time: TimeInterval, _ text: String) {
+        let step = Step(kind: kind, at: time, text: text)
+        // Codex writes the same commentary as both an event and a response item; keep one.
+        if kind == .commentary, let last = stepBuffer.last, last.kind == .commentary, last.text == step.text { return }
+        stepBuffer.append(step)
+    }
 
     var waitingForInput: Bool { calls.contains { $0.waitsForInput } }
     func activity(waiting: Bool, approval: Bool) -> String {
@@ -67,12 +77,18 @@ public struct ThreadState {
             if canonical && current.userTitle == nil { turn?.userTitle = title }
             if !canonical && current.messageFallback == nil { turn?.messageFallback = title }
         case let .comment(text):
-            if let line = text.commentarySentence { turn?.commentary = line }
+            if let line = text.commentarySentence {
+                turn?.commentary = line
+                turn?.record(.commentary, at: time, line)
+            }
         case let .call(call):
             turn?.calls.removeAll { $0.id == call.id }
             turn?.calls.append(call)
-        case let .output(id):
+            turn?.record(call.stepKind, at: time, call.stepText)
+        case let .output(id, summary):
+            // Steps are independent of `calls`: closing the call keeps its step in the buffer.
             turn?.calls.removeAll { $0.id == id }
+            turn?.record(.result, at: time, summary)
         case .start, .ignored:
             break
         }
diff --git a/Sources/TaskPulseCore/ToolCall.swift b/Sources/TaskPulseCore/ToolCall.swift
index 6521d7b..a2c2e5e 100644
--- a/Sources/TaskPulseCore/ToolCall.swift
+++ b/Sources/TaskPulseCore/ToolCall.swift
@@ -6,6 +6,9 @@ struct ToolCall {
     let command: String?
     let isTestCommand: Bool
     let label: String
+    /// Kind and unclipped text of the step this call adds to the turn's step buffer.
+    let stepKind: StepKind
+    let stepText: String
 
     // Skip literals and comments when looking for nested tool invocations.
     private static let nestedCalls = try! NSRegularExpression(pattern:
@@ -76,6 +79,16 @@ struct ToolCall {
         let lowercase = fullCommand?.lowercased() ?? ""
         isTestCommand = Self.testKeywords.contains(where: lowercase.contains)
         waitsForInput = names.contains("request_user_input")
+        if let fullCommand {
+            stepKind = .command
+            stepText = fullCommand
+        } else if names.contains("apply_patch") {
+            stepKind = .fileChange
+            stepText = StepText.patchedFiles(input)
+        } else {
+            stepKind = .toolCall
+            stepText = names.count > 1 ? names[1...].joined(separator: "、") : shortName
+        }
         if names.contains(where: { $0.contains("imagegen") || $0 == "image_gen" }) { label = "正在生成图像" }
         else if names.contains("apply_patch") { label = "正在修改文件" }
         else if names.contains(where: { ["wait_agent", "wait_for_agent"].contains($0) }) { label = "正在等待子代理" }
diff --git a/Sources/taskpulse-check/StepChecks.swift b/Sources/taskpulse-check/StepChecks.swift
new file mode 100644
index 0000000..e3eb004
--- /dev/null
+++ b/Sources/taskpulse-check/StepChecks.swift
@@ -0,0 +1,122 @@
+import Foundation
+import TaskPulseCore
+
+// 007: the in-memory step buffer of the current Codex turn, driven through RolloutReader
+// with Fixtures/steps.jsonl copied into the scratch directory and records appended there.
+func checkSteps(_ dir: URL) throws {
+    let url = dir.appendingPathComponent("step-buffer.jsonl")
+    try FileManager.default.copyItem(at: fixtures.appendingPathComponent("steps.jsonl"), to: url)
+    var reader = RolloutReader()
+    func steps() -> [Step] { reader.state?.turn?.steps ?? [] }
+    func add(_ records: [[String: Any]]) throws {
+        var data = Data()
+        for record in records {
+            data.append(try JSONSerialization.data(withJSONObject: record))
+            data.append(10)
+        }
+        try append(data, to: url)
+        try reader.update(from: url)
+    }
+    // Appended records carry numeric timestamps, in seconds after the fixture's turn start.
+    let base = try Date("2026-11-26T00:00:00Z", strategy: .iso8601).timeIntervalSince1970
+    func record(_ kind: String, at time: Double, _ payload: [String: Any]) -> [String: Any] {
+        ["timestamp": base + time, "type": kind, "payload": payload]
+    }
+    func comment(_ text: String, at time: Double) -> [String: Any] {
+        record("event_msg", at: time, ["type": "agent_message", "phase": "commentary", "message": text])
+    }
+    func start(_ turn: String, at time: Double) -> [String: Any] {
+        record("event_msg", at: time, ["type": "task_started", "turn_id": turn, "started_at": time])
+    }
+    func call(_ id: String, _ command: String, at time: Double) -> [String: Any] {
+        let arguments = String(decoding: try! JSONSerialization.data(withJSONObject: ["cmd": command]), as: UTF8.self)
+        return record("response_item", at: time, ["type": "function_call", "call_id": id, "name": "exec_command",
+                                                  "arguments": arguments])
+    }
+    func output(_ id: String, _ output: Any, at time: Double) -> [String: Any] {
+        record("response_item", at: time, ["type": "function_call_output", "call_id": id, "output": output])
+    }
+    // Evaluated at the turn's last record time so no "无新记录" suffix is appended.
+    func activity() -> String? {
+        guard let state = reader.state, let turn = state.turn else { return nil }
+        let id = state.meta.id
+        var summary = TaskSummary()
+        let owner = LockOwner(pid: 109, executable: "/local/bin/codex", arguments: [])
+        return summary.collect(states: [id: state], owners: [id: owner], daemon: DaemonStatus(connected: false),
+                               titles: [:], now: turn.lastEventAt).tasks.first?.activity
+    }
+
+    // Normal path: the fixture holds one turn with all five kinds.
+    try reader.update(from: url)
+    let fixture = steps()
+    check("步骤按发生先后排列，每条带记录时间戳", fixture.map { $0.at - base } == [2, 3, 4, 5, 6, 7])
+    check("步骤覆盖工具调用、命令、修改的文件、过程说明、结果摘要五类",
+          fixture.map(\.kind) == [.commentary, .command, .result, .fileChange, .result, .toolCall]
+          && Set(fixture.map(\.kind)) == Set(StepKind.allCases))
+    check("同一句过程说明以事件和消息各写一次时只记一条", fixture.filter { $0.kind == .commentary }.count == 1
+          && fixture.first?.text == "先查看花期记录。")
+    check("命令步骤记命令行，修改文件步骤记补丁里的路径，工具调用记工具名",
+          fixture.count == 6 && fixture[1].text == "make check" && fixture[3].text == "Sources/花园.swift、docs/花期.md"
+          && fixture[5].text == "view_image")
+    check("结果摘要只取退出码和第一行内容，不含其余输出",
+          fixture.count == 6 && fixture[2].text == "退出码 0：PASS 花期记录可读" && !fixture[2].text.contains("第二行")
+          && fixture[4].text == "退出码 0：Success. Updated the following files:")
+
+    // Call results remove the call from `calls` but not its step.
+    try add([call("prune", "make lint", at: 2000)])
+    let running = activity()
+    try add([output("prune", "ok\n", at: 2001)])
+    let afterOutput = steps()
+    check("调用结果到达并从 calls 删除后，对应的命令步骤仍在缓冲区中",
+          running == "正在执行：make lint" && activity() != running
+          && afterOutput.suffix(2).map(\.kind) == [.command, .result] && afterOutput.suffix(2).first?.text == "make lint"
+          && Array(afterOutput.prefix(fixture.count)) == fixture)
+
+    // Clipping: commands, commentary and result summaries stay within the fixed limit.
+    try add([start("clip", at: 3000)])
+    let longCommand = "echo " + String(repeating: "花", count: 300)
+    let longComment = String(repeating: "整理", count: 150)
+    let longFirstLine = String(repeating: "叶", count: 300)
+    let longOutput = longFirstLine + "\n" + Array(repeating: "SECRET-LINE", count: 2000).joined(separator: "\n")
+    try add([call("long", longCommand, at: 3001), comment(longComment, at: 3002), output("long", longOutput, at: 3003)])
+    let clipped = steps()
+    check("命令、过程说明和结果摘要都截到固定字符上限并以「…」结尾",
+          clipped.map(\.kind) == [.command, .commentary, .result]
+          && clipped.allSatisfy { $0.text.count <= Step.textLimit && $0.text.hasSuffix("…") }
+          && clipped[0].text.hasPrefix("echo 花花") && clipped[2].text.hasPrefix("叶叶"))
+    check("结果摘要不含完整输出", clipped.count == 3 && !clipped[2].text.contains("SECRET") && clipped[2].text.count < longOutput.count)
+    let exact = String(repeating: "芽", count: Step.textLimit)
+    try add([call("exact", exact, at: 3004)])
+    check("恰好达到上限的文本原样保留，不加省略号", steps().last?.text == exact)
+
+    // Bad input: an output of an unexpected shape still closes the call and records an empty summary.
+    try add([call("odd", "make app", at: 3005)])
+    try add([output("odd", 42, at: 3006)])
+    check("结果字段格式不对时仍记一条结果步骤，写「无输出」，并结束该调用",
+          steps().last?.kind == .result && steps().last?.text == "无输出" && activity() != "正在执行：make app")
+
+    // Capacity: N is a constant no larger than 20; the oldest step goes first.
+    check("步骤缓冲区容量是不超过 20 的常量", StepBuffer.capacity > 0 && StepBuffer.capacity <= 20)
+    let n = StepBuffer.capacity
+    try add([start("full", at: 4000)] + (1...n).map { comment("第 \($0) 步。", at: 4000 + Double($0)) })
+    let full = steps()
+    check("恰好 N 条时全部保留", full.count == n && full.first?.text == "第 1 步。" && full.last?.text == "第 \(n) 步。")
+    try add((n + 1...n + 8).map { comment("第 \($0) 步。", at: 4000 + Double($0)) })
+    let wrapped = steps()
+    check("超过 N 条时只保留最近 N 条，仍按先后排列",
+          wrapped.count == n && wrapped.map(\.text) == (9...n + 8).map { "第 \($0) 步。" }
+          && zip(wrapped, wrapped.dropFirst()).allSatisfy { $0.at < $1.at })
+
+    // Turn switches.
+    try add([start("full", at: 5000)])
+    check("同一 id 的 task_started 重复出现时不清空", steps() == wrapped)
+    try add([start("frost", at: 5001)])
+    let switched = reader.state?.turn
+    check("task_started 的 id 变化时缓冲区清空", switched?.id == "frost" && switched?.steps.isEmpty == true)
+    try add([comment("新一轮开始。", at: 5002)])
+    check("新轮次只含本轮步骤", steps().map(\.text) == ["新一轮开始。"])
+    try add([record("event_msg", at: 5003, ["type": "task_complete", "turn_id": "frost"])])
+    check("本轮结束时缓冲区随轮次一并清空", reader.state?.turn == nil && steps().isEmpty)
+    try add([start("thaw", at: 5004)])
+    check("结束后再开新轮次从空缓冲区开始", reader.state?.turn?.id == "thaw" && steps().isEmpty)
+}
diff --git a/Sources/taskpulse-check/main.swift b/Sources/taskpulse-check/main.swift
index 04e075c..ea44e40 100644
--- a/Sources/taskpulse-check/main.swift
+++ b/Sources/taskpulse-check/main.swift
@@ -292,6 +292,7 @@ do {
     try checkColdStartPerf(scratch)
     try checkSessionCaches(scratch)
     checkNotifications()
+    try checkSteps(scratch)
 } catch { print("FAIL 读取合成夹具（\(error)）"); failed += 1 }
 print("合计 \(passed) PASS，\(failed) FAIL")
 exit(failed == 0 ? 0 : 1)
diff --git "a/docs/todo/007_\346\255\245\351\252\244\346\227\266\351\227\264\347\272\277/design.md" "b/docs/todo/007_\346\255\245\351\252\244\346\227\266\351\227\264\347\272\277/design.md"
new file mode 100644
index 0000000..53f84a7
--- /dev/null
+++ "b/docs/todo/007_\346\255\245\351\252\244\346\227\266\351\227\264\347\272\277/design.md"
@@ -0,0 +1,53 @@
+# 007 步骤时间线
+
+**目标**　为每项 Codex 任务的当前轮次在内存里保留最近 N 条步骤（N 为常量，当前 12，不超过 20），供后续展开详情时显示「这一轮刚做了什么」。步骤分五类：工具调用、命令、修改的文件、过程说明、结果摘要；每条带记录时间戳和截短后的单行文本。本单只做 `TaskPulseCore` 里的数据与规则，不改界面、Snapshot JSON 和局域网协议，不做 Claude 一侧。
+
+**完成信号**　`Turn.steps` 按发生先后给出最多 `StepBuffer.capacity` 条步骤；命令、过程说明和结果摘要都不超过 `Step.textLimit`（80）个字符，结果摘要只含退出码和第一行内容；调用结果到达后对应的调用步骤仍在；`task_started` 的 id 变化或本轮结束时缓冲区清空。`taskpulse-check` 的 `StepChecks.swift` 用 `Fixtures/steps.jsonl` 和临时目录里追加的记录覆盖上述行为；`make check`、`make lint` 通过。
+
+**起步计划**　先在 Core 新增 `Steps.swift`（`StepKind`、`Step`、`StepBuffer`、截短与摘要规则），再让 `ToolCall` 给出步骤种类与原文、`RolloutEvent.output` 带上结果摘要，最后在 `ThreadState.consume` 里追加步骤并写检查。
+
+## 要解决的问题与用户路径
+
+现在每行只显示一句「正在执行：make check」之类的当前动作；调用结果一到，这条调用就从 `calls` 里删掉，用户回到面板时看不到刚才跑过什么、结果如何。后续的展开详情需要一段最近步骤。本单先把这段数据在 Core 里攒好，界面接入另开一单。
+
+## 方案
+
+比较了两种做法：
+
+- A. 从 `calls` 推导步骤。`calls` 只保存未完成的调用，结果一到就删除，也不含过程说明和结果，推导不出完整时间线。
+- B. 在 `Turn` 上另放一个固定容量的环形缓冲区，`consume` 每遇到相关记录追加一条，与 `calls` 互不影响。选用 B：内存上限固定，新轮次创建新的 `Turn` 时缓冲区自然为空，本轮结束 `turn` 置空时一起丢弃。
+
+## 数据结构与接口
+
+| 名称 | 说明 |
+| --- | --- |
+| `StepKind` | `toolCall` 工具调用、`command` 命令、`fileChange` 修改的文件、`commentary` 过程说明、`result` 结果摘要 |
+| `Step` | `kind`、`at`（记录的 timestamp，缺省时用文件修改时间）、`text`（单行，最多 `Step.textLimit` = 80 个字符，超出时末尾为「…」） |
+| `StepBuffer` | 容量 `StepBuffer.capacity` = 12；`items` 按先后返回，满后覆盖最旧的一条 |
+| `Turn.steps` | 当前轮次的步骤，只读 |
+
+追加规则（`ThreadState.consume`）：
+
+- `function_call` / `custom_tool_call`：能取出命令行的记为「命令」，文本是完整命令行再截短；含 `apply_patch` 的记为「修改的文件」，文本是补丁里 Add/Update/Delete File 的路径，用「、」连接；其余记为「工具调用」，文本是工具名（`exec` 内嵌调用时列出内嵌工具名）。
+- `*_call_output`：记为「结果摘要」。只看输出前 4096 个字符：有 `Process exited with code N` / `Exit code: N` 或旧格式 `metadata.exit_code` 时写「退出码 N」，再接第一行内容；跳过 `Chunk ID:`、`Wall time:` 等元信息行。输出字段格式不认识时仍记一条「无输出」，并照常结束该调用。
+- commentary：与现有的过程说明同一句话（`commentarySentence`）。Codex 会把同一句以事件和消息各写一次，与上一条过程说明相同的不重复记。
+
+## 状态
+
+| 状态 | 缓冲区 |
+| --- | --- |
+| 新轮次刚开始 | 空 |
+| 同一 id 的 `task_started` 重复出现 | 保持不变 |
+| 步骤超过 N 条 | 只留最近 N 条 |
+| 长命令、长过程说明、长输出 | 截到 80 个字符；结果摘要不含其余行 |
+| 本轮结束（`task_complete`、`turn_aborted`） | 随轮次一并丢弃 |
+
+## 不做
+
+- 界面显示、Snapshot JSON 字段、局域网协议与手机端。
+- 落盘或推送：步骤只在内存里。
+- Claude Code 一侧的步骤。
+
+## 进展
+
+- 2026-11-26　新增 Core 步骤类型与环形缓冲区，`ThreadState.consume` 按 rollout 记录追加步骤；新增 18 项检查（StepChecks.swift）和夹具 `Fixtures/steps.jsonl`；make check 324 项通过（0 项失败），make lint 通过。
diff --git a/docs/todo/README.md b/docs/todo/README.md
index 9fd3880..130d435 100644
--- a/docs/todo/README.md
+++ b/docs/todo/README.md
@@ -10,3 +10,4 @@
 | 004 | [任务管理与孤岛治理](004_task_management/design.md) |
 | 005 | [面板信息层级](005_panel_hierarchy/design.md) |
 | 006 | [「等你确认」通知](006_notifications/design.md) |
+| 007 | [Codex 当前轮次的步骤时间线](007_步骤时间线/design.md) |

```

## 技能

起步：std-coding、std-design、std-testing

执行中加载：无

## 执行机独立验证

["make", "check"] · 退出码 0

```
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
INFO Codex 50 MB 冷启动：尾部 3178882 字节 0.000687708 秒，开头 105973217 字节 0.135118375 秒
PASS Codex 50 MB rollout 冷启动，开始事件靠近尾部时读取不超过 4 MiB
PASS Codex 50 MB rollout 冷启动，开始事件靠近开头时读取不超过 104 MiB
PASS Codex 50 MB rollout 冷启动识别最后一轮的 turn id 和起点
PASS Codex 50 MB rollout 冷启动耗时低于阈值（尾部 2 秒，开头 20 秒）
INFO Claude 50 MB 冷启动：尾部 7341553 字节 0.001277542 秒，开头 105940672 字节 0.199932916 秒
PASS Claude 50 MB 会话记录冷启动，提问靠近尾部时读取不超过 8 MiB
PASS Claude 50 MB 会话记录冷启动，提问靠近开头时读取不超过 104 MiB
PASS Claude 50 MB 会话记录冷启动识别最后的提问和标题
PASS Claude 50 MB 会话记录冷启动耗时低于阈值（尾部 2 秒，开头 20 秒）
PASS 冷启动合成文件读完即删除
PASS 30 个 Codex 和 30 个 Claude 会话冷启动：Codex 30 项进行中，Claude 25 项进行中、5 项中断
INFO 60 个会话无变化的增量轮：0 字节 0.003582417 秒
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
合计 324 PASS，0 FAIL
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
[3/29] Compiling TaskPulseCore Steps.swift
[4/29] Compiling TaskPulseCore Notifications.swift
[5/29] Compiling TaskPulseCore RolloutCatalog.swift
[6/29] Compiling TaskPulseKit Feed.swift
[7/29] Compiling TaskPulseKit Pairing.swift
[8/29] Compiling TaskPulseKit Display.swift
[9/29] Compiling TaskPulseKit Protocol.swift
[10/29] Compiling TaskPulseKit Client.swift
[11/29] Emitting module TaskPulseKit
[12/29] Compiling TaskPulseKit Discovery.swift
[13/29] Compiling TaskPulseCore ToolCall.swift
[14/29] Compiling TaskPulseCore RolloutEvent.swift
[15/29] Compiling TaskPulseCore SessionCaches.swift
[16/29] Compiling TaskPulseCore TaskSummary.swift
[17/29] Compiling TaskPulseCore TaskManagement.swift
[18/29] Compiling TaskPulseCore Snapshot.swift
[19/29] Compiling TaskPulseCore JSONLines.swift
[20/29] Compiling TaskPulseCore LockOwner.swift
[21/29] Emitting module TaskPulseCore
[22/29] Compiling TaskPulseCore ClaudeSession.swift
[23/29] Compiling TaskPulseCore DisplayText.swift
[24/34] Compiling TaskPulseLAN LocalNetwork.swift
[25/34] Compiling TaskPulseLAN PairingAuthority.swift
[26/34] Compiling TaskPulseLAN HTTP.swift
[27/34] Emitting module TaskPulseLAN
[28/34] Compiling TaskPulseLAN LANServer.swift
[29/63] Compiling taskpulse_check ReadmeChecks.swift
[30/63] Compiling taskpulse_check NotificationChecks.swift
[31/63] Compiling TaskPulse NotificationFooter.swift
[32/63] Compiling TaskPulse PairingFooter.swift
[33/64] Compiling taskpulse_check ManagementChecks.swift
[34/64] Compiling taskpulse_check StepChecks.swift
[35/64] Emitting module TaskPulse
[36/64] Compiling TaskPulse Launcher.swift
[37/64] Compiling TaskPulse LockScanner.swift
[38/64] Compiling TaskPulse WaitingNotifier.swift
[39/64] Compiling taskpulse_check ReviewChecks.swift
[40/64] Compiling taskpulse_check PerfChecks.swift
[41/64] Compiling taskpulse_check LANChecks.swift
[42/64] Compiling TaskPulse ClaudeCollector.swift
[43/64] Compiling TaskPulse Collector.swift
[44/64] Compiling TaskPulse DaemonClient.swift
[45/64] Compiling TaskPulse LANService.swift
[46/64] Compiling TaskPulse RolloutCatalog.swift
[47/64] Compiling TaskPulse TaskControl.swift
[48/64] Emitting module taskpulse_check
[49/64] Compiling taskpulse_check ClaudeChecks.swift
[50/64] Compiling TaskPulse PanelActions.swift
[51/64] Compiling TaskPulse PanelView.swift
[52/64] Compiling TaskPulse PanelPreview.swift
[53/64] Compiling TaskPulse PulseStrip.swift
[54/64] Compiling TaskPulse TaskPulseApp.swift
[55/64] Compiling TaskPulse PanelInteraction.swift
[56/64] Compiling taskpulse_check main.swift
[56/63] Linking taskpulse-check
[57/63] Applying taskpulse-check
[59/63] Compiling TaskPulse TaskRowView.swift
[60/63] Compiling TaskPulse Theme.swift
[60/62] Linking TaskPulse
[61/62] Applying TaskPulse
Build complete! (8.28s)
swift build --package-path Apple/TaskPulseKit -Xswiftc -warnings-as-errors
[0/1] Planning build
Building for debugging...
[0/4] Write swift-version--1AB21518FC5DEDBE.txt
[2/11] Compiling TaskPulseKit Display.swift
[3/11] Compiling TaskPulseKit Feed.swift
[4/11] Compiling TaskPulseKit Protocol.swift
[5/11] Compiling TaskPulseKit Pairing.swift
[6/11] Emitting module TaskPulseKit
[7/11] Compiling TaskPulseKit Client.swift
[8/11] Compiling TaskPulseKit Discovery.swift
[9/13] Emitting module taskpulsekit_check
[10/13] Compiling taskpulsekit_check main.swift
[10/12] Linking taskpulsekit-check
[11/12] Applying taskpulsekit-check
Build complete! (1.38s)
```
