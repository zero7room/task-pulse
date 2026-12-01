import Foundation
import Observation
import TaskPulseCore
import UserNotifications

/// 006: delivers the notifications `NotificationRules` decides on. Only built by AppDelegate,
/// so `--snapshot` and taskpulse-check never reach it. Without a bundle identifier (a bare
/// `swift run` binary) UNUserNotificationCenter is never touched.
@Observable final class WaitingNotifier: NSObject, UNUserNotificationCenterDelegate {
    /// Panel switch, stored in UserDefaults; on by default.
    var enabled: Bool {
        didSet { defaults.set(enabled, forKey: NotificationRules.waitingKey) }
    }
    /// "可能被遗忘" switch, stored in UserDefaults; on by default and independent of `enabled`.
    var orphanEnabled: Bool {
        didSet { defaults.set(orphanEnabled, forKey: NotificationRules.orphanKey) }
    }
    /// "本轮结束" switch, stored in UserDefaults; on by default and independent of other switches.
    var completedEnabled: Bool {
        didSet { defaults.set(completedEnabled, forKey: NotificationRules.completedKey) }
    }
    /// "异常中断" switch, stored in UserDefaults; on by default and independent of other switches.
    var interruptedEnabled: Bool {
        didSet { defaults.set(interruptedEnabled, forKey: NotificationRules.interruptedKey) }
    }
    /// The user turned TaskPulse notifications off in System Settings.
    private(set) var denied = false
    let available: Bool

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var state = NotificationState()
    @ObservationIgnored private var authorized: Bool?
    @ObservationIgnored private var pending: [PulseNotification] = []
    @ObservationIgnored private var asking = false
    /// 013: called on the main queue when the user clicks a delivered TaskPulse notification.
    @ObservationIgnored var onOpenTask: ((String) -> Void)?

    init(defaults: UserDefaults = .standard, bundleIdentifier: String? = Bundle.main.bundleIdentifier) {
        self.defaults = defaults
        enabled = NotificationRules.enabled(defaults.object(forKey: NotificationRules.waitingKey))
        orphanEnabled = NotificationRules.enabled(defaults.object(forKey: NotificationRules.orphanKey))
        completedEnabled = NotificationRules.enabled(defaults.object(forKey: NotificationRules.completedKey))
        interruptedEnabled = NotificationRules.enabled(defaults.object(forKey: NotificationRules.interruptedKey))
        available = NotificationRules.canDeliver(bundleIdentifier: bundleIdentifier)
        super.init()
        if available {
            UNUserNotificationCenter.current().delegate = self
        }
    }

    /// Called on the main queue for every published snapshot.
    func update(_ snapshot: Snapshot?) {
        guard let snapshot else { return }
        let tasks = snapshot.tasks.map(NotificationInput.init)
        let waiting = NotificationRules.waiting(previous: state, tasks: tasks, enabled: enabled && available)
        let orphan = NotificationRules.orphan(previous: waiting.state, tasks: tasks,
                                              enabled: orphanEnabled && available)
        let completed = NotificationRules.completed(
            previous: orphan.state,
            tasks: tasks,
            interruptedThreadIds: Set(snapshot.interrupted.map(\.threadId)),
            allReadable: snapshot.count != nil,
            enabled: completedEnabled && available
        )
        let interrupted = NotificationRules.interrupted(
            previous: completed.state,
            rows: snapshot.interrupted,
            enabled: interruptedEnabled && available
        )
        state = interrupted.state
        let notes = waiting.notifications + orphan.notifications + completed.notifications + interrupted.notifications
        guard !notes.isEmpty else { return }
        pending.append(contentsOf: notes)
        deliver()
    }

    /// Asks for permission the first time something is to be sent, then flushes the queue.
    private func deliver() {
        // Bundle guard: a bare binary must never reach UNUserNotificationCenter.
        guard available else { pending.removeAll(); return }
        let center = UNUserNotificationCenter.current()
        switch authorized {
        case true?:
            let notes = pending
            pending.removeAll()
            for note in notes {
                let content = UNMutableNotificationContent()
                content.title = note.title
                content.body = note.body
                content.sound = .default
                content.userInfo = [NotificationRules.threadIdKey: note.threadId]
                center.add(UNNotificationRequest(identifier: note.identifier, content: content, trigger: nil))
            }
        case false?:
            pending.removeAll()
        case nil:
            guard !asking else { return }
            asking = true
            center.delegate = self
            center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    asking = false
                    authorized = granted
                    denied = !granted
                    deliver()
                }
            }
        }
    }

    /// TaskPulse is a menu bar app; show the banner even while its panel has focus.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    /// 013: clicking a TaskPulse notification opens the panel and focuses the task.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        defer { completionHandler() }
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        let request = response.notification.request
        guard let threadId = NotificationRules.targetThreadId(
            userInfo: request.content.userInfo,
            identifier: request.identifier
        ) else { return }
        DispatchQueue.main.async { [weak self] in
            self?.onOpenTask?(threadId)
        }
    }
}
