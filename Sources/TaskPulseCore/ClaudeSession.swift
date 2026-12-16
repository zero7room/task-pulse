import Foundation

// Claude Code session presence records and transcript parsing.

/// One `~/.claude/sessions/<pid>.json` presence record, written by every running Claude Code process
/// (interactive and `-p`). Deleted on normal exit, so a stale file means the process was killed.
public struct ClaudeSessionRecord: Decodable, Equatable {
    public let pid: Int32
    public let sessionId: String
    public let cwd: String
    /// Milliseconds since 1970.
    public let startedAt: Double
    /// `LC_ALL=C TZ=UTC ps -o lstart=` of the process, e.g. "Sun Nov 22 00:39:16 2026".
    public let procStart: String?
    /// interactive, bg, daemon, daemon-worker.
    public let kind: String?
    /// cli, sdk-cli (`claude -p`), sdk-ts, sdk-py, claude-desktop, claude-vscode, ...
    public let entrypoint: String?
    public let name: String?
    public let nameSource: String?
    /// busy, waiting, shell, idle.
    public let status: String?
    /// "permission prompt", "input needed", "dialog open", ... only while status is waiting.
    public let waitingFor: String?
    public let statusUpdatedAt: Double?
    public let spare: Bool?

    public init(pid: Int32, sessionId: String, cwd: String, startedAt: Double, procStart: String?,
                kind: String? = "interactive", entrypoint: String? = "cli", name: String? = nil,
                nameSource: String? = nil, status: String?, waitingFor: String? = nil,
                statusUpdatedAt: Double? = nil, spare: Bool? = nil) {
        self.pid = pid
        self.sessionId = sessionId
        self.cwd = cwd
        self.startedAt = startedAt
        self.procStart = procStart
        self.kind = kind
        self.entrypoint = entrypoint
        self.name = name
        self.nameSource = nameSource
        self.status = status
        self.waitingFor = waitingFor
        self.statusUpdatedAt = statusUpdatedAt
        self.spare = spare
    }

    public static func parse(_ data: Data) -> ClaudeSessionRecord? {
        try? JSONDecoder().decode(Self.self, from: data)
    }

    /// Spare pre-spawned workers and the background daemon itself are not tasks.
    var isTask: Bool { spare != true && (kind == nil || kind == "interactive" || kind == "bg") }

    /// Claude's own claim that work is in progress for this session.
    var claimsRunning: Bool { status == "busy" || status == "waiting" }

    /// Keep decoded presence records even when their clocks are damaged. A decode
    /// failure would make the file cache reuse the previous (possibly busy) state.
    fileprivate var sessionStart: TimeInterval? {
        if SessionTime.milliseconds.contains(startedAt) { return startedAt / 1000 }
        return procStart.flatMap(Self.parseProcStart)
    }

    /// True when `birth` (seconds since 1970, from the kernel) is the process this record was written by.
    /// Claude stores the start time at one-second resolution; a reused PID has a later birth time.
    public func isSameProcess(birth: TimeInterval) -> Bool {
        if let procStart {
            guard let recorded = Self.parseProcStart(procStart) else { return false }
            return abs(birth.rounded(.down) - recorded) < 1.5
        }
        // Without procStart the process must at least predate the record.
        return SessionTime.milliseconds.contains(startedAt) && birth <= startedAt / 1000 + 2
    }

    /// Parses `ps -o lstart` output in UTC: "Sun Nov 22 00:39:16 2026" (day may be space padded).
    public static func parseProcStart(_ text: String) -> TimeInterval? {
        let parts = text.split(whereSeparator: \.isWhitespace)
        guard parts.count == 5 else { return nil }
        let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        func number(_ part: Substring, width: ClosedRange<Int>) -> Int? {
            guard width.contains(part.utf8.count), part.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
            return Int(part)
        }
        let clock = parts[3].split(separator: ":", omittingEmptySubsequences: false)
        guard let weekday = weekdays.firstIndex(of: String(parts[0])),
              let month = months.firstIndex(of: String(parts[1])),
              let day = number(parts[2], width: 1...2), let year = number(parts[4], width: 4...4),
              clock.count == 3, let hour = number(clock[0], width: 2...2),
              let minute = number(clock[1], width: 2...2), let second = number(clock[2], width: 2...2) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let components = DateComponents(year: year, month: month + 1, day: day, hour: hour, minute: minute,
                                        second: second, weekday: weekday + 1)
        // Calendar.date alone rolls invalid fields (e.g. 22:12:80) into another process's start.
        guard components.isValidDate(in: calendar), let date = calendar.date(from: components),
              SessionTime.seconds.contains(date.timeIntervalSince1970) else { return nil }
        return date.timeIntervalSince1970
    }

