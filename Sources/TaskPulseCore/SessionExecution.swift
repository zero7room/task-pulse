import Darwin
import Foundation

// MARK: - Execution Categories

/// Semantic execution phase/action category used to color-code and iconify session steps.
public enum ExecutionCategory: String, CaseIterable, Equatable, Codable, Hashable {
    case explore
    case edit
    case verify
    case command
    case skill
    case subagent
    case git
    case question
    case confirm
    case commentary
    case result
    case agent

    public var label: String {
        switch self {
        case .explore: return "探索代码"
        case .edit: return "修改文件"
        case .verify: return "验证测试"
        case .command: return "执行命令"
        case .skill: return "调用技能"
        case .subagent: return "子代理"
        case .git: return "版本控制"
        case .question: return "用户提问"
        case .confirm: return "等待确认"
        case .commentary: return "思考说明"
        case .result: return "执行结果"
        case .agent: return "Agent 动作"
        }
    }

    private static let testPatterns = [
        "test", "pytest", "make check", "make lint", "swift test", "swift build",
        "npm test", "pnpm test", "yarn test", "go test", "cargo test", "vitest", "jest", "xcodebuild"
    ]
    private static let exploreCommandPrefixes = [
        "ls", "cat ", "head ", "tail ", "rg ", "grep ", "find ", "fd ", "wc ", "stat ", "pwd", "tree",
        "git status", "git diff", "git log", "git show", "git branch"
    ]
    private static let gitWritePrefixes = [
        "git commit", "git push", "git pull", "git rebase", "git merge", "git checkout", "git switch",
        "git cherry-pick", "git reset", "git tag", "gh pr", "gh issue"
    ]

    public static func classify(toolName: String?, command: String?, fallbackKind: StepKind? = nil) -> Self {
        let lowerTool = (toolName ?? "").lowercased()
        let shortTool = lowerTool.split(separator: ".").last.map(String.init) ?? lowerTool
        let lowerCmd = (command ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if ["askuserquestion", "request_user_input", "request_user_input_async", "ask_question", "ask_project_owner"]
            .contains(shortTool) {
            return .question
        }
        if ["read", "read_file", "view_file", "view_file_outline", "view_code_item", "grep", "grep_search",
            "glob", "find_by_name", "list_dir", "view_image"].contains(shortTool) {
            return .explore
        }
        if ["edit", "multiedit", "write", "write_file", "write_to_file", "edit_file", "notebookedit",
            "apply_patch", "replace_file_content", "multi_replace_file_content"].contains(shortTool) {
            return .edit
        }
        if ["agent", "task", "spawn_agent", "wait_agent", "wait_for_agent", "invoke_subagent",
            "define_subagent", "manage_subagents", "send_message"].contains(shortTool) {
            return .subagent
        }
        if ["skill", "websearch", "webfetch", "search_web", "read_url_content", "browser",
            "image_gen", "imagegen", "generate_image"].contains(shortTool) || shortTool.hasPrefix("mcp__") {
            return .skill
        }
        if !lowerCmd.isEmpty {
            if gitWritePrefixes.contains(where: { lowerCmd.hasPrefix($0) || lowerCmd.contains(" && \($0)") }) {
                return .git
            }
            if exploreCommandPrefixes.contains(where: { lowerCmd == $0 || lowerCmd.hasPrefix($0) }) {
                return .explore
            }
            if testPatterns.contains(where: lowerCmd.contains) { return .verify }
            return .command
        }
        if ["bash", "powershell", "shell", "shell_command", "exec_command", "run_command", "write_stdin"]
            .contains(shortTool) {
            return .command
        }
        switch fallbackKind {
        case .fileChange: return .edit
        case .command: return .command
        case .commentary: return .commentary
        case .result: return .result
        case .toolCall: return .agent
        case nil: return .agent
        }
    }

    public static func fromStep(_ step: Step) -> Self {
        switch step.kind {
        case .command:
            return classify(toolName: "shell", command: step.text, fallbackKind: .command)
        case .fileChange:
            return .edit
        case .commentary:
            return .commentary
        case .result:
            return .result
        case .toolCall:
            let head = step.text.split(separator: "·", maxSplits: 1).first.map {
                String($0).trimmingCharacters(in: .whitespaces)
            } ?? step.text
            return classify(toolName: head, command: nil, fallbackKind: .toolCall)
        }
    }
}

// MARK: - Rich Execution Event

/// One observed execution step inside a session's live turn timeline.
public struct ExecutionEvent: Identifiable, Equatable {
    public let seq: Int
    public let category: ExecutionCategory
    public let title: String
    public let detail: String?
    public let startedAt: TimeInterval
    public var finishedAt: TimeInterval?
    public let isError: Bool
    public let toolName: String?

