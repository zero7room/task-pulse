# 编码结果

## Agent 总结

I added 13 checks for broken Claude transcripts. Two of them exposed a real bug in Core, which I fixed with a small change. `make check` now passes (exit 0, 325 PASS, 0 FAIL) and `make lint` passes too. No keychain prompt hung this time.

## 改了什么

**1. 重新放回 13 项检查**（`Sources/taskpulse-check/ClaudeChecks.swift`）
工作树里的代码还停在 main（dadfdd2），没有 7eee1d5 的改动。git 命令要人工批准，取不到那个提交，所以我按上一轮记录的 diff 原样写回。`checkClaude(_:)` 最后调用私有函数 `checkClaudeBadInput(dir)`。夹具都写在临时目录，`TASKPULSE_CLAUDE_HOME` 和 `TASKPULSE_CODEX_HOME` 指向它，跑完恢复原环境变量。main.swift 没动，也没新建检查文件。

**2. 修了 Core 的缺陷**（`Sources/TaskPulseCore/ClaudeSession.swift`）
- **现象**：第一次跑时，13 项里有 2 项失败：
  - 「Claude 冷启动跳过非 UTF-8 行：本轮与状态同去掉坏行的对照夹具」
  - 「Claude 增量读到非 UTF-8 行：跳过坏行，前后正常行照常解析，任务数与对照相同」
- **原因**：本机的 `JSONDecoder` 会接受字符串里的非法 UTF-8 字节，于是带坏字节的那条提问被当成正常记录，开了一个新的 `1/3` 轮次。这个判断是读代码推出来的：如果坏行被拒，冷启动会回到 `1/2`，结果应和对照夹具一样。我没能单独复现，因为临时脚本要人工批准，没有运行。修复后两项都通过了，这和推断一致。检查本身没写错。
- **修复**：新增私有函数 `ClaudeTranscriptReader.decode(_:with:)`，先用 `String(data:encoding: .utf8)` 校验整行，不合法就跳过。增量读取、冷启动回找起点、回找标题这三处都改用它。游标照常推进，读取字节的计数口径没变，Codex 的读取器没动。

**3. design.md**
在 `docs/todo/003_claude_monitor/design.md` 的「进展」加了一行 2026-11-26，写了新增 13 项检查、这个缺陷和修法，以及 make check 325 项通过、make lint 通过。

## 验证结果
- **`make check`**：taskpulsekit-check 22 passed, 0 failed，其中「钥匙串不可写，跳过配对记录存取」是原有的 SKIP。taskpulse-check 合计 325 PASS，0 FAIL，比要求的 306 多。原有的 PerfChecks 和 ClaudeChecks 全部通过，check-workflow.py 也全部通过。
- **`make lint`**：通过，没有警告。
- **改动的文件**：`ClaudeChecks.swift`、`ClaudeSession.swift`、`design.md`，都在允许范围内。

## 已知不足
- design.md 那行是在 make check 跑完之后写的，写完只跑了 make lint，没有再跑 make check。这个文件不影响任何检查，所以项数不会变。
- `.build/tp-repro/r.swift` 是一个没运行过的复现脚本，留在 .build 下面，不会进提交，可以直接删掉。
- 超大单行冷启动实测读了 9471494 字节，上限 10 MiB，余量不大。读取器回找的块大小要是以后变了，这项检查可能需要重新看。

## 设计决定
- **为什么在 Core 修**：验收标准 2 要求坏行被跳过、结果和去掉坏行的对照相同。是解码器容错把坏行放了进来，属于 Core 的缺陷，不是检查写错。所以修在 Claude 读取器里，没有放宽检查。
- **为什么校验整行**：选了 `String(data:encoding:)` 校验整行，没有只校验部分字段，因为这是改动最小的写法，而且 macOS 14 可用。它会多做一次 UTF-8 校验，但 50 MB 冷启动的耗时几乎没变：开头那种情况 0.184 秒，阈值 20 秒。
- **待定**：Codex 的 rollout 读取器有没有同样的问题，按要求不在本单处理，没有改。如果要做，建议单独开一单。