    var surface: (hosting: Hosting, source: String) {
        if kind == "bg" { return (.terminal, "Claude · 后台") }
        switch entrypoint {
        case "claude-desktop", "claude-desktop-3p", "local-agent": return (.client, "Claude · 桌面")
        case "claude-vscode": return (.client, "Claude · VS Code")
        case "sdk-cli": return (.exec, "Claude · 终端 · print")
        case "sdk-ts", "sdk-py": return (.exec, "Claude · SDK")
        default: return (.terminal, "Claude · 终端")
        }
    }

    /// Transcript directory name: every UTF-16 unit outside [A-Za-z0-9] becomes "-".
    /// Names longer than 200 get a hash suffix; callers fall back to searching by session id.
    public static func projectDirectoryName(_ cwd: String) -> String {
        String(decoding: cwd.utf16.map { unit -> UInt16 in
            switch unit {
            case 48...57, 65...90, 97...122: return unit
            default: return 45
            }
        }, as: UTF16.self)
    }
}

/// What the transcript says about the latest turn.
public struct ClaudeTurn: Equatable {
    /// turnPosition of the user record that opened the turn, e.g. "2/14".
    public let id: String
    public let startedAt: TimeInterval
    public fileprivate(set) var lastEventAt: TimeInterval
    /// `system/turn_duration` was written: the main loop finished this turn.
    public fileprivate(set) var ended = false
    public fileprivate(set) var pendingBackgroundAgents = 0
    public fileprivate(set) var promptTitle: String?
    var commentary: String?
    var tools: [ClaudeTool] = []
    /// Open AskUserQuestion calls keyed by tool_use id, ordered by arrival.
    var openQuestionIDs: [String] = []
    var openQuestions: [String: PendingQuestion] = [:]
    public var activeQuestion: PendingQuestion? { openQuestionIDs.last.flatMap { openQuestions[$0] } }
    /// Recent steps of this turn only, in memory. A new turn id starts empty; the buffer is dropped when the turn ends.
    fileprivate var stepBuffer = StepBuffer()
    public var steps: [Step] { stepBuffer.items }

    fileprivate mutating func record(_ kind: StepKind, at time: TimeInterval, _ text: String) {
        // After turn_duration only background agents run; their steps are not part of this turn.
        guard !ended else { return }
        stepBuffer.append(Step(kind: kind, at: time, text: text))
    }
}

// ClaudeTurn and ClaudeTranscript stay Equatable; two buffers are equal when they hold the same steps.
extension StepBuffer: Equatable {
    public static func == (lhs: StepBuffer, rhs: StepBuffer) -> Bool { lhs.items == rhs.items }
}

struct ClaudeTool: Equatable {
    let id: String
    let name: String
    let command: String?
    let activity: String

