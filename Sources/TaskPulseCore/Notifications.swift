import Foundation

// 006: system notifications. Everything that decides *whether* to notify lives here as pure
// functions; the app only delivers what these return.

/// Kinds of notification. All four kinds share `NotificationState` with independent per-kind
/// first-round baselines.
package enum NotificationKind: String, Hashable, CaseIterable {
    case waiting
    case orphan
    case completed
    case interrupted
}

/// The per-task facts a rule needs, taken from one collection round.
package struct NotificationInput: Equatable {
    package let threadId: String
    package let waiting: Bool
    package let title: String
    /// Orphan reasons from `TaskManagement`, strongest first. Empty means healthy.
    package let orphanReasons: [String]
    /// Current turn identifier when available, used to detect back-to-back turn completion.
    package let turnId: String?
    /// A clock gap cannot replace the title or identity of a previously observed turn.
    fileprivate var preserveTurn = false

    package init(threadId: String, waiting: Bool, title: String, orphanReasons: [String] = [],
                 turnId: String? = nil) {
        self.threadId = threadId
        self.waiting = waiting
        self.title = title
        self.orphanReasons = orphanReasons
        self.turnId = turnId
    }

    package init(_ row: TaskRow) {
        self.init(threadId: row.threadId, waiting: row.waiting, title: row.title,
                  orphanReasons: row.orphanReasons, turnId: row.turnId)
    }
}

extension InterruptedRow {
    package init(threadId: String, turnId: String, title: String) {
        self.init(threadId: threadId, turnId: turnId, title: title, interruptedAt: 0)
    }
}

/// Legacy banners name a thread only. New ones also identify its agent on this Mac.
package struct NotificationTarget: Equatable {
    package let threadId: String
    package let agent: AgentKind?

    package init(threadId: String, agent: AgentKind?) {
        self.threadId = threadId
        self.agent = agent
    }

    /// The panel keys rows by thread ID, so duplicates are ambiguous even across columns.
    package func resolve(in tasks: [TaskRow]) -> TaskRow? {
        let matches = tasks.filter { $0.threadId == threadId }
        guard matches.count == 1, let task = matches.first, !task.isSubagent,
              agent == nil || agent == task.agent else { return nil }
        return task
    }
}

package struct PulseNotification: Equatable {
    package let kind: NotificationKind
    package let threadId: String
    package let title: String
    package let body: String
    fileprivate var agent: AgentKind?

    package var userInfo: [String: String] {
        var info = [NotificationRules.threadIdKey: threadId]
        info[NotificationRules.agentKey] = agent?.rawValue
        return info
    }

    /// Stable per task and kind, so a repeat replaces the earlier banner in Notification Center.
    package var identifier: String { "\(kind.rawValue).\(threadId)" }
}

