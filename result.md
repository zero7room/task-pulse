# 编码结果

## Agent 总结

代码改动已写完，但这次一个验证命令都没有跑成。本环境的 Bash 工具对所有命令（包括 `echo hi`）都返回退出码 126，`swift --version` 则报“需要批准”，所以 `make check` 和 `make lint` 没有执行过，代码也没编译过。没有检查数，也没有退出码可报。

## 改了什么
- **Core 读取器**（`Sources/TaskPulseCore/JSONLines.swift`、`ClaudeSession.swift`）
  - `LineCursor`、`RolloutReader`、`ThreadNames`、`ClaudeTranscriptReader` 各自新增只读的累计读取字节数 `bytesRead`。
  - 计数覆盖全部 `FileHandle.read`：增量游标读取、冷启动反向回扫、`readLine`，以及 Claude 标题回找时读 1 字节判断行首。
  - 三个读取器在换文件或截断时会整体重置，重置时保留累计值，所以计数在读取器的整个生命周期内单调递增。
  - 两个辅助函数 `lastOffset`、`readLine` 多了一个计数参数，调用方都在 Core 内部。读取逻辑、偏移语义和对外行为不变。
- **新增 `Sources/taskpulse-check/PerfChecks.swift`**，共 6 项检查，已在 `main.swift` 末尾注册：
  1. Codex rollout 无变化时，一轮读取 0 字节
  2. Codex rollout 追加 N 字节后，一轮读取恰为 N 字节
  3. Claude 会话记录无变化时，读取 0 字节
  4. Claude 会话记录追加 N 字节后，读取恰为 N 字节
  5. thread names 首次读取恰为文件大小（额外加的一项）
  6. thread names 无变化时，读取 0 字节

  夹具都写在 `.build/taskpulse-check-<UUID>/perf` 下，并把 `TASKPULSE_CODEX_HOME`、`TASKPULSE_CLAUDE_HOME` 指向该目录，不读本机真实会话。这些检查只断言字节数，不断言耗时，避免结果不稳定。
- **`docs/todo/001_codex_menu_bar/design.md`「进展」**追加了 2026-11-25 一行。检查数写的是“预计 272 项（266 加 6），未实际运行，待复跑确认”。266 取自上一条进展记录，中间如果还有别的单新增检查，这个数会偏小。

## 为什么
后续要做 50 MB 冷启动和缓存上限的护栏，需要先能计量读取量。现在可以直接断言“无变化读 0 字节、追加 N 字节读 N 字节”。

## 还需要做的
1. **请执行机复跑** `make check` 和 `make lint`，记录检查数和退出码，并把 design.md 那一行里的“预计”改成实测数。
2. **可能的编译风险**：我人工核对过排他访问、`Data + [10]` 的写法以及新参数的所有调用点，但没有经过编译器。
3. **Claude 夹具未实测**：那段会话记录是手写的单行 JSON，我认为冷启动后再读一次是 0 字节，但没有跑过。
4. **已知不足**：这几项是逐字节的精确断言，以后如果改动读取逻辑（比如多读一个块），这些检查会失败，需要按新行为相应修改。

没有提交，也没有推送。

## 基线

main · df1f482dc9e17c11acd324db6e797fc70a837c96

## 代码分支与提交

auto-harness/8d9ceccf0d9e1ba4bb9f87af7ea016f6-code · ae53ee956244b945756a33e82885156023535e7f

https://github.com/zero7room/task-pulse/compare/df1f482dc9e17c11acd324db6e797fc70a837c96...ae53ee956244b945756a33e82885156023535e7f

## diffstat

```
 Sources/TaskPulseCore/ClaudeSession.swift | 31 +++++++++++------
 Sources/TaskPulseCore/JSONLines.swift     | 47 +++++++++++++++++++------
 Sources/taskpulse-check/PerfChecks.swift  | 58 +++++++++++++++++++++++++++++++
 Sources/taskpulse-check/main.swift        |  1 +
 docs/todo/001_codex_menu_bar/design.md    |  1 +
 5 files changed, 117 insertions(+), 21 deletions(-)

```

