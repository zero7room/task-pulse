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
    checkCompletedNotifications(scratch)
    checkInterruptedNotifications(scratch)
    checkNotificationTarget()
    checkNotificationSources()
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

/// 009: the "本轮结束" rule — fires when a previously active thread finishes normally or advances
/// to a new turn without interrupting.
private func checkCompletedNotifications(_ scratch: UserDefaults) {
    func task(_ id: String, _ title: String = "整理花期记录", turnId: String? = nil) -> NotificationInput {
        NotificationInput(threadId: id, waiting: false, title: title, turnId: turnId)
    }
    struct Step {
        let tasks: [NotificationInput]
        let interrupted: Set<String>
        let allReadable: Bool
        let enabled: Bool
        init(_ tasks: [NotificationInput], interrupted: Set<String> = [],
             allReadable: Bool = true, enabled: Bool = true) {
            self.tasks = tasks
            self.interrupted = interrupted
            self.allReadable = allReadable
            self.enabled = enabled
        }
    }
    func rounds(_ steps: [Step], from start: NotificationState = NotificationState())
        -> ([[PulseNotification]], NotificationState) {
        var state = start
        var out = [[PulseNotification]]()
        for step in steps {
            let round = NotificationRules.completed(
                previous: state,
                tasks: step.tasks,
                interruptedThreadIds: step.interrupted,
                allReadable: step.allReadable,
                enabled: step.enabled
            )
            out.append(round.notifications)
            state = round.state
        }
        return (out, state)
    }

    let legacy = NotificationInput(threadId: "a", waiting: false, title: "旧构造")
    let row = TaskRow(threadId: "r", turnId: "turn-9", title: "整理花期记录", hosting: .terminal, source: "cli",
                      approvalReadable: true, lastEventAt: 0, cwd: "/tmp", activity: "", waiting: false,
                      startedAt: 0, elapsedSeconds: 0)
    check("本轮结束：通知输入旧构造 turnId 默认为 nil，由任务行构造时带上 turnId",
          legacy.turnId == nil && NotificationInput(row).turnId == "turn-9")

    let (done, doneState) = rounds([Step([task("a"), task("b", "修补样式")]), Step([task("b", "修补样式")])])
    let note = done[1].first
    check("本轮结束：上一轮活跃的任务本轮正常消失时发 1 条，标题正文为中文且状态清理该线程",
          done[0].isEmpty && done[1].count == 1 && note?.kind == .completed && note?.threadId == "a"
          && note?.identifier == "completed.a" && note?.title == "本轮结束"
          && note?.body == "「整理花期记录」已完成本轮" && doneState.active[.completed] == ["b"])

    let (startup, _) = rounds([Step([task("a")]), Step([task("a")])])
    let (emptyStart, _) = rounds([Step([]), Step([task("a")]), Step([])])
    check("本轮结束：启动首轮只建立基线不补发，首轮为空后次轮出现再结束时照常通知",
          startup.allSatisfy(\.isEmpty) && emptyStart.map(\.count) == [0, 0, 1])

    let (aborted, abortedState) = rounds([
        Step([task("a"), task("b", "修补样式")]),
        Step([task("b", "修补样式")], interrupted: ["a"]),
        Step([task("b", "修补样式")])
    ])
    check("本轮结束：已进入异常中断的任务不误发本轮结束，后续轮次离开中断区也不补发",
          aborted.allSatisfy(\.isEmpty) && abortedState.active[.completed] == ["b"])

    let (unreadable, _) = rounds([
        Step([task("a"), task("b", "修补样式")]),
        Step([task("a"), task("c", "新任务")], allReadable: false),
        Step([task("a"), task("b", "修补样式"), task("c", "新任务")]),
        Step([task("a")])
    ])
    check("本轮结束：源不可读时不把缺失任务判为结束，保留旧基线并合并新活跃任务，恢复可读后正常判定",
          unreadable[0].isEmpty && unreadable[1].isEmpty && unreadable[2].isEmpty
          && unreadable[3].map(\.threadId) == ["b", "c"])

    let (turnSwitch, _) = rounds([
        Step([task("a", "旧轮标题", turnId: "t1"), task("b", "无轮次", turnId: ""), task("c", "中断换轮", turnId: "c1")]),
        Step([task("a", "新轮标题", turnId: "t2"), task("b", "无轮次", turnId: "b2"), task("c", "中断换轮", turnId: "c2")],
             interrupted: ["c"]),
        Step([task("a", "新轮标题", turnId: "t2"), task("b", "无轮次", turnId: "b2"), task("c", "中断换轮", turnId: "c2")])
    ])
    check("本轮结束：同线程非空 turnId 变化且未中断时通知上一轮完成，空或未变或已中断时不误发",
          turnSwitch[1].count == 1 && turnSwitch[1].first?.threadId == "a"
          && turnSwitch[1].first?.body == "「旧轮标题」已完成本轮" && turnSwitch[2].isEmpty)

    let (offNotes, offState) = rounds([
        Step([task("a", turnId: "t1"), task("b", "第二项", turnId: "b1")], enabled: false),
        Step([task("b", "第二项", turnId: "b2")], enabled: false)
    ])
    let (reopened, _) = rounds([Step([task("b", "第二项", turnId: "b2")]), Step([])], from: offState)
    check("本轮结束：开关关闭时不通知但照常推进状态，重新打开后不补发历史结束，新结束才通知",
          offNotes.allSatisfy(\.isEmpty) && offState.active[.completed] == ["b"]
          && reopened.map(\.count) == [0, 1] && reopened[1].first?.threadId == "b")

    scratch.removeObject(forKey: NotificationRules.completedKey)
    let unset = NotificationRules.enabled(scratch.object(forKey: NotificationRules.completedKey))
    scratch.set(false, forKey: NotificationRules.completedKey)
    let storedOff = NotificationRules.enabled(scratch.object(forKey: NotificationRules.completedKey))
    let waitingStill = NotificationRules.enabled(scratch.object(forKey: NotificationRules.waitingKey))
    check("本轮结束开关键为 notifyCompleted，未设置默认开启，存为关闭后读出关闭且不影响其他开关",
          NotificationRules.completedKey == "notifyCompleted" && unset && !storedOff && waitingStill)

    let (ordered, cleared) = rounds([
        Step([task("z", "  "), task("z", "重复"), task("m", "中间"), task("a", "首位")]),
        Step([])
    ])
    check("本轮结束坏输入：空白标题用「未命名任务」，同线程去重，按 threadId 稳定排序且结束后状态归零",
          ordered[1].map(\.threadId) == ["a", "m", "z"]
          && ordered[1].last?.body == "「未命名任务」已完成本轮"
          && cleared.count == 0 && cleared.active.isEmpty)

    let (many, manyState) = rounds([
        Step((0..<200).map { task(String(format: "t%03d", $0), "任务\($0)") }),
        Step([])
    ])
    check("本轮结束：同一轮 200 项同时结束各发 1 条，顺序稳定、标识互异且状态完全清理",
          many[1].count == 200 && many[1].first?.threadId == "t000" && many[1].last?.threadId == "t199"
          && Set(many[1].map(\.identifier)).count == 200 && manyState.count == 0)
}

