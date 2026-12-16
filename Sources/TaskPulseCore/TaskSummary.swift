import Foundation

/// A finite JSON number can still be far outside the range of an integer clock.
/// Check numeric log dates in the provider's units before using them as time or identity.
enum SessionTime {
    static let seconds = Date.distantPast.timeIntervalSince1970...Date.distantFuture.timeIntervalSince1970
    static let milliseconds = (seconds.lowerBound * 1000)...(seconds.upperBound * 1000)

    static func elapsed(since start: TimeInterval, now: TimeInterval) -> Int? {
        guard let value = Int(exactly: (now - start).rounded(.down)) else { return nil }
        return max(0, value)
    }
}

public struct DaemonStatus {
    private enum Connection: String { case connected = "已连接", unavailable = "不可读", unused = "未使用" }
    private let connection: Connection
    public var connected: Bool { connection == .connected }
    public var label: String { connection.rawValue }
    public static let unused = DaemonStatus()
    private init() {
        connection = .unused
        approvals = []
        userInput = []
    }
    public let approvals: Set<String>
    public let userInput: Set<String>
    public init(connected: Bool, approvals: Set<String> = [], userInput: Set<String> = []) {
        connection = connected ? .connected : .unavailable
        self.approvals = approvals
        self.userInput = userInput
    }
}

/// Which agent runs the task. Contract shared by 003 (Claude monitoring) and the UI.
public enum AgentKind: String, Encodable, CaseIterable {
    case codex, claude, agy
    package var displayName: String { self == .agy ? "Antigravity" : rawValue.capitalized }
}

/// An action the user may take on a task. Contract shared by 004 (management) and the UI.
/// The UI shows only the controls listed on a row; 004 decides which apply and performs them.
public enum TaskControl: String, Encodable, Equatable, CaseIterable {
    /// Stop the current turn; the conversation stays (daemon turn/interrupt, or SIGINT where verified).
    case interrupt
    /// End the hosting process. Destructive: the UI must confirm first.
    case terminate
    /// Bring the owning window/app forward (e.g. codex://threads/<id> for the desktop client).
    case reveal
    /// Hide a quiet Claude subagent from TaskPulse until it writes another record.
    case dismiss
}

public struct TaskRow: Encodable, Identifiable, Equatable {
    public var id: String { threadId }
    /// Defaults to Codex for existing callers.
    public var agent: AgentKind = .codex
    /// Process that hosts this task, when known.
    public var pid: Int32?
    /// Human-readable reasons this task may be forgotten (empty = healthy). Filled by 004.
    public var orphanReasons: [String] = []
    /// Local notification metadata, independent of the wording of a reason.
    var timedOrphanReason: String?
    /// Controls available for this task. Filled by 004.
    public var controls: [TaskControl] = []
    /// Recent steps of the current turn, oldest first (007). Codex rows copy `Turn.steps`;
    /// Claude rows keep the empty default, still written as `"steps": []`.
    /// Local `--snapshot` JSON only: the LAN wire model does not carry it.
    public var steps: [Step] = []
    /// Claude's existing local JSON contract is preserved. The native panel can see both agents' steps.
    package var claudeSteps: [Step] = []
    package var contextUsage: ContextUsage?
    /// False when the only signal is that a one-shot process is still alive.
    package var observesActivity = true
    package var isSubagent = false
    /// Explicit parent relationship for the local panel.
    package var parentThreadID: String?
    package var parentTitle: String?
    /// Local display only, excluded from the snapshot payload and LAN protocol.
    package var transcriptURL: URL?
    package var hostStartedAt: TimeInterval?
    /// Active unanswered question or approval request captured from this session (local display only).
    package var pendingQuestion: PendingQuestion?
    /// Matched interactive terminal client PID for daemon-hosted Codex sessions (used for direct reply).
    package var terminalPID: Int32?
    public let threadId: String
    public let turnId: String
    public let title: String
    public let hosting: Hosting
    public let source: String
    public let approvalReadable: Bool
    public let lastEventAt: TimeInterval
    public let cwd: String
    public let activity: String
    public let waiting: Bool
    public let startedAt: TimeInterval
    public let elapsedSeconds: Int

    enum CodingKeys: String, CodingKey {
        case agent, pid, orphanReasons, controls, steps, contextUsage
        case threadId, turnId, title, hosting, source, approvalReadable, lastEventAt, cwd, activity, waiting, startedAt, elapsedSeconds
    }

    package init(threadId: String, turnId: String, title: String, hosting: Hosting, source: String,
                 approvalReadable: Bool, lastEventAt: TimeInterval, cwd: String, activity: String,
                 waiting: Bool, startedAt: TimeInterval, elapsedSeconds: Int) {
        self.threadId = threadId
        self.turnId = turnId
        self.title = title
        self.hosting = hosting
        self.source = source
        self.approvalReadable = approvalReadable
        self.lastEventAt = lastEventAt
        self.cwd = cwd
        self.activity = activity
        self.waiting = waiting
        self.startedAt = startedAt
        self.elapsedSeconds = elapsedSeconds
    }

    package var help: String {
        let details = "\(source) · \(cwd) · \(activity)"
        return approvalReadable || isSubagent ? details : details + "\n此任务的命令审批状态无法读取"
    }