## diff

```diff
diff --git a/Sources/TaskPulseCore/ClaudeSession.swift b/Sources/TaskPulseCore/ClaudeSession.swift
index 37bfbc6..85d9497 100644
--- a/Sources/TaskPulseCore/ClaudeSession.swift
+++ b/Sources/TaskPulseCore/ClaudeSession.swift
@@ -330,6 +330,9 @@ public struct ClaudeTranscriptReader {
     private var stamp: FileStamp?
     private var cursor = LineCursor()
     public var offset: UInt64 { cursor.offset }
+    /// Cumulative bytes read from transcripts by this reader, cold-start scans included.
+    /// Survives the internal reset on file replacement; read-only metering.
+    public private(set) var bytesRead: UInt64 = 0
     public init() {}
 
     public mutating func update(from url: URL) throws {
@@ -338,17 +341,22 @@ public struct ClaudeTranscriptReader {
         let current = try FileStamp(file)
         let end = try file.seekToEnd()
         if stamp != current || end < cursor.offset {
+            let total = bytesRead
             self = ClaudeTranscriptReader()
+            bytesRead = total
             stamp = current
-            cursor.offset = try Self.replayOffset(file, through: end)
+            let replay = try Self.replayOffset(file, through: end, meter: &bytesRead)
+            cursor.offset = replay
             // Titles are re-appended now and then, possibly before the replayed turn.
             for marker in Self.titleMarkers {
-                if let line = try Self.lastLine(marker, in: file, before: cursor.offset) {
+                if let line = try Self.lastLine(marker, in: file, before: replay, meter: &bytesRead) {
                     transcript.consume(line, modifiedAt: current.modifiedAt)
                 }
             }
         }
         let decoder = JSONDecoder()
+        let before = cursor.bytesRead
+        defer { bytesRead += cursor.bytesRead - before }
         try cursor.read(file, through: end) { data in
             if Self.skippedPrefixes.contains(where: { data.starts(with: $0) }) { return }
             if let line = try? decoder.decode(ClaudeLine.self, from: data) {
@@ -359,13 +367,15 @@ public struct ClaudeTranscriptReader {
 
     private static let titleMarkers = [Data(#"{"type":"ai-title""#.utf8), Data(#"{"type":"custom-title""#.utf8)]
 
-    private static func lastLine(_ marker: Data, in file: FileHandle, before end: UInt64) throws -> ClaudeLine? {
+    private static func lastLine(_ marker: Data, in file: FileHandle, before end: UInt64,
+                                 meter: inout UInt64) throws -> ClaudeLine? {
         var before = end
-        while let hit = try RolloutReader.lastOffset(of: marker, in: file, from: 0, before: before) {
+        while let hit = try RolloutReader.lastOffset(of: marker, in: file, from: 0, before: before, meter: &meter) {
             try file.seek(toOffset: hit == 0 ? 0 : hit - 1)
             let previous = hit == 0 ? nil : try file.read(upToCount: 1)
+            meter += UInt64(previous?.count ?? 0)
             let atLineStart = hit == 0 || previous == newline
-            if atLineStart, let data = try RolloutReader.readLine(file, from: hit, through: end),
+            if atLineStart, let data = try RolloutReader.readLine(file, from: hit, through: end, meter: &meter),
                let line = try? JSONDecoder().decode(ClaudeLine.self, from: data) {
                 return line
             }
@@ -374,16 +384,17 @@ public struct ClaudeTranscriptReader {
         return nil
     }
 
-    private static func replayOffset(_ file: FileHandle, through end: UInt64) throws -> UInt64 {
-        guard let lastLF = try RolloutReader.lastOffset(of: newline, in: file, from: 0, before: end) else { return 0 }
+    private static func replayOffset(_ file: FileHandle, through end: UInt64, meter: inout UInt64) throws -> UInt64 {
+        guard let lastLF = try RolloutReader.lastOffset(of: newline, in: file, from: 0, before: end,
+                                                        meter: &meter) else { return 0 }
         var before = lastLF
         let decoder = JSONDecoder()
         // Several records of one turn can carry the same position; replay from the earliest of them.
         var found: (offset: UInt64, position: ClaudeLine.Position)?
-        while let hit = try RolloutReader.lastOffset(of: startMarker, in: file, from: 0, before: before) {
-            let previousLF = try RolloutReader.lastOffset(of: newline, in: file, from: 0, before: hit)
+        while let hit = try RolloutReader.lastOffset(of: startMarker, in: file, from: 0, before: before, meter: &meter) {
+            let previousLF = try RolloutReader.lastOffset(of: newline, in: file, from: 0, before: hit, meter: &meter)
             let lineStart = previousLF.map { $0 + 1 } ?? 0
-            if let data = try RolloutReader.readLine(file, from: lineStart, through: lastLF + 1),
+            if let data = try RolloutReader.readLine(file, from: lineStart, through: lastLF + 1, meter: &meter),
                let line = try? decoder.decode(ClaudeLine.self, from: data),
                line.type == "user", let position = line.turnPosition, !line.isSidechain {
                 if let found, found.position != position { break }
diff --git a/Sources/TaskPulseCore/JSONLines.swift b/Sources/TaskPulseCore/JSONLines.swift
index d4b3cba..5f1bbd4 100644
--- a/Sources/TaskPulseCore/JSONLines.swift
+++ b/Sources/TaskPulseCore/JSONLines.swift
@@ -4,12 +4,15 @@ import Foundation
 struct LineCursor {
     var offset: UInt64 = 0
     var partial = Data()
+    /// Bytes returned by every read this cursor made; only counts, never affects reading.
+    private(set) var bytesRead: UInt64 = 0
 
     mutating func read(_ file: FileHandle, through end: UInt64, line: (Data) -> Void) throws {
         try file.seek(toOffset: offset)
         while offset < end {
             let size = Int(min(end - offset, 128 * 1024))
             guard let chunk = try file.read(upToCount: size), !chunk.isEmpty else { break }
+            bytesRead += UInt64(chunk.count)
             offset += UInt64(chunk.count)
             var start = chunk.startIndex
             chunk.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
@@ -53,6 +56,9 @@ public struct RolloutReader {
     private var stamp: FileStamp?
     private var cursor = LineCursor()
     public var offset: UInt64 { cursor.offset }
+    /// Cumulative bytes read from rollout files by this reader, cold-start scans included.
+    /// Survives the internal reset on file replacement; read-only metering.
+    public private(set) var bytesRead: UInt64 = 0
     public init() {}
 
     public mutating func update(from url: URL, expectedID: String? = nil, allowColdStart: Bool = true) throws {
@@ -62,19 +68,24 @@ public struct RolloutReader {
         let end = try file.seekToEnd()
         if stamp != current || end < offset || state == nil {
             guard allowColdStart else { return }
+            let total = bytesRead
             self = RolloutReader()
-            guard let line = try Self.readLine(file, from: 0, through: end) else { return }
+            bytesRead = total
+            guard let line = try Self.readLine(file, from: 0, through: end, meter: &bytesRead) else { return }
             let header = try JSONDecoder().decode(MetadataLine.self, from: line)
             guard header.type == "session_meta" else { return }
             state = ThreadState(meta: header.payload)
             guard expectedID == nil || expectedID == header.payload.id else { return }
             if header.payload.isIncluded {
-                cursor.offset = try Self.replayOffset(file, from: UInt64(line.count + 1), through: end)
+                let replay = try Self.replayOffset(file, from: UInt64(line.count + 1), through: end, meter: &bytesRead)
+                cursor.offset = replay
             }
             stamp = current
         }
         guard let meta = state?.meta, meta.isIncluded, expectedID == nil || expectedID == meta.id else { return }
         let decoder = JSONDecoder()
+        let before = cursor.bytesRead
+        defer { bytesRead += cursor.bytesRead - before }
         try cursor.read(file, through: end) { data in
             if let record = try? decoder.decode(RolloutRecord.self, from: data) {
                 state?.consume(record, modifiedAt: current.modifiedAt)
@@ -82,14 +93,15 @@ public struct RolloutReader {
         }
     }
 
-    private static func replayOffset(_ file: FileHandle, from first: UInt64, through end: UInt64) throws -> UInt64 {
-        guard let lastLF = try lastOffset(of: newline, in: file, from: first, before: end) else { return first }
+    private static func replayOffset(_ file: FileHandle, from first: UInt64, through end: UInt64,
+                                     meter: inout UInt64) throws -> UInt64 {
+        guard let lastLF = try lastOffset(of: newline, in: file, from: first, before: end, meter: &meter) else { return first }
         var before = lastLF
         let decoder = JSONDecoder()
-        while let hit = try lastOffset(of: startMarker, in: file, from: first, before: before) {
-            let previousLF = try lastOffset(of: newline, in: file, from: first, before: hit)
+        while let hit = try lastOffset(of: startMarker, in: file, from: first, before: before, meter: &meter) {
+            let previousLF = try lastOffset(of: newline, in: file, from: first, before: hit, meter: &meter)
             let lineStart = previousLF.map { $0 + 1 } ?? first
-            if let line = try readLine(file, from: lineStart, through: lastLF + 1),
+            if let line = try readLine(file, from: lineStart, through: lastLF + 1, meter: &meter),
                case .start = try? decoder.decode(RolloutEvent.self, from: line) { return lineStart }
             before = lineStart
         }
@@ -98,13 +110,15 @@ public struct RolloutReader {
     }
 
     static func lastOffset(of needle: Data, in file: FileHandle, from first: UInt64,
-                                   before limit: UInt64) throws -> UInt64? {
+                           before limit: UInt64, meter: inout UInt64) throws -> UInt64? {
         var end = limit
         while end - first >= UInt64(needle.count) {
             let size = min(end - first, 1024 * 1024)
             let start = end - size
             try file.seek(toOffset: start)
-            guard let block = try file.read(upToCount: Int(size)), block.count == Int(size) else {
+            let read = try file.read(upToCount: Int(size))
+            meter += UInt64(read?.count ?? 0)
+            guard let block = read, block.count == Int(size) else {
                 throw POSIXError(.EIO)
             }
             if let hit = block.range(of: needle, options: .backwards) {
@@ -116,12 +130,14 @@ public struct RolloutReader {
         return nil
     }
 
-    static func readLine(_ file: FileHandle, from start: UInt64, through end: UInt64) throws -> Data? {
+    static func readLine(_ file: FileHandle, from start: UInt64, through end: UInt64,
+                         meter: inout UInt64) throws -> Data? {
         try file.seek(toOffset: start)
         var line = Data()
         while UInt64(line.count) < end - start {
             let count = Int(min(32 * 1024, end - start - UInt64(line.count)))
             guard let block = try file.read(upToCount: count), !block.isEmpty else { break }
+            meter += UInt64(block.count)
             if let lf = block.firstIndex(of: 10) {
                 line.append(block[..<lf])
                 return line
@@ -136,6 +152,8 @@ public struct ThreadNames {
     public private(set) var titles = [String: String]()
     private var cursor = LineCursor()
     private var stamp: FileStamp?
+    /// Cumulative bytes read from the index by this instance, kept across resets; read-only metering.
+    public private(set) var bytesRead: UInt64 = 0
     public init() {}
 
     public mutating func update(from url: URL) throws {
@@ -143,9 +161,16 @@ public struct ThreadNames {
         defer { try? file.close() }
         let current = try FileStamp(file)
         let end = try file.seekToEnd()
-        if stamp != current || end < cursor.offset { self = ThreadNames(); stamp = current }
+        if stamp != current || end < cursor.offset {
+            let total = bytesRead
+            self = ThreadNames()
+            bytesRead = total
+            stamp = current
+        }
         struct Name: Decodable { let id: String; let thread_name: String }
         let decoder = JSONDecoder()
+        let before = cursor.bytesRead
+        defer { bytesRead += cursor.bytesRead - before }
         try cursor.read(file, through: end) { data in
             guard let entry = try? decoder.decode(Name.self, from: data) else { return }
             titles[entry.id] = entry.thread_name.trimmingCharacters(in: .whitespacesAndNewlines).nonempty
diff --git a/Sources/taskpulse-check/PerfChecks.swift b/Sources/taskpulse-check/PerfChecks.swift
new file mode 100644
index 0000000..b64c5d0
--- /dev/null
+++ b/Sources/taskpulse-check/PerfChecks.swift
@@ -0,0 +1,58 @@
+import Foundation
+import TaskPulseCore
+
+// Read-volume guards: an unchanged file costs zero bytes, an append costs exactly the appended bytes.
+// All files are synthetic and live under the scratch directory inside .build.
+func checkPerf(_ scratch: URL) throws {
+    let fm = FileManager.default
+    let root = scratch.appendingPathComponent("perf")
+    let codexHome = root.appendingPathComponent("codex")
+    let claudeHome = root.appendingPathComponent("claude")
+    let sessions = codexHome.appendingPathComponent("sessions")
+    let projects = claudeHome.appendingPathComponent("projects/perf")
+    try fm.createDirectory(at: sessions, withIntermediateDirectories: true)
+    try fm.createDirectory(at: projects, withIntermediateDirectories: true)
+    // Point both homes at the scratch tree so nothing here can reach real sessions.
+    setenv("TASKPULSE_CODEX_HOME", codexHome.path, 1)
+    setenv("TASKPULSE_CLAUDE_HOME", claudeHome.path, 1)
+
+    // Codex rollout.
+    let rollout = sessions.appendingPathComponent("rollout-perf.jsonl")
+    try fm.copyItem(at: fixtures.appendingPathComponent("exec.jsonl"), to: rollout)
+    var reader = RolloutReader()
+    try reader.update(from: rollout)
+    var mark = reader.bytesRead
+    try reader.update(from: rollout)
+    check("Codex rollout 无变化时一轮读取 0 字节", mark > 0 && reader.bytesRead - mark == 0)
+    let event = Data(#"{"type":"event_msg","payload":{"type":"agent_message","phase":"commentary","message":"整理花期"}}"#.utf8) + [10]
+    try append(event, to: rollout)
+    mark = reader.bytesRead
+    try reader.update(from: rollout)
+    check("Codex rollout 追加 N 字节后一轮读取恰为 N 字节", reader.bytesRead - mark == UInt64(event.count))
+
+    // Claude transcript.
+    let transcript = projects.appendingPathComponent("c1aude00-0000-4000-8000-0000000000ff.jsonl")
+    let prompt = Data(#"{"type":"user","timestamp":"2026-11-25T00:00:00.000Z","isSidechain":false,"message":{"role":"user","content":"核对花期"},"turnPosition":{"promptIndex":1,"turnIndex":1}}"#.utf8) + [10]
+    try prompt.write(to: transcript)
+    var claude = ClaudeTranscriptReader()
+    try claude.update(from: transcript)
+    mark = claude.bytesRead
+    try claude.update(from: transcript)
+    check("Claude 会话记录无变化时读取 0 字节", mark > 0 && claude.bytesRead - mark == 0)
+    let reply = Data(#"{"type":"assistant","timestamp":"2026-11-25T00:00:01.000Z","isSidechain":false,"message":{"role":"assistant","content":[{"type":"text","text":"好的"}]}}"#.utf8) + [10]
+    try append(reply, to: transcript)
+    mark = claude.bytesRead
+    try claude.update(from: transcript)
+    check("Claude 会话记录追加 N 字节后读取恰为 N 字节", claude.bytesRead - mark == UInt64(reply.count))
+
+    // Thread names index.
+    let index = codexHome.appendingPathComponent("session_index.jsonl")
+    try fm.copyItem(at: fixtures.appendingPathComponent("session_index.jsonl"), to: index)
+    let size = try fm.attributesOfItem(atPath: index.path)[.size] as? UInt64
+    var names = ThreadNames()
+    try names.update(from: index)
+    check("thread names 首次读取恰为文件大小", names.bytesRead == size)
+    mark = names.bytesRead
+    try names.update(from: index)
+    check("thread names 无变化时读取 0 字节", names.bytesRead - mark == 0)
+}
diff --git a/Sources/taskpulse-check/main.swift b/Sources/taskpulse-check/main.swift
index db6f8fd..bd68963 100644
--- a/Sources/taskpulse-check/main.swift
+++ b/Sources/taskpulse-check/main.swift
@@ -288,6 +288,7 @@ do {
     try checkServer()
     if CommandLine.arguments.contains("--bonjour") { try MainActor.assumeIsolated { try checkBonjour() } }
     try checkReadme()
+    try checkPerf(scratch)
 } catch { print("FAIL 读取合成夹具（\(error)）"); failed += 1 }
 print("合计 \(passed) PASS，\(failed) FAIL")
 exit(failed == 0 ? 0 : 1)
diff --git a/docs/todo/001_codex_menu_bar/design.md b/docs/todo/001_codex_menu_bar/design.md
index d1f27cb..4cdb7af 100644
--- a/docs/todo/001_codex_menu_bar/design.md
+++ b/docs/todo/001_codex_menu_bar/design.md
@@ -156,3 +156,4 @@
 - 2026-11-22　负责人反馈：「有的时候会这样」，截图中窗口比内容高，内容被顶到上方，只露出底栏，下面是空白。指挥会话判断原因：窗口高度在 `layout()` 过程中被修改，AppKit 不保证按新尺寸再排一次版，画面停在旧排版上；另外弹出时内容还没渲染就先测量了。修复（`GlassPanel`/`AppDelegate`）：内容固定按自身理想高度测量（`fixedSize`），上报值不会回显窗口高度；每次改完窗口尺寸都强制重新排版，在排版过程中就推迟到这一轮结束后再做；每次快照刷新时自愈核对窗口、宿主视图和内容三者的高度；弹出时先打开内容，下一轮运行循环再测量和定位。实测：连续开关 5 次，上沿均为 y=39，高度 390–394，跟随内容变化，`make check` 249 项通过。
 - 2026-11-25　「N 分钟无新记录」和异常中断区的「N 分钟前」满 60 分钟后改写为「X 小时 Y 分钟」（Y 为 0 时只写「X 小时」），统一由 Core 的 `durationText(minutes:)` 生成，详见 004 进展同日条目。
 - 2026-11-25　README 补齐已上线的用户可见行为：Codex 与 Claude Code 分开的计数口径（桌面端接手的残留轮次目前仍计入数字，面板标出原因）、等你确认与 2/30 分钟无新记录提示、读不到审批或记录时的文案、孤岛原因及查看方法、中断与结束的条件和安全规则、手机配对/重置/关闭局域网、操作日志位置；新增 `ReadmeChecks.swift` 9 项检查；make check 266 项通过。
+- 2026-11-25　Core 读取器加只读的累计读取字节计数 `bytesRead`：`LineCursor`、`RolloutReader`、`ThreadNames`、`ClaudeTranscriptReader` 覆盖全部 `FileHandle.read`（含冷启动回扫、`readLine` 和标题回找），内部重置时保留累计值，读取逻辑与偏移不变；新增 `PerfChecks.swift` 6 项检查（rollout、Claude 会话记录无变化读 0 字节、追加 N 字节读恰好 N 字节，thread names 首读等于文件大小、无变化读 0 字节）；make check 预计 272 项通过（266 加 6，本单工作环境无法执行命令，未实际运行，待复跑确认）。

```