/// 009: the "异常中断" rule and four-rule combined pipeline sharing one NotificationState.
private func checkInterruptedNotifications(_ scratch: UserDefaults) {
    func row(_ id: String, _ turn: String = "t1", _ title: String = "整理花期记录") -> InterruptedRow {
        InterruptedRow(threadId: id, turnId: turn, title: title)
    }
    func rounds(_ list: [[InterruptedRow]], enabled: Bool = true,
                from start: NotificationState = NotificationState()) -> ([[PulseNotification]], NotificationState) {
        var state = start
        var out = [[PulseNotification]]()
        for rows in list {
            let round = NotificationRules.interrupted(previous: state, rows: rows, enabled: enabled)
            out.append(round.notifications)
            state = round.state
        }
        return (out, state)
    }

    let (entered, _) = rounds([[], [row("a", "t1", "构建检查")]])
    let note = entered[1].first
    check("异常中断：新进入中断区时发 1 条，标题「异常中断」，正文含任务名与中断原因",
          entered[0].isEmpty && entered[1].count == 1 && note?.kind == .interrupted && note?.threadId == "a"
          && note?.identifier == "interrupted.a" && note?.title == "异常中断"
          && note?.body == "「构建检查」：进程已退出，未正常结束")

    let (startup, _) = rounds([[row("a")], [row("a")]])
    check("异常中断：启动首轮已在中断区的任务只建立基线，持续停留不补发", startup.allSatisfy(\.isEmpty))

    let (steady, cleared) = rounds([[], [row("a")], [row("a")], [row("a")], []])
    check("异常中断：同一中断持续停留不重复通知，离开中断区后从状态清除",
          steady.map(\.count) == [0, 1, 0, 0, 0] && cleared.count == 0 && cleared.active.isEmpty)

    let (newTurn, _) = rounds([[], [row("a", "t1")], [row("a", "t2")], [], [row("a", "t2")]])
    check("异常中断：同线程新轮次再次中断或退出中断区后再出现时再次触发",
          newTurn.map(\.count) == [0, 1, 1, 0, 1])

    let (offNotes, offState) = rounds([[], [row("a", "t1")]], enabled: false)
    let (reopened, _) = rounds([[row("a", "t1")], [row("a", "t1"), row("b", "t2", "新中断")]], from: offState)
    check("异常中断：开关关闭时不通知但状态照常推进，重新打开后不补发历史中断，新中断才通知",
          offNotes.allSatisfy(\.isEmpty) && offState.active[.interrupted]?.count == 1
          && reopened.map(\.count) == [0, 1] && reopened[1].first?.threadId == "b")

    scratch.removeObject(forKey: NotificationRules.interruptedKey)
    let unset = NotificationRules.enabled(scratch.object(forKey: NotificationRules.interruptedKey))
    scratch.set(false, forKey: NotificationRules.interruptedKey)
    let storedOff = NotificationRules.enabled(scratch.object(forKey: NotificationRules.interruptedKey))
    let allKeys = Set([NotificationRules.waitingKey, NotificationRules.orphanKey,
                       NotificationRules.completedKey, NotificationRules.interruptedKey])
    check("异常中断开关键为 notifyInterrupted，未设置默认开启，存为关闭读出关闭且四类键互不相同",
          NotificationRules.interruptedKey == "notifyInterrupted" && unset && !storedOff && allKeys.count == 4)

    let (bad, _) = rounds([[], [row("a", "t1", "  "), row("a", "t2", "重复"), row("b", "t1", "第二项")]])
    let (many, manyState) = rounds([[], (0..<50).map { row("i\($0)", "t\($0)", "中断\($0)") }])
    check("异常中断坏输入与顺序：空白标题用「未命名任务」，同线程同轮最多 1 条，批量按行顺序且状态有界",
          bad[1].count == 2 && bad[1][0].body == "「未命名任务」：进程已退出，未正常结束"
          && bad[1][1].threadId == "b" && many[1].count == 50 && many[1].first?.threadId == "i0"
          && many[1].last?.threadId == "i49" && manyState.active[.interrupted]?.count == 50)

    // Four rules chained in WaitingNotifier's order over a shared NotificationState.
    func runAll(state: NotificationState, tasks: [NotificationInput], interrupted: [InterruptedRow],
                waitingOn: Bool = true, orphanOn: Bool = true, completedOn: Bool = true,
                interruptedOn: Bool = true) -> ([PulseNotification], NotificationState) {
        let w = NotificationRules.waiting(previous: state, tasks: tasks, enabled: waitingOn)
        let o = NotificationRules.orphan(previous: w.state, tasks: tasks, enabled: orphanOn)
        let c = NotificationRules.completed(previous: o.state, tasks: tasks,
                                            interruptedThreadIds: Set(interrupted.map(\.threadId)),
                                            allReadable: true, enabled: completedOn)
        let i = NotificationRules.interrupted(previous: c.state, rows: interrupted, enabled: interruptedOn)
        return (w.notifications + o.notifications + c.notifications + i.notifications, i.state)
    }
    let reason = "31 分钟没有新记录"
    let r1 = runAll(state: NotificationState(),
                    tasks: [NotificationInput(threadId: "a", waiting: false, title: "任务A", turnId: "t1"),
                            NotificationInput(threadId: "b", waiting: false, title: "任务B", turnId: "t1"),
                            NotificationInput(threadId: "c", waiting: false, title: "任务C", turnId: "t1")],
                    interrupted: [])
    let r2 = runAll(state: r1.1,
                    tasks: [NotificationInput(threadId: "a", waiting: true, title: "任务A", orphanReasons: [reason], turnId: "t1")],
                    interrupted: [row("b", "t1", "任务B")])
    let r3 = runAll(state: r2.1, tasks: [], interrupted: [], completedOn: false)
    check("四类通知联跑互不干扰：首轮仅建基线，次轮分别触发等待/孤岛/正常结束/异常中断且中断不误发结束，清空后状态归零",
          r1.0.isEmpty
          && r2.0.map(\.identifier) == ["waiting.a", "orphan.a", "completed.c", "interrupted.b"]
          && r3.0.isEmpty && r3.1.count == 0 && r3.1.active.isEmpty)
}

