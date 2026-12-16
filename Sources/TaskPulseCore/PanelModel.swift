import Foundation

// Panel information hierarchy.
// The UI renders these values as given; it does not group, sort or word anything itself.

/// Where a task sits on the panel. Declaration order is the top-to-bottom order.
public enum PanelGroup: Int, CaseIterable, Comparable {
    case waiting, forgotten, running

    /// First matching rule wins: waiting beats forgotten, even when reasons are present.
    public init(_ row: TaskRow) {
        if row.waiting { self = .waiting }
        else if !row.orphanReasons.isEmpty { self = .forgotten }
        else { self = .running }
    }

    public var name: String {
        switch self {
        case .waiting: return "等你确认"
        case .forgotten: return "可能被遗忘"
        case .running: return "运行中"
        }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    /// Order inside the group. Keys are record times and the thread id only, never the
    /// collection time, so the same rows sort the same way on every refresh.
    public func precedes(_ lhs: TaskRow, _ rhs: TaskRow) -> Bool {
        switch self {
        case .waiting, .forgotten:
            return (lhs.lastEventAt, lhs.startedAt, lhs.threadId) < (rhs.lastEventAt, rhs.startedAt, rhs.threadId)
        case .running:
            return (lhs.startedAt, lhs.threadId) < (rhs.startedAt, rhs.threadId)
        }
    }
}

/// One task as the panel shows it: the row plus the fields worded by Core.
public struct PanelRow: Identifiable, Equatable {
    public let task: TaskRow
    public let group: PanelGroup
    /// Last component of the working directory.
    public let directory: String
    /// Current activity without the collector's "N 分钟无新记录" suffix (shown as `quiet`).
    public let activity: String
    /// "N 分钟无新记录": only when not waiting and at least two minutes since the last record.
    public let quiet: String?
    /// The list names the first reason only. Keep the clock if it isn't that reason.
    package let summaryQuiet: String?
    /// Details and VoiceOver show every reason and need the quiet duration only once.
    package let statusActivity: String
    /// Where to go to answer a waiting task.
    public let waitingHint: String?
    /// First reason the task may be forgotten, plus how many more there are.
    public let forgottenHint: String?
    /// How long since the last observed record, e.g. "刚刚有新记录" or "3 分钟前有新记录".
    public let lastEvent: String?
    package var recentSteps: [Step] { task.agent == .claude ? task.claudeSteps : task.steps }
    package var contextUsage: ContextUsage? { task.contextUsage }

    public var id: String { task.id }

    /// Seconds without a new record before the row says so (unchanged from 001).
    public static let quietAfter: TimeInterval = 120

    public init(_ task: TaskRow, now: TimeInterval) {
        self.task = task
        group = PanelGroup(task)
        directory = URL(fileURLWithPath: task.cwd).lastPathComponent
        // Only Codex and Claude append quiet notes, never while waiting. Else a
        // lookalike suffix belongs to the command or activity itself.
        activity = task.waiting || task.agent == .agy ? task.activity : Self.strippingQuiet(task.activity)
        if task.observesActivity, !task.waiting, let silent = SessionTime.elapsed(since: task.lastEventAt, now: now),
           TimeInterval(silent) >= Self.quietAfter {
            let duration = durationText(minutes: silent / 60)
            let note = "\(duration)无新记录"
            quiet = note
            // Claude children get the reasons but no notification metadata.
            let timed = task.agent == .claude && task.isSubagent ? "\(duration)没有新记录" : task.timedOrphanReason
            summaryQuiet = timed != nil && task.orphanReasons.first == timed ? nil : note
            statusActivity = task.orphanReasons.contains(where: { $0 == timed }) ? activity : "\(activity) · \(note)"
        } else {
            quiet = nil
            summaryQuiet = nil
            // With no separate quiet note a trailing time can be literal command text.
            statusActivity = task.activity
        }
        if !task.waiting {
            waitingHint = nil
        } else if task.agent == .claude && (task.hosting == .exec || task.source == "Claude · 后台") {
            waitingHint = "回应后继续"
        } else {
            waitingHint = task.hosting == .client ? "回到客户端回应后继续" : "回到终端窗口确认后继续"
        }
        if let first = task.orphanReasons.first {
            let extra = task.orphanReasons.count - 1
            forgottenHint = extra > 0 ? "\(first)，另有 \(extra) 条" : first
        } else {
            forgottenHint = nil
        }
        lastEvent = Self.recencyText(since: task.lastEventAt, now: now, observesActivity: task.observesActivity)
    }

    /// Words how long ago `lastEventAt` was, formatted via `durationText(minutes:)`.
    public static func recencyText(since lastEventAt: TimeInterval, now: TimeInterval,
                                   observesActivity: Bool = true) -> String? {
        guard observesActivity, lastEventAt > 0,
              let seconds = SessionTime.elapsed(since: lastEventAt, now: now) else { return nil }
        let minutes = seconds / 60
        return minutes < 1 ? "刚刚有新记录" : "\(durationText(minutes: minutes))前有新记录"
    }

    /// Compact single-line session identifier for details; preserves any `<agent>/` prefix.
    public static func shortSessionID(_ threadId: String) -> String {
        if let slash = threadId.firstIndex(of: "/") {
            let prefix = threadId[...slash]
            let tail = threadId[threadId.index(after: slash)...]
            return tail.count > 16 ? String(prefix) + String(tail.prefix(12)) + "…" : threadId
        }
        return threadId.count > 16 ? String(threadId.prefix(16)) + "…" : threadId
    }

    private static func strippingQuiet(_ text: String) -> String {
        guard let range = text.range(of: " · ", options: .backwards),
              text[range.upperBound...].hasSuffix("无新记录") else { return text }
        return String(text[..<range.lowerBound])
    }
}

/// A non-empty group with its rows in display order.
public struct PanelSection: Identifiable, Equatable {
    public let group: PanelGroup
    public let rows: [PanelRow]
    /// "等你确认 N" and so on; nil when running tasks are the only group.
    public let title: String?
    public var id: PanelGroup { group }
}

/// The task list as the panel lays it out: groups top to bottom, rows in stable order.
public struct PanelModel: Equatable {
    public let sections: [PanelSection]

    /// Codex and Claude rows are merged before grouping; input order does not matter.
    public init(tasks: [TaskRow], now: TimeInterval) {
        let grouped = Dictionary(grouping: tasks, by: { PanelGroup($0) })
        let present = PanelGroup.allCases.filter { grouped[$0] != nil }
        let titled = present != [.running]
        sections = present.map { group in
            let rows = grouped[group, default: []].sorted(by: group.precedes).map { PanelRow($0, now: now) }
            return PanelSection(group: group, rows: rows, title: titled ? "\(group.name) \(rows.count)" : nil)
        }
    }

    /// All rows in display order (keyboard selection follows this order).
    public var rows: [PanelRow] { sections.flatMap(\.rows) }
}
