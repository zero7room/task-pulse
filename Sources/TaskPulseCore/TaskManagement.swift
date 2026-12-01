import Foundation

/// What the collector knows about the process hosting a task (004). Every field is evidence
/// read from the kernel at collection time; nil means "not known", never "no".
public struct HostFacts: Equatable {
    /// Process start, seconds since 1970 (with microseconds). Also guards signals against PID reuse.
    public var startedAt: TimeInterval?
    public var parentPID: Int32?
    /// The process has a controlling terminal.
    public var hasTerminal: Bool?
    /// Daemon threads only: some interactive Codex terminal is still running in the thread's directory
    /// (or was started with this thread id).
    public var terminalAttached: Bool?

    public init(startedAt: TimeInterval? = nil, parentPID: Int32? = nil, hasTerminal: Bool? = nil,
                terminalAttached: Bool? = nil) {
        self.startedAt = startedAt
        self.parentPID = parentPID
        self.hasTerminal = hasTerminal
        self.terminalAttached = terminalAttached
    }
}

/// An interactive Codex terminal (TUI) process that holds no thread lock itself: it is a client
/// of the app-server daemon. Used to tell whether a daemon thread still has a terminal.
public struct TerminalClient: Equatable {
    public let pid: Int32
    public let cwd: String
    public let arguments: [String]
    public init(pid: Int32, cwd: String, arguments: [String]) {
        self.pid = pid
        self.cwd = cwd
        self.arguments = arguments
    }

    /// The thread this terminal shows: same working directory (`-C`/`--cd` wins over the process
    /// directory), or the thread id appears in its arguments (`codex resume <id>`).
    public func matches(threadId: String, cwd thread: String) -> Bool {
        if arguments.contains(threadId) { return true }
        var directory = cwd
        var args = arguments.makeIterator()
        while let arg = args.next() {
            if arg == "-C" || arg == "--cd", let value = args.next() {
                directory = value.hasPrefix("/") ? value : (cwd as NSString).appendingPathComponent(value)
            }
        }
        return Self.normalized(directory) == Self.normalized(thread)
    }

    static func normalized(_ path: String) -> String {
        var path = (path as NSString).standardizingPath
        if path.hasPrefix("/private/") { path.removeFirst("/private".count) }
        return path
    }
}

/// Orphan detection and available controls (004). Pure logic: time, parent PID and other
/// process facts are injected so every rule can be checked without live processes.
public struct TaskManagement {
    /// Waiting for the user longer than this is probably forgotten.
    public static let waitingLimit: TimeInterval = 600
    /// Not waiting and no new record for this long is probably stuck or forgotten.
    public static let quietLimit: TimeInterval = 1800
    /// A running turn reopened by another process (takeover, or a host started after the turn).
    public static let reopenedReason = "本轮由已退出的进程发起，现在的进程只是重新打开了对话，本轮实际已停止"

    /// Whether a row counts as running (menu bar number, `--snapshot` count). A reopened turn has
    /// already stopped: it stays listed with its reason but is not counted. Every other reason
    /// is only a hint and the row still counts.
    public static func isCounted(_ row: TaskRow) -> Bool {
        !row.orphanReasons.contains(reopenedReason)
    }

    /// First host seen for each running turn ("thread/turn"), kept for a day after the row disappears:
    /// a turn whose host died drops out, then comes back when another process reopens the thread.
    private var firstHost = [String: (pid: Int32, seen: TimeInterval)]()

    public init() {}

    /// Fills `orphanReasons` and `controls` on every row. `facts` is keyed by thread id.
    public mutating func annotate(_ rows: [TaskRow], facts: [String: HostFacts], now: TimeInterval) -> [TaskRow] {
        firstHost = firstHost.filter { now - $0.value.seen < 86_400 }
        let result = rows.map { row -> TaskRow in
            var row = row
            if row.isSubagent {
                if row.agent == .claude {
                    row.orphanReasons = Self.orphanReasons(row, facts: nil, now: now)
                    row.controls = Self.controls(row)
                }
                return row
            }
            let key = row.threadId + "/" + row.turnId
            var takenOver = false
            if let pid = row.pid {
                let first = firstHost[key]?.pid ?? pid
                firstHost[key] = (first, now)
                takenOver = first != pid
            }
            row.orphanReasons = Self.orphanReasons(row, facts: facts[row.threadId], takenOver: takenOver, now: now)
            row.controls = Self.controls(row)
            return row
        }
        return result
    }

