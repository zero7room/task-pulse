import Foundation
import TaskPulseCore

// 004: orphan reasons and controls. Time, parent PID and process facts are injected.
func checkManagement() {
    func row(_ hosting: Hosting, agent: AgentKind = .codex, pid: Int32? = 500, waiting: Bool = false,
             lastEventAt: Double = 1000, startedAt: Double = 900, cwd: String = "/work/garden",
             id: String = "t1", turn: String = "u1", title: String = "温室检查") -> TaskRow {
        var row = TaskRow(threadId: id, turnId: turn, title: title, hosting: hosting, source: "", approvalReadable: true,
                          lastEventAt: lastEventAt, cwd: cwd, activity: "", waiting: waiting, startedAt: startedAt,
                          elapsedSeconds: 0)
        row.agent = agent
        row.pid = pid
        row.hostStartedAt = pid == nil ? nil : 800
        return row
    }
    let healthy = HostFacts(startedAt: 800, parentPID: 400, hasTerminal: true)
    func reasons(_ row: TaskRow, _ facts: HostFacts? = healthy, now: Double = 1100) -> [String] {
        TaskManagement.orphanReasons(row, facts: facts, now: now)
    }

    // Each rule, with its boundary.
    check("健康任务没有孤岛原因", reasons(row(.exec)).isEmpty && reasons(row(.daemon)).isEmpty)
    check("等你确认满 10 分钟才提示", reasons(row(.daemon, waiting: true), now: 1599).isEmpty
          && reasons(row(.daemon, waiting: true), now: 1600) == ["等你确认已 10 分钟"])
    check("不在等待且满 30 分钟无新记录才提示", reasons(row(.client), now: 2799).isEmpty
          && reasons(row(.client), now: 2800) == ["30 分钟没有新记录"])
    check("等待中的任务不按无新记录提示", reasons(row(.daemon, waiting: true), now: 5000) == ["等你确认已 1 小时 6 分钟"])
    check("时长文字：59、60、66、120、125 分钟依次为「59 分钟」「1 小时」「1 小时 6 分钟」「2 小时」「2 小时 5 分钟」",
          [59, 60, 66, 120, 125].map { durationText(minutes: $0) } == ["59 分钟", "1 小时", "1 小时 6 分钟", "2 小时", "2 小时 5 分钟"])
    check("无新记录满一小时的孤岛原因按小时显示", reasons(row(.client), now: 4600) == ["1 小时没有新记录"]
          && reasons(row(.client), now: 4959) == ["1 小时 5 分钟没有新记录"])
    let adopted = HostFacts(startedAt: 800, parentPID: 1, hasTerminal: false)
    check("exec 父进程为 launchd 时提示启动方已退出",
          reasons(row(.exec), adopted).first?.hasPrefix("启动它的终端或程序已退出") == true)
    check("Claude 父进程为 launchd 也提示", reasons(row(.terminal, agent: .claude), adopted).count == 1)
    check("共享宿主的父进程不作判据", reasons(row(.client), adopted).isEmpty && reasons(row(.daemon), adopted).isEmpty)
    check("父进程未知不作判据", reasons(row(.exec), HostFacts()).isEmpty && reasons(row(.exec), nil).isEmpty)
    check("自托管终端没有控制终端时提示", reasons(row(.terminal), HostFacts(startedAt: 800, parentPID: 400, hasTerminal: false))
          == ["交互式终端已经没有控制终端，窗口可能已关闭"])
    check("exec 没有控制终端是正常的", reasons(row(.exec), HostFacts(startedAt: 800, parentPID: 400, hasTerminal: false)).isEmpty)
    check("守护进程线程没有对应终端时提示窗口已关闭",
          reasons(row(.daemon), HostFacts(terminalAttached: false)).first?.hasPrefix("没有找到这个目录的 Codex 终端") == true
          && reasons(row(.daemon), HostFacts(terminalAttached: true)).isEmpty)
    check("宿主晚于本轮启动说明只是重新打开", reasons(row(.terminal), HostFacts(startedAt: 903)).first?.hasPrefix("本轮由已退出的进程发起") == true
          && reasons(row(.terminal), HostFacts(startedAt: 902)).isEmpty)
    check("多条证据按强弱排列", reasons(row(.exec, waiting: true), adopted, now: 1700).count == 2
          && reasons(row(.exec, waiting: true), adopted, now: 1700).last == "等你确认已 11 分钟")

    // Takeover memory survives the row disappearing between the two hosts.
    var tracker = TaskManagement()
    let tui = row(.terminal, pid: 600)
    let first = tracker.annotate([tui], facts: [:], now: 1000)
    _ = tracker.annotate([], facts: [:], now: 1002)
    let reopened = tracker.annotate([row(.client, pid: 56)], facts: [:], now: 1004)
    check("同一轮换了托管进程标为已停止", first.first?.orphanReasons.isEmpty == true
          && reopened.first?.orphanReasons.first?.hasPrefix("本轮由已退出的进程发起") == true)
    let nextTurn = tracker.annotate([row(.client, pid: 56, turn: "u2")], facts: [:], now: 1006)
    check("新一轮重新记录托管进程", nextTurn.first?.orphanReasons.isEmpty == true)
    check("annotate 同时填写控制项", reopened.first?.controls == [.reveal])

    // Reopened turns are listed with their reason but not counted (004 known gap 1).
    let reopenedText = "本轮由已退出的进程发起，现在的进程只是重新打开了对话，本轮实际已停止"
    func snap(_ rows: [TaskRow]) -> Snapshot {
        Snapshot(tasks: rows, interrupted: [], sessionsReadable: true, daemon: "已连接", collectMs: 1)
    }
    var handover = TaskManagement()
    let beforeHandover = handover.annotate([row(.terminal, pid: 600)], facts: [:], now: 1000)
    let afterHandover = handover.annotate([row(.client, pid: 56)], facts: [:], now: 1004)
    check("同一轮先后由两个 PID 托管时不计入菜单栏数字和 --snapshot 的 count",
          snap(beforeHandover).count == 1 && MenuStatus(snap(beforeHandover)).suffix == " 1"
          && snap(afterHandover).count == 0 && MenuStatus(snap(afterHandover)).suffix.isEmpty
          && MenuStatus(snap(afterHandover)).accessibilityLabel == "运行中的任务 0 项")
    var lateHost = TaskManagement()
    let late = lateHost.annotate([row(.client, pid: 56)], facts: ["t1": HostFacts(startedAt: 903)], now: 1100)
    var onTimeHost = TaskManagement()
    let onTime = onTimeHost.annotate([row(.client, pid: 56)], facts: ["t1": HostFacts(startedAt: 902)], now: 1100)
    check("托管进程晚于本轮开始 2 秒以上时不计数，恰好 2 秒仍计数",
          snap(late).count == 0 && MenuStatus(snap(late)).suffix.isEmpty
          && snap(onTime).count == 1 && MenuStatus(snap(onTime)).suffix == " 1")
    check("不计数的重新打开轮次仍留在面板列表，原因写明本轮实际已停止",
          snap(afterHandover).tasks.map(\.threadId) == ["t1"] && afterHandover.first?.orphanReasons.first == reopenedText
          && snap(late).tasks.count == 1 && late.first?.orphanReasons.first == reopenedText)
    let usual = [row(.exec, lastEventAt: 2700, id: "run"), row(.daemon, waiting: true, lastEventAt: 2700, id: "ask"),
                 row(.exec, lastEventAt: 2700, id: "adopted"), row(.terminal, lastEventAt: 2700, id: "closed"),
                 row(.client, id: "quiet")]
    let usualFacts = ["run": healthy, "ask": healthy, "adopted": adopted, "closed": HostFacts(startedAt: 800, parentPID: 400, hasTerminal: false),
                      "quiet": healthy]
    var usualTracker = TaskManagement()
    let usualRows = usualTracker.annotate(usual, facts: usualFacts, now: 2800)
    let usualReasons = usualRows.map { $0.orphanReasons.count }
    check("正常运行、等你确认，以及仅因父进程为 launchd、没有终端或 30 分钟无新记录而可能被遗忘的任务照常计数",
          usualReasons == [0, 0, 1, 1, 1] && snap(usualRows).count == 5 && MenuStatus(snap(usualRows)).suffix == " 5"
          && MenuStatus(snap(usualRows)).icon == "hand.raised.fill"
          && !usualRows.contains { $0.orphanReasons.contains(reopenedText) })
    check("坏输入：缺少托管进程的 PID 与事实时不判为重新打开，照常计数",
          { var t = TaskManagement(); return snap(t.annotate([row(.client, pid: nil)], facts: [:], now: 1100)).count == 1 }())
    check("Codex 会话目录夹具：终端发起的轮次被桌面端重新打开后，列表保留一行但计数为 0",
          (try? takeoverFromRollout()) == true)

    // Controls per host.
    check("客户端只能打开对话", TaskManagement.controls(row(.client)) == [.reveal])
    check("守护进程线程可中断和结束本轮", TaskManagement.controls(row(.daemon)) == [.interrupt, .terminate]
          && TaskManagement.controls(row(.daemon, pid: nil)) == [.interrupt, .terminate])
    check("exec 可中断和结束", TaskManagement.controls(row(.exec)) == [.interrupt, .terminate])
    check("自托管终端只能结束", TaskManagement.controls(row(.terminal)) == [.terminate])
    check("Claude 只能结束", TaskManagement.controls(row(.terminal, agent: .claude)) == [.terminate])
    check("不知道进程时不给信号类操作", TaskManagement.controls(row(.exec, pid: nil)).isEmpty
          && TaskManagement.controls(row(.terminal, pid: nil)).isEmpty
          && TaskManagement.controls(row(.terminal, agent: .claude, pid: nil)).isEmpty)
    check("共享宿主永不提供结束进程（客户端）", !TaskManagement.controls(row(.client)).contains(.terminate))

    // A confirmation and a queued action both refer to the turn the user actually saw.
    func actionable(_ input: TaskRow) -> TaskRow {
        var row = input
        row.controls = TaskManagement.controls(row)
        return row
    }
    let selected = actionable(row(.exec))
    let selection = TaskActionTarget(selected)
    let updated = actionable(row(.exec, waiting: true, lastEventAt: 1200, title: "温室检查（有新进展）"))
    check("仅标题、等待和活动变化仍指向原任务，本轮中断与结束正常可用",
          TaskActionTarget(updated) == selection
          && TaskActionTargets([updated]).current(.terminate, on: selected) == selection
          && TaskActionTargets([updated]).current(.interrupt, on: selected) == selection)
    var reused = selected
    reused.hostStartedAt = 800.000001
    let replacements = [row(.exec, pid: 600), reused, row(.exec, turn: "u2"), row(.exec, startedAt: 901),
                        row(.terminal), row(.daemon), row(.exec, agent: .claude), row(.exec, id: "t2")]
    check("刷新换进程、启动时刻、轮次、宿主、来源或会话后拒绝旧操作",
          replacements.allSatisfy { replacement in
              let targets = TaskActionTargets([actionable(replacement)])
              return TaskActionTarget(replacement) != selection && targets.current(.terminate, on: selected) == nil
                  && targets.current(.interrupt, on: selected) == nil
          })
    let sameID = actionable(row(.exec, agent: .claude))
    check("会话消失或不同来源出现同 ID 时，旧操作不得落到任一行",
          TaskActionTargets([]).current(.terminate, on: selected) == nil
          && TaskActionTargets([selected, sameID]).current(.terminate, on: selected) == nil
          && TaskActionTargets([sameID, selected]).current(.terminate, on: sameID) == nil)
    var revoked = selected, child = selected, forged = row(.client)
    revoked.controls = [.interrupt]
    child.isSubagent = true
    forged.controls = [.terminate]
    check("执行前同时核对原行权限、最新行权限和真实宿主能力，子代理不能借用主行权限",
          TaskActionTargets([revoked]).current(.terminate, on: selected) == nil
          && TaskActionTargets([selected]).current(.terminate, on: revoked) == nil
          && TaskActionTargets([revoked]).current(.interrupt, on: selected) == selection
          && TaskActionTargets([child]).current(.terminate, on: child) == nil
          && TaskActionTargets([forged]).current(.terminate, on: forged) == nil)
    let noPID = actionable(row(.daemon, pid: nil))
    check("守护进程无需 PID 即可操作指定轮次，换轮后拒绝旧请求",
          TaskActionTargets([noPID]).current(.terminate, on: noPID) == TaskActionTarget(noPID)
          && TaskActionTargets([noPID]).current(.interrupt, on: noPID) == TaskActionTarget(noPID)
          && TaskActionTargets([actionable(row(.daemon, pid: nil, turn: "u2"))]).current(.terminate, on: noPID) == nil)
    let reloaded = actionable(row(.exec, agent: .claude, startedAt: 901))
    check("Claude 同轮转录重读时文件时间变化不重置确认，换轮后仍需重新确认",
          TaskActionTargets([reloaded]).current(.terminate, on: sameID) == TaskActionTarget(sameID)
          && TaskActionTargets([actionable(row(.exec, agent: .claude, turn: "u2"))]).current(.terminate, on: sameID) == nil)

    // Daemon client matching.
    let plain = TerminalClient(pid: 7, cwd: "/private/tmp/garden", arguments: ["修好温室"])
    check("终端按目录匹配，/private 前缀等价", plain.matches(threadId: "t1", cwd: "/tmp/garden")
          && !plain.matches(threadId: "t1", cwd: "/tmp/other"))
    check("-C 指定的目录优先于进程目录",
          TerminalClient(pid: 7, cwd: "/home", arguments: ["-C", "/tmp/garden"]).matches(threadId: "t1", cwd: "/tmp/garden")
          && TerminalClient(pid: 7, cwd: "/tmp", arguments: ["--cd", "garden"]).matches(threadId: "t1", cwd: "/tmp/garden"))
    check("resume 的线程 id 直接匹配", TerminalClient(pid: 7, cwd: "/", arguments: ["resume", "t1"]).matches(threadId: "t1", cwd: "/x"))

    // Signal safety (TaskController.verify uses exactly this).
    let exec = row(.exec, pid: 500)
    let cli = "/u/.local/lib/node_modules/@openai/codex/vendor/bin/codex"
    func live(pid: Int32 = 500, start: Double = 800, uid: UInt32 = 501, path: String = cli, args: [String] = ["exec"],
              lock: Bool = true) -> ProcessCheck {
        ProcessCheck(pid: pid, startedAt: start, uid: uid, executable: path, arguments: args, holdsThreadLock: lock)
    }
    func refusal(_ row: TaskRow, _ process: ProcessCheck?, recorded: (pid: Int32, startedAt: TimeInterval)? = (500, 800)) -> String? {
        TaskManagement.signalRefusal(row, recorded: recorded, live: process, uid: 501, ownPID: 42)
    }
    check("校验全部通过时允许发信号", refusal(exec, live()) == nil)
    check("PID 复用：启动时间不同则拒绝", refusal(exec, live(start: 800.000001)) == "进程号已被其他进程复用")
    var noBirth = selected
    noBirth.hostStartedAt = nil
    check("采集与实时进程均已更新时，原行启动时间不符或缺失仍拒绝发信号",
          refusal(exec, live(start: 800.000001), recorded: (500, 800.000001)) == "进程号已被其他进程复用"
          && refusal(noBirth, live()) != nil && TaskActionTargets([noBirth]).current(.terminate, on: noBirth) == nil
          && refusal(sameID, live(start: 801, path: "/opt/claude", lock: false), recorded: (500, 801)) != nil)
    check("即使实时可执行文件看似独占，采集时属于共享 Codex 宿主就拒绝进程信号",
          refusal(row(.client), live()) != nil && refusal(row(.daemon), live()) != nil)
    check("PID 变了或没有采集记录则拒绝", refusal(exec, live(), recorded: (501, 800)) == "任务信息已过期，请等面板刷新后再试"
          && refusal(exec, live(), recorded: nil) == "任务信息已过期，请等面板刷新后再试")
    check("进程已退出则拒绝", refusal(exec, nil) == "进程已经退出")
    check("其他用户的进程拒绝", refusal(exec, live(uid: 0)) == "不是当前用户的进程")
    check("PID 1 与自身拒绝", refusal(row(.exec, pid: 1), live(pid: 1), recorded: (1, 800)) == "拒绝向系统进程发信号"
          && refusal(row(.exec, pid: 42), live(pid: 42), recorded: (42, 800)) == "拒绝向系统进程发信号")
    check("共享宿主保护：桌面 app-server", refusal(exec, live(path: "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
                                                         args: ["app-server", "--listen", "stdio://"]))
          == "这是共享的 Codex 宿主进程，结束它会影响其他对话")
    check("共享宿主保护：守护进程包路径与 app-server 参数",
          refusal(exec, live(path: "/u/.codex/packages/app-server-daemon/releases/0.171.0/bin/codex", args: [])) != nil
          && refusal(exec, live(args: ["app-server", "--listen", "unix://"])) == "这是共享的 Codex 宿主进程，结束它会影响其他对话")
    check("可执行文件不是 codex 拒绝", refusal(exec, live(path: "/bin/zsh")) == "进程不是 codex")
    check("不再持有线程锁拒绝", refusal(exec, live(lock: false)) == "进程已不再托管这条对话")
    let claude = row(.terminal, agent: .claude, pid: 500)
    check("Claude 进程按路径识别", refusal(claude, live(path: "/u/.local/share/claude/versions/2.1.330", args: [], lock: false)) == nil
          && refusal(claude, live(path: "/opt/node/bin/node", args: [], lock: false)) == "进程不是 claude")
}

