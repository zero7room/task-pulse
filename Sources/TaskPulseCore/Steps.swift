import Foundation

/// The five kinds of step recorded for the current Codex turn.
public enum StepKind: String, CaseIterable, Encodable {
    case toolCall, command, fileChange, commentary, result
}

/// One step of the current turn. Text is a single line, already cut to `textLimit` characters.
/// Steps live in memory only; they are never written to disk or sent to paired devices.
/// They are encoded only into the local `--snapshot` JSON, as exactly `kind`, `at` and `text`.
public struct Step: Equatable, Encodable {
    enum CodingKeys: String, CodingKey { case kind, at, text }

    /// Maximum characters of `text`, the trailing "…" included.
    public static let textLimit = 80
    public let kind: StepKind
    public let at: TimeInterval
    public let text: String

    init(kind: StepKind, at: TimeInterval, text: String) {
        self.kind = kind
        self.at = at
        self.text = Self.clip(text)
    }

    static func clip(_ raw: String) -> String {
        // Look at a bounded prefix only, so a huge input never gets copied or scanned in full.
        let window = raw.prefix(textLimit * 4)
        let line = String(window).singleLineActivity
        guard line.count > textLimit || window.endIndex != raw.endIndex else { return line }
        return line.prefix(textLimit - 1) + "…"
    }
}

/// Fixed-capacity ring buffer of the most recent steps, oldest first.
public struct StepBuffer {
    public static let capacity = 12
    private var storage: [Step] = []
    private var head = 0

    public init() {}

    public var count: Int { storage.count }

    /// Steps in the order they happened.
    public var items: [Step] {
        storage.count < Self.capacity ? storage : Array(storage[head...]) + storage[..<head]
    }

    var last: Step? {
        guard !storage.isEmpty else { return nil }
        return storage.count < Self.capacity ? storage.last : storage[(head + Self.capacity - 1) % Self.capacity]
    }

    mutating func append(_ step: Step) {
        if storage.count < Self.capacity {
            storage.append(step)
        } else {
            storage[head] = step
            head = (head + 1) % Self.capacity
        }
    }
}

enum StepText {
    private static let patchFiles = try! NSRegularExpression(pattern:
        #"\*\*\* (?:Add|Update|Delete) File: ([^\n\\"']+)"#)

    /// Paths named in an apply_patch body, in order and without repeats.
    static func patchedFiles(_ input: String) -> String {
        var files = [String]()
        patchFiles.enumerateMatches(in: input, range: NSRange(input.startIndex..., in: input)) { match, _, stop in
            guard let match, let range = Range(match.range(at: 1), in: input) else { return }
            let path = input[range].trimmingCharacters(in: .whitespaces)
            if !path.isEmpty, !files.contains(path) { files.append(path) }
            // Enough paths to fill the text limit.
            if files.count >= 8 { stop.pointee = true }
        }
        return files.isEmpty ? "修改文件" : files.joined(separator: "、")
    }

    private static let exitPrefixes = ["Process exited with code ", "Exit code: ", "exit code: "]
    private static let metaPrefixes = ["Chunk ID:", "Wall time:", "Original token count:", "Output:", "Total output lines:"]

    /// A short summary of a tool output: the exit code when reported, then the first content line.
    /// Only a bounded prefix of the output is examined; the full output is never kept.
    static func resultSummary(_ output: String?) -> String {
        guard var output else { return "无输出" }
        var exit: String?
        // Older rollouts wrap the output as {"output": "...", "metadata": {"exit_code": N}}.
        if output.hasPrefix(#"{"output""#),
           let object = try? JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any],
           let inner = object["output"] as? String {
            output = inner
            if let code = (object["metadata"] as? [String: Any])?["exit_code"] as? Int { exit = String(code) }
        }
        let window = output.prefix(4096)
        var first: String?
        for raw in window.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if exit == nil, let prefix = exitPrefixes.first(where: { line.hasPrefix($0) }) {
                exit = String(line.dropFirst(prefix.count))
                continue
            }
            if metaPrefixes.contains(where: { line.hasPrefix($0) }) { continue }
            if first == nil { first = line }
            if exit != nil, first != nil { break }
        }
        switch (exit, first) {
        case let (code?, line?): return "退出码 \(code)：\(line)"
        case let (code?, nil): return "退出码 \(code)"
        case let (nil, line?): return line
        default: return "无输出"
        }
    }
}
