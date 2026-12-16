import Darwin
import Foundation

package struct ConsoleLine: Identifiable, Equatable {
    package enum Kind: String, CaseIterable, Hashable { case input, reply, command, output, notice }
    package let id: Int
    package let kind: Kind
    package let text: String

    package init(id: Int, kind: Kind, text: String) {
        self.id = id
        self.kind = kind
        self.text = text
    }
}

/// Pure in-memory filter for read-only session console lines.
package struct ConsoleFilter: Equatable {
    package var kinds: Set<ConsoleLine.Kind> = []
    package var query: String = ""

    package var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    package var isActive: Bool { !kinds.isEmpty || !trimmedQuery.isEmpty }

    package init(kinds: Set<ConsoleLine.Kind> = [], query: String = "") {
        self.kinds = kinds
        self.query = query
    }

    package mutating func toggle(_ kind: ConsoleLine.Kind) {
        if kinds.contains(kind) {
            kinds.remove(kind)
        } else {
            kinds.insert(kind)
            if kinds.count == ConsoleLine.Kind.allCases.count {
                kinds.removeAll()
            }
        }
    }

    package mutating func clear() {
        kinds.removeAll()
        query = ""
    }

    package func matches(_ line: ConsoleLine) -> Bool {
        if !kinds.isEmpty, !kinds.contains(line.kind) { return false }
        let needle = trimmedQuery
        if !needle.isEmpty, !line.text.localizedCaseInsensitiveContains(needle) { return false }
        return true
    }

    package func apply(to lines: [ConsoleLine]) -> [ConsoleLine] {
        isActive ? lines.filter(matches) : lines
    }
}