/// Drive the same store-specific tracker as the app, including a completed task no longer present.
private func checkNotificationSources() {
    let id = "shared.a"
    func task(_ agent: AgentKind, waiting: Bool = false) -> TaskRow {
        var row = TaskRow(threadId: id, turnId: "t", title: agent.rawValue, hosting: .terminal,
                          source: "", approvalReadable: true, lastEventAt: 10, cwd: "/sample",
                          activity: "", waiting: waiting, startedAt: 1, elapsedSeconds: 9)
        row.agent = agent
        return row
    }
    var tracker = NotificationTracker()
    func round(_ rows: [TaskRow], lost: [InterruptedRow] = []) -> [PulseNotification] {
        let snapshot = Snapshot(tasks: rows, interrupted: lost, sessionsReadable: true, daemon: "未使用", collectMs: 0)
        return tracker.update(snapshot, waitingEnabled: true, orphanEnabled: true, completedEnabled: true, interruptedEnabled: true)
    }
    func target(_ note: PulseNotification) -> NotificationTarget? {
        NotificationRules.target(userInfo: note.userInfo, identifier: note.identifier)
    }
    let codex = NotificationTarget(threadId: id, agent: .codex)
    let claude = NotificationTarget(threadId: id, agent: .claude)
    _ = round([task(.codex), task(.claude)])
    let waiting = round([task(.claude, waiting: true), task(.codex, waiting: true)])
    check("同一线程号的两条等待通知携带各自来源，保持原系统标识",
          waiting.compactMap(target) == [claude, codex] && waiting.allSatisfy { $0.identifier == "waiting." + id })
    var remaining = task(.claude, waiting: true)
    remaining.orphanReasons = ["启动方已退出"]
    let notes = round([remaining])
    check("遗忘与已完成通知按产生事件的来源定位，不误开同号的其他任务",
          notes.map(\.kind) == [.orphan, .completed] && notes.compactMap(target) == [claude, codex]
          && codex.resolve(in: [remaining]) == nil)
    var lost = InterruptedRow(threadId: "agy-desktop/a.b", turnId: "t", title: "任务")
    lost.agent = .agy
    let interrupted = round([remaining], lost: [lost])
    check("中断通知保留来源与带点号、斜杠的任务标识",
          interrupted.compactMap(target) == [NotificationTarget(threadId: lost.id, agent: .agy)])
    let key = NotificationRules.agentKey
    let legacy = NotificationRules.target(userInfo: [:], identifier: "completed." + id)
    check("兼容无来源旧通知，未知或格式错误的来源不能冒充旧通知",
          legacy == NotificationTarget(threadId: id, agent: nil)
          && legacy?.resolve(in: [remaining]) == remaining
          && legacy?.resolve(in: [remaining, task(.codex)]) == nil
          && NotificationRules.target(userInfo: [key: "other"], identifier: "waiting." + id) == nil
          && NotificationRules.target(userInfo: [key: 1], identifier: "waiting." + id) == nil)
}