## 执行机独立验证

["make", "check"] · 退出码 0

```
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
PASS Codex rollout 无变化时一轮读取 0 字节
PASS Codex rollout 追加 N 字节后一轮读取恰为 N 字节
PASS Claude 会话记录无变化时读取 0 字节
PASS Claude 会话记录追加 N 字节后读取恰为 N 字节
PASS thread names 首次读取恰为文件大小
PASS thread names 无变化时读取 0 字节
合计 272 PASS，0 FAIL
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
[3/25] Emitting module TaskPulseCore
[4/25] Compiling TaskPulseCore LockOwner.swift
[5/25] Compiling TaskPulseCore ThreadState.swift
[6/25] Compiling TaskPulseKit Feed.swift
[7/25] Compiling TaskPulseCore Snapshot.swift
[8/25] Compiling TaskPulseKit Pairing.swift
[9/25] Compiling TaskPulseKit Protocol.swift
[10/25] Compiling TaskPulseKit Display.swift
[11/25] Compiling TaskPulseKit Client.swift
[12/25] Emitting module TaskPulseKit
[13/25] Compiling TaskPulseKit Discovery.swift
[14/25] Compiling TaskPulseCore ToolCall.swift
[15/25] Compiling TaskPulseCore RolloutEvent.swift
[16/25] Compiling TaskPulseCore TaskSummary.swift
[17/25] Compiling TaskPulseCore TaskManagement.swift
[18/25] Compiling TaskPulseCore JSONLines.swift
[19/25] Compiling TaskPulseCore ClaudeSession.swift
[20/30] Compiling TaskPulseLAN PairingAuthority.swift
[21/30] Compiling TaskPulseLAN LocalNetwork.swift
[22/30] Compiling TaskPulseLAN HTTP.swift
[23/30] Emitting module TaskPulseLAN
[24/30] Compiling TaskPulseLAN LANServer.swift
[25/55] Compiling taskpulse_check ReadmeChecks.swift
[26/55] Compiling TaskPulse PulseStrip.swift
[27/56] Emitting module TaskPulse
[28/56] Compiling TaskPulse ClaudeCollector.swift
[29/56] Compiling TaskPulse Collector.swift
[30/56] Compiling TaskPulse Theme.swift
[31/56] Compiling TaskPulse PanelInteraction.swift
[32/56] Compiling TaskPulse PanelPreview.swift
[33/56] Compiling TaskPulse DaemonClient.swift
[34/56] Compiling TaskPulse LANService.swift
[35/56] Compiling taskpulse_check ReviewChecks.swift
[36/56] Compiling taskpulse_check ManagementChecks.swift
[37/56] Compiling taskpulse_check PerfChecks.swift
[38/56] Compiling taskpulse_check LANChecks.swift
[39/56] Compiling taskpulse_check ClaudeChecks.swift
[40/56] Emitting module taskpulse_check
[41/56] Compiling taskpulse_check main.swift
[42/55] Compiling TaskPulse Launcher.swift
[43/55] Compiling TaskPulse LockScanner.swift
[44/55] Compiling TaskPulse PanelView.swift
[45/55] Compiling TaskPulse RolloutCatalog.swift
[46/55] Compiling TaskPulse PairingFooter.swift
[47/55] Compiling TaskPulse PanelActions.swift
[48/55] Compiling TaskPulse TaskControl.swift
[49/55] Compiling TaskPulse TaskPulseApp.swift
[49/55] Linking taskpulse-check
[50/55] Applying taskpulse-check
[52/55] Compiling TaskPulse TaskRowView.swift
[52/54] Linking TaskPulse
[53/54] Applying TaskPulse
Build complete! (6.05s)
swift build --package-path Apple/TaskPulseKit -Xswiftc -warnings-as-errors
[0/1] Planning build
Building for debugging...
[0/4] Write swift-version--1AB21518FC5DEDBE.txt
[2/11] Compiling TaskPulseKit Protocol.swift
[3/11] Compiling TaskPulseKit Pairing.swift
[4/11] Compiling TaskPulseKit Feed.swift
[5/11] Compiling TaskPulseKit Display.swift
[6/11] Emitting module TaskPulseKit
[7/11] Compiling TaskPulseKit Client.swift
[8/11] Compiling TaskPulseKit Discovery.swift
[9/13] Emitting module taskpulsekit_check
[10/13] Compiling taskpulsekit_check main.swift
[10/12] Linking taskpulsekit-check
[11/12] Applying taskpulsekit-check
Build complete! (1.30s)
```
