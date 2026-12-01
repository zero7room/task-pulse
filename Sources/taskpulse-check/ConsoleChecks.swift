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
    var large = Data(repeating: 65, count: 300_000)
    large.append(10)
    for _ in 0..<130 { large += prompt }
    try large.write(to: file, options: .atomic)
    var cold = SessionConsoleTail()
    try cold.update(file, agent: .codex)
    check("长记录打开时限制读取和展示历史", cold.bytesRead <= 192 * 1024 && cold.lines.count == 100)
}
