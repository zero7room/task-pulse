import Foundation

// 006: system notifications. Everything that decides *whether* to notify lives here as pure
// functions; the app only delivers what these return.

/// Kinds of notification. `waiting` shipped first; `orphan` reuses the same `NotificationState`
/// buckets, as will the turn-ended and interrupted kinds planned later.
package enum NotificationKind: String, Hashable, CaseIterable {
    case waiting
    case orphan
}

/// The per-task facts a rule needs, taken from one collection round.
package struct NotificationInput: Equatable {
    package let threadId: String
    package let waiting: Bool
    package let title: String
    /// Orphan reasons from `TaskManagement`, strongest first. Empty means healthy.
    package let orphanReasons: [String]

    package init(threadId: String, waiting: Bool, title: String, orphanReasons: [String] = []) {
        self.threadId = threadId
        self.waiting = waiting
        self.title = title
        self.orphanReasons = orphanReasons
    }

    package init(_ row: TaskRow) {
        self.init(threadId: row.threadId, waiting: row.waiting, title: row.title, orphanReasons: row.orphanReasons)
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

/// Dedup state carried from one round to the next: for each kind, the keys whose condition
/// held last round. A notification fires only on the edge from "not held" to "held".
package struct NotificationState: Equatable {
    /// Kinds whose first round has been seen. Each kind's first round only sets its own
    /// baseline, so a rule run after another one in the same round is not announced early.
    package private(set) var baselinedKinds: Set<NotificationKind> = []
    package private(set) var active: [NotificationKind: Set<String>] = [:]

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
}

package enum NotificationRules {
    /// UserDefaults key of the "等你确认" panel switch.
    package static let waitingKey = "notifyWaiting"
    /// UserDefaults key of the "可能被遗忘" panel switch; unset means on, like `waitingKey`.
    package static let orphanKey = "notifyOrphan"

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

    /// Dedup key of one (task, reason) pair. Durations are masked so a growing count is not new.
    package static func reasonKey(_ threadId: String, _ reason: String) -> String {
        let masked = reason.replacingOccurrences(of: "[0-9]+ 小时( [0-9]+ 分钟)?|[0-9]+ 分钟", with: "#",
                                                 options: .regularExpression)
        return threadId + "\u{1F}" + masked
    }

    private static func displayName(_ title: String) -> String {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "未命名任务" : name
    }
}