/// One selected session. A cold read, an append burst and the displayed history are all bounded.
package struct SessionConsoleTail {
    private static let window = 192 * 1024
    private var stamp: FileStamp?
    private var offset: UInt64 = 0
    private var pending = Data()
    private var skipFragment = false
    private var serial = 0
    private var lastCodexOrigin = ""
    package private(set) var lines: [ConsoleLine] = []
    package private(set) var bytesRead: UInt64 = 0
    package init() {}

    package mutating func update(_ url: URL, agent: AgentKind,
                                 read: (FileHandle, Int) throws -> Data? = { try $0.read(upToCount: $1) }) throws {
        guard url.isFileURL, url.pathExtension == "jsonl" else { throw POSIXError(.EINVAL) }
        let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw POSIXError(.EINVAL) }
        let current = FileStamp(info)
        let end = current.length
        let reset = agent == .agy
            ? !current.matchesVersion(stamp)
            : current.needsReplay(after: stamp, consumed: offset)
        guard reset || end > offset else { return }
        let startOffset = reset ? 0 : offset
        let clipped = end - startOffset > Self.window
        let readFrom = clipped ? end - UInt64(Self.window) : startOffset
        try file.seek(toOffset: readFrom)
        let count = Int(end - readFrom)
        let block = try read(file, count) ?? Data()
        bytesRead += UInt64(block.count)
        if agent == .agy {
            // The write may have sent its last event already. Keep the previous view and request a retry.
            guard block.count == count, try FileStamp(file).matchesVersion(current) else { throw POSIXError(.EAGAIN) }
        }
        if reset {
            pending.removeAll(); lines.removeAll(); skipFragment = false; lastCodexOrigin = ""
        }
        stamp = current
        offset = readFrom + UInt64(block.count)
        if clipped {
            pending.removeAll()
            skipFragment = true
            add(.notice, "已略过较早内容，显示最近记录")
        }
        var start = block.startIndex
        while let lf = block[start...].firstIndex(of: 10) {
            if !skipFragment && pending.count + lf - start <= Self.window {
                pending.append(block[start..<lf])
                if let event = try? JSONSerialization.jsonObject(with: pending) as? [String: Any] {
                    consume(event, agent)
                }
            }
            pending.removeAll(keepingCapacity: false)
            skipFragment = false
            start = lf + 1
        }
        if !skipFragment {
            if pending.count + block.count - start <= Self.window { pending.append(block[start...]) }
            else { pending.removeAll(); skipFragment = true }
        }
    }

    private mutating func add(_ kind: ConsoleLine.Kind, _ value: String, origin: String = "") {
        // Render text verbatim; control sequences are never interpreted by a shell or terminal emulator.
        let clipped = value.prefix(4096)
        var visible = String(clipped)
        if visible.contains("\u{1b}") {
            visible = visible.replacingOccurrences(of: #"\x1B(?:\[[0-?]*[ -/]*[@-~]|\][^\x07\x1B]*(?:\x07|\x1B\\))"#,
                                                   with: "", options: .regularExpression)
        }
        let text = String(visible.unicodeScalars.filter { $0.value >= 32 || $0 == "\n" || $0 == "\t" })
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if !origin.isEmpty, !lastCodexOrigin.isEmpty, origin != lastCodexOrigin,
           lines.last?.kind == kind, lines.last?.text == text { lastCodexOrigin = origin; return }
        lastCodexOrigin = origin
        serial += 1
        lines.append(ConsoleLine(id: serial, kind: kind, text: text + (clipped.endIndex < value.endIndex ? " …" : "")))
        if lines.count > 100 { lines.removeFirst(lines.count - 100) }
    }

    private func content(_ value: Any?) -> String {
        if let text = value as? String { return text }
        if let parts = value as? [[String: Any]] { return parts.compactMap { $0["text"] as? String }.joined(separator: "\n") }
        return ""
    }

    private mutating func tool(_ name: Any?, _ arguments: Any?) {
        guard let name = name as? String else { return }
        var args = arguments as? [String: Any]
        if let raw = arguments as? String, let data = raw.data(using: .utf8) {
            args = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        }
        let detail = ["cmd", "command", "file_path", "path"].compactMap { args?[$0] as? String }.first
        add(.command, detail.map { "\(name)  \($0)" } ?? name)
    }

    private mutating func consume(_ event: [String: Any], _ agent: AgentKind) {
        let type = event["type"] as? String ?? ""
        switch agent {
        case .codex:
            guard let p = event["payload"] as? [String: Any], let tag = p["type"] as? String else { return }
            switch (type, tag) {
            case ("event_msg", "user_message"): add(.input, content(p["message"]), origin: type)
            case ("event_msg", "agent_message"): add(.reply, content(p["message"]), origin: type)
            case ("response_item", "message"):
                let role = p["role"] as? String
                if role == "user" || role == "assistant" { add(role == "user" ? .input : .reply, content(p["content"]), origin: type) }
            case ("response_item", "function_call"), ("response_item", "custom_tool_call"): tool(p["name"], p["arguments"] ?? p["input"])
            case ("response_item", "function_call_output"), ("response_item", "custom_tool_call_output"): add(.output, content(p["output"]))
            case ("event_msg", "exec_command_output_delta"): add(.output, content(p["delta"]))
            default: break
            }
        case .claude:
            guard event["isMeta"] as? Bool != true, (type == "user" || type == "assistant"), let msg = event["message"] as? [String: Any] else { return }
            if let parts = msg["content"] as? [[String: Any]] {
                for part in parts {
                    switch part["type"] as? String {
                    case "text": add(type == "user" ? .input : .reply, content(part["text"]))
                    case "tool_use": tool(part["name"], part["input"])
                    case "tool_result": add(.output, content(part["content"]))
                    default: break
                    }
                }
            } else { add(type == "user" ? .input : .reply, content(msg["content"])) }
        case .agy:
            let step = AGYTranscriptEvent(fields: event)
            switch step.type {
            case "USER_INPUT": add(.input, step.content)
            case "PLANNER_RESPONSE":
                add(.reply, step.content)
                for tool in step.tools {
                    guard let name = tool["name"] as? String else { continue }
                    let args = tool["args"] as? [String: Any] ?? [:]
                    add(.command, AGYTranscriptEvent.toolDetail(args).map { "\(name)  \($0)" } ?? name)
                }
            case "SYSTEM_MESSAGE": break
            default:
                if step.status == "ERROR" { add(.notice, step.error) }
                else { add(.output, step.content) }
            }
        }
    }
}