/// A turn started in a TUI, then reopened by the desktop app, read from a rollout in a temporary
/// Codex home (TASKPULSE_CODEX_HOME / TASKPULSE_CLAUDE_HOME point there, never at the real ones).
private func takeoverFromRollout() throws -> Bool {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("taskpulse-takeover-\(UUID().uuidString)")
    let saved = ["TASKPULSE_CODEX_HOME", "TASKPULSE_CLAUDE_HOME"].map { ($0, ProcessInfo.processInfo.environment[$0]) }
    setenv("TASKPULSE_CODEX_HOME", root.appendingPathComponent("codex").path, 1)
    setenv("TASKPULSE_CLAUDE_HOME", root.appendingPathComponent("claude").path, 1)
    defer {
        for (key, value) in saved {
            if let value { setenv(key, value, 1) } else { unsetenv(key) }
        }
        try? fm.removeItem(at: root)
    }
    guard let codexHome = ProcessInfo.processInfo.environment["TASKPULSE_CODEX_HOME"] else { return false }
    let sessions = URL(fileURLWithPath: codexHome).appendingPathComponent("sessions/2026/11/26")
    try fm.createDirectory(at: sessions, withIntermediateDirectories: true)
    try fm.createDirectory(at: root.appendingPathComponent("claude"), withIntermediateDirectories: true)
    let url = sessions.appendingPathComponent("rollout-takeover.jsonl")
    try fm.copyItem(at: fixtures.appendingPathComponent("exec.jsonl"), to: url)
    let state = try read(url)
    let id = state.meta.id
    let tui = LockOwner(pid: 108, executable: "/local/bin/codex", arguments: ["-c", "a=b"])
    let desktop = LockOwner(pid: 101, executable: "/Applications/ChatGPT.app/Contents/MacOS/codex", arguments: [])
    var summary = TaskSummary()
    var management = TaskManagement()
    func snapshot(_ owner: LockOwner, now: TimeInterval) -> Snapshot {
        // Same steps as Collector.manage: the lock owner's pid goes on the row, then annotate.
        let rows = summary.collect(states: [id: state], owners: [id: owner], daemon: DaemonStatus(connected: false),
                                   titles: [:], now: now).tasks.map { row -> TaskRow in
            var row = row
            row.pid = owner.pid
            return row
        }
        return Snapshot(tasks: management.annotate(rows, facts: [:], now: now), interrupted: [], sessionsReadable: true,
                        daemon: "未使用", collectMs: 1)
    }
    let running = snapshot(tui, now: 200)
    let reopened = snapshot(desktop, now: 202)
    return running.count == 1 && running.tasks.first?.orphanReasons.isEmpty == true
        && reopened.count == 0 && reopened.tasks.map(\.threadId) == [id]
        && reopened.tasks.first?.orphanReasons.first?.hasPrefix("本轮由已退出的进程发起") == true
}