    init(id: String, name: String, input: ClaudeLine.Input?) {
        self.id = id
        self.name = name
        self.command = input?.command?.singleLineActivity.nonempty
        func file(_ path: String?) -> String { path.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "" }
        func with(_ label: String, _ detail: String?) -> String {
            guard let detail = detail?.singleLineActivity.nonempty else { return label }
            return "\(label)：\(detail.shortened(to: 60))"
        }
        switch name {
        case "Bash", "PowerShell":
            if let command = input?.command {
                let call = ToolCall(id: id, name: "shell",
                                    input: (try? String(decoding: JSONSerialization.data(withJSONObject: ["command": command]),
                                                        as: UTF8.self)) ?? "{}")
                if let line = call.command {
                    activity = "\(call.isTestCommand ? "正在运行测试" : "正在执行")：\(line)"
                    return
                }
            }
            activity = "正在执行命令"
        case "Edit", "MultiEdit", "Write", "NotebookEdit":
            activity = with("正在修改文件", file(input?.file_path ?? input?.notebook_path))
        case "Read": activity = with("正在读取", file(input?.file_path))
        case "Grep", "Glob": activity = "正在搜索代码"
        case "Agent", "Task": activity = with("正在运行子代理", input?.description)
        case "WebSearch", "WebFetch": activity = "正在查资料"
        case "TodoWrite", "TaskCreate", "TaskUpdate": activity = "正在更新待办"
        case "Skill": activity = with("正在使用技能", input?.skill)
        default:
            let short = name.hasPrefix("mcp__") ? (name.components(separatedBy: "__").last ?? name) : name
            activity = "正在使用工具：\(short)"
        }
    }

    /// Step kind and raw text of a tool_use: shell commands keep the command line, file edits only the
    /// file name, everything else the tool name. `Step` clips the text.
    static func step(name: String, input: ClaudeLine.Input?) -> (kind: StepKind, text: String) {
        switch name {
        case "Bash", "PowerShell":
            if let command = input?.command, command.contains(where: { !$0.isWhitespace }) { return (.command, command) }
        case "Edit", "MultiEdit", "Write", "NotebookEdit":
            if let path = (input?.file_path ?? input?.notebook_path)?.nonempty {
                return (.fileChange, URL(fileURLWithPath: path).lastPathComponent)
            }
            return (.fileChange, "修改文件")
        default: break
        }
        return (.toolCall, name.hasPrefix("mcp__") ? (name.components(separatedBy: "__").last ?? name) : name)
    }
}