    public var id: Int { seq }

    public init(
        seq: Int,
        category: ExecutionCategory,
        title: String,
        detail: String? = nil,
        startedAt: TimeInterval,
        finishedAt: TimeInterval? = nil,
        isError: Bool = false,
        toolName: String? = nil
    ) {
        self.seq = seq
        self.category = category
        self.title = title
        self.detail = detail
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.isError = isError
        self.toolName = toolName
    }

    /// Builds a fallback timeline from a `TaskRow`'s bounded `Step` list when no transcript tail is loaded yet.
    public static func fromSteps(_ steps: [Step]) -> [Self] {
        var events: [Self] = []
        for (idx, step) in steps.enumerated() {
            let nextAt = idx + 1 < steps.count ? steps[idx + 1].at : nil
            let cat = ExecutionCategory.fromStep(step)
            let isErr = step.kind == .result && Self.looksLikeError(step.text)
            events.append(ExecutionEvent(
                seq: idx + 1,
                category: cat,
                title: step.text,
                detail: nil,
                startedAt: step.at,
                finishedAt: nextAt,
                isError: isErr,
                toolName: nil
            ))
        }
        return events
    }

    static func looksLikeError(_ text: String) -> Bool {
        if let range = text.range(of: "退出码 ") {
            let digits = text[range.upperBound...].prefix { $0.isNumber || $0 == "-" }
            if let code = Int(digits), code != 0 { return true }
        }
        let lower = text.lowercased()
        return lower.hasPrefix("error:") || lower.hasPrefix("failed:") || lower.contains("command failed")
    }
}

// MARK: - Pending Questions

public enum QuestionKind: String, Equatable, Codable {
    /// Structured or conversational question posed by the agent to the user.
    case question
    /// Permission or command execution approval request.
    case approval
    /// General "waiting for input" prompt where the agent awaits a free-text reply.
    case input
}

public enum QuestionItemType: String, Equatable, Codable {
    case singleSelect
    case multiSelect
    case text
}

public struct QuestionOption: Identifiable, Equatable, Codable {
    public let id: String
    public let label: String
    public let description: String?

    public init(id: String, label: String, description: String? = nil) {
        self.id = id
        self.label = label
        self.description = description
    }
}

public struct QuestionItem: Identifiable, Equatable, Codable {
    public let id: String
    public let header: String?
    public let prompt: String
    public let type: QuestionItemType
    public let options: [QuestionOption]
    public let allowOther: Bool
    public let allowNote: Bool

    public init(
        id: String,
        header: String? = nil,
        prompt: String,
        type: QuestionItemType,
        options: [QuestionOption] = [],
        allowOther: Bool = false,
        allowNote: Bool = false
    ) {
        self.id = id
        self.header = header
        self.prompt = prompt
        self.type = type
        self.options = options
        self.allowOther = allowOther
        self.allowNote = allowNote
    }
}

/// An active, unanswered question or confirmation request captured from a running agent session.
public struct PendingQuestion: Identifiable, Equatable, Codable {
    public let id: String
    public let kind: QuestionKind
    public let context: String?
    public let items: [QuestionItem]
    public let askedAt: TimeInterval
    public let commandPreview: String?

    public init(
        id: String,
        kind: QuestionKind,
        context: String? = nil,
        items: [QuestionItem],
        askedAt: TimeInterval,
        commandPreview: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.context = context
        self.items = items
        self.askedAt = askedAt
        self.commandPreview = commandPreview
    }

