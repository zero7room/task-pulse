import Foundation
import TaskPulseCore

/// 006: the "等你确认" notification rule. Pure Core functions only; nothing here reaches
/// UNUserNotificationCenter.
func checkNotifications() {
    func task(_ id: String, _ waiting: Bool, _ title: String = "整理花期记录") -> NotificationInput {
        NotificationInput(threadId: id, waiting: waiting, title: title)
    }
    /// Runs the rule over consecutive rounds and returns each round's notifications.
    func rounds(_ list: [[NotificationInput]], enabled: Bool = true,
                from start: NotificationState = NotificationState()) -> ([[PulseNotification]], NotificationState) {
        var state = start
        var out = [[PulseNotification]]()
        for tasks in list {
            let round = NotificationRules.waiting(previous: state, tasks: tasks, enabled: enabled)
            out.append(round.notifications)
            state = round.state
        }
        return (out, state)
    }

    let (turnOn, _) = rounds([[task("a", false), task("b", false)], [task("a", true), task("b", false)]])
    let note = turnOn[1].first
    check("线程从未等待变为等待时恰好发 1 条通知，文案为中文并含任务标题",
          turnOn[0].isEmpty && turnOn[1].count == 1 && note?.threadId == "a" && note?.kind == .waiting
          && note?.title == "等你确认" && note?.body == "「整理花期记录」需要你确认后才能继续")

    let (steady, _) = rounds([[task("a", false)], [task("a", true)], [task("a", true)], [task("a", true)],
                              [task("a", false)], [task("a", true)]])
    check("持续等待的后续轮次不再通知，退出等待后再次进入时再发 1 条",
          steady.map(\.count) == [0, 1, 0, 0, 0, 1])

    let (startup, _) = rounds([[task("a", true), task("b", true)], [task("a", true), task("b", true)]])
    check("启动第一轮已在等待的任务不通知，之后持续等待也不补发", startup.allSatisfy(\.isEmpty))
    let (emptyStart, _) = rounds([[], [task("a", true)]])
    check("第一轮没有任务时只建立基线，下一轮新出现的等待任务照常通知", emptyStart.map(\.count) == [0, 1])

    let (off, offState) = rounds([[task("a", false)], [task("a", true)], [task("a", false)], [task("a", true)]], enabled: false)
    check("开关关闭时任何轮次都不通知", off.allSatisfy(\.isEmpty))
    let (reopened, _) = rounds([[task("a", true)], [task("a", false)], [task("a", true)]], from: offState)
    check("关闭期间已在等待的任务，打开开关后不补发，之后重新进入等待才通知", reopened.map(\.count) == [0, 0, 1])
    let (scratch, suite) = scratchDefaults()
    defer { scratch.removePersistentDomain(forName: suite) }
    let unset = NotificationRules.enabled(scratch.object(forKey: NotificationRules.waitingKey))
    scratch.set(false, forKey: NotificationRules.waitingKey)
    let stored = NotificationRules.enabled(scratch.object(forKey: NotificationRules.waitingKey))
    check("通知开关默认开启，存为关闭后读出关闭，非布尔值按开启处理",
          unset && !stored && NotificationRules.enabled("否") && NotificationRules.enabled(nil))

    let (_, crowded) = rounds([[task("a", true), task("b", true), task("c", false)]])
    let (_, after) = rounds([[task("b", true)]], from: crowded)
    let (_, cleared) = rounds([[]], from: after)
    check("消失的线程在下一轮从去重状态清除，状态元素数不超过本轮任务数",
          crowded.count == 2 && after.count == 1 && after.active[.waiting] == ["b"] && cleared.count == 0
          && cleared.active.isEmpty)
    let (comeback, _) = rounds([[task("a", true)], [], [task("a", true)]])
    check("线程消失后再以等待状态出现时视为新进入，发 1 条", comeback.map(\.count) == [0, 0, 1])

    let (dupes, _) = rounds([[task("a", false)], [task("a", true, "  "), task("a", true, "重复")]])
    check("坏输入：空白标题用「未命名任务」，同一线程重复出现只发 1 条",
          dupes[1].count == 1 && dupes[1].first?.body == "「未命名任务」需要你确认后才能继续")
    let (many, manyState) = rounds([(0..<200).map { task("t\($0)", false) }, (0..<200).map { task("t\($0)", true, "任务\($0)") }])
    check("同一轮 200 项同时进入等待各发 1 条，按任务顺序，标识互不相同",
          many[1].count == 200 && many[1].first?.body == "「任务0」需要你确认后才能继续"
          && Set(many[1].map(\.identifier)).count == 200 && manyState.count == 200)

    check("只有 bundle 标识不为空时才允许调用系统通知",
          NotificationRules.canDeliver(bundleIdentifier: "local.taskpulse")
          && !NotificationRules.canDeliver(bundleIdentifier: nil) && !NotificationRules.canDeliver(bundleIdentifier: "")
          && !NotificationRules.canDeliver(bundleIdentifier: "  "))
    check("检查程序没有 bundle 标识，不会触发系统通知",
          !NotificationRules.canDeliver(bundleIdentifier: Bundle.main.bundleIdentifier))
}