/// One transcript line. Only the fields TaskPulse needs are decoded.
struct ClaudeLine: Decodable {
    struct Position: Decodable, Equatable { let promptIndex: Int?; let turnIndex: Int? }
    struct Origin: Decodable { let kind: String? }
    struct RawQuestionOption: Decodable {
        let id: String?
        let label: String?
        let description: String?
    }
    struct RawQuestionItem: Decodable {
        let id: String?
        let header: String?
        let question: String?
        let multiSelect: Bool?
        let options: [RawQuestionOption]?
    }
    struct Input: Decodable {
        let command, file_path, notebook_path, description, skill, context: String?
        let questions: [RawQuestionItem]?
        private enum Key: String, CodingKey {
            case command, file_path, notebook_path, description, skill, context, questions
        }
        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: Key.self)
            func text(_ key: Key) -> String? { try? fields.decodeIfPresent(String.self, forKey: key) }
            command = text(.command)
            file_path = text(.file_path)
            notebook_path = text(.notebook_path)
            description = text(.description)
            skill = text(.skill)
            context = text(.context)
            questions = try? fields.decodeIfPresent([RawQuestionItem].self, forKey: .questions)
        }

        func pendingQuestion(id: String, at time: TimeInterval) -> PendingQuestion? {
            guard let raw = questions, !raw.isEmpty else { return nil }
            let items: [QuestionItem] = raw.enumerated().compactMap { idx, item in
                guard let prompt = item.question?.trimmingCharacters(in: .whitespacesAndNewlines), !prompt.isEmpty else {
                    return nil
                }
                let options: [QuestionOption] = (item.options ?? []).enumerated().compactMap { oidx, opt in
                    guard let label = opt.label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty else {
                        return nil
                    }
                    return QuestionOption(
                        id: opt.id?.nonempty ?? "o\(oidx + 1)",
                        label: label,
                        description: opt.description?.trimmingCharacters(in: .whitespacesAndNewlines).nonempty
                    )
                }
                let type: QuestionItemType = options.isEmpty ? .text : (item.multiSelect == true ? .multiSelect : .singleSelect)
                return QuestionItem(
                    id: item.id?.nonempty ?? "q\(idx + 1)",
                    header: item.header?.trimmingCharacters(in: .whitespacesAndNewlines).nonempty,
                    prompt: prompt,
                    type: type,
                    options: options,
                    allowOther: !options.isEmpty,
                    allowNote: !options.isEmpty
                )
            }
            guard !items.isEmpty else { return nil }
            return PendingQuestion(
                id: id,
                kind: .question,
                context: context?.trimmingCharacters(in: .whitespacesAndNewlines).nonempty,
                items: items,
                askedAt: time
            )
        }
    }
    struct Block: Decodable {
        let type: String
        let text: String?
        let id: String?
        let name: String?
        let input: Input?
        let tool_use_id: String?
        /// Text of a tool_result: a plain string or the text parts of a block list; nil for any other shape.
        let output: String?
        private enum Key: String, CodingKey { case type, text, id, name, input, tool_use_id, content }
        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: Key.self)
            type = try fields.decode(String.self, forKey: .type)
            text = try? fields.decodeIfPresent(String.self, forKey: .text)
            id = try? fields.decodeIfPresent(String.self, forKey: .id)
            name = try? fields.decodeIfPresent(String.self, forKey: .name)
            input = try? fields.decodeIfPresent(Input.self, forKey: .input)
            tool_use_id = try? fields.decodeIfPresent(String.self, forKey: .tool_use_id)
            if type != "tool_result" {
                output = nil
            } else if let plain = try? fields.decode(String.self, forKey: .content) {
                output = plain
            } else if let parts = try? fields.decode([Block].self, forKey: .content) {
                output = parts.compactMap(\.text).joined(separator: "\n").nonempty
            } else {
                output = nil
            }
        }
    }
    struct Message: Decodable {
        struct Usage: Decodable {
            let input_tokens: Int?
            let cache_creation_input_tokens: Int?
            let cache_read_input_tokens: Int?

            var contextTokens: Int? {
                let counts = [input_tokens, cache_creation_input_tokens, cache_read_input_tokens].compactMap { $0 }
                guard counts.allSatisfy({ (0...Int.max / 3).contains($0) }) else { return nil }
                let total = counts.reduce(0, +)
                return total > 0 ? total : nil
            }
        }
        let blocks: [Block]
        let usage: Usage?
        private enum Key: String, CodingKey { case content, usage }
        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: Key.self)
            usage = try? fields.decodeIfPresent(Usage.self, forKey: .usage)
            if let text = try? fields.decode(String.self, forKey: .content) {
                blocks = [Block(text: text)]
            } else {
                blocks = (try? fields.decode([Block].self, forKey: .content)) ?? []
            }
        }
    }

    let type: String
    let subtype: String?
    let timestamp: TimeInterval?
    let isSidechain: Bool
    let isMeta: Bool
    let turnPosition: Position?
    let origin: String?
    let promptSource: String?
    let message: Message?
    let pendingBackgroundAgentCount: Int?
    let aiTitle: String?
    let customTitle: String?

    private enum Key: String, CodingKey {
        case type, subtype, timestamp, isSidechain, isMeta, turnPosition, origin, promptSource, message
        case pendingBackgroundAgentCount, aiTitle, customTitle
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Key.self)
        type = try fields.decode(String.self, forKey: .type)
        subtype = try? fields.decodeIfPresent(String.self, forKey: .subtype)
        if let text = try? fields.decode(String.self, forKey: .timestamp) {
            timestamp = try? Date.ISO8601FormatStyle(includingFractionalSeconds: text.contains(".")).parse(text).timeIntervalSince1970
        } else { timestamp = nil }
        isSidechain = (try? fields.decodeIfPresent(Bool.self, forKey: .isSidechain)) == true
        isMeta = (try? fields.decodeIfPresent(Bool.self, forKey: .isMeta)) == true
        turnPosition = try? fields.decodeIfPresent(Position.self, forKey: .turnPosition)
        origin = (try? fields.decodeIfPresent(Origin.self, forKey: .origin))?.kind
        promptSource = try? fields.decodeIfPresent(String.self, forKey: .promptSource)
        message = type == "user" || type == "assistant" ? try? fields.decodeIfPresent(Message.self, forKey: .message) : nil
        pendingBackgroundAgentCount = try? fields.decodeIfPresent(Int.self, forKey: .pendingBackgroundAgentCount)
        aiTitle = try? fields.decodeIfPresent(String.self, forKey: .aiTitle)
        customTitle = try? fields.decodeIfPresent(String.self, forKey: .customTitle)
    }

    /// A prompt the person typed (or sent with `claude -p`), as opposed to task notifications and peer messages.
    var isHumanPrompt: Bool {
        !isMeta && (origin == "human" || (origin == nil && ["typed", "sdk", "queued", nil].contains(promptSource)))
    }
}

