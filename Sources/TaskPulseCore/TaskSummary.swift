import Foundation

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
public enum AgentKind: String, Encodable, Equatable { case codex, claude }

/// An action the user may take on a task. Contract shared by 004 (management) and the UI.
/// The UI shows only the controls listed on a row; 004 decides which apply and performs them.
public enum TaskControl: String, Encodable, Equatable, CaseIterable {
    /// Stop the current turn; the conversation stays (daemon turn/interrupt, or SIGINT where verified).
    case interrupt
    /// End the hosting process. Destructive: the UI must confirm first.
    case terminate
    /// Bring the owning window/app forward (e.g. codex://threads/<id> for the desktop client).
    case reveal
}

public struct TaskRow: Encodable, Identifiable, Equatable {
    public var id: String { threadId }
    /// Codex or Claude. Defaults to Codex for existing callers.
    public var agent: AgentKind = .codex
    /// Process that hosts this task, when known.
    public var pid: Int32?
    /// Human-readable reasons this task may be forgotten (empty = healthy). Filled by 004.
    public var orphanReasons: [String] = []
    /// Controls available for this task. Filled by 004.
    public var controls: [TaskControl] = []
    /// Recent steps of the current Codex turn, oldest first (007); set (possibly empty) for every Codex row.
    /// Nil for Claude rows, so their snapshot JSON has no `steps` key (Claude steps stay out of the snapshot).
    /// Memory only: encoded in `--snapshot`, never mapped onto the LAN wire model.
    /// Not part of `==`: no visible row content depends on it yet, so it must not trigger republishing.
    public var steps: [Step]?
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
        return approvalReadable ? details : details + "\n此任务的命令审批状态无法读取"
    }

    // elapsedSeconds is a sample of the panel clock, not a change to the task.
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.threadId == rhs.threadId && lhs.turnId == rhs.turnId && lhs.title == rhs.title
            && lhs.hosting == rhs.hosting && lhs.source == rhs.source && lhs.approvalReadable == rhs.approvalReadable
            && lhs.cwd == rhs.cwd && lhs.activity == rhs.activity && lhs.waiting == rhs.waiting
            && lhs.startedAt == rhs.startedAt && lhs.lastEventAt == rhs.lastEventAt
            && lhs.agent == rhs.agent && lhs.pid == rhs.pid && lhs.orphanReasons == rhs.orphanReasons
            && lhs.controls == rhs.controls
    }
}

public struct InterruptedRow: Encodable, Identifiable, Equatable {
    public var id: String { threadId }
    public let threadId: String
    public let turnId: String
    public let title: String
    public let interruptedAt: TimeInterval
    public let reason = "进程已退出，未正常结束"
    /// Codex or Claude. Added by 003; defaults to Codex for existing callers.
    public var agent: AgentKind = .codex
}

public struct TaskList {
    public let tasks: [TaskRow]
    public let interrupted: [InterruptedRow]
    public var count: Int { tasks.count }
}

public struct TaskSummary {
    private var losses = [String: InterruptedRow]()
    public init() {}

    /// Interrupted rows remembered by thread id (first-seen time of each loss).
    public var lossCount: Int { losses.count }

    public mutating func collect(states: [String: ThreadState], owners: [String: LockOwner],
                                 daemon: DaemonStatus, titles: [String: String], now: TimeInterval) -> TaskList {
        var tasks: [TaskRow] = []
        var interrupted: [InterruptedRow] = []
        losses = losses.filter { states[$0.key]?.turn?.id == $0.value.turnId && owners[$0.key] == nil }
        for (id, state) in states {
            guard id == state.meta.id, state.meta.isIncluded, let turn = state.turn else { continue }
            let directory = URL(fileURLWithPath: state.meta.cwd).lastPathComponent
            let title = titles[id]?.taskTitle.nonempty ?? turn.userTitle ?? turn.messageFallback
                ?? "\(directory) · \(id.prefix(8))".taskTitle
            guard let owner = owners[id] else {
                let row = losses[id] ?? InterruptedRow(threadId: id, turnId: turn.id, title: title, interruptedAt: now)
                losses[id] = row
                if now - row.interruptedAt < 600 { interrupted.append(row) }
                continue
            }
            let hosting = owner.hosting(meta: state.meta)
            let terminalStatus = hosting == .daemon && daemon.connected
            let approval = terminalStatus && daemon.approvals.contains(id)
            let waiting = turn.waitingForInput || approval || (terminalStatus && daemon.userInput.contains(id))
            var activity = turn.activity(waiting: waiting, approval: approval)
            let quiet = now - turn.lastEventAt
            if !waiting, quiet >= 120 { activity += " · \(durationText(minutes: Int(quiet / 60)))无新记录" }
            var row = TaskRow(threadId: id, turnId: turn.id, title: title, hosting: hosting, source: hosting.source,
                              approvalReadable: terminalStatus || hosting == .exec, lastEventAt: turn.lastEventAt,
                              cwd: state.meta.cwd, activity: activity, waiting: waiting, startedAt: turn.startedAt,
                              elapsedSeconds: max(0, Int((now - turn.startedAt).rounded(.down))))
            row.steps = turn.steps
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
    let seconds = max(0, Int((now - startedAt).rounded(.down)))
    if seconds < 3600 { return String(format: "%d:%02d", seconds / 60, seconds % 60) }
    return String(format: "%d:%02d:%02d", seconds / 3600, (seconds / 60) % 60, seconds % 60)
}
