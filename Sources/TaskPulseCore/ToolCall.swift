import Foundation

struct ToolCall {
    let id: String
    let waitsForInput: Bool
    let command: String?
    let isTestCommand: Bool
    let label: String
    /// Kind and unclipped text of the step this call adds to the turn's step buffer.
    let stepKind: StepKind
    let stepText: String
    /// Structured question parsed when this call asks the user for input.
    let pendingQuestion: PendingQuestion?

    // Skip literals and comments when looking for nested tool invocations.
    private static let nestedCalls = try! NSRegularExpression(pattern:
        #"'(?:\\.|[^'\\])*'|"(?:\\.|[^"\\])*"|\x60(?:\\.|[^\x60\\])*\x60|//[^\n]*|/\*[\s\S]*?\*/|\btools\s*\.\s*([A-Za-z_]\w*)\s*\("#)
    private static let commandField = try! NSRegularExpression(pattern:
        #"(?:\bcmd\b|"cmd"|'cmd')\s*:\s*(?:"((?:\\.|[^"\\])*)"|'((?:\\.|[^'\\])*)'|\x60((?:\\.|[^\x60\\])*)\x60)"#)
    private static let testKeywords = ["test", "pytest", "make check", "swift test", "npm test",
                                       "pnpm test", "go test", "cargo test", "xcodebuild test"]
    // Quoted text, escaped characters and here-strings may also contain two '<' characters.
    private static let shellTokens = try! NSRegularExpression(pattern:
        #"'[^']*'|"(?:\\[\s\S]|[^"\\])*"|\\[\s\S]|<<<|(<<)"#)

    private static func commandLine(_ command: String) -> String {
        let line = command.singleLineActivity
        guard line.contains("<<") else { return line }
        var end = line.endIndex
        shellTokens.enumerateMatches(in: line, range: NSRange(line.startIndex..., in: line)) { match, _, stop in
            if let match, let marker = Range(match.range(at: 1), in: line) {
                end = marker.upperBound
                stop.pointee = true
            }
        }
        return String(line[..<end])
    }

    private static func decodeCommandLiteral(_ literal: Substring) -> String {
        guard literal.contains("\\") else { return String(literal) }
        var result = ""
        var chars = literal.makeIterator()
        while let ch = chars.next() {
            guard ch == "\\", let escaped = chars.next() else { result.append(ch); continue }
            switch escaped {
            case "n": result.append("\n")
            case "r": result.append("\r")
            case "t": result.append("\t")
            case "\"", "'", "`", "\\": result.append(escaped)
            default: result.append("\\"); result.append(escaped)
            }
        }
        return result
    }

    init(id: String, name: String, input: String) {
        self.id = id
        let shortName = name.components(separatedBy: ".").last ?? name
        var names = [shortName]
        var extracted: String?
        if shortName == "exec" {
            let range = NSRange(input.startIndex..., in: input)
            Self.nestedCalls.enumerateMatches(in: input, range: range) { match, _, _ in
                if let match, let r = Range(match.range(at: 1), in: input) { names.append(String(input[r])) }
            }
            if let match = Self.commandField.firstMatch(in: input, range: range) {
                for group in 1..<match.numberOfRanges {
                    if let r = Range(match.range(at: group), in: input) {
                        extracted = Self.decodeCommandLiteral(input[r])
                        break
                    }
                }
            }
        } else if ["exec_command", "shell_command", "shell"].contains(shortName),
                  let args = try? JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: Any] {
            extracted = args["cmd"] as? String ?? args["command"] as? String
                ?? (args["command"] as? [String])?.joined(separator: " ")
        }
        let fullCommand = extracted.map(Self.commandLine)?.nonempty
        command = fullCommand?.shortened(to: 60)
        let lowercase = fullCommand?.lowercased() ?? ""
        isTestCommand = Self.testKeywords.contains(where: lowercase.contains)
        waitsForInput = names.contains("request_user_input")
            || names.contains("ask_project_owner")
            || names.contains("ask_question")
        pendingQuestion = PendingQuestion.parseCodexTool(id: id, name: shortName, input: input, askedAt: 0)
        if let fullCommand {
            stepKind = .command
            stepText = fullCommand
        } else if names.contains("apply_patch") {
            stepKind = .fileChange
            stepText = StepText.patchedFiles(input)
        } else {
            stepKind = .toolCall
            stepText = names.count > 1 ? names[1...].joined(separator: "、") : shortName
        }
        if names.contains(where: { $0.contains("imagegen") || $0 == "image_gen" }) { label = "正在生成图像" }
        else if names.contains("apply_patch") { label = "正在修改文件" }
        else if names.contains(where: { ["wait_agent", "wait_for_agent"].contains($0) }) { label = "正在等待子代理" }
        else if shortName == "wait" { label = input.contains("cell_id") ? "正在等待工具输出" : "正在等待子代理" }
        else if names.contains("spawn_agent") { label = "正在启动子代理" }
        else if names.contains("write_stdin") { label = "正在读取命令输出" }
        else if names.contains("request_user_input_async") { label = "正在发送提问" }
        else { label = "正在使用工具" }
    }
}

extension String {
    var nonempty: String? { isEmpty ? nil : self }
}