extension ClaudeLine.Block {
    fileprivate init(text: String) {
        type = "text"
        self.text = text
        id = nil
        name = nil
        input = nil
        tool_use_id = nil
        output = nil
    }
}

public struct ClaudeTranscript: Equatable {
    public internal(set) var turn: ClaudeTurn?
    public internal(set) var aiTitle: String?
    public internal(set) var customTitle: String?
    var contextTokens: Int?
    var contextObservedAt: TimeInterval?

    public init() {}

    mutating func consume(_ line: ClaudeLine, modifiedAt: TimeInterval) {
        switch line.type {
        case "ai-title":
            if let title = line.aiTitle?.taskTitle.nonempty { aiTitle = title }
            return
        case "custom-title":
            customTitle = line.customTitle?.taskTitle.nonempty
            return
        default: break
        }
        guard !line.isSidechain else { return }
        let time = line.timestamp ?? modifiedAt
        if line.type == "system", line.subtype == "compact_boundary" {
            contextTokens = nil
            contextObservedAt = time
        } else if line.type == "assistant", let tokens = line.message?.usage?.contextTokens {
            contextTokens = tokens
            contextObservedAt = time
        }
        if line.type == "user", let position = line.turnPosition {
            let id = "\(position.promptIndex ?? 0)/\(position.turnIndex ?? 0)"
            if turn?.id != id { turn = ClaudeTurn(id: id, startedAt: time, lastEventAt: time) }
        }
        guard turn != nil else { return }
        if let stamp = line.timestamp, let last = turn?.lastEventAt { turn?.lastEventAt = max(last, stamp) }
        switch line.type {
        case "user":
            let blocks = line.message?.blocks ?? []
            let results = Set(blocks.compactMap(\.tool_use_id))
            if !results.isEmpty {
                turn?.tools.removeAll { results.contains($0.id) }
                for id in results {
                    turn?.openQuestions.removeValue(forKey: id)
                    turn?.openQuestionIDs.removeAll { $0 == id }
                }
            }
            // Steps are independent of `tools`: a returned tool keeps its step, followed by the result.
            for block in blocks where block.type == "tool_result" {
                turn?.record(.result, at: time, StepText.resultSummary(block.output))
            }
            if turn?.promptTitle == nil, line.isHumanPrompt, results.isEmpty {
                turn?.promptTitle = Self.promptTitle(blocks.compactMap(\.text).joined(separator: "\n"))
            }
        case "assistant":
            for block in line.message?.blocks ?? [] {
                if block.type == "tool_use", let id = block.id, let name = block.name {
                    turn?.tools.removeAll { $0.id == id }
                    turn?.tools.append(ClaudeTool(id: id, name: name, input: block.input))
                    if name == "AskUserQuestion", let q = block.input?.pendingQuestion(id: id, at: time) {
                        turn?.openQuestions[id] = q
                        turn?.openQuestionIDs.removeAll { $0 == id }
                        turn?.openQuestionIDs.append(id)
                    }
                    let step = ClaudeTool.step(name: name, input: block.input)
                    turn?.record(step.kind, at: time, step.text)
                } else if block.type == "text", let text = block.text, let sentence = text.commentarySentence {
                    turn?.commentary = sentence
                    // The step keeps the whole text up to Step.textLimit, not the 60-character activity sentence.
                    turn?.record(.commentary, at: time, text)
                }
            }
        case "system" where line.subtype == "turn_duration":
            turn?.ended = true
            turn?.tools = []
            turn?.openQuestions = [:]
            turn?.openQuestionIDs = []
            turn?.stepBuffer = StepBuffer()
            turn?.pendingBackgroundAgents = line.pendingBackgroundAgentCount ?? 0
        default: break
        }
    }