    /// Compact single-line summary for task list rows and headers.
    public var summaryText: String {
        if let first = items.first?.prompt.singleLineActivity.nonempty {
            return items.count > 1 ? "\(first.shortened(to: 52))（共 \(items.count) 题）" : first.shortened(to: 64)
        }
        if let cmd = commandPreview?.singleLineActivity.nonempty {
            return "请求运行：\(cmd.shortened(to: 54))"
        }
        return context?.singleLineActivity.shortened(to: 64) ?? "等待你回复"
    }

    // MARK: Parsers

    /// Parses Codex `request_user_input`, `request_user_input_async`, `ask_project_owner`, or `ask_question`.
    public static func parseCodexTool(id: String, name: String, input: String, askedAt: TimeInterval) -> Self? {
        let short = (name.components(separatedBy: ".").last ?? name).lowercased()
        let questionTools = ["request_user_input", "request_user_input_async", "ask_project_owner", "ask_question"]
        guard questionTools.contains(short) else { return nil }
        guard let data = input.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return PendingQuestion(
                id: id,
                kind: .question,
                context: nil,
                items: [QuestionItem(id: "q1", prompt: "Agent 正在等待你的输入回复", type: .text)],
                askedAt: askedAt
            )
        }
        return parseQuestionObject(id: id, object: object, askedAt: askedAt, defaultAllowOther: true)
    }

    /// Parses Claude Code `AskUserQuestion` raw `input` dictionary.
    public static func parseClaudeAskUserQuestion(id: String, object: [String: Any], askedAt: TimeInterval) -> Self? {
        parseQuestionObject(id: id, object: object, askedAt: askedAt, defaultAllowOther: true)
    }

    /// Parses Antigravity `ask_question` tool args (`questions: [{question, options: [String], is_multi_select}]`).
    public static func parseAGYAskQuestion(id: String, args: [String: Any], askedAt: TimeInterval) -> Self? {
        parseQuestionObject(id: id, object: args, askedAt: askedAt, defaultAllowOther: true)
    }

    /// Builds an approval prompt when a session waits on command or tool permission.
    public static func approval(id: String, command: String?, toolName: String?, askedAt: TimeInterval) -> Self {
        let target = command?.singleLineActivity.nonempty ?? toolName?.nonempty ?? "执行操作"
        let prompt = command != nil ? "是否允许运行此命令？" : "是否允许「\(target)」操作？"
        let item = QuestionItem(
            id: "approval",
            header: "权限确认",
            prompt: prompt,
            type: .singleSelect,
            options: [
                QuestionOption(id: "allow", label: "批准继续", description: "允许本次操作继续执行"),
                QuestionOption(id: "deny", label: "拒绝", description: "拒绝本次操作并等待 Agent 调整")
            ],
            allowOther: true,
            allowNote: true
        )
        return PendingQuestion(
            id: id,
            kind: .approval,
            context: command == nil ? nil : "会话请求执行以下命令，确认后将继续推进。",
            items: [item],
            askedAt: askedAt,
            commandPreview: command
        )
    }

