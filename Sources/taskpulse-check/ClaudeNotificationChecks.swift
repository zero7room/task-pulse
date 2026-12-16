import Foundation
import TaskPulseCore

/// Poll synthetic presence and transcript files through the same notification pipeline as the app.
func checkClaudeNotificationGaps(_ dir: URL) throws {
    struct Sample {
        var stamp = "1700003990000"
        var status = "busy"
        var process = #""Tue Nov 14 22:13:20 2023""#
        var turn: Int?
        var dead = false
        var adopted = false
        var deleted = false
        var enabled = true
        var name = ""
        var offset: TimeInterval = 0
    }
    let birth = 1_700_000_000.0, now = birth + 4000
    let normal = Sample(), bad = Sample(stamp: "1e30"), next = Sample(stamp: "1700003999000")
    let old = Sample(stamp: "1700000002000"), waiting = Sample(stamp: "1700000002000", status: "waiting")
    let hidden = Sample(process: "false"), malformed = Sample(process: #""Tue Nov 14 22:12:80 2023""#)
    let dead = Sample(dead: true), idle = Sample(status: "idle")

    func run(_ steps: [Sample], observe: (Snapshot) -> Void = { _ in }) throws -> [[PulseNotification]] {
        let home = dir.appendingPathComponent(UUID().uuidString)
        let session = home.appendingPathComponent("sessions/7.json")
        let transcript = home.appendingPathComponent("projects/-demo/a.jsonl")
        let fm = FileManager.default
        for file in [session, transcript] {
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        var cache = ClaudeSessions(home: home)
        var summary = ClaudeSummary()
        var management = TaskManagement()
        var tracker = NotificationTracker()
        return try steps.map { step in
            if step.deleted {
                try fm.removeItem(at: session)
            } else {
                let text = """
                {"pid":7,"sessionId":"a","cwd":"/demo","startedAt":1700000001250,"status":"\(step.status)",
                 "name":"\(step.name)","nameSource":"user","procStart":\(step.process),"statusUpdatedAt":\(step.stamp)}
                """
                try Data(text.utf8).write(to: session, options: .atomic)
            }
            if let turn = step.turn {
                let text = """
                {"type":"user","timestamp":"2023-11-14T23:19:50Z","turnPosition":{"promptIndex":1,"turnIndex":\(turn)},"message":{"role":"user","content":"T\(turn)"}}\n
                """
                try Data(text.utf8).write(to: transcript, options: .atomic)
            } else if fm.fileExists(atPath: transcript.path) {
                try fm.removeItem(at: transcript)
            }
            let time = now + step.offset
            let current = try cache.poll(now: time, birth: { _ in step.dead ? nil : birth })
            let list = summary.collect(current, now: time, unverifiedIDs: cache.unverifiedIDs)
            let facts = ["a": HostFacts(startedAt: birth, parentPID: step.adopted ? 1 : 55)]
            let rows = management.annotate(list.tasks, facts: facts, now: time)
            let snapshot = Snapshot(tasks: rows, interrupted: list.interrupted, sessionsReadable: true,
                                    daemon: "", collectMs: 0, unverifiedClaudeIDs: cache.unverifiedIDs)
            observe(snapshot)
            return tracker.update(snapshot.mainSessions, waitingEnabled: step.enabled, orphanEnabled: step.enabled,
                                  completedEnabled: step.enabled, interruptedEnabled: step.enabled)
        }
    }
    func kinds(_ steps: [Sample]) throws -> [[NotificationKind]] {
        try run(steps).map { $0.map(\.kind) }
    }
    check("Claude 身份连续损坏并恢复同轮时不重复等待、遗忘和结束通知",
          try kinds([waiting, hidden, malformed, waiting]) == [[], [], [], []])
    check("Claude 身份恢复后空闲、删除或换轮只结算一次",
          try kinds([normal, hidden, hidden, idle, idle]) == [[], [], [], [.completed], []]
          && kinds([normal, hidden, Sample(deleted: true)]) == [[], [], [.completed]]
          && kinds([normal, hidden, next, next]) == [[], [], [.completed], []])
    check("Claude 身份恢复后真实中断只报一次，已有中断不重报",
          try kinds([normal, hidden, dead, dead]) == [[], [], [.interrupted], []]
          && kinds([dead, malformed, dead]) == [[], [], []])
    var losses = [TimeInterval?]()
    let interrupted = try run([
        normal, Sample(dead: true, offset: 1), Sample(process: "false", offset: 3),
        Sample(stamp: "null", dead: true, offset: 4), Sample(process: "false", offset: 599),
        Sample(dead: true, offset: 601), Sample(process: "false", offset: 603), Sample(dead: true, offset: 604)
    ]) { losses.append($0.interrupted.first?.interruptedAt) }
    check("Claude 身份损坏期间隐藏中断行，恢复不重置轮次或十分钟期限，过期后不再出现",
          losses == [nil, now + 1, nil, now + 1, nil, nil, nil, nil]
          && interrupted.flatMap { $0.map(\.kind) } == [.interrupted])
    check("Claude 丢失身份后真正退出、空闲或存活均清理旧中断，再次中断正常通知",
          try [Sample(deleted: true), idle, normal].allSatisfy {
              try kinds([dead, hidden, $0, dead]) == [[], [], [], [.interrupted]]
          })
    check("Claude 异常时钟不把会话年龄当作本轮静默，不重复报已有孤岛",
          try kinds([normal, bad, normal, bad, normal]) == [[], [], [], [], []]
          && kinds([old, bad, old]) == [[], [], []] && kinds([bad, bad, normal]) == [[], [], []])
    let missingWait = Sample(stamp: "null", status: "waiting")
    check("Claude 时钟缺失期间保留真实等待与宿主变化，等待切换后重新判断静默",
          try kinds([normal, missingWait, bad, missingWait]) == [[], [.waiting], [], [.waiting]]
          && kinds([normal, Sample(stamp: "1e30", adopted: true), Sample(adopted: true)]) == [[], [.orphan], []]
          && kinds([waiting, bad, old]) == [[], [], [.orphan]])
    let renamed = try run([Sample(stamp: "null", name: "旧名"),
                           Sample(stamp: "null", status: "waiting", name: "新名"),
                           Sample(stamp: "null", status: "waiting", adopted: true, name: "最新名"), idle])
    check("Claude 没有轮次时钟时等待、遗忘和结束通知跟随当前名称",
          renamed.map { $0.map(\.kind) } == [[], [.waiting], [.orphan], [.completed]]
          && renamed[1].first?.body.hasPrefix("「新名」") == true
          && renamed[2].first?.body.hasPrefix("「最新名」") == true
          && renamed[3].first?.body == "「最新名」已完成本轮")
    let changed = try run([Sample(turn: 1), bad, Sample(turn: 2)])
    check("Claude 时钟间隙保留真实轮次和上轮标题，有效状态时间变化仍可识别",
          try changed.map { $0.map(\.kind) } == [[], [], [.completed]]
          && changed.last?.first?.body == "「T1」已完成本轮"
          && kinds([Sample(turn: 1), bad, Sample(turn: 1)]) == [[], [], []]
          && kinds([normal, bad, next]) == [[], [], [.completed]])
    let prompt = Sample(stamp: "1700003993000", status: "waiting", name: "等待")
    let resumed = Sample(stamp: "1700003996000", name: "继续")
    let nextWait = Sample(stamp: next.stamp, status: "waiting")
    let transitions = try run([normal, prompt, resumed, next, idle])
    check("Claude 无对话记录时等待与继续只更新状态基线，同状态换轮和真实退出各结算一次",
          transitions.map { $0.map(\.kind) } == [[], [.waiting], [], [.completed], [.completed]]
          && transitions[1].first?.body.hasPrefix("「等待」") == true
          && transitions[3].first?.body == "「继续」已完成本轮")
    check("Claude 缺少时钟期间已观察到的等待切换不跨间隙推断换轮，同状态仍可换轮",
          try kinds([normal, missingWait, hidden, bad, resumed, next]) == [[], [.waiting], [], [], [], [.completed]]
          && kinds([prompt, bad, nextWait, idle]) == [[], [], [.waiting], [.completed]]
          && kinds([prompt, missingWait, nextWait]) == [[], [], [.completed]])
    let exited = try run([Sample(name: "上一轮"), missingWait, Sample(deleted: true)])
    check("Claude 状态切换后缺钟时保留上轮标题，真实中断优先",
          try exited.last?.first?.body == "「上一轮」已完成本轮"
          && kinds([normal, missingWait, dead]) == [[], [.waiting], [.interrupted]])
    let first = Sample(turn: 1), second = Sample(turn: 2)
    let restored = try run([normal, first, prompt, resumed, first, second])
    check("Claude 首次获得对话位置和同轮恢复均不补发，真实换轮使用上轮标题",
          restored.map { $0.map(\.kind) } == [[], [], [.waiting], [], [], [.completed]]
          && restored.last?.first?.body == "「T1」已完成本轮")
    let newPrompt = Sample(status: "waiting", turn: 2)
    let recovered = try run([first, prompt, hidden, newPrompt])
    check("Claude 对话位置跨时钟与身份间隙仍可换轮，真实换轮也可同时进入等待",
          try recovered.map { $0.map(\.kind) } == [[], [.waiting], [], [.completed]]
          && recovered.last?.first?.body == "「T1」已完成本轮"
          && kinds([first, newPrompt]) == [[], [.waiting, .completed]]
          && run([first, prompt, idle]).last?.first?.body == "「T1」已完成本轮")
    check("Claude 对话位置恢复时关闭通知不补发，下一次退出正常结算",
          try kinds([first, prompt, Sample(turn: 2, enabled: false), second, idle]) == [[], [.waiting], [], [], [.completed]])
    check("Claude 身份恢复时关闭通知不补发",
          try kinds([normal, hidden, Sample(status: "idle", enabled: false), idle]) == [[], [], [], []])

    func row(_ id: String, turn: String) -> TaskRow {
        var row = TaskRow(threadId: id, turnId: turn, title: id, hosting: .terminal, source: "cli",
                          approvalReadable: true, lastEventAt: now, cwd: "/demo", activity: "测试",
                          waiting: false, startedAt: birth, elapsedSeconds: 10)
        row.agent = .claude
        return row
    }
    func snapshot(_ tasks: [TaskRow], _ unknown: Set<String> = []) -> Snapshot {
        Snapshot(tasks: tasks, interrupted: [], sessionsReadable: true, daemon: "", collectMs: 0, unverifiedClaudeIDs: unknown)
    }
    var child = row("child", turn: "1")
    child.isSubagent = true
    let gap = snapshot([child], ["secret"]).mainSessions
    check("Claude 未核实标识只用于本机通知，参与变化比较，不计数也不写入快照",
          try gap != snapshot([]) && gap.unverifiedClaudeIDs == ["secret"] && gap.tasks.isEmpty && gap.count == 0
          && !String(decoding: JSONEncoder().encode(gap), as: UTF8.self).contains("secret"))
    var tracker = NotificationTracker()
    let a = row("a", turn: "1"), b = row("b", turn: "1")
    let sequence = [snapshot([a, b, row("c", turn: "1")]), snapshot([row("b", turn: "2")], ["a"]),
                    snapshot([row("a", turn: "2"), row("b", turn: "2")], ["a"])]
    let events = sequence.map {
        tracker.update($0, waitingEnabled: true, orphanEnabled: true, completedEnabled: true, interruptedEnabled: true)
            .map(\.identifier)
    }
    check("Claude 身份不明只保护受影响的会话，其他任务正常结算且真实同 ID 优先",
          events == [[], ["completed.b", "completed.c"], ["completed.a"]])
}