    /// First meaningful line of a prompt: drops image placeholders and wrapper tags such as <pasted_content>.
    static func promptTitle(_ text: String) -> String? {
        let cleaned = text.replacingOccurrences(of: #"\[Image #\d+\]"#, with: "", options: .regularExpression)
        for line in cleaned.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("<") && trimmed.hasSuffix(">") { continue }
            if let title = trimmed.taskTitle.nonempty { return title }
        }
        return nil
    }
}

/// Incremental reader for `~/.claude/projects/<dir>/<sessionId>.jsonl`.
/// Cold start searches backwards for the last turn start, so a long transcript is not replayed.
public struct ClaudeTranscriptReader {
    private static let startMarker = Data(#""turnPosition""#.utf8)
    private static let newline = Data([10])
    // Bulky bookkeeping lines carry nothing TaskPulse shows.
    private static let skippedPrefixes = ["api-request", "file-history", "queue-operation", "mode", "permission-mode",
                                          "atis-latch", "last-prompt", "tools-used", "attachment", "cost-state"]
        .map { Data(#"{"type":"\#($0)"#.utf8) }
    public private(set) var transcript = ClaudeTranscript()
    private var stamp: FileStamp?
    private var cursor = LineCursor()
    public var offset: UInt64 { cursor.offset }
    /// Cumulative bytes read from transcripts by this reader, cold-start scans included; survives resets.
    public private(set) var bytesRead: UInt64 = 0
    public init() {}

    public mutating func update(from url: URL) throws {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let current = try FileStamp(file)
        let end = current.length
        if current.needsReplay(after: stamp, consumed: cursor.offset) {
            let total = bytesRead
            self = ClaudeTranscriptReader()
            bytesRead = total
            cursor.offset = try Self.replayOffset(file, through: end, counting: &bytesRead)
            // Titles are re-appended now and then, possibly before the replayed turn.
            for marker in Self.titleMarkers {
                if let line = try Self.lastLine(marker, in: file, before: cursor.offset, counting: &bytesRead) {
                    transcript.consume(line, modifiedAt: current.modifiedAt)
                }
            }
        }
        let decoder = JSONDecoder()
        let before = cursor.bytesRead
        defer { bytesRead += cursor.bytesRead - before }
        try cursor.read(file, through: end) { data in
            if Self.skippedPrefixes.contains(where: { data.starts(with: $0) }) { return }
            if let line = Self.decode(data, with: decoder) {
                transcript.consume(line, modifiedAt: current.modifiedAt)
            }
        }
        stamp = current
    }

    /// JSONDecoder may repair invalid UTF-8 inside strings; such a line is damaged, so skip it.
    private static func decode(_ data: Data, with decoder: JSONDecoder) -> ClaudeLine? {
        guard String(data: data, encoding: .utf8) != nil else { return nil }
        return try? decoder.decode(ClaudeLine.self, from: data)
    }

    private static let titleMarkers = [Data(#"{"type":"ai-title""#.utf8), Data(#"{"type":"custom-title""#.utf8)]

    private static func lastLine(_ marker: Data, in file: FileHandle, before end: UInt64,
                                 counting total: inout UInt64) throws -> ClaudeLine? {
        var before = end
        while let hit = try RolloutReader.lastOffset(of: marker, in: file, from: 0, before: before, counting: &total) {
            try file.seek(toOffset: hit == 0 ? 0 : hit - 1)
            let previous = hit == 0 ? nil : try file.read(upToCount: 1, counting: &total)
            let atLineStart = hit == 0 || previous == newline
            if atLineStart, let data = try RolloutReader.readLine(file, from: hit, through: end, counting: &total),
               let line = decode(data, with: JSONDecoder()) {
                return line
            }
            before = hit
        }
        return nil
    }

    private static func replayOffset(_ file: FileHandle, through end: UInt64,
                                     counting total: inout UInt64) throws -> UInt64 {
        guard let lastLF = try RolloutReader.lastOffset(of: newline, in: file, from: 0, before: end,
                                                         counting: &total) else { return 0 }
        var before = lastLF
        let decoder = JSONDecoder()
        // Several records of one turn can carry the same position; replay from the earliest of them.
        var found: (offset: UInt64, position: ClaudeLine.Position)?
        while let hit = try RolloutReader.lastOffset(of: startMarker, in: file, from: 0, before: before,
                                                     counting: &total) {
            let previousLF = try RolloutReader.lastOffset(of: newline, in: file, from: 0, before: hit, counting: &total)
            let lineStart = previousLF.map { $0 + 1 } ?? 0
            if let data = try RolloutReader.readLine(file, from: lineStart, through: lastLF + 1, counting: &total),
               let line = decode(data, with: decoder),
               line.type == "user", let position = line.turnPosition, !line.isSidechain {
                if let found, found.position != position { break }
                found = (lineStart, position)
            }
            before = lineStart
        }
        // No turn yet: only keep reading new lines.
        return found?.offset ?? lastLF + 1
    }
}

/// A presence record with what the collector learned about it this poll.
public struct ClaudeSession {
    public let record: ClaudeSessionRecord
    /// The PID is alive and was born at the recorded procStart.
    public let alive: Bool
    public let transcript: ClaudeTranscript?
    var contextReading: ClaudeContextReading?

    public init(record: ClaudeSessionRecord, alive: Bool, transcript: ClaudeTranscript?) {
        self.record = record
        self.alive = alive
        self.transcript = transcript
    }

    /// Whether the transcript is worth reading this poll.
    public var needsTranscript: Bool { record.isTask && record.claimsRunning }
}

public struct ClaudeSummary {
    private var losses = [String: InterruptedRow]()
    public init() {}

    /// Interrupted rows remembered by session id (first-seen time of each loss).
    public var lossCount: Int { losses.count }

    public mutating func collect(_ sessions: [ClaudeSession], now: TimeInterval) -> TaskList {
        collect(sessions, now: now, unverifiedIDs: [])
    }

    package mutating func collect(_ sessions: [ClaudeSession], now: TimeInterval,
                                  unverifiedIDs: Set<String>) -> TaskList {
        var tasks: [TaskRow] = []
        var interrupted: [InterruptedRow] = []
        // Preserve the original loss time even after its ten-minute display window.
        // Only a verified dead session below can show an interrupted row.
        var seen = unverifiedIDs
        for session in sessions {
            let record = session.record
            guard record.isTask, record.claimsRunning else { continue }
            let turn = session.transcript?.turn
            let title = Self.title(record, session.transcript)
            let updated = record.statusUpdatedAt.flatMap { SessionTime.milliseconds.contains($0) ? $0 : nil }
            let turnID = turn?.id ?? "status-\(Int(updated ?? 0))"
            guard session.alive else {
                // A malformed start without a process timestamp cannot establish PID reuse.
                guard record.sessionStart != nil else { continue }
                // Normal exit deletes the record; a busy record of a dead process was killed mid-turn.
                seen.insert(record.sessionId)
                var row = losses[record.sessionId] ?? InterruptedRow(threadId: record.sessionId, turnId: turnID,
                                                                       title: title, interruptedAt: now)
                row.agent = .claude
                losses[record.sessionId] = row
                if now - row.interruptedAt < 600 { interrupted.append(row) }
                continue
            }
            let waiting = record.status == "waiting"
            // An idle session showing a local menu (/model, /config) also reports "dialog open".
            if waiting, record.waitingFor == "dialog open", turn?.ended != false { continue }
            guard let startedAt = turn?.startedAt ?? updated.map({ $0 / 1000 }) ?? record.sessionStart else { continue }
            let lastEventAt = turn?.lastEventAt ?? startedAt
            var activity: String
            if waiting {
                switch record.waitingFor {
                case "permission prompt": activity = "等你确认：工具权限"
                case "input needed": activity = "等你确认：回答提问"
                case "sandbox request": activity = "等你确认：沙箱请求"
                default: activity = "等你确认"
                }
            } else if let turn, turn.ended {
                activity = turn.pendingBackgroundAgents > 0
                    ? "正在等待 \(turn.pendingBackgroundAgents) 个后台子代理" : "后台任务进行中"
            } else {
                activity = turn?.tools.last?.activity ?? turn?.commentary ?? "进行中"
                if turn != nil, let quiet = SessionTime.elapsed(since: lastEventAt, now: now), quiet >= 120 {
                    activity += " · \(durationText(minutes: quiet / 60))无新记录"
                }
            }
            let surface = record.surface
            var row = TaskRow(threadId: record.sessionId, turnId: turnID, title: title, hosting: surface.hosting,
                              source: surface.source, approvalReadable: true, lastEventAt: lastEventAt, cwd: record.cwd,
                              activity: activity, waiting: waiting, startedAt: startedAt,
                              elapsedSeconds: SessionTime.elapsed(since: startedAt, now: now) ?? 0)
            row.agent = .claude
            row.pid = record.pid
            // Session creation is an elapsed-time fallback, not evidence of recent activity.
            row.observesActivity = turn != nil || updated != nil
            row.claudeSteps = turn?.steps ?? []
            if let structured = turn?.activeQuestion {
                row.pendingQuestion = structured
            } else if waiting {
                switch record.waitingFor {
                case "permission prompt", "sandbox request":
                    let pendingTool = turn?.tools.last
                    row.pendingQuestion = PendingQuestion.approval(
                        id: "claude-perm-\(turnID)",
                        command: pendingTool?.command,
                        toolName: pendingTool?.name,
                        askedAt: lastEventAt
                    )
                case "input needed":
                    row.pendingQuestion = PendingQuestion.freeText(
                        id: "claude-input-\(turnID)",
                        prompt: turn?.commentary ?? "Claude Code 正在等待你回答提问",
                        context: nil,
                        askedAt: lastEventAt
                    )
                default:
                    row.pendingQuestion = PendingQuestion.freeText(
                        id: "claude-wait-\(turnID)",
                        prompt: turn?.commentary ?? "Claude Code 正在等待你确认后继续",
                        context: nil,
                        askedAt: lastEventAt
                    )
                }
            }
            if let reading = session.contextReading,
               reading.observedAt >= (session.transcript?.contextObservedAt ?? 0) {
                if reading.percent != nil || reading.tokens != nil {
                    row.contextUsage = ContextUsage(reading: reading)
                }
            } else if let tokens = session.transcript?.contextTokens {
                row.contextUsage = ContextUsage(tokens: tokens)
            }
            tasks.append(row)
        }
        // A record that disappeared or recovered no longer needs an interrupted row.
        losses = losses.filter { seen.contains($0.key) }
        tasks.sort {
            if $0.waiting != $1.waiting { return $0.waiting }
            return ($0.startedAt, $0.threadId) < ($1.startedAt, $1.threadId)
        }
        return TaskList(tasks: tasks, interrupted: interrupted)
    }

    static func title(_ record: ClaudeSessionRecord, _ transcript: ClaudeTranscript?) -> String {
        if let custom = transcript?.customTitle { return custom }
        // Derived names ("task-pulse-86") are generated from the directory; Claude itself hides them.
        if let name = record.name?.taskTitle.nonempty, [nil, "user", "peer"].contains(record.nameSource) { return name }
        if let ai = transcript?.aiTitle { return ai }
        if let prompt = transcript?.turn?.promptTitle { return prompt }
        let directory = URL(fileURLWithPath: record.cwd).lastPathComponent
        return "\(directory) · \(record.sessionId.prefix(8))".taskTitle
    }
}
