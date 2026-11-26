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

    checkOrphanNotifications(scratch)
}

/// The "可能被遗忘" rule: edge-triggered per (task, reason), sharing NotificationState with waiting.
private func checkOrphanNotifications(_ scratch: UserDefaults) {
    let closed = "交互式终端已经没有控制终端，窗口可能已关闭"
    let adopted = "启动它的终端或程序已退出，进程已被系统收养（父进程为 launchd）"
    func task(_ id: String, _ reasons: [String], _ title: String = "整理花期记录", waiting: Bool = false) -> NotificationInput {
        NotificationInput(threadId: id, waiting: waiting, title: title, orphanReasons: reasons)
    }
    func rounds(_ list: [[NotificationInput]], enabled: Bool = true,
                from start: NotificationState = NotificationState()) -> ([[PulseNotification]], NotificationState) {
        var state = start
        var out = [[PulseNotification]]()
        for tasks in list {
            let round = NotificationRules.orphan(previous: state, tasks: tasks, enabled: enabled)
            out.append(round.notifications)
            state = round.state
        }
        return (out, state)
    }

    check("通知种类包含 orphan，旧的三参数构造不带孤岛原因",
          NotificationKind.allCases.contains(.orphan) && task("a", []).orphanReasons.isEmpty
          && NotificationInput(threadId: "a", waiting: false, title: "x").orphanReasons.isEmpty)
    var row = TaskRow(threadId: "r", turnId: "t", title: "整理花期记录", hosting: .terminal, source: "cli",
                      approvalReadable: true, lastEventAt: 0, cwd: "/tmp", activity: "运行中",
                      waiting: false, startedAt: 0, elapsedSeconds: 0)
    row.orphanReasons = [closed]
    check("从任务行取出孤岛原因", NotificationInput(row).orphanReasons == [closed])

    let (startup, _) = rounds([[task("a", [closed]), task("b", [adopted, closed])], [task("a", [closed]), task("b", [adopted, closed])]])
    check("首轮只建立基线：已带孤岛原因的任务不通知，之后原因不变也不补发", startup.allSatisfy(\.isEmpty))

    let (rise, _) = rounds([[task("a", [])], [task("a", [closed])], [task("a", [closed])], [task("a", [closed])]])
    let note = rise[1].first
    check("任务从没有原因变为有原因时发 1 条，原因不变的后续轮次不再通知",
          rise.map(\.count) == [0, 1, 0, 0] && note?.kind == .orphan && note?.threadId == "a"
          && note?.title == "可能被遗忘" && note?.body == "「整理花期记录」：\(closed)"
          && note?.identifier == "orphan.a")

    let (added, _) = rounds([[task("a", [])], [task("a", [closed])], [task("a", [adopted, closed])], [task("a", [adopted, closed])]])
    check("同一任务新出现一条之前没有的原因时再通知 1 条，正文写新出现的那条",
          added.map(\.count) == [0, 1, 1, 0] && added[2].first?.body == "「整理花期记录」：\(adopted)")
    let (both, _) = rounds([[task("a", [])], [task("a", [adopted, closed])]])
    check("一轮同时出现多条原因只发 1 条，正文写第一条", both[1].count == 1 && both[1].first?.body == "「整理花期记录」：\(adopted)")
    let (dropped, _) = rounds([[task("a", [])], [task("a", [adopted, closed])], [task("a", [closed])]])
    check("原因减少不通知", dropped.map(\.count) == [0, 1, 0])
    let (back, _) = rounds([[task("a", [])], [task("a", [closed])], [task("a", [])], [task("a", [closed])]])
    check("原因消失后又出现算新事件，再通知 1 条", back.map(\.count) == [0, 1, 0, 1])

    let (ticking, _) = rounds([[task("a", [])], [task("a", ["等你确认已 12 分钟"], waiting: true)],
                               [task("a", ["等你确认已 13 分钟"], waiting: true)],
                               [task("a", ["等你确认已 1 小时 5 分钟"], waiting: true)],
                               [task("b", ["31 分钟没有新记录"])], [task("b", ["2 小时没有新记录"])]])
    check("原因里的时长随时间变化不算新原因", ticking.map(\.count) == [0, 1, 0, 0, 1, 0]
          && NotificationRules.orphanReasonKey("等你确认已 1 小时 5 分钟") == NotificationRules.orphanReasonKey("等你确认已 12 分钟"))

    let (_, crowded) = rounds([[task("a", [closed, adopted]), task("b", [closed]), task("c", [])]])
    let (_, after) = rounds([[task("b", [closed])]], from: crowded)
    let (_, cleared) = rounds([[]], from: after)
    check("任务从列表消失后，它在状态中的条目被清除",
          crowded.count == 3 && after.count == 1 && after.active[.orphan]?.allSatisfy { $0.hasPrefix("b") } == true
          && cleared.count == 0 && cleared.active.isEmpty)
    let (comeback, _) = rounds([[task("a", [closed])], [], [task("a", [closed])]])
    check("任务消失后带着原因再出现视为新事件，发 1 条", comeback.map(\.count) == [0, 0, 1])

    let (off, offState) = rounds([[task("a", [])], [task("a", [closed])], [task("a", [])], [task("a", [adopted])]], enabled: false)
    check("可能被遗忘开关关闭时不通知，但状态照常推进",
          off.allSatisfy(\.isEmpty) && offState.active[.orphan]?.count == 1 && offState.baselinedKinds.contains(.orphan))
    let (reopened, _) = rounds([[task("a", [adopted])], [task("a", [adopted, closed])]], from: offState)
    check("重新打开开关后不补发已存在的原因，之后新出现的原因照常通知",
          reopened.map(\.count) == [0, 1] && reopened[1].first?.body == "「整理花期记录」：\(closed)")

    // The waiting checks above leave waitingKey stored as false.
    func read(_ key: String) -> Bool { NotificationRules.enabled(scratch.object(forKey: key)) }
    scratch.removeObject(forKey: NotificationRules.orphanKey)
    scratch.set(false, forKey: NotificationRules.waitingKey)
    let orphanUnset = read(NotificationRules.orphanKey)
    scratch.removeObject(forKey: NotificationRules.waitingKey)
    scratch.set(false, forKey: NotificationRules.orphanKey)
    let orphanStored = read(NotificationRules.orphanKey), waitingUnset = read(NotificationRules.waitingKey)
    check("可能被遗忘开关键未设置时默认开启，与等你确认的开关各存各的键、互不影响",
          orphanUnset && !orphanStored && waitingUnset && NotificationRules.orphanKey != NotificationRules.waitingKey)

    // Both rules over one shared state, as WaitingNotifier runs them: waiting first, then orphan.
    func shared(_ list: [[NotificationInput]], waitingOn: Bool, orphanOn: Bool) -> [[PulseNotification]] {
        var state = NotificationState()
        return list.map { tasks in
            let w = NotificationRules.waiting(previous: state, tasks: tasks, enabled: waitingOn)
            let o = NotificationRules.orphan(previous: w.state, tasks: tasks, enabled: orphanOn)
            state = o.state
            return w.notifications + o.notifications
        }
    }
    let script = [[task("a", [closed]), task("b", [])],
                  [task("a", [closed], waiting: true), task("b", [adopted])]]
    let all = shared(script, waitingOn: true, orphanOn: true)
    let onlyWaiting = shared(script, waitingOn: true, orphanOn: false)
    let onlyOrphan = shared(script, waitingOn: false, orphanOn: true)
    check("两条规则共用状态：等你确认先跑一轮不会让可能被遗忘跳过首轮基线",
          all[0].isEmpty && all[1].map(\.kind) == [.waiting, .orphan])
    check("等你确认与可能被遗忘的开关互不影响",
          onlyWaiting[1].map(\.kind) == [.waiting] && onlyOrphan[1].map(\.kind) == [.orphan])

    let (bad, _) = rounds([[task("a", [])], [task("a", ["  ", "\n"], "空白"), task("a", [closed], "  "), task("a", [adopted], "重复")],
                           [task("a", ["  ", closed])]])
    check("坏输入：空白原因不算原因，空白标题用「未命名任务」，同一任务重复出现只发 1 条",
          bad[1].count == 1 && bad[1].first?.body == "「未命名任务」：\(closed)" && bad[2].isEmpty)
    let (many, manyState) = rounds([(0..<200).map { task("t\($0)", []) }, (0..<200).map { task("t\($0)", [closed, adopted], "任务\($0)") }])
    check("同一轮 200 项同时出现孤岛原因各发 1 条，按任务顺序，状态记 400 个（任务, 原因）",
          many[1].count == 200 && many[1].first?.body == "「任务0」：\(closed)"
          && Set(many[1].map(\.identifier)).count == 200 && manyState.count == 400)
}
