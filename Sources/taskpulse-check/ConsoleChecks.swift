import Foundation
import TaskPulseCore

func checkSessionConsole(_ scratch: URL) throws {
    let file = scratch.appendingPathComponent("console.jsonl")
    func line(_ event: [String: Any]) throws -> Data { try JSONSerialization.data(withJSONObject: event) + [10] }
    let prompt = try line(["type": "event_msg", "payload": ["type": "user_message", "message": "检查构建"]])
    let result = try line(["type": "response_item", "payload": ["type": "function_call_output", "output": "\u{1b}[32mfirst\u{1b}[0m\nsecond"]])
    try (prompt + result.dropLast(3)).write(to: file)
    var reader = SessionConsoleTail()
    try reader.update(file, agent: .codex)
    check("只读终端暂存半条记录", reader.lines.map(\.text) == ["检查构建"])
    let before = reader.bytesRead
    try reader.update(file, agent: .codex)
    check("文件未增长时终端不读取内容", reader.bytesRead == before)
    try append(Data(result.suffix(3)), to: file)
    try reader.update(file, agent: .codex)
    check("增量终端只读取补齐的三个字节并保留输出换行", reader.bytesRead == before + 3 && reader.lines.last?.text == "first\nsecond")
    try line(["type": "assistant", "message": ["content": [["type": "thinking", "thinking": "hidden"], ["type": "text", "text": "完成"]]]])
        .write(to: file, options: .atomic)
    try reader.update(file, agent: .claude)
    check("会话文件替换后清除旧内容，只展示可见回复", reader.lines.map(\.text) == ["完成"])
    let agyPrompt = try line(["type": "USER_INPUT", "content": "<USER_REQUEST>\n核对项目\n</USER_REQUEST>\n<ADDITIONAL_METADATA>\n内部设置\n</ADDITIONAL_METADATA>"])
    let agyTool = try line(["type": "PLANNER_RESPONSE", "thinking": "hidden", "content": "开始检查",
                           "tool_calls": [["name": "run_command", "args": ["CommandLine": "make check"]]]])
    try (agyPrompt + agyTool).write(to: file, options: .atomic)
    try reader.update(file, agent: .agy)
    check("AGI CLI 终端显示输入、回复和工具", reader.lines.map(\.text) == ["核对项目", "开始检查", "run_command  make check"])
    let agyResult = try line(["type": "GENERIC", "status": "DONE",
                              "content": "Created At: 2026-11-27T10:00:00Z\nCompleted At: 2026-11-27T10:00:01Z\n测试通过"])
    let agyRewrite = try line(["type": "PLANNER_RESPONSE", "content": "开始重新检查这项任务", "thinking": "hidden"])
    let rewritten = agyPrompt + agyRewrite + agyResult
    let handle = try FileHandle(forWritingTo: file)
    try handle.write(contentsOf: rewritten)
    try handle.truncate(atOffset: UInt64(rewritten.count))
    try handle.close()
    try reader.update(file, agent: .agy)
    check("AGI CLI 重写同一条记录时刷新原对话", reader.lines.map(\.text) == ["核对项目", "开始重新检查这项任务", "测试通过"])
    let stable = reader.lines
    try agyPrompt.write(to: file, options: .atomic)
    for shortRead in [true, false] {
        var retry = false
        do {
            try reader.update(file, agent: .agy) { handle, count in
                let bytes = try handle.read(upToCount: shortRead ? count - 1 : count)
                if !shortRead {
                    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1)],
                                                         ofItemAtPath: file.path)
                }
                return bytes
            }
        } catch let error as POSIXError where error.code == .EAGAIN { retry = true }
        check("AGY 终端\(shortRead ? "短读" : "读取中版本变化")时保留完整内容并要求重试", retry && reader.lines == stable)
    }
    try reader.update(file, agent: .agy)
    check("AGY 终端重试无需新写入即可恢复", reader.lines.map(\.text) == ["核对项目"])
    var large = Data(repeating: 65, count: 300_000)
    large.append(10)
    for _ in 0..<130 { large += prompt }
    try large.write(to: file, options: .atomic)
    var cold = SessionConsoleTail()
    try cold.update(file, agent: .codex)
    check("长记录打开时限制读取和展示历史", cold.bytesRead <= 192 * 1024 && cold.lines.count == 100)

    try checkConsoleFilter(scratch)
}

