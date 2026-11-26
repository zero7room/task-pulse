import Foundation

// 006: system notifications. Everything that decides *whether* to notify lives here as pure
// functions; the app only delivers what these return.

/// Kinds of notification. Only `waiting` ships in 006; the turn-ended, interrupted and orphan
/// kinds planned later reuse the same `NotificationState` buckets.
package enum NotificationKind: String, Hashable, CaseIterable {
    case waiting
}

/// The per-task facts a rule needs, taken from one collection round.
package struct NotificationInput: Equatable {
    package let threadId: String
    package let waiting: Bool
    package let title: String

    package init(threadId: String, waiting: Bool, title: String) {
        self.threadId = threadId
        self.waiting = waiting
        self.title = title
    }

    package init(_ row: TaskRow) {
        self.init(threadId: row.threadId, waiting: row.waiting, title: row.title)
    }
}

package struct PulseNotification: Equatable {
    package let kind: NotificationKind
    package let threadId: String
    package let title: String
    package let body: String
    /// Stable per task and kind, so a repeat replaces the earlier banner in Notification Center.
    package var identifier: String { "\(kind.rawValue).\(threadId)" }
}

/// Dedup state carried from one round to the next: for each kind, the tasks whose condition
/// held last round. A notification fires only on the edge from "not held" to "held".
package struct NotificationState: Equatable {
    /// False until the first round has been seen; that round only sets the baseline.
    package private(set) var baselined = false
    package private(set) var active: [NotificationKind: Set<String>] = [:]

    package init() {}

    /// Total number of remembered (kind, task) pairs.
    package var count: Int { active.values.reduce(0) { $0 + $1.count } }

    /// Records which tasks hold `kind` this round and returns the ones that just started to.
    /// Tasks absent from `current` are dropped, so vanished threads never linger.
    package mutating func rising(_ kind: NotificationKind, current: Set<String>) -> Set<String> {
        let before = active[kind] ?? []
        active[kind] = current.isEmpty ? nil : current
        return baselined ? current.subtracting(before) : []
    }

    package mutating func finishRound() { baselined = true }
}

package enum NotificationRules {
    /// UserDefaults key of the panel switch.
    package static let waitingKey = "notifyWaiting"

    /// The switch value from a raw UserDefaults object; anything but a stored Bool means on.
    package static func enabled(_ stored: Any?) -> Bool { stored as? Bool ?? true }

    /// UNUserNotificationCenter needs an app bundle; a bare binary (swift run, --snapshot) has none.
    package static func canDeliver(bundleIdentifier: String?) -> Bool {
        !(bundleIdentifier?.trimmingCharacters(in: .whitespaces).isEmpty ?? true)
    }

    /// One round of the "等你确认" rule. The state is advanced even while switched off, so turning
    /// the switch on does not announce tasks that were already waiting.
    package static func waiting(previous: NotificationState, tasks: [NotificationInput],
                                enabled: Bool) -> (notifications: [PulseNotification], state: NotificationState) {
        var state = previous
        let current = Set(tasks.lazy.filter(\.waiting).map(\.threadId))
        let rising = state.rising(.waiting, current: current)
        state.finishRound()
        guard enabled, !rising.isEmpty else { return ([], state) }
        var seen = Set<String>()
        let notes = tasks.compactMap { task -> PulseNotification? in
            guard rising.contains(task.threadId), seen.insert(task.threadId).inserted else { return nil }
            let name = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
            return PulseNotification(kind: .waiting, threadId: task.threadId, title: "等你确认",
                                     body: "「\(name.isEmpty ? "未命名任务" : name)」需要你确认后才能继续")
        }
        return (notes, state)
    }
}
