import Foundation
import TaskPulseCore

/// Exercise the app's combined notification path with synthetic snapshots only.
func checkNotificationRecovery() {
    func task(_ agent: AgentKind, _ id: String, turn: String = "1", waiting: Bool = false) -> TaskRow {
        var row = TaskRow(threadId: id, turnId: turn, title: agent.rawValue + turn, hosting: .terminal,
                          source: "", approvalReadable: true, lastEventAt: 0, cwd: "/demo", activity: "",
                          waiting: waiting, startedAt: 0, elapsedSeconds: 0)
        row.agent = agent
        if waiting { row.orphanReasons = ["等你确认已 10 分钟"] }
        return row
    }
    func lost(_ agent: AgentKind, _ id: String) -> InterruptedRow {
        var row = InterruptedRow(threadId: id, turnId: "1", title: agent.rawValue)
        row.agent = agent
        return row
    }
    func poll(_ tasks: [TaskRow] = [], _ interrupted: [InterruptedRow] = [], codex: Bool = true, claude: Bool = true,
              down: Set<AGYSessions.Client> = [], unknown: Set<String> = []) -> Snapshot {
        Snapshot(tasks: tasks, interrupted: interrupted, sessionsReadable: codex, daemon: "", collectMs: 0,
                 claudeReadable: claude, unverifiedClaudeIDs: unknown, unreadableAGYClients: down)
    }
    func run(_ list: [Snapshot], disabled: [Int: Set<NotificationKind>] = [:]) -> [[PulseNotification]] {
        var tracker = NotificationTracker()
        return list.enumerated().map { index, snapshot in
            let off = disabled[index] ?? []
            return tracker.update(snapshot.mainSessions, waitingEnabled: !off.contains(.waiting),
                                  orphanEnabled: !off.contains(.orphan), completedEnabled: !off.contains(.completed),
                                  interruptedEnabled: !off.contains(.interrupted))
        }
    }
    func ids(_ list: [Snapshot], disabled: [Int: Set<NotificationKind>] = [:]) -> [[String]] {
        run(list, disabled: disabled).map { $0.map(\.identifier) }
    }

    let stores: Set<AGYSessions.Client> = [.cli, .desktop]
    let blind = poll(codex: false, claude: false, down: stores)
    let active = [task(.agy, "agy-desktop/a"), task(.claude, "h"), task(.agy, "agy/a"), task(.codex, "c")]
    let waiting = active.map { task($0.agent, $0.threadId, waiting: true) }
    let losses = active.map { lost($0.agent, $0.threadId + "-lost") }
    let baseline = poll(waiting, losses)
    let edges = waiting.map { "waiting." + $0.threadId } + waiting.map { "orphan." + $0.threadId }
        + losses.map { "interrupted." + $0.threadId }
    check("通知首个可读轮次分别建立基线，启动不可读不补发，可读空列表后正常提醒",
          ids([blind, blind, baseline]) == [[], [], []] && ids([poll(), baseline]) == [[], edges])
    check("四个来源连续不可读后分别恢复，不重发旧等待、遗忘和中断",
          ids([baseline, blind, blind, poll([waiting[1]], [losses[1]], codex: false, down: stores), baseline])
          == [[], [], [], [], []])
    let newTurns = active.map { task($0.agent, $0.threadId, turn: "2", waiting: true) }
    let completed = active.map { "completed." + $0.threadId }.sorted()
    let ordered = newTurns.map { "waiting." + $0.threadId } + newTurns.map { "orphan." + $0.threadId }
        + completed + losses.map { "interrupted." + $0.threadId }
    let changed = poll(newTurns, losses)
    check("恢复时真实换轮、等待、遗忘与中断各报一次，跨来源保留原有顺序",
          ids([poll(active), blind, changed, changed]) == [[], [], ordered, []])
    check("恢复后真实离开或转为中断分别判定，不同时报结束",
          ids([poll(active), blind, poll([], [lost(.claude, "h")]), poll()])
          == [[], [], ["completed.agy-desktop/a", "completed.agy/a", "completed.c", "interrupted.h"], []])
    check("恢复时各开关独立消费事件，重新开启不补发",
          NotificationKind.allCases.allSatisfy { kind in
              let expected = ordered.filter { !$0.hasPrefix(kind.rawValue + ".") }
              return ids([poll(active), blind, changed, changed], disabled: [2: [kind]]) == [[], [], expected, []]
          })

    let oneDown = poll([task(.codex, "c", turn: "2")], claude: false, down: [.desktop])
    check("其他来源失联时可读来源照常报告换轮与离开，关闭期间已观察的结束不补发",
          ids([poll(active), oneDown, oneDown]) == [[], ["completed.agy/a", "completed.c"], []]
          && ids([poll(active), oneDown, oneDown], disabled: [1: [.completed]]) == [[], [], []])
    let cliDown = poll(down: [.cli]), desktopDown = poll(down: [.desktop])
    check("同一会话的两份 Antigravity 记录分别暂停，空结果也能结束另一端的任务",
          ids([poll([active[0], active[2]]), cliDown, desktopDown, poll()])
          == [[], ["completed.agy-desktop/a"], ["completed.agy/a"], []])
    check("Antigravity 两端交替首次可读时各自静默建立基线",
          ids([poll([waiting[0]], down: [.cli]), poll([waiting[2]], down: [.desktop]), poll([waiting[0], waiting[2]])])
          == [[], [], []])
    var child = active[1]
    child.isSubagent = true
    let filtered = poll([child], down: [.cli], unknown: ["private"]).mainSessions
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let legacy = Snapshot(tasks: [], interrupted: [], sessionsReadable: true, daemon: "", collectMs: 0, agyReadable: false)
    check("Antigravity 失联明细参与变化比较和主会话筛选，仅原有汇总状态进入 JSON",
          try cliDown != desktopDown && cliDown.count == nil && !cliDown.agyReadable
          && filtered == poll(down: [.cli], unknown: ["private"]) && legacy.unreadableAGYClients == stores
          && encoder.encode(filtered) == encoder.encode(desktopDown) && encoder.encode(cliDown) == encoder.encode(legacy))

    let codex = task(.codex, "h"), claude = waiting[1]
    let unknown = poll([codex], unknown: ["h"])
    check("同 ID 的 Codex 不覆盖 Claude 身份缺口，恢复后仍能区分正常结束和中断",
          ids([poll([claude, codex]), blind, unknown, poll([claude, codex]), poll([], [lost(.claude, "h")])])
          == [[], [], [], [], ["completed.h", "interrupted.h"]])
    let both = run([poll(), poll([claude, task(.codex, "h", waiting: true)])])[1]
    check("同 ID 的两个来源分别判断通知，正文跟随原任务顺序",
          both.map(\.kind) == [.waiting, .waiting, .orphan, .orphan]
          && both[0].body.hasPrefix("「claude1」") && both[1].body.hasPrefix("「codex1」"))
    var noClock = task(.claude, "h", turn: "temporary")
    noClock.observesActivity = false
    let throughGap = run([poll([active[1]]), blind, poll(unknown: ["h"]), poll([noClock]),
                          poll([task(.claude, "h", turn: "2")])])
    check("来源、身份、时钟连续缺失后，真实换轮只报上次可信标题",
          throughGap.map { $0.map(\.kind) } == [[], [], [], [], [.completed]]
          && throughGap.last?.first?.body == "「claude1」已完成本轮")
}