    /// Builds a free-text question card when an agent is waiting for user input without structured options.
    public static func freeText(id: String, prompt: String, context: String? = nil, askedAt: TimeInterval) -> Self {
        let cleanPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines).nonempty ?? "会话正在等待你的回复"
        return PendingQuestion(
            id: id,
            kind: .input,
            context: context?.trimmingCharacters(in: .whitespacesAndNewlines).nonempty,
            items: [QuestionItem(id: "reply", header: "等待答复", prompt: cleanPrompt, type: .text)],
            askedAt: askedAt
        )
    }

    private static func parseQuestionObject(
        id: String,
        object: [String: Any],
        askedAt: TimeInterval,
        defaultAllowOther: Bool
    ) -> Self? {
        let context = (object["context"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nonempty

        // Shape 1: { "questions": [ { "question": "...", "options": [...], ... } ] }
        if let rawList = object["questions"] as? [[String: Any]], !rawList.isEmpty {
            var items: [QuestionItem] = []
            for (idx, q) in rawList.enumerated() {
                guard let prompt = (q["question"] as? String ?? q["prompt"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines), !prompt.isEmpty else { continue }
                let qid = (q["id"] as? String)?.nonempty ?? "q\(idx + 1)"
                let header = (q["header"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nonempty
                let multi = (q["multiSelect"] as? Bool) ?? (q["is_multi_select"] as? Bool) ?? false
                let options = parseOptions(q["options"] ?? q["choices"])
                let type: QuestionItemType = options.isEmpty ? .text : (multi ? .multiSelect : .singleSelect)
                let allowOther = !options.isEmpty && ((q["isOther"] as? Bool) ?? (q["allowOther"] as? Bool) ?? defaultAllowOther)
                let allowNote = (q["allowNote"] as? Bool) ?? allowOther
                items.append(QuestionItem(
                    id: qid,
                    header: header,
                    prompt: prompt,
                    type: type,
                    options: options,
                    allowOther: allowOther,
                    allowNote: allowNote
                ))
            }
            if !items.isEmpty {
                return PendingQuestion(id: id, kind: .question, context: context, items: items, askedAt: askedAt)
            }
        }

        // Shape 2: { "question": "...", "choices": [...] } (single prompt)
        if let prompt = (object["question"] as? String ?? object["prompt"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !prompt.isEmpty {
            let options = parseOptions(object["options"] ?? object["choices"])
            let multi = (object["multiSelect"] as? Bool) ?? (object["is_multi_select"] as? Bool) ?? false
            let type: QuestionItemType = options.isEmpty ? .text : (multi ? .multiSelect : .singleSelect)
            let item = QuestionItem(
                id: "q1",
                header: (object["header"] as? String)?.nonempty,
                prompt: prompt,
                type: type,
                options: options,
                allowOther: !options.isEmpty && defaultAllowOther,
                allowNote: !options.isEmpty && defaultAllowOther
            )
            return PendingQuestion(id: id, kind: .question, context: context, items: [item], askedAt: askedAt)
        }

        return nil
    }

    private static func parseOptions(_ raw: Any?) -> [QuestionOption] {
        if let dicts = raw as? [[String: Any]] {
            return dicts.enumerated().compactMap { idx, dict in
                guard let label = (dict["label"] as? String ?? dict["title"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty else { return nil }
                let id = (dict["id"] as? String)?.nonempty ?? "o\(idx + 1)"
                let desc = (dict["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nonempty
                return QuestionOption(id: id, label: label, description: desc)
            }
        }
        if let strings = raw as? [String] {
            return strings.enumerated().compactMap { idx, rawLabel in
                let label = rawLabel.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !label.isEmpty else { return nil }
                return QuestionOption(id: "o\(idx + 1)", label: label)
            }
        }
        return []
    }
}

// MARK: - Live Session Execution Tail (zero persistent FDs; stat-gated incremental reader)

/// Snapshot produced by `SessionExecutionTail` for an expanded session view.
public struct SessionExecutionState: Equatable {
    public var events: [ExecutionEvent] = []
    public var pendingQuestion: PendingQuestion?
    public var lastOutputAt: TimeInterval?
    public var turnStartedAt: TimeInterval?
    public var partialHistory = false
    public var observedAt: TimeInterval = 0

    public var latestEvent: ExecutionEvent? { events.last }
    public var previousEvents: [ExecutionEvent] { events.count > 1 ? Array(events.dropLast()) : [] }

    public init() {}
}

/// Tails one expanded session's JSONL transcript cleanly (open -> seek -> read -> close) so no file
/// descriptor stays held between ticks. Produces up to 64 typed `ExecutionEvent`s and tracks live
/// unanswered `PendingQuestion`s across Codex, Claude Code, and Antigravity.
public struct SessionExecutionTail {
    private static let window = 256 * 1024
    private static let maxEvents = 64

    private var stamp: FileStamp?
    private var offset: UInt64 = 0
    private var pendingBytes = Data()
    private var skipFragment = false
    private var seq = 0
    private var lastCommentText = ""
    private var openQuestionIDs: [String] = []
    private var openQuestions: [String: PendingQuestion] = [:]
    private var lastToolCallID: String?
    public private(set) var state = SessionExecutionState()

    public init() {}

    /// Updates state if the transcript file changed. Returns `true` when new data was read.
    @discardableResult
    public mutating func update(
        _ url: URL,
        agent: AgentKind,
        turnStartedAt: TimeInterval? = nil,
        now: TimeInterval = Date().timeIntervalSince1970
    ) throws -> Bool {
        guard url.isFileURL, url.pathExtension == "jsonl" else { throw POSIXError(.EINVAL) }
        var info = stat()
        guard stat(url.path, &info) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        guard info.st_mode & S_IFMT == S_IFREG else { throw POSIXError(.EINVAL) }
        let current = FileStamp(info)
        let reset = agent == .agy
            ? !current.matchesVersion(stamp)
            : current.needsReplay(after: stamp, consumed: offset)
        if !reset && current.length <= offset {
            state.observedAt = now
            return false
        }

        let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }

        let end = current.length
        let startOffset = reset ? 0 : offset
        let clipped = end - startOffset > UInt64(Self.window)
        let readFrom = clipped ? end - UInt64(Self.window) : startOffset
        try file.seek(toOffset: readFrom)
        let count = Int(end - readFrom)
        let block = try file.read(upToCount: count) ?? Data()

        if agent == .agy {
            guard block.count == count, try FileStamp(file).matchesVersion(current) else {
                throw POSIXError(.EAGAIN)
            }
        }

        if reset {
            pendingBytes.removeAll()
            skipFragment = false
            seq = 0
            lastCommentText = ""
            openQuestionIDs.removeAll()
            openQuestions.removeAll()
            lastToolCallID = nil
            state = SessionExecutionState()
            state.turnStartedAt = turnStartedAt
        }
        if clipped {
            pendingBytes.removeAll()
            skipFragment = true
            state.partialHistory = true
        }

        stamp = current
        offset = readFrom + UInt64(block.count)
        state.observedAt = now

        var start = block.startIndex
        while let lf = block[start...].firstIndex(of: 10) {
            if !skipFragment && pendingBytes.count + lf - start <= Self.window {
                pendingBytes.append(block[start..<lf])
                if let event = try? JSONSerialization.jsonObject(with: pendingBytes) as? [String: Any] {
                    consume(event, agent: agent, fallbackTime: current.modifiedAt, turnCutoff: turnStartedAt)
                }
            }
            pendingBytes.removeAll(keepingCapacity: false)
            skipFragment = false
            start = lf + 1
        }
        if !skipFragment {
            if pendingBytes.count + block.count - start <= Self.window {
                pendingBytes.append(block[start...])
            } else {
                pendingBytes.removeAll()
                skipFragment = true
            }
        }

        state.pendingQuestion = openQuestionIDs.last.flatMap { openQuestions[$0] }
        return true
    }

    private mutating func resetForNewTurn(at time: TimeInterval) {
        state.events.removeAll(keepingCapacity: true)
        state.turnStartedAt = time
        state.partialHistory = false
        seq = 0
        lastCommentText = ""
        openQuestionIDs.removeAll()
        openQuestions.removeAll()
        lastToolCallID = nil
    }

    private mutating func appendEvent(
        category: ExecutionCategory,
        title: String,
        detail: String? = nil,
        at time: TimeInterval,
        isError: Bool = false,
        toolName: String? = nil
    ) {
        let cleanTitle = title.singleLineActivity.shortened(to: 96)
        guard !cleanTitle.isEmpty else { return }
        if category == .commentary && cleanTitle == lastCommentText { return }
        if category == .commentary { lastCommentText = cleanTitle }

        // Mark previous step finished when the next action begins.
        if !state.events.isEmpty, state.events[state.events.count - 1].finishedAt == nil {
            state.events[state.events.count - 1].finishedAt = time
        }
        seq += 1
        let cleanDetail = detail?.trimmingCharacters(in: .whitespacesAndNewlines).nonempty.map {
            String($0.prefix(1200))
        }
        state.events.append(ExecutionEvent(
            seq: seq,
            category: category,
            title: cleanTitle,
            detail: cleanDetail == cleanTitle ? nil : cleanDetail,
            startedAt: time,
            finishedAt: nil,
            isError: isError,
            toolName: toolName
        ))
        if state.events.count > Self.maxEvents {
            state.events.removeFirst(state.events.count - Self.maxEvents)
            state.partialHistory = true
        }
        state.lastOutputAt = max(state.lastOutputAt ?? 0, time)
    }

    private mutating func registerQuestion(_ q: PendingQuestion) {
        openQuestions[q.id] = q
        openQuestionIDs.removeAll { $0 == q.id }
        openQuestionIDs.append(q.id)
    }

    private mutating func resolveQuestion(_ id: String) {
        openQuestions.removeValue(forKey: id)
        openQuestionIDs.removeAll { $0 == id }
    }

    private func parseTimestamp(_ value: Any?, fallback: TimeInterval) -> TimeInterval {
        if let str = value as? String {
            if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(str) {
                return date.timeIntervalSince1970
            }
            if let date = try? Date.ISO8601FormatStyle().parse(str) {
                return date.timeIntervalSince1970
            }
        } else if let num = value as? Double, SessionTime.seconds.contains(num) {
            return num
        }
        return fallback
    }

    private func textContent(_ value: Any?) -> String {
        if let s = value as? String { return s }
        if let parts = value as? [[String: Any]] {
            return parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
        }
        return ""
    }

    private mutating func consume(
        _ event: [String: Any],
        agent: AgentKind,
        fallbackTime: TimeInterval,
        turnCutoff: TimeInterval?
    ) {
        switch agent {
        case .codex:
            consumeCodex(event, fallbackTime: fallbackTime)
        case .claude:
            consumeClaude(event, fallbackTime: fallbackTime)
        case .agy:
            consumeAGY(event, fallbackTime: fallbackTime, turnCutoff: turnCutoff)
        }
    }

    private mutating func consumeCodex(_ event: [String: Any], fallbackTime: TimeInterval) {
        let type = event["type"] as? String ?? ""
        let time = parseTimestamp(event["timestamp"], fallback: fallbackTime)
        guard let p = event["payload"] as? [String: Any], let tag = p["type"] as? String else { return }

        switch (type, tag) {
        case ("event_msg", "task_started"):
            let started = (p["started_at"] as? Double).flatMap { SessionTime.seconds.contains($0) ? $0 : nil } ?? time
            resetForNewTurn(at: started)
        case ("event_msg", "agent_message"):
            if p["phase"] as? String == "commentary", let msg = (p["message"] as? String)?.nonempty {
                appendEvent(category: .commentary, title: msg.commentarySentence ?? msg, detail: msg, at: time)
            }
        case ("response_item", "message"):
            if p["role"] as? String == "assistant", p["phase"] as? String == "commentary" {
                let msg = textContent(p["content"])
                if !msg.isEmpty {
                    appendEvent(category: .commentary, title: msg.commentarySentence ?? msg, detail: msg, at: time)
                }
            }
        case ("response_item", "function_call"), ("response_item", "custom_tool_call"):
            let callId = p["call_id"] as? String ?? UUID().uuidString
            let name = p["name"] as? String ?? "tool"
            let rawInput = (p["arguments"] as? String) ?? (p["input"] as? String) ?? ""
            let call = ToolCall(id: callId, name: name, input: rawInput)
            lastToolCallID = callId
            if let q = PendingQuestion.parseCodexTool(id: callId, name: name, input: rawInput, askedAt: time) {
                registerQuestion(q)
                appendEvent(category: .question, title: "提问：\(q.summaryText)", detail: q.items.map(\.prompt).joined(separator: "\n"), at: time, toolName: name)
            } else {
                let category = ExecutionCategory.classify(toolName: name, command: call.command, fallbackKind: call.stepKind)
                let title: String
                if let cmd = call.command {
                    title = "\(category == .verify ? "运行测试" : category == .git ? "Git" : "执行")：\(cmd)"
                } else if call.stepKind == .fileChange {
                    title = "修改文件：\(call.stepText)"
                } else {
                    title = "\(call.label)：\(call.stepText)"
                }
                appendEvent(category: category, title: title, detail: call.stepText, at: time, toolName: name)
            }
        case ("response_item", "function_call_output"), ("response_item", "custom_tool_call_output"):
            let callId = p["call_id"] as? String ?? ""
            resolveQuestion(callId)
            let rawOut = textContent(p["output"])
            let summary = StepText.resultSummary(rawOut.nonempty)
            let isErr = ExecutionEvent.looksLikeError(summary)
            appendEvent(category: .result, title: summary, detail: rawOut.nonempty, at: time, isError: isErr)
        default:
            break
        }
    }

    private mutating func consumeClaude(_ event: [String: Any], fallbackTime: TimeInterval) {
        if event["isSidechain"] as? Bool == true { return }
        let type = event["type"] as? String ?? ""
        let time = parseTimestamp(event["timestamp"], fallback: fallbackTime)

        if type == "user", event["turnPosition"] != nil {
            // New human turn starts a fresh timeline.
            if let msg = event["message"] as? [String: Any], let blocks = msg["content"] as? [[String: Any]] {
                let hasToolResult = blocks.contains { $0["type"] as? String == "tool_result" }
                if !hasToolResult { resetForNewTurn(at: time) }
            } else {
                resetForNewTurn(at: time)
            }
        }

        if type == "system", event["subtype"] as? String == "turn_duration" {
            openQuestions.removeAll()
            openQuestionIDs.removeAll()
            return
        }

        guard type == "user" || type == "assistant", let msg = event["message"] as? [String: Any] else { return }
        guard let blocks = msg["content"] as? [[String: Any]] else { return }

        if type == "assistant" {
            for block in blocks {
                let blockType = block["type"] as? String ?? ""
                if blockType == "tool_use", let id = block["id"] as? String, let name = block["name"] as? String {
                    let inputObj = block["input"] as? [String: Any] ?? [:]
                    if name == "AskUserQuestion",
                       let q = PendingQuestion.parseClaudeAskUserQuestion(id: id, object: inputObj, askedAt: time) {
                        registerQuestion(q)
                        appendEvent(
                            category: .question,
                            title: "提问：\(q.summaryText)",
                            detail: q.items.map(\.prompt).joined(separator: "\n"),
                            at: time,
                            toolName: name
                        )
                    } else {
                        let cmd = inputObj["command"] as? String
                        let filePath = (inputObj["file_path"] as? String) ?? (inputObj["notebook_path"] as? String)
                        let fileName = filePath.map { URL(fileURLWithPath: $0).lastPathComponent }
                        let pattern = (inputObj["pattern"] as? String) ?? (inputObj["query"] as? String)
                        let desc = inputObj["description"] as? String
                        let skill = inputObj["skill"] as? String
                        let category = ExecutionCategory.classify(toolName: name, command: cmd)
                        let title: String
                        let detail: String?
                        switch name {
                        case "Bash", "PowerShell":
                            let short = (cmd ?? "").singleLineActivity.shortened(to: 72)
                            title = short.isEmpty ? "执行命令" : "\(category == .verify ? "运行测试" : "执行")：\(short)"
                            detail = cmd
                        case "Edit", "MultiEdit", "Write", "NotebookEdit":
                            title = fileName.map { "修改文件：\($0)" } ?? "修改文件"
                            detail = filePath
                        case "Read":
                            title = fileName.map { "读取文件：\($0)" } ?? "读取文件"
                            detail = filePath
                        case "Grep", "Glob":
                            title = pattern.map { "搜索代码：\($0)" } ?? "搜索代码"
                            detail = pattern
                        case "Agent", "Task":
                            title = desc.map { "子代理：\($0)" } ?? "运行子代理"
                            detail = desc
                        case "Skill":
                            title = skill.map { "加载技能：\($0)" } ?? "使用技能"
                            detail = skill
                        default:
                            let short = name.hasPrefix("mcp__") ? (name.components(separatedBy: "__").last ?? name) : name
                            title = "使用工具：\(short)"
                            detail = desc ?? filePath ?? pattern
                        }
                        appendEvent(category: category, title: title, detail: detail, at: time, toolName: name)
                    }
                } else if blockType == "text", let text = (block["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                    appendEvent(category: .commentary, title: text.commentarySentence ?? text, detail: text, at: time)
                }
            }
        } else if type == "user" {
            for block in blocks where block["type"] as? String == "tool_result" {
                if let toolUseID = block["tool_use_id"] as? String {
                    resolveQuestion(toolUseID)
                }
                let rawOut = textContent(block["content"])
                let summary = StepText.resultSummary(rawOut.nonempty)
                let isErr = (block["is_error"] as? Bool == true) || ExecutionEvent.looksLikeError(summary)
                appendEvent(category: .result, title: summary, detail: rawOut.nonempty, at: time, isError: isErr)
            }
        }
    }

    private mutating func consumeAGY(_ event: [String: Any], fallbackTime: TimeInterval, turnCutoff: TimeInterval?) {
        let step = AGYTranscriptEvent(fields: event)
        let time = step.at ?? fallbackTime
        if let cutoff = turnCutoff, time + 1 < cutoff { return }

        if step.type == "USER_INPUT" {
            resetForNewTurn(at: time)
            return
        }
        if step.type == "SYSTEM_MESSAGE" { return }

        if step.type == "PLANNER_RESPONSE" {
            if let content = step.content.nonempty {
                appendEvent(category: .commentary, title: content.commentarySentence ?? content, detail: content, at: time)
            }
            for (idx, tool) in step.tools.enumerated() {
                guard let name = tool["name"] as? String else { continue }
                let args = tool["args"] as? [String: Any] ?? [:]
                let callID = (tool["id"] as? String)?.nonempty ?? "agy-\(seq)-\(idx)"
                if name == "ask_question",
                   let q = PendingQuestion.parseAGYAskQuestion(id: callID, args: args, askedAt: time) {
                    registerQuestion(q)
                    appendEvent(
                        category: .question,
                        title: "提问：\(q.summaryText)",
                        detail: q.items.map(\.prompt).joined(separator: "\n"),
                        at: time,
                        toolName: name
                    )
                } else {
                    let cmd = args["CommandLine"] as? String
                    let detail = AGYTranscriptEvent.toolDetail(args)
                    let category = ExecutionCategory.classify(toolName: name, command: cmd)
                    let shortDetail = detail.map {
                        $0.contains("/") && cmd == nil ? URL(fileURLWithPath: $0).lastPathComponent : $0
                    }
                    let title = shortDetail.map { "\(category.label)：\($0)" } ?? "\(category.label)：\(name)"
                    appendEvent(category: category, title: title, detail: detail, at: time, toolName: name)
                }
            }
            return
        }

        if step.status == "WAITING" {
            if openQuestions.isEmpty {
                let raw = step.content.nonempty ?? "会话正在等待你的确认或输入"
                let q = PendingQuestion.freeText(id: "agy-waiting-\(Int(time))", prompt: raw, askedAt: time)
                registerQuestion(q)
            }
            appendEvent(category: .confirm, title: "等待用户确认或答复", detail: step.content.nonempty, at: time)
            return
        }

        // Subsequent non-waiting tool output clears any earlier AGY pending question.
        if !openQuestions.isEmpty {
            openQuestions.removeAll()
            openQuestionIDs.removeAll()
        }

        if step.status == "ERROR" {
            let summary = StepText.resultSummary(step.error)
            appendEvent(category: .result, title: summary, detail: step.error.nonempty, at: time, isError: true)
        } else if let content = step.content.nonempty {
            let summary = StepText.resultSummary(content)
            appendEvent(category: .result, title: summary, detail: content, at: time, isError: ExecutionEvent.looksLikeError(summary))
        }
    }
}
