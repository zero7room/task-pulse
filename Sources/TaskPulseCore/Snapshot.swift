import Foundation

package struct Snapshot: Encodable, Equatable {
    package let tasks: [TaskRow]
    package let interrupted: [InterruptedRow]
    package let sessionsReadable: Bool
    package let daemon: String
    package let collectMs: Double
    /// `~/.claude/sessions` could be listed (a missing directory counts as readable and empty). Added by 003.
    package let claudeReadable: Bool
    /// Rows that count as running. Reopened turns (004) stay in `tasks` but are left out here.
    package var countedTasks: [TaskRow] { tasks.filter(TaskManagement.isCounted) }
    /// Codex plus Claude running tasks; unknown when either source cannot be read.
    package var count: Int? { sessionsReadable && claudeReadable ? countedTasks.count : nil }

    package init(tasks: [TaskRow], interrupted: [InterruptedRow], sessionsReadable: Bool, daemon: String, collectMs: Double,
                 claudeReadable: Bool = true) {
        self.tasks = tasks
        self.interrupted = interrupted
        self.sessionsReadable = sessionsReadable
        self.daemon = daemon
        self.collectMs = collectMs
        self.claudeReadable = claudeReadable
    }

    package static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.tasks == rhs.tasks && lhs.interrupted == rhs.interrupted
            && lhs.sessionsReadable == rhs.sessionsReadable && lhs.daemon == rhs.daemon
            && lhs.claudeReadable == rhs.claudeReadable
    }

    package var approvalNotes: [String] {
        var notes = [String]()
        // Hosting-based limits describe Codex only; Claude reports its own waiting state.
        let codex = tasks.filter { $0.agent == .codex }
        if codex.contains(where: { $0.hosting == .client }) { notes.append("客户端任务的命令审批无法读取") }
        if codex.contains(where: { $0.hosting == .terminal }) { notes.append("带 -c 启动的终端任务审批无法读取") }
        if codex.contains(where: { $0.hosting == .daemon && !$0.approvalReadable }) { notes.append("终端审批状态不可读") }
        if !claudeReadable { notes.append("Claude 会话状态不可读") }
        return notes
    }

    enum CodingKeys: String, CodingKey { case count, tasks, interrupted, sessionsReadable, claudeReadable, daemon, collectMs }
    package func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(count, forKey: .count)
        try fields.encode(tasks, forKey: .tasks)
        try fields.encode(interrupted, forKey: .interrupted)
        try fields.encode(sessionsReadable, forKey: .sessionsReadable)
        try fields.encode(claudeReadable, forKey: .claudeReadable)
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
        let codex = tasks.filter { $0.agent == .codex }.count
        let claude = tasks.count - codex
        if snapshot?.sessionsReadable == false {
            suffix = " ?"
            accessibilityLabel = "会话记录不可读"
        } else {
            var label = "运行中的任务 \(tasks.count) 项"
            let parts = [("Codex", codex), ("Claude", claude)].filter { $0.1 > 0 }.map { "\($0.0) \($0.1) 项" }
            if !parts.isEmpty { label += "（\(parts.joined(separator: "，"))）" }
            if waiting > 0 { label += "，其中 \(waiting) 项等你确认" }
            if snapshot?.claudeReadable == false {
                // Codex is still known; mark the total as possibly incomplete.
                suffix = " \(tasks.count)?"
                accessibilityLabel = label + "，Claude 会话状态不可读"
            } else {
                suffix = tasks.isEmpty ? "" : " \(tasks.count)"
                accessibilityLabel = label
            }
        }
    }
}
