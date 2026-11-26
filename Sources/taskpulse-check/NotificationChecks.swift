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

/// The "可能被遗忘" rule: edge-triggered per (task, reason), sharing the dedup state with "等你确认".
private func checkOrphanNotifications(_ scratch: UserDefaults) {
    let closed = "交互式终端已经没有控制终端，窗口可能已关闭"
    let adopted = "启动它的终端或程序已退出，进程已被系统收养（父进程为 launchd）"
    func task(_ id: String, _ reasons: [String], waiting: Bool = false,
              _ title: String = "整理花期记录") -> NotificationInput {
        NotificationInput(threadId: id, waiting: waiting, title: title, orphanReasons: reasons)
    }
    /// Runs waiting then orphan each round, as WaitingNotifier does.
    func rounds(_ list: [[NotificationInput]], waiting: Bool = true, orphan: Bool = true,
                from start: NotificationState = NotificationState())
        -> (waiting: [[PulseNotification]], orphan: [[PulseNotification]], state: NotificationState) {
        var state = start
        var outW = [[PulseNotification]](), outO = [[PulseNotification]]()
        for tasks in list {
            let w = NotificationRules.waiting(previous: state, tasks: tasks, enabled: waiting)
            let o = NotificationRules.orphan(previous: w.state, tasks: tasks, enabled: orphan)
            outW.append(w.notifications)
            outO.append(o.notifications)
            state = o.state
        }
        return (outW, outO, state)
    }

    let legacy = NotificationInput(threadId: "a", waiting: true, title: "旧构造")
    var row = TaskRow(threadId: "r", turnId: "t", title: "整理花期记录", hosting: .terminal, source: "cli",
                      approvalReadable: true, lastEventAt: 0, cwd: "/tmp", activity: "", waiting: false,
                      startedAt: 0, elapsedSeconds: 0)
    row.orphanReasons = [closed, "31 分钟没有新记录"]
    check("通知输入原有构造方式不变，原因默认为空；由任务行构造时带上可能被遗忘的原因",
          legacy.orphanReasons.isEmpty && NotificationInput(row).orphanReasons == [closed, "31 分钟没有新记录"])

    let startup = rounds([[task("a", [closed]), task("b", [])], [task("a", [closed]), task("b", [])]])
    check("可能被遗忘：启动第一轮已有原因的任务只建立基线，之后原因持续也不通知",
          startup.orphan.allSatisfy(\.isEmpty))
    let lateBase = rounds([[task("a", [], waiting: true)], [task("a", [closed], waiting: true)]])
    check("可能被遗忘：等你确认规则先建立基线不影响孤岛规则自己的首轮基线，下一轮新原因照常通知",
          lateBase.orphan.map(\.count) == [0, 1] && lateBase.waiting.allSatisfy(\.isEmpty))
    let firstOrphan = rounds([[task("a", [])], [task("a", [closed])]]).orphan[1].first
    check("可能被遗忘：原因从无到有时发 1 条，标题「可能被遗忘」，正文写任务名和原因",
          firstOrphan?.kind == .orphan && firstOrphan?.threadId == "a" && firstOrphan?.title == "可能被遗忘"
          && firstOrphan?.body == "「整理花期记录」：\(closed)" && firstOrphan?.identifier == "orphan.a")

    let steady = rounds([[task("a", [])], [task("a", [closed])], [task("a", [closed])], [task("a", [closed])]])
    check("可能被遗忘：同一原因持续存在只在上升沿通知一次", steady.orphan.map(\.count) == [0, 1, 0, 0])
    let ticking = rounds([[task("a", [])], [task("a", ["30 分钟没有新记录"])], [task("a", ["31 分钟没有新记录"])],
                          [task("a", ["1 小时没有新记录"])], [task("a", ["1 小时 5 分钟没有新记录"])]])
    check("可能被遗忘：原因里的时长增加不算新原因", ticking.orphan.map(\.count) == [0, 1, 0, 0, 0])

    let added = rounds([[task("a", [])], [task("a", [closed])], [task("a", [adopted, closed])]])
    check("可能被遗忘：已有原因时又出现新原因再发 1 条，正文写新出现的那条",
          added.orphan.map(\.count) == [0, 1, 1] && added.orphan[2].first?.body == "「整理花期记录」：\(adopted)")
    let both = rounds([[task("a", [])], [task("a", [adopted, closed])]])
    check("可能被遗忘：同一轮出现多条新原因只发 1 条，正文写第一条",
          both.orphan[1].count == 1 && both.orphan[1].first?.body == "「整理花期记录」：\(adopted)")
    let recur = rounds([[task("a", [])], [task("a", [closed])], [task("a", [])], [task("a", [closed])]])
    check("可能被遗忘：原因消失后再次出现视为复现，再发 1 条", recur.orphan.map(\.count) == [0, 1, 0, 1])

    let crowd = rounds([[task("a", [closed, adopted]), task("b", [closed])]])
    let shrunk = rounds([[task("b", [closed])]], from: crowd.state)
    let gone = rounds([[]], from: shrunk.state)
    check("可能被遗忘：任务消失后下一轮清除它的全部原因状态",
          crowd.state.active[.orphan]?.count == 3 && shrunk.state.active[.orphan]?.count == 1
          && gone.state.count == 0 && gone.state.active.isEmpty)
    let comeback = rounds([[task("a", [closed])], [], [task("a", [closed])]])
    check("可能被遗忘：任务消失后带同一原因重新出现时再发 1 条", comeback.orphan.map(\.count) == [0, 0, 1])

    let off = rounds([[task("a", [])], [task("a", [closed])], [task("a", [closed, adopted])]], orphan: false)
    check("可能被遗忘：开关关闭时任何轮次都不通知，状态照常推进",
          off.orphan.allSatisfy(\.isEmpty) && off.state.active[.orphan]?.count == 2)
    let reopened = rounds([[task("a", [closed, adopted])], [task("a", [closed])], [task("a", [closed, adopted])]],
                          from: off.state)
    check("可能被遗忘：关闭期间已有的原因，重新打开开关后不补发，之后新出现才通知",
          reopened.orphan.map(\.count) == [0, 0, 1])

    let unset = NotificationRules.enabled(scratch.object(forKey: NotificationRules.orphanKey))
    scratch.set(false, forKey: NotificationRules.orphanKey)
    let storedOff = NotificationRules.enabled(scratch.object(forKey: NotificationRules.orphanKey))
    scratch.removeObject(forKey: NotificationRules.waitingKey)
    let waitingStill = NotificationRules.enabled(scratch.object(forKey: NotificationRules.waitingKey))
    check("可能被遗忘开关键为 notifyOrphan，未设置时默认开启，存为关闭后读出关闭，且不影响等你确认开关",
          NotificationRules.orphanKey == "notifyOrphan" && NotificationRules.orphanKey != NotificationRules.waitingKey
          && unset && !storedOff && waitingStill)

    let mixed = [[task("a", [], waiting: false)], [task("a", [closed], waiting: true)]]
    let onlyWaiting = rounds(mixed, waiting: true, orphan: false)
    let onlyOrphan = rounds(mixed, waiting: false, orphan: true)
    let allOn = rounds(mixed)
    check("等你确认与可能被遗忘两个开关互不影响，同一任务两类各发 1 条，标识不同",
          onlyWaiting.waiting[1].count == 1 && onlyWaiting.orphan[1].isEmpty
          && onlyOrphan.waiting[1].isEmpty && onlyOrphan.orphan[1].count == 1
          && allOn.waiting[1].first?.identifier == "waiting.a" && allOn.orphan[1].first?.identifier == "orphan.a")

    let bad = rounds([[task("a", [])], [task("a", [closed], "  "), task("a", [closed], "重复")]])
    check("可能被遗忘坏输入：空白标题用「未命名任务」，同一任务重复出现只发 1 条",
          bad.orphan[1].count == 1 && bad.orphan[1].first?.body == "「未命名任务」：\(closed)")
    let many = rounds([(0..<200).map { task("t\($0)", []) }, (0..<200).map { task("t\($0)", [closed, adopted]) }])
    check("可能被遗忘：同一轮 200 项同时出现原因各发 1 条，按任务顺序，状态不超过任务数乘原因数",
          many.orphan[1].count == 200 && many.orphan[1].first?.threadId == "t0"
          && Set(many.orphan[1].map(\.identifier)).count == 200 && many.state.count == 400)
}