private func checkConsoleFilter(_ scratch: URL) throws {
    let sample: [ConsoleLine] = [
        ConsoleLine(id: 1, kind: .input, text: "检查构建与测试状态"),
        ConsoleLine(id: 2, kind: .reply, text: "开始执行 SwiftUI 视图与核心模块检查"),
        ConsoleLine(id: 3, kind: .command, text: "run_command  make check"),
        ConsoleLine(id: 4, kind: .output, text: "PASS ConsoleFilter check finished"),
        ConsoleLine(id: 5, kind: .notice, text: "已略过较早内容，显示最近记录"),
        ConsoleLine(id: 6, kind: .output, text: "构建完成：0 警告"),
    ]

    check("ConsoleLine.Kind 枚举顺序固定且支持 Set 去重",
          ConsoleLine.Kind.allCases == [.input, .reply, .command, .output, .notice]
          && Set(ConsoleLine.Kind.allCases).count == 5)

    let empty = ConsoleFilter()
    check("默认筛选未激活并原样直通全部记录",
          !empty.isActive && empty.kinds.isEmpty && empty.trimmedQuery.isEmpty && empty.apply(to: sample) == sample)

    var single = ConsoleFilter()
    single.toggle(.command)
    check("单类型筛选只保留选中类型并可再次切换取消",
          single.isActive && single.apply(to: sample).map(\.id) == [3] && {
              var toggledBack = single
              toggledBack.toggle(.command)
              return !toggledBack.isActive && toggledBack.kinds.isEmpty && toggledBack.apply(to: sample) == sample
          }())

    var multi = ConsoleFilter()
    multi.toggle(.input)
    multi.toggle(.output)
    check("多类型筛选保留并集且维持原顺序",
          multi.isActive && multi.apply(to: sample).map(\.id) == [1, 4, 6])

    var allSelected = ConsoleFilter()
    for kind in ConsoleLine.Kind.allCases { allSelected.toggle(kind) }
    check("全选五种类型自动归为空集等价全部",
          allSelected.kinds.isEmpty && !allSelected.isActive && allSelected.apply(to: sample) == sample)

    let caseInsensitive = ConsoleFilter(query: "MAKE")
    check("英文关键字大小写不敏感匹配",
          caseInsensitive.isActive && caseInsensitive.apply(to: sample).map(\.id) == [3]
          && ConsoleFilter(query: "swiftui").apply(to: sample).map(\.id) == [2])

    let whitespaceOnly = ConsoleFilter(query: "  \t\n  ")
    let paddedQuery = ConsoleFilter(query: "  \n check \t ")
    check("关键字裁剪前后空白，纯空白视为未激活",
          !whitespaceOnly.isActive && whitespaceOnly.trimmedQuery.isEmpty && whitespaceOnly.apply(to: sample) == sample
          && paddedQuery.isActive && paddedQuery.trimmedQuery == "check" && paddedQuery.apply(to: sample).map(\.id) == [3, 4])

    let chineseQuery = ConsoleFilter(query: "构建")
    check("中文关键字准确匹配输入与输出行",
          chineseQuery.isActive && chineseQuery.apply(to: sample).map(\.id) == [1, 6])

    let noMatch = ConsoleFilter(query: "nonexistent-keyword-xyz")
    check("无匹配关键字返回空数组且保持激活状态",
          noMatch.isActive && noMatch.apply(to: sample).isEmpty)

    let combined = ConsoleFilter(kinds: [.command, .output], query: "CHECK")
    check("类型与关键字组合筛选同时满足两项条件",
          combined.isActive && combined.apply(to: sample).map(\.id) == [3, 4]
          && combined.matches(sample[2]) && !combined.matches(sample[0]) && !combined.matches(sample[5]))

    var resettable = ConsoleFilter(kinds: [.reply, .notice], query: "视图")
    resettable.clear()
    check("clear() 同时清空类型集合与关键字并恢复全部记录",
          resettable == ConsoleFilter() && !resettable.isActive && resettable.apply(to: sample) == sample)

    let file = scratch.appendingPathComponent("console-filter-io.jsonl")
    func encode(_ event: [String: Any]) throws -> Data { try JSONSerialization.data(withJSONObject: event) + [10] }
    let e1 = try encode(["type": "event_msg", "payload": ["type": "user_message", "message": "检查构建状态"]])
    let e2 = try encode(["type": "response_item", "payload": ["type": "function_call", "name": "run_command", "arguments": "{\"cmd\":\"make check\"}"]])
    let e3 = try encode(["type": "response_item", "payload": ["type": "function_call_output", "output": "PASS 全部检查通过"]])
    try (e1 + e2 + e3).write(to: file)
    var tail = SessionConsoleTail()
    try tail.update(file, agent: .codex)
    let bytesBeforeFilter = tail.bytesRead
    let snapshotLines = tail.lines
    var liveFilter = ConsoleFilter()
    liveFilter.toggle(.command)
    let cmdOnly = liveFilter.apply(to: tail.lines)
    liveFilter.query = "PASS"
    let cmdAndPass = liveFilter.apply(to: tail.lines)
    liveFilter.kinds = [.output]
    let outAndPass = liveFilter.apply(to: tail.lines)
    liveFilter.clear()
    let restored = liveFilter.apply(to: tail.lines)
    check("配合 SessionConsoleTail 筛选过程零额外磁盘读取（bytesRead 增量为 0）",
          bytesBeforeFilter > 0 && tail.bytesRead == bytesBeforeFilter && tail.lines == snapshotLines
          && cmdOnly.map(\.kind) == [.command] && cmdAndPass.isEmpty
          && outAndPass.map(\.kind) == [.output] && restored == snapshotLines)
}
