import Foundation

// 006: system notifications. Everything that decides *whether* to notify lives here as pure
// functions; the app only delivers what these return.

/// Kinds of notification. `waiting` shipped first in 006, `orphan` follows; later kinds reuse
/// the same `NotificationState` buckets.
package enum NotificationKind: String, Hashable, CaseIterable {
    case waiting
    case orphan
}

/// The per-task facts a rule needs, taken from one collection round.
package struct NotificationInput: Equatable {
    package let threadId: String
    package let waiting: Bool
    package let title: String
    /// 004 orphan reasons, strongest first. Empty means healthy.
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
/// held last round (a thread id, or a thread id plus reason for `orphan`). A notification fires
/// only on the edge from "not held" to "held".
package struct NotificationState: Equatable {
    /// Kinds whose first round has been seen; that round only sets the baseline. Kept per kind
    /// so running one rule never baselines another that shares this state.
    package private(set) var baselinedKinds: Set<NotificationKind> = []
    package private(set) var active: [NotificationKind: Set<String>] = [:]

    package init() {}

    /// True once any rule has finished a round.
    package var baselined: Bool { !baselinedKinds.isEmpty }

    /// Total number of remembered (kind, key) pairs.
    package var count: Int { active.values.reduce(0) { $0 + $1.count } }

    /// Records which keys hold `kind` this round and returns the ones that just started to.
    /// Keys absent from `current` are dropped, so vanished threads never linger.
    package mutating func rising(_ kind: NotificationKind, current: Set<String>) -> Set<String> {
        let before = active[kind] ?? []
        active[kind] = current.isEmpty ? nil : current
        return baselinedKinds.contains(kind) ? current.subtracting(before) : []
    }

    package mutating func finishRound(_ kind: NotificationKind) { baselinedKinds.insert(kind) }
}

package enum NotificationRules {
    /// UserDefaults key of the panel switch.
    package static let waitingKey = "notifyWaiting"
    /// UserDefaults key of the "可能被遗忘时通知" switch; independent of `waitingKey`.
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
        state.finishRound(.waiting)
        guard enabled, !rising.isEmpty else { return ([], state) }
        var seen = Set<String>()
        let notes = tasks.compactMap { task -> PulseNotification? in
            guard rising.contains(task.threadId), seen.insert(task.threadId).inserted else { return nil }
            return PulseNotification(kind: .waiting, threadId: task.threadId, title: "等你确认",
                                     body: "「\(displayName(task.title))」需要你确认后才能继续")
        }
        return (notes, state)
    }

    /// One round of the "可能被遗忘" rule, edge-triggered per (task, reason): a task notifies when
    /// a reason it did not have last round appears, once per round, naming the first such reason.
    /// Like `waiting`, the state advances while switched off so nothing is replayed on switch-on.
    package static func orphan(previous: NotificationState, tasks: [NotificationInput],
                               enabled: Bool) -> (notifications: [PulseNotification], state: NotificationState) {
        var state = previous
        var current = Set<String>()
        for task in tasks {
            // Blank reasons carry nothing to show; they never count as a reason.
            for reason in task.orphanReasons where !isBlank(reason) { current.insert(orphanKey(task.threadId, reason)) }
        }
        let rising = state.rising(.orphan, current: current)
        state.finishRound(.orphan)
        guard enabled, !rising.isEmpty else { return ([], state) }
        var seen = Set<String>()
        let notes = tasks.compactMap { task -> PulseNotification? in
            guard let reason = task.orphanReasons.first(where: { !isBlank($0) && rising.contains(orphanKey(task.threadId, $0)) }),
                  seen.insert(task.threadId).inserted else { return nil }
            let text = reason.trimmingCharacters(in: .whitespacesAndNewlines)
            return PulseNotification(kind: .orphan, threadId: task.threadId, title: "可能被遗忘",
                                     body: "「\(displayName(task.title))」：\(text)")
        }
        return (notes, state)
    }

    /// Identity of a reason across rounds. Reasons such as "等你确认已 12 分钟" or
    /// "1 小时 5 分钟没有新记录" embed an elapsed time that changes every minute; digits,
    /// whitespace and the duration units are dropped so the same reason keeps the same key.
    package static func orphanReasonKey(_ reason: String) -> String {
        var text = reason.replacingOccurrences(of: "小时", with: "").replacingOccurrences(of: "分钟", with: "")
        text.removeAll { $0.isNumber || $0.isWhitespace }
        return text
    }

    private static func orphanKey(_ threadId: String, _ reason: String) -> String {
        threadId + "\u{1F}" + orphanReasonKey(reason)
    }

    private static func isBlank(_ text: String) -> Bool {
        text.allSatisfy { $0.isWhitespace || $0.isNewline }
    }

    private static func displayName(_ title: String) -> String {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "未命名任务" : name
    }
}
