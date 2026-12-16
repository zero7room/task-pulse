import Foundation

public struct ThreadMetadata: Decodable {
    public let id: String
    public let cwd: String
    let threadSource: String?
    package let isSubagent: Bool
    let parentThreadID: String?
    let agentName: String?
    private let internalAgent: Bool
    let isExec: Bool

    enum CodingKeys: String, CodingKey { case id, cwd, threadSource = "thread_source", source, agentPath = "agent_path", agentNickname = "agent_nickname" }
    enum SourceKey: String, CodingKey { case subagent, thread_spawn, parent_thread_id }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(String.self, forKey: .id)
        cwd = try fields.decode(String.self, forKey: .cwd)
        threadSource = try fields.decodeIfPresent(String.self, forKey: .threadSource)
        let source = try? fields.nestedContainer(keyedBy: SourceKey.self, forKey: .source)
        let subagent = try? source?.nestedContainer(keyedBy: SourceKey.self, forKey: .subagent)
        isSubagent = threadSource != "guardian_review" && (threadSource == "subagent" || subagent?.contains(.thread_spawn) == true)
        internalAgent = source?.contains(.subagent) == true && !isSubagent
        let spawn = try? subagent?.nestedContainer(keyedBy: SourceKey.self, forKey: .thread_spawn)
        parentThreadID = isSubagent ? (try? spawn?.decode(String.self, forKey: .parent_thread_id))?.nonempty : nil
        let path = try fields.decodeIfPresent(String.self, forKey: .agentPath)
        agentName = path?.split(separator: "/").last.map(String.init) ?? (try? fields.decode(String.self, forKey: .agentNickname))
        isExec = (try? fields.decode(String.self, forKey: .source)) == "exec"
    }

    public var isIncluded: Bool {
        !internalAgent && (isSubagent || ["user", "automation", "agent_created_thread", "voice_chat"].contains(threadSource))
    }
}

public struct Turn {
    public let id: String
    public let startedAt: TimeInterval
    public fileprivate(set) var lastEventAt: TimeInterval
    var userTitle: String?
    var messageFallback: String?
    var commentary: String?
    var calls: [ToolCall] = []
    fileprivate(set) var contextUsage: ContextUsage?
    /// Recent steps of this turn only; a new turn starts with an empty buffer, and the buffer goes when the turn ends.
    public fileprivate(set) var stepBuffer = StepBuffer()
    public var steps: [Step] { stepBuffer.items }

    fileprivate mutating func record(_ kind: StepKind, at time: TimeInterval, _ text: String) {
        let step = Step(kind: kind, at: time, text: text)
        // Codex writes the same commentary as both an event and a response item; keep one.
        if kind == .commentary, let last = stepBuffer.last, last.kind == .commentary, last.text == step.text { return }
        stepBuffer.append(step)
    }

    var waitingForInput: Bool { calls.contains { $0.waitsForInput } }

    func pendingQuestion(waiting: Bool, approval: Bool, now: TimeInterval) -> PendingQuestion? {
        if let call = calls.last(where: { $0.pendingQuestion != nil }), let q = call.pendingQuestion {
            return PendingQuestion(
                id: q.id,
                kind: q.kind,
                context: q.context ?? commentary,
                items: q.items,
                askedAt: lastEventAt > 0 ? lastEventAt : now,
                commandPreview: q.commandPreview
            )
        }
        guard waiting else { return nil }
        if approval, let cmd = calls.last(where: { $0.command != nil })?.command {
            return PendingQuestion.approval(id: "codex-approval-\(id)", command: cmd, toolName: nil, askedAt: lastEventAt > 0 ? lastEventAt : now)
        }
        return PendingQuestion.freeText(
            id: "codex-input-\(id)",
            prompt: commentary ?? "Codex 正在等待你的输入或确认",
            context: nil,
            askedAt: lastEventAt > 0 ? lastEventAt : now
        )
    }

    func activity(waiting: Bool, approval: Bool) -> String {
        let running = calls.last { $0.command != nil }
        if waiting {
            if let command = running?.command, approval, !waitingForInput { return "等你确认：运行 \(command)" }
            return "等你确认"
        }
        if let running, let command = running.command {
            return "\(running.isTestCommand ? "正在运行测试" : "正在执行")：\(command)"
        }
        return calls.last?.label ?? commentary ?? "进行中"
    }
}

public struct ThreadState {
    public let meta: ThreadMetadata
    public private(set) var turn: Turn?

    mutating func consume(_ record: RolloutRecord, modifiedAt: TimeInterval) {
        let time = record.timestamp ?? modifiedAt
        if case let .start(id, startedAt) = record.event, turn?.id != id {
            turn = Turn(id: id, startedAt: startedAt, lastEventAt: time)
        }
        guard let current = turn, record.turnID == nil || record.turnID == current.id else { return }
        turn?.lastEventAt = time
        switch record.event {
        case let .end(id):
            if turn?.id == id { turn = nil }
        case let .user(text, canonical):
            guard let title = text.taskTitle.nonempty else { return }
            if canonical && current.userTitle == nil { turn?.userTitle = title }
            if !canonical && current.messageFallback == nil { turn?.messageFallback = title }
        case let .comment(text):
            if let line = text.commentarySentence {
                turn?.commentary = line
                turn?.record(.commentary, at: time, line)
            }
        case let .call(call):
            turn?.calls.removeAll { $0.id == call.id }
            turn?.calls.append(call)
            turn?.record(call.stepKind, at: time, call.stepText)
        case let .output(id, summary):
            // Steps are independent of `calls`: closing the call keeps its step in the buffer.
            turn?.calls.removeAll { $0.id == id }
            turn?.record(.result, at: time, summary)
        case let .context(usage):
            turn?.contextUsage = usage
        case .start, .ignored:
            break
        }
    }
}