/// Dedup state carried from one round to the next: for each kind, the keys whose condition
/// held last round. A notification fires only on the edge from "not held" to "held".
package struct NotificationState: Equatable {
    fileprivate struct ActiveTask: Equatable {
        let title: String
        let turnId: String?
    }

    /// Kinds whose first round has been seen. Each kind's first round only sets its own
    /// baseline, so a rule run after another one in the same round is not announced early.
    package private(set) var baselinedKinds: Set<NotificationKind> = []
    package private(set) var active: [NotificationKind: Set<String>] = [:]
    fileprivate var activeTasks: [String: ActiveTask] = [:]

    package init() {}

    /// True once any kind has seen its first round.
    package var baselined: Bool { !baselinedKinds.isEmpty }

    /// Total number of remembered (kind, key) pairs.
    package var count: Int { active.values.reduce(0) { $0 + $1.count } }

    /// Records which keys hold `kind` this round and returns the ones that just started to.
    /// Keys absent from `current` are dropped, so vanished threads never linger.
    package mutating func rising(_ kind: NotificationKind, current: Set<String>) -> Set<String> {
        let before = active[kind] ?? []
        active[kind] = current.isEmpty ? nil : current
        return baselinedKinds.insert(kind).inserted ? [] : current.subtracting(before)
    }

    /// Updates the tracked active tasks for `.completed` and returns `(threadId, title)` pairs
    /// whose turn finished normally this round, sorted by `threadId`.
    fileprivate mutating func updateCompleted(
        current: [String: ActiveTask],
        interruptedThreadIds: Set<String>,
        allReadable: Bool
    ) -> [(threadId: String, title: String)] {
        let firstRound = baselinedKinds.insert(.completed).inserted
        if !allReadable {
            for (id, info) in current {
                activeTasks[id] = info
            }
            for id in interruptedThreadIds where current[id] == nil {
                activeTasks.removeValue(forKey: id)
            }
            active[.completed] = activeTasks.isEmpty ? nil : Set(activeTasks.keys)
            return []
        }
        let before = activeTasks
        activeTasks = current
        active[.completed] = current.isEmpty ? nil : Set(current.keys)
        guard !firstRound else { return [] }
        var finished = [(threadId: String, title: String)]()
        for id in before.keys.sorted() {
            guard !interruptedThreadIds.contains(id), let prev = before[id] else { continue }
            if let now = current[id] {
                guard let oldTurn = Self.nonEmpty(prev.turnId),
                      let newTurn = Self.nonEmpty(now.turnId),
                      oldTurn != newTurn else { continue }
                finished.append((id, prev.title))
            } else {
                finished.append((id, prev.title))
            }
        }
        return finished
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// Each store's first successful read establishes its own baseline. Failed reads do not
/// clear it, and must not postpone or swallow edges in a different store.
package struct NotificationTracker {
    private enum Source: Hashable {
        case codex, claude, agy(AGYSessions.Client)
        static let all: [Self] = [.codex, .claude] + AGYSessions.Client.allCases.map(Self.agy)

        init(_ agent: AgentKind, _ threadId: String) {
            switch agent {
            case .codex: self = .codex
            case .claude: self = .claude
            // AGYSessions namespaces imported conversations by store, even for interruptions.
            case .agy: self = .agy(threadId.hasPrefix("agy-desktop/") ? .desktop : .cli)
            }
        }

        var agent: AgentKind {
            switch self {
            case .codex: .codex
            case .claude: .claude
            case .agy: .agy
            }
        }

        func isReadable(_ snapshot: Snapshot) -> Bool {
            switch self {
            case .codex: snapshot.sessionsReadable
            case .claude: snapshot.claudeReadable
            case .agy(let client): !snapshot.unreadableAGYClients.contains(client)
            }
        }
    }

    private struct Key: Hashable {
        let source: Source
        let threadId: String
    }

    private var codexInputs = [String: NotificationInput]()
    private var states = [Source: NotificationState]()
    private struct Active {
        var input: NotificationInput
        let timedReason: String?
        var waitingChangedDuringGap = false
    }
    private var active = [String: Active]()
    private var lost = [String: InterruptedRow]()

    package init() {}

    package mutating func update(_ snapshot: Snapshot, waitingEnabled: Bool, orphanEnabled: Bool,
                                 completedEnabled: Bool, interruptedEnabled: Bool) -> [PulseNotification] {
        let tasks = Dictionary(grouping: snapshot.tasks) { Source($0.agent, $0.threadId) }
        let interruptions = Dictionary(grouping: snapshot.interrupted) { Source($0.agent, $0.threadId) }
        var notes = [(key: Key, note: PulseNotification)]()
        // Include empty, readable stores. An empty result can end a previously active turn.
        for source in Source.all where source.isReadable(snapshot) {
            let current = tasks[source] ?? []
            var rows = interruptions[source] ?? []
            var state = states[source] ?? NotificationState()
            var inputs = source == .claude
                ? claudeInputs(current, interrupted: &rows, unverified: snapshot.unverifiedClaudeIDs, state: &state)
                : current.map(NotificationInput.init)
            if source == .codex {
                // Only trusted notification facts survive a read gap. No task or action is restored.
                let present = Set(inputs.map(\.threadId) + rows.map(\.threadId))
                for (id, gap) in snapshot.codexGaps where !present.contains(id) {
                    switch gap {
                    case .pending:
                        if let prior = codexInputs[id] { inputs.append(prior) }
                    case .discard:
                        state.activeTasks.removeValue(forKey: id)
                    }
                }
                codexInputs = Dictionary(inputs.map { ($0.threadId, $0) }, uniquingKeysWith: { first, _ in first })
            }
            let waiting = NotificationRules.waiting(previous: state, tasks: inputs, enabled: waitingEnabled)
            let orphan = NotificationRules.orphan(previous: waiting.state, tasks: inputs, enabled: orphanEnabled)
            let completed = NotificationRules.completed(previous: orphan.state, tasks: inputs,
                                                        interruptedThreadIds: Set(rows.map(\.threadId)),
                                                        enabled: completedEnabled)
            let interrupted = NotificationRules.interrupted(previous: completed.state, rows: rows, enabled: interruptedEnabled)
            states[source] = interrupted.state
            for var note in waiting.notifications + orphan.notifications + completed.notifications + interrupted.notifications {
                // Completed tasks may already be absent from the new snapshot.
                note.agent = source.agent
                notes.append((Key(source: source, threadId: note.threadId), note))
            }
        }
        guard notes.count > 1 else { return notes.map(\.note) }
        // Preserve the combined snapshot's delivery order, including same IDs from distinct agents.
        let taskOrder = Dictionary(snapshot.tasks.enumerated().map {
            (Key(source: Source($1.agent, $1.threadId), threadId: $1.threadId), $0)
        }, uniquingKeysWith: min)
        let lossOrder = Dictionary(snapshot.interrupted.enumerated().map {
            (Key(source: Source($1.agent, $1.threadId), threadId: $1.threadId), $0)
        }, uniquingKeysWith: min)
        return NotificationKind.allCases.flatMap { kind in
            let order = kind == .interrupted ? lossOrder : taskOrder
            return notes.filter { $0.note.kind == kind }.sorted {
                if kind == .completed { return $0.note.threadId < $1.note.threadId }
                return (order[$0.key] ?? .max) < (order[$1.key] ?? .max)
            }.map(\.note)
        }
    }

    /// Suspended Claude inputs are notification facts only, never task rows or counts.
    private mutating func claudeInputs(_ currentTasks: [TaskRow], interrupted rows: inout [InterruptedRow],
                                       unverified: Set<String>, state: inout NotificationState) -> [NotificationInput] {
        var tasks = [NotificationInput]()
        var next = [String: Active]()
        var nextLost = [String: InterruptedRow]()
        var missing = unverified
        for row in rows {
            missing.remove(row.threadId)
            nextLost[row.threadId] = row
        }
        for row in currentTasks {
            let id = row.threadId
            missing.remove(id)
            let old = active[id]
            let changed = old.map { $0.waitingChangedDuringGap || $0.input.waiting != row.waiting } ?? false
            var current: Active
            if row.observesActivity {
                current = Active(input: NotificationInput(row), timedReason: row.timedOrphanReason)
                if next[id] == nil, let prior = state.activeTasks[id]?.turnId {
                    // ClaudeSummary uses "status-<milliseconds>" only without a transcript turn.
                    let fallback = row.turnId.hasPrefix("status-")
                    if !prior.hasPrefix("status-") {
                        // Compare transcript positions only with other transcript positions.
                        current.input.preserveTurn = fallback
                    } else if !fallback || changed {
                        // First position or a busy/waiting transition: start a fresh clock baseline.
                        // The current row is still active, so a later exit will settle it normally.
                        state.activeTasks.removeValue(forKey: id)
                    }
                }
            } else {
                // Waiting and host changes are still observable. Only the last trusted turn
                // and a time-based reason for the same waiting state survive a clock gap.
                let timed = old?.input.waiting == row.waiting ? old?.timedReason : nil
                var reasons = row.orphanReasons
                if let timed { reasons.append(timed) }
                var input = NotificationInput(threadId: id, waiting: row.waiting, title: row.title, orphanReasons: reasons)
                input.preserveTurn = true
                current = Active(input: input, timedReason: timed, waitingChangedDuringGap: changed)
            }
            if next[id] == nil { next[id] = current }
            tasks.append(current.input)
        }
        for id in missing {
            if let prior = active[id] { next[id] = prior; tasks.append(prior.input) }
            if let prior = lost[id] { nextLost[id] = prior; rows.append(prior) }
        }
        active = next
        lost = nextLost
        return tasks
    }
}

package enum NotificationRules {
    /// UserDefaults key of the "等你确认" panel switch.
    package static let waitingKey = "notifyWaiting"
    /// UserDefaults key of the "可能被遗忘" panel switch; unset means on, like `waitingKey`.
    package static let orphanKey = "notifyOrphan"
    /// UserDefaults key of the "本轮结束" panel switch; unset means on.
    package static let completedKey = "notifyCompleted"
    /// UserDefaults key of the "异常中断" panel switch; unset means on.
    package static let interruptedKey = "notifyInterrupted"
    /// `userInfo` key carrying the notification's target `threadId` for click-to-focus.
    package static let threadIdKey = "threadId"
    package static let agentKey = "agent"

    package static func target(userInfo: [AnyHashable: Any], identifier: String) -> NotificationTarget? {
        guard let id = targetThreadId(userInfo: userInfo, identifier: identifier) else { return nil }
        guard let source = userInfo[agentKey] else { return NotificationTarget(threadId: id, agent: nil) }
        // An unrecognized source is not a legacy notification.
        guard let raw = source as? String, let agent = AgentKind(rawValue: raw) else { return nil }
        return NotificationTarget(threadId: id, agent: agent)
    }

    /// The switch value from a raw UserDefaults object; anything but a stored Bool means on.
    package static func enabled(_ stored: Any?) -> Bool { stored as? Bool ?? true }

    /// UNUserNotificationCenter needs an app bundle; a bare binary (swift run, --snapshot) has none.
    package static func canDeliver(bundleIdentifier: String?) -> Bool {
        !(bundleIdentifier?.trimmingCharacters(in: .whitespaces).isEmpty ?? true)
    }

    /// 013: extracts the target `threadId` from a delivered notification's `userInfo`, falling back
    /// to parsing its `"<kind>.<threadId>"` identifier when `userInfo` is absent or unusable.
    package static func targetThreadId(userInfo: [AnyHashable: Any], identifier: String) -> String? {
        if let id = (userInfo[threadIdKey] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !id.isEmpty {
            return id
        }
        guard let dot = identifier.firstIndex(of: ".") else { return nil }
        let prefix = String(identifier[..<dot])
        guard NotificationKind(rawValue: prefix) != nil else { return nil }
        let suffix = String(identifier[identifier.index(after: dot)...])
        guard !suffix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return suffix
    }

    /// One round of the "等你确认" rule. The state is advanced even while switched off, so turning
    /// the switch on does not announce tasks that were already waiting.
    package static func waiting(previous: NotificationState, tasks: [NotificationInput],
                                enabled: Bool) -> (notifications: [PulseNotification], state: NotificationState) {
        var state = previous
        let current = Set(tasks.lazy.filter(\.waiting).map(\.threadId))
        let rising = state.rising(.waiting, current: current)
        guard enabled, !rising.isEmpty else { return ([], state) }
        var seen = Set<String>()
        let notes = tasks.compactMap { task -> PulseNotification? in
            guard rising.contains(task.threadId), seen.insert(task.threadId).inserted else { return nil }
            return PulseNotification(kind: .waiting, threadId: task.threadId, title: "等你确认",
                                     body: "「\(displayName(task.title))」需要你确认后才能继续")
        }
        return (notes, state)
    }

    /// One round of the "可能被遗忘" rule, edge-triggered per (task, reason). A reason whose only
    /// change is its duration ("31 分钟" to "32 分钟") counts as the same reason. At most one
    /// notification per task per round, naming the first newly appeared reason. Like `waiting`,
    /// the state is advanced while switched off and the first round only sets the baseline.
    package static func orphan(previous: NotificationState, tasks: [NotificationInput],
                               enabled: Bool) -> (notifications: [PulseNotification], state: NotificationState) {
        var state = previous
        let current = Set(tasks.flatMap { task in task.orphanReasons.map { reasonKey(task.threadId, $0) } })
        let rising = state.rising(.orphan, current: current)
        guard enabled, !rising.isEmpty else { return ([], state) }
        var seen = Set<String>()
        let notes = tasks.compactMap { task -> PulseNotification? in
            guard let reason = task.orphanReasons.first(where: { rising.contains(reasonKey(task.threadId, $0)) }),
                  seen.insert(task.threadId).inserted else { return nil }
            return PulseNotification(kind: .orphan, threadId: task.threadId, title: "可能被遗忘",
                                     body: "「\(displayName(task.title))」：\(reason)")
        }
        return (notes, state)
    }

    /// One round of the "本轮结束" rule. Fires when a previously active thread leaves `tasks`
    /// without appearing in `interruptedThreadIds`, or stays active with a different non-empty
    /// `turnId`. When `allReadable` is false, missing tasks are not treated as completed.
    package static func completed(
        previous: NotificationState,
        tasks: [NotificationInput],
        interruptedThreadIds: Set<String> = [],
        allReadable: Bool = true,
        enabled: Bool
    ) -> (notifications: [PulseNotification], state: NotificationState) {
        var state = previous
        var current = [String: NotificationState.ActiveTask]()
        current.reserveCapacity(tasks.count)
        for task in tasks where current[task.threadId] == nil {
            if task.preserveTurn, let prior = previous.activeTasks[task.threadId], prior.turnId != nil {
                current[task.threadId] = prior
            } else {
                current[task.threadId] = NotificationState.ActiveTask(title: task.title, turnId: task.turnId)
            }
        }
        let finished = state.updateCompleted(
            current: current,
            interruptedThreadIds: interruptedThreadIds,
            allReadable: allReadable
        )
        guard enabled, !finished.isEmpty else { return ([], state) }
        let notes = finished.map { item in
            PulseNotification(kind: .completed, threadId: item.threadId, title: "本轮结束",
                              body: "「\(displayName(item.title))」已完成本轮")
        }
        return (notes, state)
    }

    /// One round of the "异常中断" rule, edge-triggered per (task, turn). A row lingering in the
    /// interrupted list notifies once; a later turn of the same thread that interrupts again
    /// notifies again. At most one notification per thread per round, ordered as in `rows`.
    package static func interrupted(
        previous: NotificationState,
        rows: [InterruptedRow],
        enabled: Bool
    ) -> (notifications: [PulseNotification], state: NotificationState) {
        var state = previous
        let current = Set(rows.map { interruptedKey($0.threadId, $0.turnId) })
        let rising = state.rising(.interrupted, current: current)
        guard enabled, !rising.isEmpty else { return ([], state) }
        var seen = Set<String>()
        let notes = rows.compactMap { row -> PulseNotification? in
            guard rising.contains(interruptedKey(row.threadId, row.turnId)),
                  seen.insert(row.threadId).inserted else { return nil }
            return PulseNotification(kind: .interrupted, threadId: row.threadId, title: "异常中断",
                                     body: "「\(displayName(row.title))」：\(row.reason)")
        }
        return (notes, state)
    }

    /// Dedup key of one (task, reason) pair. Durations are masked so a growing count is not new.
    package static func reasonKey(_ threadId: String, _ reason: String) -> String {
        let masked = reason.replacingOccurrences(of: "[0-9]+ 小时( [0-9]+ 分钟)?|[0-9]+ 分钟", with: "#",
                                                 options: .regularExpression)
        return threadId + "\u{1F}" + masked
    }

    private static func interruptedKey(_ threadId: String, _ turnId: String) -> String {
        threadId + "\u{1F}" + turnId
    }

    private static func displayName(_ title: String) -> String {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "未命名任务" : name
    }
}