## 基线

main · dadfdd246687ae1b9095b9c243babdbfc16626f9

## 代码分支与提交

auto-harness/099fab54da8ac03e8ab4d8973971d56b-code · 080e30f9d7937661a80f0036afd1636275b04b61

https://github.com/zero7room/task-pulse/compare/dadfdd246687ae1b9095b9c243babdbfc16626f9...080e30f9d7937661a80f0036afd1636275b04b61

## diffstat

```
 Sources/TaskPulseCore/ClaudeSession.swift  |  12 +-
 Sources/taskpulse-check/ClaudeChecks.swift | 184 +++++++++++++++++++++++++++++
 docs/todo/003_claude_monitor/design.md     |   1 +
 3 files changed, 194 insertions(+), 3 deletions(-)

```

## diff

```diff
diff --git a/Sources/TaskPulseCore/ClaudeSession.swift b/Sources/TaskPulseCore/ClaudeSession.swift
index b2d8290..9727fc4 100644
--- a/Sources/TaskPulseCore/ClaudeSession.swift
+++ b/Sources/TaskPulseCore/ClaudeSession.swift
@@ -357,12 +357,18 @@ public struct ClaudeTranscriptReader {
         defer { bytesRead += cursor.bytesRead - before }
         try cursor.read(file, through: end) { data in
             if Self.skippedPrefixes.contains(where: { data.starts(with: $0) }) { return }
-            if let line = try? decoder.decode(ClaudeLine.self, from: data) {
+            if let line = Self.decode(data, with: decoder) {
                 transcript.consume(line, modifiedAt: current.modifiedAt)
             }
         }
     }
 
+    /// JSONDecoder may repair invalid UTF-8 inside strings; such a line is damaged, so skip it.
+    private static func decode(_ data: Data, with decoder: JSONDecoder) -> ClaudeLine? {
+        guard String(data: data, encoding: .utf8) != nil else { return nil }
+        return try? decoder.decode(ClaudeLine.self, from: data)
+    }
+
     private static let titleMarkers = [Data(#"{"type":"ai-title""#.utf8), Data(#"{"type":"custom-title""#.utf8)]
 
     private static func lastLine(_ marker: Data, in file: FileHandle, before end: UInt64,
@@ -373,7 +379,7 @@ public struct ClaudeTranscriptReader {
             let previous = hit == 0 ? nil : try file.read(upToCount: 1, counting: &total)
             let atLineStart = hit == 0 || previous == newline
             if atLineStart, let data = try RolloutReader.readLine(file, from: hit, through: end, counting: &total),
-               let line = try? JSONDecoder().decode(ClaudeLine.self, from: data) {
+               let line = decode(data, with: JSONDecoder()) {
                 return line
             }
             before = hit
@@ -394,7 +400,7 @@ public struct ClaudeTranscriptReader {
             let previousLF = try RolloutReader.lastOffset(of: newline, in: file, from: 0, before: hit, counting: &total)
             let lineStart = previousLF.map { $0 + 1 } ?? 0
             if let data = try RolloutReader.readLine(file, from: lineStart, through: lastLF + 1, counting: &total),
-               let line = try? decoder.decode(ClaudeLine.self, from: data),
+               let line = decode(data, with: decoder),
                line.type == "user", let position = line.turnPosition, !line.isSidechain {
                 if let found, found.position != position { break }
                 found = (lineStart, position)
diff --git a/Sources/taskpulse-check/ClaudeChecks.swift b/Sources/taskpulse-check/ClaudeChecks.swift
index 1145ff3..dfe4771 100644
--- a/Sources/taskpulse-check/ClaudeChecks.swift
+++ b/Sources/taskpulse-check/ClaudeChecks.swift
@@ -196,6 +196,190 @@ func checkClaude(_ dir: URL) throws {
     let encoded = json?["tasks"] as? [[String: Any]]
     check("快照每项带 agent，Claude 行带 pid", encoded?.map { $0["agent"] as? String } == ["claude", "claude", "codex"]
           && encoded?.first?["pid"] as? Int == 4242 && json?["claudeReadable"] as? Bool == true)
+
+    try checkClaudeBadInput(dir)
+}
+
+// Bad transcript input: a torn last line, non-UTF-8 lines, an oversized line and unreadable files.
+// Everything lives in a scratch home that TASKPULSE_CLAUDE_HOME / TASKPULSE_CODEX_HOME point at.
+private func checkClaudeBadInput(_ dir: URL) throws {
+    let fm = FileManager.default
+    let root = dir.appendingPathComponent("claude-bad-\(UUID().uuidString)")
+    try fm.createDirectory(at: root, withIntermediateDirectories: true)
+    defer { try? fm.removeItem(at: root) }
+    let saved = ["TASKPULSE_CODEX_HOME", "TASKPULSE_CLAUDE_HOME"].map { ($0, ProcessInfo.processInfo.environment[$0]) }
+    setenv("TASKPULSE_CODEX_HOME", root.appendingPathComponent("codex").path, 1)
+    setenv("TASKPULSE_CLAUDE_HOME", root.appendingPathComponent("claude").path, 1)
+    defer {
+        for (key, value) in saved {
+            if let value { setenv(key, value, 1) } else { unsetenv(key) }
+        }
+    }
+    func home(_ key: String) throws -> URL {
+        guard let path = ProcessInfo.processInfo.environment[key] else { throw FixtureError.invalid(key) }
+        return URL(fileURLWithPath: path)
+    }
+    let claudeHome = try home("TASKPULSE_CLAUDE_HOME")
+    let project = claudeHome.appendingPathComponent("projects")
+        .appendingPathComponent(ClaudeSessionRecord.projectDirectoryName("/示例/花园 x"))
+    try fm.createDirectory(at: project, withIntermediateDirectories: true)
+    let url = project.appendingPathComponent("\(session).jsonl")
+    func busy(_ transcript: ClaudeTranscript) -> TaskList {
+        var summary = ClaudeSummary()
+        return summary.collect([ClaudeSession(record: record("busy"), alive: true, transcript: transcript)], now: 1030)
+    }
+    func cold(_ file: URL) throws -> ClaudeTranscriptReader {
+        var reader = ClaudeTranscriptReader()
+        try reader.update(from: file)
+        return reader
+    }
+    let opening = try prompt("核对坏行", at: 1000, turn: 2) + say("先看看。", at: 1001)
+
+    // 1. Torn tail: half a JSON line without a newline is held back until the rest arrives.
+    try opening.write(to: url)
+    var reader = try cold(url)
+    let settled = reader.transcript
+    let tail = try tool("t1", "Read", ["file_path": "/示例/notes.md"], at: 1002)
+    let cut = tail.count / 2
+    try append(tail.prefix(cut), to: url)
+    var meter = reader.bytesRead
+    try reader.update(from: url)
+    check("Claude 转录末行写到一半（无换行、JSON 不完整）：不崩溃、不计入，只读新增的半行",
+          reader.transcript == settled && reader.bytesRead - meter == UInt64(cut)
+          && reader.offset == UInt64(opening.count + cut) && busy(reader.transcript).tasks.first?.activity == "先看看。")
+    var torn = try cold(url)
+    check("Claude 冷启动遇到末尾半行同样不计入", torn.transcript == settled)
+    try append(tail.dropFirst(cut), to: url)
+    meter = reader.bytesRead
+    try reader.update(from: url)
+    try torn.update(from: url)
+    check("Claude 半行补齐换行后下一轮解析出该行，只读补上的字节",
+          busy(reader.transcript).tasks.first?.activity == "正在读取：notes.md"
+          && reader.bytesRead - meter == UInt64(tail.count - cut) && torn.transcript == reader.transcript)
+
+    // 2. Non-UTF-8 lines in the middle: a prompt that would open turn 3 and a line of raw bytes.
+    var broken = try prompt("坏提问", at: 1002, turn: 3)
+    guard let word = broken.range(of: Data("坏提问".utf8)) else { throw FixtureError.invalid("坏提问") }
+    broken.replaceSubrange(word, with: [0xFF, 0xFE, 0xC3, 0x28, 0x80])
+    let garbage = Data([0xC0, 0xAF, 0xFF, 0x7B, 0x22, 0x74, 0x79, 0x70, 0x65, 0x22, 0xED, 0xA0, 0x80, 10])
+    let later = try tool("t2", "Edit", ["file_path": "/示例/b.swift"], at: 1003)
+    let control = root.appendingPathComponent("control.jsonl")
+    try (opening + later).write(to: control)
+    try (opening + broken + garbage + later).write(to: url)
+    let clean = try cold(control)
+    let dirty = try cold(url)
+    check("Claude 冷启动跳过非 UTF-8 行：本轮与状态同去掉坏行的对照夹具",
+          dirty.transcript == clean.transcript && dirty.transcript.turn?.id == "1/2"
+          && busy(dirty.transcript).tasks == busy(clean.transcript).tasks
+          && busy(dirty.transcript).tasks.first?.activity == "正在修改文件：b.swift")
+    try opening.write(to: url, options: .atomic)
+    var incremental = try cold(url)
+    try append(broken + garbage + later, to: url)
+    meter = incremental.bytesRead
+    try incremental.update(from: url)
+    check("Claude 增量读到非 UTF-8 行：跳过坏行，前后正常行照常解析，任务数与对照相同",
+          incremental.transcript == clean.transcript && busy(incremental.transcript).count == busy(clean.transcript).count
+          && incremental.bytesRead - meter == UInt64(broken.count + garbage.count + later.count))
+
+    // 3. An oversized line: larger than the 128 KiB incremental chunk and the 1 MiB reverse-scan block.
+    let hugeSize = 4 * 1024 * 1024
+    var huge = Data(#"{"type":"progress","data":""#.utf8)
+    huge.append(Data(repeating: 120, count: hugeSize))
+    huge.append(Data("\"}\n".utf8))
+    let after = try tool("t3", "Bash", ["command": "make check"], at: 1005)
+    try opening.write(to: url, options: .atomic)
+    var big = try cold(url)
+    meter = big.bytesRead
+    try append(huge + after, to: url)
+    try big.update(from: url)
+    let incrementalBytes = big.bytesRead - meter
+    let incrementalLimit: UInt64 = 4 * 1024 * 1024 + 64 * 1024
+    check("Claude 超大单行（4 MiB）增量轮：不崩溃，只读新增字节且不超过 4 MiB + 64 KiB，后续行照常解析",
+          incrementalBytes == UInt64(huge.count + after.count) && incrementalBytes <= incrementalLimit
+          && busy(big.transcript).tasks.first?.activity == "正在运行测试：make check")
+    let bigCold = try cold(url)
+    print("INFO Claude 超大单行冷启动：\(bigCold.bytesRead) 字节")
+    check("Claude 超大单行冷启动：回找本轮读取不超过 10 MiB，后续行照常解析",
+          bigCold.bytesRead <= 10 * 1024 * 1024 && bigCold.transcript == big.transcript)
+
+    // 4. Unreadable files. Codex is polled from the same scratch home to show it is unaffected.
+    let codexHome = try home("TASKPULSE_CODEX_HOME")
+    let codexDay = codexHome.appendingPathComponent("sessions/2026/11/26")
+    try fm.createDirectory(at: codexDay, withIntermediateDirectories: true)
+    let rollout = codexDay.appendingPathComponent("rollout-bad-input.jsonl")
+    try fm.copyItem(at: fixtures.appendingPathComponent("exec.jsonl"), to: rollout)
+    var codex = CodexSessions(home: codexHome)
+    var codexSummary = TaskSummary()
+    let codexID = "bbbbbbbb-0000-4000-8000-000000000002"
+    func codexRows() throws -> [TaskRow] {
+        let states = try codex.poll(open: [codexID: [rollout]], now: Date(timeIntervalSince1970: 200))
+        let owner = LockOwner(pid: 7, executable: "/bin/codex", arguments: ["exec"], openRollouts: [rollout])
+        return codexSummary.collect(states: states, owners: [codexID: owner], daemon: .unused, titles: codex.titles,
+                                    now: 200).tasks
+    }
+
+    let presence = claudeHome.appendingPathComponent("sessions")
+    try fm.createDirectory(at: presence, withIntermediateDirectories: true)
+    func presenceRecord(pid: Int32, id: String) throws {
+        try JSONSerialization.data(withJSONObject: [
+            "pid": pid, "sessionId": id, "cwd": "/示例/花园 x", "startedAt": 1_000_000, "procStart": "Sun Nov 22 00:39:16 2026",
+            "kind": "interactive", "entrypoint": "cli", "status": "busy", "statusUpdatedAt": 1_000_500
+        ] as [String: Any]).write(to: presence.appendingPathComponent("\(pid).json"))
+    }
+    try presenceRecord(pid: 4242, id: session)
+    try opening.write(to: url, options: .atomic)
+    // Injected kernel start times: no real process is inspected.
+    func birth(_ pid: Int32) -> TimeInterval? { pid == 4242 || pid == 4343 ? 1_795_307_956 : nil }
+    var claude = ClaudeSessions(home: claudeHome)
+    var claudeSummary = ClaudeSummary()
+    func poll() -> (rows: [TaskRow], readable: Bool) {
+        // Mirrors ClaudeCollector.collect: a poll that throws marks Claude unreadable.
+        guard let sessions = try? claude.poll(birth: birth) else { return ([], false) }
+        return (claudeSummary.collect(sessions, now: 1030).tasks, true)
+    }
+    let codexBefore = try codexRows()
+    let readable = poll()
+    check("Claude 不可读对照：可读时本轮起点取自转录", readable.readable && readable.rows.count == 1
+          && readable.rows.first?.startedAt == 1000 && codexBefore.count == 1)
+
+    // An unreadable transcript drops its reader; the presence record keeps the existing rule.
+    let locked = [url.path, project.path, presence.path]
+    defer { for path in locked { chmod(path, 0o755) } }
+    chmod(url.path, 0o000)
+    let noTranscript = poll()
+    check("Claude 转录文件不可读：不崩溃，丢弃读取器，按会话记录口径回退起点",
+          access(url.path, R_OK) != 0 && noTranscript.readable && claude.transcriptCount == 0
+          && noTranscript.rows.count == 1 && noTranscript.rows.first?.startedAt == 1000.5)
+    chmod(url.path, 0o644)
+    chmod(project.path, 0o000)
+    let noProject = poll()
+    check("Claude 会话目录（projects 下）不可读：不崩溃，不缓存读取器，Claude 仍可读",
+          access(project.path, R_OK) != 0 && noProject.readable && claude.transcriptCount == 0 && noProject.rows.count == 1)
+    chmod(project.path, 0o755)
+
+    // A presence record that cannot be read is not a running session.
+    let other = "c1aude00-0000-4000-8000-000000000003"
+    try presenceRecord(pid: 4343, id: other)
+    let hidden = presence.appendingPathComponent("4343.json")
+    chmod(hidden.path, 0o000)
+    let noRecord = poll()
+    chmod(hidden.path, 0o644)
+    check("Claude 会话记录文件不可读：不当成运行中，其他会话照常计数",
+          noRecord.readable && noRecord.rows.map(\.threadId) == [session])
+    try fm.removeItem(at: hidden)
+
+    chmod(presence.path, 0o000)
+    let blind = poll()
+    let codexAfter = try codexRows()
+    chmod(presence.path, 0o755)
+    let snapshot = Snapshot(tasks: codexAfter + blind.rows, interrupted: [], sessionsReadable: true, daemon: "未使用",
+                            collectMs: 1, claudeReadable: blind.readable)
+    check("Claude sessions 目录不可读：不崩溃、标为不可读、不计 Claude 任务，Codex 计数不变",
+          !blind.readable && blind.rows.isEmpty && codexAfter == codexBefore && codexAfter.count == 1
+          && snapshot.count == nil && MenuStatus(snapshot).suffix == " 1?"
+          && snapshot.approvalNotes.contains("Claude 会话状态不可读"))
+    let recovered = poll()
+    check("Claude sessions 目录恢复可读后照常计数", recovered.readable && recovered.rows.count == 1)
 }
 
 private extension Data {
diff --git a/docs/todo/003_claude_monitor/design.md b/docs/todo/003_claude_monitor/design.md
index f259a0d..b2da3cd 100644
--- a/docs/todo/003_claude_monitor/design.md
+++ b/docs/todo/003_claude_monitor/design.md
@@ -75,6 +75,7 @@
 - 2026-11-22　探针会话对照（`CLAUDE_CONFIG_DIR=/tmp/ccprobe`，快照用 `TASKPULSE_CLAUDE_HOME=/tmp/ccprobe`）：交互会话弹 Bash 权限框时快照为「等你确认：工具权限」、`waiting=true`；批准后变 `idle` 并移除；同时跑一个 `claude -p` 执行 `sleep 12`，两行并存且起点与真值一致；`SIGKILL` 掉 `-p` 进程后记录仍为 `busy`，快照不计数并列入异常中断；伪造一条 pid 指向存活的非 Claude 进程、`procStart` 不符的记录，同样不计数。
 - 2026-11-25　Claude 行的「N 分钟无新记录」满 60 分钟后写成「X 小时 Y 分钟无新记录」，与 Codex 共用 `durationText(minutes:)`，新增检查「Claude 静默超过一小时按「小时 分钟」注明」。
 - 2026-11-25　`PerfChecks.swift` 新增 50 MB 会话记录冷启动检查，Claude 部分 4 项（与 001 同日条目同属 `checkColdStartPerf` 的 9 项）；make check 282 项通过，make lint 通过。读取量通过 `ClaudeTranscriptReader.bytesRead` 断言，并断言识别出最后的提问（turn id 与提问首行）和标题；合成文件在 `.build` 下的临时目录，读完即删除。Claude 实测：提问靠近尾部（前一轮提问与 ai-title、custom-title 也在尾部附近）时读取 7341553 字节、约 0.0013 秒，提问靠近开头时读取 105940672 字节、约 0.179 秒；读取上限分别为 8 MiB 和 104 MiB；耗时阈值尾部 2 秒、开头 20 秒，均不小于实测值的 5 倍。
+- 2026-11-26　`ClaudeChecks.swift` 新增 Claude 坏输入检查 13 项（`checkClaude` 调用的 `checkClaudeBadInput`，夹具在临时目录，`TASKPULSE_CLAUDE_HOME`、`TASKPULSE_CODEX_HOME` 指向它）：末行写到一半时不计入、补齐后解析；非 UTF-8 行冷启动与增量都跳过，结果同去掉坏行的对照夹具；4 MiB 超大单行增量轮读取恰为新增字节（上限 4 MiB + 64 KiB）、冷启动回找不超过 10 MiB（实测 9471494 字节）；转录文件、projects 下会话目录、单个会话记录、sessions 目录不可读时不崩溃，前三种按已有口径回退或不计，最后一种标为不可读且 Codex 计数不变。夹具暴露缺陷：`JSONDecoder` 会接受字符串里的非法 UTF-8，坏行被当成新一轮的提问；`ClaudeTranscriptReader` 改为先校验 UTF-8，不合法的行跳过（游标照常推进，计数口径不变）。make check 325 项通过，make lint 通过。
 
 ## 已知不足
 

```