/// 013: click-to-focus target threadId extraction from `userInfo` and notification identifiers.
private func checkNotificationTarget() {
    let key = NotificationRules.threadIdKey
    func emittedNote(_ kind: NotificationKind, threadId: String) -> PulseNotification? {
        switch kind {
        case .waiting:
            let base = NotificationRules.waiting(previous: NotificationState(),
                                                 tasks: [NotificationInput(threadId: threadId, waiting: false, title: "任务")],
                                                 enabled: true).state
            return NotificationRules.waiting(previous: base,
                                             tasks: [NotificationInput(threadId: threadId, waiting: true, title: "任务")],
                                             enabled: true).notifications.first
        case .orphan:
            let base = NotificationRules.orphan(previous: NotificationState(),
                                                tasks: [NotificationInput(threadId: threadId, waiting: false, title: "任务")],
                                                enabled: true).state
            return NotificationRules.orphan(previous: base,
                                            tasks: [NotificationInput(threadId: threadId, waiting: false, title: "任务",
                                                                      orphanReasons: ["31 分钟没有新记录"])],
                                            enabled: true).notifications.first
        case .completed:
            let base = NotificationRules.completed(previous: NotificationState(),
                                                   tasks: [NotificationInput(threadId: threadId, waiting: false, title: "任务")],
                                                   enabled: true).state
            return NotificationRules.completed(previous: base, tasks: [], enabled: true).notifications.first
        case .interrupted:
            let base = NotificationRules.interrupted(previous: NotificationState(), rows: [], enabled: true).state
            return NotificationRules.interrupted(previous: base,
                                                 rows: [InterruptedRow(threadId: threadId, turnId: "t1", title: "任务")],
                                                 enabled: true).notifications.first
        }
    }

    check("点击通知目标：userInfo 含有效 threadId 时优先返回并去除首尾空白",
          key == "threadId"
          && NotificationRules.targetThreadId(userInfo: [key: "thread-from-info"], identifier: "waiting.other") == "thread-from-info"
          && NotificationRules.targetThreadId(userInfo: [key: "  trimmed-id \n"], identifier: "invalid") == "trimmed-id")

    check("点击通知目标：userInfo 缺失、类型不对或全空白时回退解析 identifier",
          NotificationRules.targetThreadId(userInfo: [:], identifier: "waiting.t1") == "t1"
          && NotificationRules.targetThreadId(userInfo: ["other": "x"], identifier: "waiting.t2") == "t2"
          && NotificationRules.targetThreadId(userInfo: [key: 42], identifier: "waiting.t3") == "t3"
          && NotificationRules.targetThreadId(userInfo: [key: "  \t\n "], identifier: "waiting.t4") == "t4")

    let allKindsMatch = NotificationKind.allCases.count == 4 && NotificationKind.allCases.allSatisfy { kind in
        NotificationRules.targetThreadId(userInfo: [:], identifier: "\(kind.rawValue).task-42") == "task-42"
    }
    check("点击通知目标：四种 NotificationKind（waiting/orphan/completed/interrupted）均能从 identifier 还原",
          allKindsMatch)

    let complexIds = ["agy-desktop/550e8400.part.1", "claude/abc-123", "codex/2026.12.01:sub/1"]
    let roundTripOK = NotificationKind.allCases.allSatisfy { kind in
        complexIds.allSatisfy { id in
            guard let note = emittedNote(kind, threadId: id) else { return false }
            return NotificationRules.targetThreadId(userInfo: [:], identifier: note.identifier) == id
                && NotificationRules.targetThreadId(userInfo: [key: note.threadId], identifier: note.identifier) == id
        }
    }
    check("点击通知目标：含点号与斜杠的 threadId 经 PulseNotification.identifier 往返解析无损还原",
          roundTripOK)

    check("点击通知目标：未知前缀、大小写不匹配或空前缀返回 nil",
          NotificationRules.targetThreadId(userInfo: [:], identifier: "unknown.a") == nil
          && NotificationRules.targetThreadId(userInfo: [:], identifier: "WAITING.a") == nil
          && NotificationRules.targetThreadId(userInfo: [:], identifier: ".a") == nil)

    check("点击通知目标：缺少点号或空标识返回 nil",
          NotificationRules.targetThreadId(userInfo: [:], identifier: "") == nil
          && NotificationRules.targetThreadId(userInfo: [:], identifier: "waiting") == nil
          && NotificationRules.targetThreadId(userInfo: [:], identifier: "just-a-thread-id") == nil)

    check("点击通知目标：空后缀或纯空白后缀返回 nil",
          NotificationRules.targetThreadId(userInfo: [:], identifier: "waiting.") == nil
          && NotificationRules.targetThreadId(userInfo: [:], identifier: "orphan.   ") == nil
          && NotificationRules.targetThreadId(userInfo: [:], identifier: "completed.\t\n") == nil
          && NotificationRules.targetThreadId(userInfo: [:], identifier: "interrupted. ") == nil)

    let dottedId = "agy-desktop/550e8400.part.1"
    let emitted = NotificationKind.allCases.compactMap { emittedNote($0, threadId: dottedId) }
    check("点击通知目标：四类规则产出的通知标识均带合法前缀且 userInfo/identifier 双路径一致",
          emitted.count == 4 && Set(emitted.map(\.identifier)).count == 4 && emitted.allSatisfy { note in
              NotificationRules.targetThreadId(userInfo: [key: note.threadId], identifier: note.identifier) == dottedId
              && NotificationRules.targetThreadId(userInfo: [:], identifier: note.identifier) == dottedId
          })
}