    // elapsedSeconds is a sample of the panel clock, not a change to the task.
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.threadId == rhs.threadId && lhs.turnId == rhs.turnId && lhs.title == rhs.title
            && lhs.hosting == rhs.hosting && lhs.source == rhs.source && lhs.approvalReadable == rhs.approvalReadable
            && lhs.cwd == rhs.cwd && lhs.activity == rhs.activity && lhs.waiting == rhs.waiting
            && lhs.startedAt == rhs.startedAt && lhs.lastEventAt == rhs.lastEventAt
            && lhs.agent == rhs.agent && lhs.pid == rhs.pid && lhs.orphanReasons == rhs.orphanReasons
            && lhs.timedOrphanReason == rhs.timedOrphanReason
            && lhs.controls == rhs.controls && lhs.steps == rhs.steps && lhs.claudeSteps == rhs.claudeSteps
            && lhs.isSubagent == rhs.isSubagent && lhs.parentThreadID == rhs.parentThreadID && lhs.parentTitle == rhs.parentTitle
            && lhs.contextUsage == rhs.contextUsage && lhs.observesActivity == rhs.observesActivity
            && lhs.transcriptURL == rhs.transcriptURL && lhs.hostStartedAt == rhs.hostStartedAt
            && lhs.pendingQuestion == rhs.pendingQuestion && lhs.terminalPID == rhs.terminalPID
    }
}

public struct InterruptedRow: Encodable, Identifiable, Equatable {
    public var id: String { threadId }
    public let threadId: String
    public let turnId: String
    public let title: String
    public let interruptedAt: TimeInterval
    public let reason = "进程已退出，未正常结束"
    /// Defaults to Codex for existing callers.
    public var agent: AgentKind = .codex
}

public struct TaskList {
    public let tasks: [TaskRow]
    public let interrupted: [InterruptedRow]
    public var count: Int { tasks.count }
}

public struct TaskSummary {
    static let interruptionLifetime: TimeInterval = 600
    private var losses = [String: InterruptedRow]()
    public init() {}

    /// Interrupted rows remembered by thread id (first-seen time of each loss).
    public var lossCount: Int { losses.count }

    public mutating func collect(states: [String: ThreadState], owners: [String: LockOwner],
                                 daemon: DaemonStatus, titles: [String: String], now: TimeInterval) -> TaskList {
        collect(states: states, owners: owners, daemon: daemon, titles: titles, now: now, lostAt: [:])
    }

    package mutating func collect(states: [String: ThreadState], owners: [String: LockOwner],
                                  daemon: DaemonStatus, titles: [String: String], now: TimeInterval,
                                  lostAt: [String: TimeInterval]) -> TaskList {
        var tasks: [TaskRow] = []
        var interrupted: [InterruptedRow] = []
        losses = losses.filter { states[$0.key]?.turn?.id == $0.value.turnId && owners[$0.key] == nil }
        for (id, state) in states {
            guard id == state.meta.id, state.meta.isIncluded, let turn = state.turn else { continue }
            let directory = URL(fileURLWithPath: state.meta.cwd).lastPathComponent
            let title = titles[id]?.taskTitle.nonempty ?? turn.userTitle ?? state.meta.agentName ?? turn.messageFallback
                ?? "\(directory) · \(id.prefix(8))".taskTitle
            guard let owner = owners[id] else {
                if state.meta.isSubagent { continue }
                let row = losses[id] ?? InterruptedRow(threadId: id, turnId: turn.id, title: title, interruptedAt: lostAt[id] ?? now)
                losses[id] = row
                if now - row.interruptedAt < Self.interruptionLifetime { interrupted.append(row) }
                continue
            }
            let hosting = owner.hosting(meta: state.meta)
            let terminalStatus = hosting == .daemon && daemon.connected
            let approval = terminalStatus && daemon.approvals.contains(id)
            let waiting = turn.waitingForInput || approval || (terminalStatus && daemon.userInput.contains(id))
            var activity = turn.activity(waiting: waiting, approval: approval)
            if !waiting, let quiet = SessionTime.elapsed(since: turn.lastEventAt, now: now), quiet >= 120 {
                activity += " · \(durationText(minutes: quiet / 60))无新记录"
            }
            var row = TaskRow(threadId: id, turnId: turn.id, title: title, hosting: hosting, source: state.meta.isSubagent ? "子代理" : hosting.source,
                              approvalReadable: terminalStatus || hosting == .exec, lastEventAt: turn.lastEventAt,
                              cwd: state.meta.cwd, activity: activity, waiting: waiting, startedAt: turn.startedAt,
                              elapsedSeconds: SessionTime.elapsed(since: turn.startedAt, now: now) ?? 0)
            row.isSubagent = state.meta.isSubagent
            row.parentThreadID = state.meta.parentThreadID
            row.parentTitle = state.meta.parentThreadID.flatMap { titles[$0]?.taskTitle.nonempty }
            row.steps = turn.steps
            row.contextUsage = turn.contextUsage
            row.pendingQuestion = turn.pendingQuestion(waiting: waiting, approval: approval, now: now)
            tasks.append(row)
        }
        tasks.sort {
            if $0.waiting != $1.waiting { return $0.waiting }
            return ($0.startedAt, $0.threadId) < ($1.startedAt, $1.threadId)
        }
        interrupted.sort { ($0.interruptedAt, $0.threadId) > ($1.interruptedAt, $1.threadId) }
        return TaskList(tasks: tasks, interrupted: interrupted)
    }
}

public func elapsedText(startedAt: TimeInterval, now: TimeInterval) -> String {
    guard let seconds = SessionTime.elapsed(since: startedAt, now: now) else { return "—" }
    if seconds < 3600 { return String(format: "%d:%02d", seconds / 60, seconds % 60) }
    return String(format: "%lld:%02d:%02d", Int64(seconds / 3600), (seconds / 60) % 60, seconds % 60)
}
