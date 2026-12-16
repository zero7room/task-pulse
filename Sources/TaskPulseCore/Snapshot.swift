import Foundation

package struct Snapshot: Encodable, Equatable {
    package let tasks: [TaskRow]
    package let interrupted: [InterruptedRow]
    package let sessionsReadable: Bool
    package let daemon: String
    package let collectMs: Double
    /// `~/.claude/sessions` could be listed (a missing directory counts as readable and empty). Added by 003.
    package let claudeReadable: Bool
    /// The two stores fail independently. Only their combined status leaves this Mac.
    package let unreadableAGYClients: Set<AGYSessions.Client>
    package var agyReadable: Bool { unreadableAGYClients.isEmpty }
    /// Notification deduplication only. These IDs are neither tasks nor wire data.
    package let codexGaps: [String: CodexSessions.Gap]
    package let unverifiedClaudeIDs: Set<String>
    /// Rows that count as running. Reopened turns (004) stay in `tasks` but are left out here.
    package var countedTasks: [TaskRow] { tasks.filter(TaskManagement.isCounted) }
    package var count: Int? { sessionsReadable && claudeReadable && agyReadable ? countedTasks.count : nil }

    package init(tasks: [TaskRow], interrupted: [InterruptedRow], sessionsReadable: Bool, daemon: String, collectMs: Double,
                 claudeReadable: Bool = true, agyReadable: Bool = true, unverifiedClaudeIDs: Set<String> = [],
                 unreadableAGYClients: Set<AGYSessions.Client>? = nil,
                 codexGaps: [String: CodexSessions.Gap] = [:]) {
        self.codexGaps = codexGaps
        self.tasks = tasks
        self.interrupted = interrupted
        self.sessionsReadable = sessionsReadable
        self.daemon = daemon
        self.collectMs = collectMs
        self.claudeReadable = claudeReadable
        self.unreadableAGYClients = unreadableAGYClients ?? (agyReadable ? [] : Set(AGYSessions.Client.allCases))
        self.unverifiedClaudeIDs = unverifiedClaudeIDs
    }

    package static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.tasks == rhs.tasks && lhs.interrupted == rhs.interrupted
            && lhs.sessionsReadable == rhs.sessionsReadable && lhs.daemon == rhs.daemon
            && lhs.claudeReadable == rhs.claudeReadable && lhs.unreadableAGYClients == rhs.unreadableAGYClients
            && lhs.unverifiedClaudeIDs == rhs.unverifiedClaudeIDs && lhs.codexGaps == rhs.codexGaps
    }

    /// The paired devices and system notifications use the main session inventory.
    package var mainSessions: Self {
        guard tasks.contains(where: \.isSubagent) else { return self }
        return Self(tasks: tasks.filter { !$0.isSubagent }, interrupted: interrupted, sessionsReadable: sessionsReadable,
                    daemon: daemon, collectMs: collectMs, claudeReadable: claudeReadable,
                    unverifiedClaudeIDs: unverifiedClaudeIDs, unreadableAGYClients: unreadableAGYClients,
                    codexGaps: codexGaps)
    }

    package var approvalNotes: [String] {
        var notes = [String]()
        // Hosting-based limits describe Codex only; Claude reports its own waiting state.
        let codex = tasks.filter { $0.agent == .codex && !$0.isSubagent }
        if codex.contains(where: { $0.hosting == .client }) { notes.append("客户端任务的命令审批无法读取") }
        if codex.contains(where: { $0.hosting == .terminal }) { notes.append("带 -c 启动的终端任务审批无法读取") }
        if codex.contains(where: { $0.hosting == .daemon && !$0.approvalReadable }) { notes.append("终端审批状态不可读") }
        return notes + sourceNotes
    }

    fileprivate var sourceNotes: [String] {
        var notes = [String]()
        if !sessionsReadable { notes.append("Codex 会话记录不可读") }
        if !claudeReadable { notes.append("Claude 会话状态不可读") }
        if !agyReadable { notes.append("Antigravity 会话状态不可读") }
        return notes
    }

    enum CodingKeys: String, CodingKey { case count, tasks, interrupted, sessionsReadable, claudeReadable, agyReadable, daemon, collectMs }
    package func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(count, forKey: .count)
        try fields.encode(tasks, forKey: .tasks)
        try fields.encode(interrupted, forKey: .interrupted)
        try fields.encode(sessionsReadable, forKey: .sessionsReadable)
        try fields.encode(claudeReadable, forKey: .claudeReadable)
        try fields.encode(agyReadable, forKey: .agyReadable)
        try fields.encode(daemon, forKey: .daemon)
        try fields.encode(collectMs, forKey: .collectMs)
    }
}


// Observed separately so changes to activity and timestamps need not redraw the menu bar.
package struct MenuStatus: Equatable {
    package let icon: String
    package let suffix: String
    package let accessibilityLabel: String

    package init(_ snapshot: Snapshot?) {
        // Same rows as `Snapshot.count`: reopened turns are not counted.
        let tasks = snapshot?.countedTasks ?? []
        let waiting = tasks.reduce(0) { $0 + ($1.waiting ? 1 : 0) }
        icon = waiting > 0 ? "hand.raised.fill" : "waveform.path.ecg"
        var label = "运行中的任务 \(tasks.count) 项"
        let counts = Dictionary(grouping: tasks, by: \.agent)
        let parts = AgentKind.allCases.compactMap { agent in
            counts[agent].map { "\(agent.displayName) \($0.count) 项" }
        }
        if !parts.isEmpty { label += "（\(parts.joined(separator: "，"))）" }
        if waiting > 0 { label += "，其中 \(waiting) 项等你确认" }
        if let notes = snapshot?.sourceNotes, !notes.isEmpty {
            suffix = tasks.isEmpty && snapshot?.sessionsReadable == false ? " ?" : " \(tasks.count)?"
            accessibilityLabel = ([label] + notes).joined(separator: "，")
        } else {
            suffix = tasks.isEmpty ? "" : " \(tasks.count)"
            accessibilityLabel = label
        }
    }
}
