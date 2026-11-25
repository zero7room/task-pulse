import Foundation
import TaskPulseCore

// 004: orphan reasons and controls. Time, parent PID and process facts are injected.
func checkManagement() {
    func row(_ hosting: Hosting, agent: AgentKind = .codex, pid: Int32? = 500, waiting: Bool = false,
             lastEventAt: Double = 1000, startedAt: Double = 900, cwd: String = "/work/garden",
             id: String = "t1", turn: String = "u1") -> TaskRow {
        var row = TaskRow(threadId: id, turnId: turn, title: "温室检查", hosting: hosting, source: "", approvalReadable: true,
                          lastEventAt: lastEventAt, cwd: cwd, activity: "", waiting: waiting, startedAt: startedAt,
                          elapsedSeconds: 0)
        row.agent = agent
        row.pid = pid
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