## 技能

起步：std-coding、std-testing、std-debugging

执行中加载：无

## 执行机独立验证

["make", "check"] · 退出码 0

```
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
PASS Claude 转录末行写到一半（无换行、JSON 不完整）：不崩溃、不计入，只读新增的半行
PASS Claude 冷启动遇到末尾半行同样不计入
PASS Claude 半行补齐换行后下一轮解析出该行，只读补上的字节
PASS Claude 冷启动跳过非 UTF-8 行：本轮与状态同去掉坏行的对照夹具
PASS Claude 增量读到非 UTF-8 行：跳过坏行，前后正常行照常解析，任务数与对照相同
PASS Claude 超大单行（4 MiB）增量轮：不崩溃，只读新增字节且不超过 4 MiB + 64 KiB，后续行照常解析
INFO Claude 超大单行冷启动：9471429 字节
PASS Claude 超大单行冷启动：回找本轮读取不超过 10 MiB，后续行照常解析
PASS Claude 不可读对照：可读时本轮起点取自转录
PASS Claude 转录文件不可读：不崩溃，丢弃读取器，按会话记录口径回退起点
PASS Claude 会话目录（projects 下）不可读：不崩溃，不缓存读取器，Claude 仍可读
PASS Claude 会话记录文件不可读：不当成运行中，其他会话照常计数
PASS Claude sessions 目录不可读：不崩溃、标为不可读、不计 Claude 任务，Codex 计数不变
PASS Claude sessions 目录恢复可读后照常计数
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
INFO Codex 50 MB 冷启动：尾部 3178882 字节 0.00063625 秒，开头 105973217 字节 0.129598875 秒
PASS Codex 50 MB rollout 冷启动，开始事件靠近尾部时读取不超过 4 MiB
PASS Codex 50 MB rollout 冷启动，开始事件靠近开头时读取不超过 104 MiB
PASS Codex 50 MB rollout 冷启动识别最后一轮的 turn id 和起点
PASS Codex 50 MB rollout 冷启动耗时低于阈值（尾部 2 秒，开头 20 秒）
INFO Claude 50 MB 冷启动：尾部 7341553 字节 0.00141975 秒，开头 105940672 字节 0.190258625 秒
PASS Claude 50 MB 会话记录冷启动，提问靠近尾部时读取不超过 8 MiB
PASS Claude 50 MB 会话记录冷启动，提问靠近开头时读取不超过 104 MiB
PASS Claude 50 MB 会话记录冷启动识别最后的提问和标题
PASS Claude 50 MB 会话记录冷启动耗时低于阈值（尾部 2 秒，开头 20 秒）
PASS 冷启动合成文件读完即删除
PASS 30 个 Codex 和 30 个 Claude 会话冷启动：Codex 30 项进行中，Claude 25 项进行中、5 项中断
INFO 60 个会话无变化的增量轮：0 字节 0.004245083 秒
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
合计 325 PASS，0 FAIL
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
[2/27] Emitting module TaskPulseCore
[3/28] Compiling TaskPulseKit Pairing.swift
[4/28] Compiling TaskPulseCore ThreadState.swift
[5/28] Compiling TaskPulseCore TaskManagement.swift
[6/28] Compiling TaskPulseKit Feed.swift
[7/28] Compiling TaskPulseCore Notifications.swift
[8/28] Compiling TaskPulseCore RolloutCatalog.swift
[9/28] Compiling TaskPulseCore RolloutEvent.swift
[10/28] Compiling TaskPulseCore SessionCaches.swift
[11/28] Compiling TaskPulseKit Display.swift
[12/28] Compiling TaskPulseKit Client.swift
[13/28] Emitting module TaskPulseKit
[14/28] Compiling TaskPulseKit Discovery.swift
[15/28] Compiling TaskPulseKit Protocol.swift
[16/28] Compiling TaskPulseCore ToolCall.swift
[17/28] Compiling TaskPulseCore Snapshot.swift
[18/28] Compiling TaskPulseCore TaskSummary.swift
[19/28] Compiling TaskPulseCore JSONLines.swift
[20/28] Compiling TaskPulseCore LockOwner.swift
[21/28] Compiling TaskPulseCore ClaudeSession.swift
[22/28] Compiling TaskPulseCore DisplayText.swift
[23/33] Compiling TaskPulseLAN LocalNetwork.swift
[24/33] Compiling TaskPulseLAN PairingAuthority.swift
[25/33] Compiling TaskPulseLAN HTTP.swift
[26/33] Emitting module TaskPulseLAN
[27/33] Compiling TaskPulseLAN LANServer.swift
[28/61] Compiling taskpulse_check ReadmeChecks.swift
[29/61] Compiling TaskPulse NotificationFooter.swift
[30/61] Compiling TaskPulse PairingFooter.swift
[31/62] Compiling TaskPulse WaitingNotifier.swift
[32/62] Compiling taskpulse_check NotificationChecks.swift
[33/62] Compiling taskpulse_check PerfChecks.swift
[34/62] Compiling TaskPulse ClaudeCollector.swift
[35/62] Compiling TaskPulse Collector.swift
[36/62] Compiling TaskPulse Launcher.swift
[37/62] Compiling TaskPulse LockScanner.swift
[38/62] Compiling TaskPulse RolloutCatalog.swift
[39/62] Compiling TaskPulse TaskControl.swift
[40/62] Compiling TaskPulse DaemonClient.swift
[41/62] Compiling TaskPulse LANService.swift
[42/62] Emitting module TaskPulse
[43/62] Compiling TaskPulse TaskPulseApp.swift
[44/62] Compiling TaskPulse PanelInteraction.swift
[45/62] Compiling taskpulse_check ReviewChecks.swift
[46/62] Compiling taskpulse_check main.swift
[47/62] Compiling taskpulse_check LANChecks.swift
[48/62] Compiling taskpulse_check ManagementChecks.swift
[49/62] Compiling taskpulse_check ClaudeChecks.swift
[50/62] Emitting module taskpulse_check
[50/61] Linking taskpulse-check
[51/61] Applying taskpulse-check
[53/61] Compiling TaskPulse TaskRowView.swift
[54/61] Compiling TaskPulse Theme.swift
[55/61] Compiling TaskPulse PanelActions.swift
[56/61] Compiling TaskPulse PanelView.swift
[57/61] Compiling TaskPulse PanelPreview.swift
[58/61] Compiling TaskPulse PulseStrip.swift
[58/60] Linking TaskPulse
[59/60] Applying TaskPulse
Build complete! (5.77s)
swift build --package-path Apple/TaskPulseKit -Xswiftc -warnings-as-errors
[0/1] Planning build
Building for debugging...
[0/4] Write swift-version--1AB21518FC5DEDBE.txt
[2/11] Compiling TaskPulseKit Pairing.swift
[3/11] Compiling TaskPulseKit Protocol.swift
[4/11] Compiling TaskPulseKit Feed.swift
[5/11] Compiling TaskPulseKit Display.swift
[6/11] Compiling TaskPulseKit Client.swift
[7/11] Compiling TaskPulseKit Discovery.swift
[8/11] Emitting module TaskPulseKit
[9/13] Emitting module taskpulsekit_check
[10/13] Compiling taskpulsekit_check main.swift
[10/12] Linking taskpulsekit-check
[11/12] Applying taskpulsekit-check
Build complete! (1.47s)
```