    /// Reasons, strongest evidence first. Empty means healthy.
    public static func orphanReasons(_ row: TaskRow, facts: HostFacts?, takenOver: Bool = false,
                                     now: TimeInterval) -> [String] {
        var reasons = [String]()
        let facts = facts ?? HostFacts()
        let privateHost = row.agent == .claude || row.hosting == .exec || row.hosting == .terminal
        // A running turn never moves between processes. A host that started after the turn, or
        // a different process holding the lock than the one that ran the turn, only reopened it.
        if row.agent == .codex, takenOver || (facts.startedAt.map { $0 > row.startedAt + 2 } ?? false) {
            reasons.append(reopenedReason)
        }
        if privateHost, facts.parentPID == 1 {
            reasons.append("启动它的终端或程序已退出，进程已被系统收养（父进程为 launchd）")
        }
        if row.agent == .codex, row.hosting == .terminal, facts.hasTerminal == false {
            reasons.append("交互式终端已经没有控制终端，窗口可能已关闭")
        }
        if row.agent == .codex, row.hosting == .daemon, facts.terminalAttached == false {
            reasons.append("没有找到这个目录的 Codex 终端，窗口已关闭，任务仍在后台守护进程里运行")
        }
        let quiet = now - row.lastEventAt
        if row.waiting, quiet >= waitingLimit {
            reasons.append("等你确认已 \(durationText(minutes: Int(quiet / 60)))")
        } else if row.observesActivity, !row.waiting, quiet >= quietLimit {
            reasons.append("\(durationText(minutes: Int(quiet / 60)))没有新记录")
        }
        return reasons
    }

    /// Controls by host. Shared hosts (desktop app-server, app-server daemon) are never signalled.
    public static func controls(_ row: TaskRow) -> [TaskControl] {
        if row.isSubagent {
            return row.agent == .claude && !row.waiting && !row.orphanReasons.isEmpty ? [.dismiss] : []
        }
        if row.agent == .agy { return [] }
        if row.agent == .claude { return row.pid == nil ? [] : [.terminate] }
        switch row.hosting {
        case .client: return [.reveal]
        // interrupt = turn/interrupt; terminate = turn/interrupt plus this thread's background commands.
        case .daemon: return [.interrupt, .terminate]
        // SIGINT makes codex exec record turn_aborted and exit (verified 2026-11-22).
        case .exec: return row.pid == nil ? [] : [.interrupt, .terminate]
        // SIGINT kills the TUI without turn_aborted and leaves its commands running: no interrupt.
        case .terminal: return row.pid == nil ? [] : [.terminate]
        }
    }
}

/// A live process as seen when the user picks a control, compared with the collection record.
public struct ProcessCheck {
    public let pid: Int32
    public let startedAt: TimeInterval
    public let uid: UInt32
    public let executable: String
    public let arguments: [String]
    /// Codex only: the process still holds `<thread>.lock`.
    public let holdsThreadLock: Bool

    public init(pid: Int32, startedAt: TimeInterval, uid: UInt32, executable: String, arguments: [String],
                holdsThreadLock: Bool) {
        self.pid = pid
        self.startedAt = startedAt
        self.uid = uid
        self.executable = executable
        self.arguments = arguments
        self.holdsThreadLock = holdsThreadLock
    }
}

extension TaskManagement {
    /// Why a signal to this process must not be sent, or nil when it is safe.
    /// `recorded` is the PID and start time from the last collection; `live` is nil when the PID is gone.
    public static func signalRefusal(_ row: TaskRow, recorded: (pid: Int32, startedAt: TimeInterval)?,
                                     live: ProcessCheck?, uid: UInt32, ownPID: Int32) -> String? {
        guard !row.isSubagent else { return "子代理由上级会话托管" }
        guard let pid = row.pid else { return "不知道托管这项任务的进程" }
        guard pid > 1, pid != ownPID else { return "拒绝向系统进程发信号" }
        guard let recorded, recorded.pid == pid else { return "任务信息已过期，请等面板刷新后再试" }
        guard let live, live.pid == pid else { return "进程已经退出" }
        guard live.uid == uid else { return "不是当前用户的进程" }
        guard live.startedAt == recorded.startedAt else { return "进程号已被其他进程复用" }
        if Hosting.fromExecutable(live.executable) != nil || live.arguments.contains("app-server") {
            return "这是共享的 Codex 宿主进程，结束它会影响其他对话"
        }
        let name = (live.executable as NSString).lastPathComponent.lowercased()
        switch row.agent {
        case .agy:
            return "\(row.agent.displayName) 任务仅支持监听"
        case .codex:
            guard name.contains("codex") else { return "进程不是 codex" }
            guard live.holdsThreadLock else { return "进程已不再托管这条对话" }
        case .claude:
            guard live.executable.split(separator: "/").contains(where: { $0.lowercased().contains("claude") }) else {
                return "进程不是 claude"
            }
        }
        return nil
    }
}
