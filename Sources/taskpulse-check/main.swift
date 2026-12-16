import Foundation
import TaskPulseCore

let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures")
var passed = 0
var failed = 0
func check(_ name: String, _ condition: @autoclosure () throws -> Bool) {
    do {
        if try condition() { print("PASS \(name)"); passed += 1 }
        else { print("FAIL \(name)"); failed += 1 }
    } catch { print("FAIL \(name)（\(error)）"); failed += 1 }
}


enum FixtureError: Error { case invalid(String) }

func read(_ url: URL) throws -> ThreadState {
    var reader = RolloutReader()
    try reader.update(from: url)
    guard let state = reader.state else { throw FixtureError.invalid(url.lastPathComponent) }
    return state
}

func append(_ data: Data, to url: URL) throws {
    let file = try FileHandle(forWritingTo: url)
    defer { try? file.close() }
    try file.seekToEnd()
    try file.write(contentsOf: data)
}

func checkSummary() throws {
    let client = try read(fixtures.appendingPathComponent("client.jsonl"))
    let exec = try read(fixtures.appendingPathComponent("exec.jsonl"))
    let a = client.meta.id
    let b = exec.meta.id
    let states = [a: client, b: exec]
    let desktop = LockOwner(pid: 101, executable: "/Applications/ChatGPT.app/Contents/MacOS/codex", arguments: [])
    let terminal = LockOwner(pid: 102, executable: "/local/bin/codex", arguments: [])
    let owners = [a: desktop, b: terminal]
    let online = DaemonStatus(connected: true)
    var names = ThreadNames()
    try names.update(from: fixtures.appendingPathComponent("session_index.jsonl"))
    var summary = TaskSummary()

    func list(_ locks: [String: LockOwner], _ daemon: DaemonStatus, _ now: Double) -> TaskList {
        summary.collect(states: states, owners: locks, daemon: daemon, titles: names.titles, now: now)
    }
    let both = list(owners, online, 200)
    check("同目录两线程分别计数，按开始时间排序", both.tasks.map(\.id) == [a, b] && both.count == 2)
    check("客户端与 source=exec 的来源", both.tasks.map(\.source) == ["客户端", "终端 · exec"])
    check("线程名取索引最后一条", both.tasks.map(\.title) == ["新花历", "温室检查"])
    let cleaned = summary.collect(states: states, owners: owners, daemon: online,
                                  titles: [a: " \t > ## - * 花期记录 \t ", b: "### " + String(repeating: "苗", count: 41)], now: 200)
    check("索引标题清除嵌套标记和首尾空白，再按字符截短并加省略号", cleaned.tasks.map(\.title) == ["花期记录", String(repeating: "苗", count: 40) + "…"])
    func indexTitle(_ raw: String) -> String? {
        summary.collect(states: states, owners: owners, daemon: online, titles: [a: raw], now: 200).tasks.first?.title
    }
    let forty = String(repeating: "苗", count: 40)
    check("恰好 40 个字符的标题原样返回，不加省略号", indexTitle(forty) == forty)
    check("41 个字符的标题保留前 40 个字符并加「…」", indexTitle(forty + "芽") == forty + "…")
    check("多行标题只取首行再截短", indexTitle(forty + "芽\n第二行") == forty + "…" && indexTitle("短标题\n" + forty + "芽") == "短标题")
    check("带「# 」前缀的标题先去前缀再判断长度", indexTitle("# " + forty) == forty && indexTitle("## " + forty + "芽") == forty + "…")
    let emptyName = summary.collect(states: states, owners: owners, daemon: online, titles: [a: " > ### "], now: 200)
    check("纯标记线程名回退到用户消息", emptyName.tasks.first?.title == "核对春季花期")
    check("测试子进程不增加计数", both.count == 2 && both.tasks.last?.activity == "正在运行测试：make check")
    check("过程说明只取 commentary", both.tasks.first?.activity == "正在整理花期记录")
    check("耗时从 started_at 的秒数计算", both.tasks.map(\.elapsedSeconds) == [100, 80])
    let again = try read(fixtures.appendingPathComponent("exec.jsonl"))
    var fresh = TaskSummary()
    let restarted = fresh.collect(states: [b: again], owners: owners, daemon: online, titles: [:], now: 203)
    check("重启保留起点和已用时", restarted.tasks.first?.startedAt == 120 && restarted.tasks.first?.elapsedSeconds == 83)
    check("无用户消息时用目录与短 id", restarted.tasks.first?.title == "花园 · bbbbbbbb")
    let appServer = LockOwner(pid: 102, executable: "/local/bin/codex", arguments: ["app-server"])
    let fallback = fresh.collect(states: [a: client], owners: [a: appServer], daemon: online, titles: [:], now: 200)
    check("本轮第一条真实用户消息第一行", fallback.tasks.first?.title == "核对春季花期")
    check("守护进程托管的普通终端", fallback.tasks.first?.source == "终端")
    let cli = LockOwner(pid: 103, executable: "/local/bin/codex", arguments: ["exec"])
    check("exec 子命令来源", list([a: cli, b: terminal], online, 200).tasks.first?.source == "终端 · exec")
    let app = LockOwner(pid: 104, executable: "/Applications/Codex.app/Contents/Resources/codex", arguments: ["exec"])
    check("应用内可执行路径优先", list([a: app, b: terminal], online, 200).tasks.first?.source == "客户端")
    let daemonOwner = LockOwner(pid: 105, executable: "/test/app-server-daemon/releases/v/bin/codex", arguments: [])
    let interactive = try read(fixtures.appendingPathComponent("daemon.jsonl"))
    let d = interactive.meta.id
    func interactiveList(_ owner: LockOwner, _ daemon: DaemonStatus, _ now: Double) -> TaskList {
        summary.collect(states: [a: client, d: interactive], owners: [a: desktop, d: owner],
                        daemon: daemon, titles: names.titles, now: now)
    }
    let waiting = interactiveList(daemonOwner, DaemonStatus(connected: true, approvals: [a, d]), 205)
    check("终端审批置顶并继续计数计时", waiting.tasks.map(\.id) == [d, a] && waiting.tasks.first?.waiting == true
          && waiting.tasks.first?.activity == "等你确认：运行 make check" && waiting.tasks.first?.elapsedSeconds == 85)
    check("桌面私有审批不从守护进程推断", waiting.tasks.last?.waiting == false)
    let input = interactiveList(daemonOwner, DaemonStatus(connected: true, userInput: [d]), 206)
    check("守护进程报告等待输入，保留计数", input.tasks.first?.waiting == true && input.tasks.first?.activity == "等你确认" && input.count == 2)
    let offline = interactiveList(daemonOwner, DaemonStatus(connected: false, approvals: [d]), 206)
    check("守护进程断线清除审批状态并保持计数", offline.count == 2 && offline.tasks.allSatisfy { !$0.waiting })
    check("自定义安装目录的 ChatGPT 客户端优先于 app-server 参数",
          LockOwner(pid: 10, executable: "/Volumes/Apps/ChatGPT.app/bin/codex", arguments: ["app-server"]).hosting == .client)
    check("非系统目录的 Codex 客户端优先于 exec 参数",
          LockOwner(pid: 11, executable: "/Users/test/Applications/Codex.app/bin/codex", arguments: ["exec"]).hosting == .client)
    check("守护进程由包路径或独立 argv 识别", daemonOwner.hosting == .daemon && appServer.hosting == .daemon)
    let tui = LockOwner(pid: 108, executable: "/local/bin/codex", arguments: ["-c", "a=b"])
    check("TUI -c 没有子命令时是终端自托管", tui.hosting == .terminal)
    check("选项值或提示里的 exec 不是子命令",
          LockOwner(pid: 108, executable: "/bin/codex", arguments: ["-c", "exec"]).hosting == .terminal &&
          LockOwner(pid: 108, executable: "/bin/codex", arguments: ["resume", "exec"]).hosting == .terminal)
    check("全局选项后的 exec 子命令", LockOwner(pid: 108, executable: "/bin/codex", arguments: ["-m", "test", "exec"]).hosting == .exec)
    let cliRow = interactiveList(tui, DaemonStatus(connected: true, approvals: [d], userInput: [d]), 205).tasks.last
    check("同一条 cli/codex-tui 记录由实际锁主区分审批能力", cliRow?.source == "终端" && cliRow?.waiting == false
          && cliRow?.approvalReadable == false && waiting.tasks.first?.hosting == .daemon)
    let flags = DaemonStatus(connected: true, approvals: [a,b], userInput: [a,b])
    let nonDaemon = list([a: tui, b: terminal], flags, 205)
    check("自托管及 exec 均忽略守护进程等待标志", nonDaemon.tasks.allSatisfy { !$0.waiting })
    check("客户端、TUI、exec、已连接和断线守护进程的审批可读性",
          both.tasks.map(\.approvalReadable) == [false, true] &&
          nonDaemon.tasks.map(\.approvalReadable) == [false, true] &&
          waiting.tasks.first?.approvalReadable == true && offline.tasks.last?.approvalReadable == false)
    check("仅不可读的行在 help 里提示", both.tasks.first?.help.contains("此任务的命令审批状态无法读取") == true
          && both.tasks.last?.help.contains("无法读取") == false)
    func snapshot(_ rows: [TaskRow], ms: Double = 1) -> Snapshot {
        Snapshot(tasks: rows, interrupted: [], sessionsReadable: true, daemon: "已连接", collectMs: ms)
    }
    let notes = snapshot(offline.tasks + nonDaemon.tasks).approvalNotes
    check("按出现的来源各显示一行限制", notes == ["客户端任务的命令审批无法读取", "带 -c 启动的终端任务审批无法读取", "终端审批状态不可读"])
    check("审批全可读与空列表均无脚注", snapshot(fallback.tasks + restarted.tasks).approvalNotes.isEmpty && snapshot([]).approvalNotes.isEmpty)
    check("无等待沿用普通图标", MenuStatus(snapshot(both.tasks)).icon == "waveform.path.ecg"
          && MenuStatus(snapshot(both.tasks)).accessibilityLabel == "运行中的任务 2 项（Codex 2 项）")
    check("有任务的菜单保留数字，空闲时隐藏数字", MenuStatus(snapshot(both.tasks)).suffix == " 2" && MenuStatus(snapshot([])).suffix.isEmpty)
    check("等待图标及无障碍计数", MenuStatus(snapshot(waiting.tasks)).icon == "hand.raised.fill"
          && MenuStatus(snapshot(waiting.tasks)).accessibilityLabel == "运行中的任务 2 项（Codex 2 项），其中 1 项等你确认")
    check("相同快照忽略采集耗时与走秒", snapshot(both.tasks) == snapshot(list(owners, online, 201).tasks, ms: 32))
    check("等待及守护进程状态变化触发发布", snapshot(both.tasks) != snapshot(waiting.tasks)
          && snapshot(both.tasks) != Snapshot(tasks: both.tasks, interrupted: [], sessionsReadable: true, daemon: "不可读", collectMs: 1))
    let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(snapshot(nonDaemon.tasks))) as? [String: Any]
    let first = (encoded?["tasks"] as? [[String: Any]])?.first
    check("快照包含托管方式、审批可读性和最近记录时间", first?["hosting"] as? String == "terminal"
          && first?["approvalReadable"] as? Bool == false && first?["lastEventAt"] as? Double == nonDaemon.tasks.first?.lastEventAt)
    let loss = list([b: terminal], online, 4000)
    check("失锁的未结束轮次只进入异常中断区", loss.count == 1 && loss.interrupted.map(\.id) == [a]
          && loss.interrupted.first?.reason == "进程已退出，未正常结束")
    check("退出前运行再久也从失锁时计满十分钟", list([b: terminal], online, 4599).interrupted.count == 1)
    check("满十分钟移除且不重新出现", list([b: terminal], online, 4600).interrupted.isEmpty
          && list([b: terminal], online, 4601).interrupted.isEmpty)
    check("持锁恢复后清除异常中断", list(owners, online, 4602).count == 2 && list(owners, online, 4602).interrupted.isEmpty)
    check("计时格式", elapsedText(startedAt: 100, now: 169) == "1:09" && elapsedText(startedAt: 100, now: 3761) == "1:01:01")
}

func checkClassification(_ dir: URL) throws {
    let headers = try String(contentsOf: fixtures.appendingPathComponent("classification.jsonl"), encoding: .utf8)
    let event = #"{"type":"event_msg","payload":{"type":"task_started","turn_id":"t","started_at":100}}"#
    for header in headers.split(whereSeparator: \.isNewline) {
        let url = dir.appendingPathComponent("class.jsonl")
        try Data("\(header)\n\(event)\n".utf8).write(to: url)
        let state = try read(url)
        let id = state.meta.id
        var summary = TaskSummary()
        let owner = LockOwner(pid: 105, executable: "/local/bin/codex", arguments: [])
        let list = summary.collect(states: [id: state], owners: [id: owner], daemon: DaemonStatus(connected: false),
                                   titles: [:], now: 200)
        check("线程类别 \(id)", list.count == (["created", "voice", "helper", "nested"].contains(id) ? 1 : 0) && list.interrupted.isEmpty)
    }
}

func checkTurnSteps(_ dir: URL) throws {
    let steps = try String(contentsOf: fixtures.appendingPathComponent("turn-steps.jsonl"), encoding: .utf8)
    let url = dir.appendingPathComponent("steps.jsonl")
    try FileManager.default.copyItem(at: fixtures.appendingPathComponent("exec.jsonl"), to: url)
    var reader = RolloutReader()
    try reader.update(from: url)
    var summary = TaskSummary()
    for line in steps.split(whereSeparator: \.isNewline) {
        guard let step = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              let event = step["event"], let label = step["label"] as? String else { throw FixtureError.invalid("步骤") }
        var data = try JSONSerialization.data(withJSONObject: event)
        data.append(10)
        try append(data, to: url)
        try reader.update(from: url)
        guard let state = reader.state else { throw FixtureError.invalid("步骤缺少线程") }
        let id = state.meta.id
        let owner = LockOwner(pid: 106, executable: "/local/bin/codex", arguments: ["exec"])
        let list = summary.collect(states: [id: state], owners: [id: owner], daemon: DaemonStatus(connected: false),
                                   titles: [:], now: 200)
        let row = list.tasks.first
        let count = step["count"] as? Int ?? 1
        check(label, list.count == count && (count == 0 || (
            row?.activity == step["activity"] as? String && row?.waiting == (step["waiting"] as? Bool ?? false)
            && (step["title"] == nil || row?.title == step["title"] as? String)
            && (step["startedAt"] == nil || row?.startedAt == step["startedAt"] as? Double)
            && (step["elapsedSeconds"] == nil || row?.elapsedSeconds == step["elapsedSeconds"] as? Int))))
    }
}

func checkCursor(_ dir: URL) throws {
    let url = dir.appendingPathComponent("tail.jsonl")
    let first = try Data(contentsOf: fixtures.appendingPathComponent("exec.jsonl"))
    guard let lf = first.firstIndex(of: 10) else { throw FixtureError.invalid("首行") }
    try first.write(to: url)
    var reader = RolloutReader()
    try reader.update(from: url)
    check("线程 id 取自首行，轮次取自开始事件", reader.state?.meta.id.hasPrefix("bbbbbbbb") == true
          && reader.state?.turn?.id == "summer")
    let ending = Data(#"{"type":"event_msg","payload":{"type":"task_complete","turn_id":"summer","last_agent_message":"花"}}"#.utf8)
    let split = ending.firstIndex(of: 0xe8)!
    try append(ending.prefix(split + 1), to: url)
    try reader.update(from: url)
    check("写到 UTF-8 字符中间暂不消费", reader.state?.turn?.id == "summer" && reader.offset == UInt64(first.count + split + 1))
    try append(ending.dropFirst(split + 1) + [10], to: url)
    try reader.update(from: url, allowColdStart: false)
    check("失锁时仍能补读刚写完整的结束事件", reader.state?.turn == nil)
    try reader.update(from: url)
    check("无新字节保留偏移", reader.offset == UInt64(first.count + ending.count + 1))
    try first.write(to: url)
    try reader.update(from: url)
    check("文件截断后重置", reader.state?.turn?.id == "summer")
    let client = try Data(contentsOf: fixtures.appendingPathComponent("client.jsonl"))
    try client.write(to: url, options: .atomic)
    try reader.update(from: url, allowColdStart: false)
    check("失锁后只补读增量，换文件不触发冷启动回扫", reader.state?.turn?.id == "summer")
    try reader.update(from: url)
    check("同路径换文件后重读首行", reader.state?.turn?.id == "spring")
    var wrongSegment = RolloutReader()
    try wrongSegment.update(from: url, expectedID: "different-id")
    check("分段文件名误中时只认首行权威 id", wrongSegment.state?.meta.id != "different-id"
          && wrongSegment.state?.turn == nil)
    var padding = Data(#"{"type":"other","payload":""#.utf8)
    padding.append(Data(repeating: 120, count: 6 * 1024 * 1024))
    padding.append(Data("\"}\n".utf8))
    padding.append(Data(#"{"type":"event_msg","payload":{"type":"agent_message","phase":"commentary","message":"核对完毕","example":"task_started"}}"#.utf8))
    padding.append(10)
    try append(padding, to: url)
    try reader.update(from: url)
    check("增量读取六 MiB 填充行后仍从原起点计时", reader.state?.turn?.startedAt == 100)
    var cold = RolloutReader()
    try cold.update(from: url)
    guard let state = cold.state else { throw FixtureError.invalid("长轮次") }
    let id = state.meta.id
    let owner = LockOwner(pid: 107, executable: "/local/bin/codex", arguments: [])
    var summary = TaskSummary()
    let list = summary.collect(states: [id: state], owners: [id: owner], daemon: DaemonStatus(connected: false),
                               titles: [:], now: 240)
    check("持锁线程冷启动找回距尾超过六 MiB 的开始事件", list.count == 1 && list.tasks.first?.turnId == "spring"
          && list.tasks.first?.startedAt == 100 && list.tasks.first?.elapsedSeconds == 140)
    check("忽略正文中的同名标记，回放至最后一行", list.tasks.first?.title == "核对春季花期" && list.tasks.first?.activity == "核对完毕")

    // Put the first reverse block boundary inside the quoted marker.
    var boundary = first
    guard let marker = boundary.range(of: Data(#""task_started""#.utf8)) else { throw FixtureError.invalid("开始事件") }
    boundary.append(Data(#"{"type":"other","payload":""#.utf8))
    let lastLF = marker.lowerBound + 5 + 1024 * 1024
    boundary.append(Data(repeating: 120, count: lastLF - boundary.count - 2))
    boundary.append(Data("\"}\n".utf8))
    try boundary.write(to: url)
    check("开始标记跨回扫块边界仍能识别", try read(url).turn?.id == "summer")

    let start = Data(#"{"type":"event_msg","payload":{"type":"task_started","turn_id":"next","started_at":145}}"#.utf8)
    let other = Data(#"{"type":"other","payload":"task_started"}"#.utf8)
    try (first[...lf] + other + [10] + start).write(to: url)
    var partial = RolloutReader()
    try partial.update(from: url)
    check("只有正文标记和未写完的开始行时冷启动无任务", partial.state?.turn == nil)
    try append(Data([10]), to: url)
    try partial.update(from: url, allowColdStart: false)
    check("冷启动缓存的半行补齐后增量识别起点", partial.state?.turn?.id == "next" && partial.state?.turn?.startedAt == 145)
    try (first + start + [10]).write(to: url)
    check("多轮冷启动只取最后一个开始事件", try read(url).turn?.id == "next")
    try append(Data("{\"type\":\"event_msg\",\"payload\":{\"type\":\"turn_aborted\",\"turn_id\":\"next\"}}\n".utf8), to: url)
    check("冷启动回放到中断事件后不计旧轮次", try read(url).turn == nil)
}

do {
    let fm = FileManager.default
    let scratch = fixtures.deletingLastPathComponent().appendingPathComponent(".build/taskpulse-check-\(UUID().uuidString)")
    try fm.createDirectory(at: scratch, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: scratch) }
    checkOpenFiles()
    checkManagement()
    try checkQuietTurns(scratch)
    try checkTimestamps(scratch)
    try checkSummary()
    try checkClassification(scratch)
    try checkTurnSteps(scratch)
    try checkCursor(scratch)
    try checkJSONLineRevisions(scratch)
    try checkCodexCandidates(scratch)
    try checkCodexNotificationGaps(scratch)
    try checkClaude(scratch)
    try checkSessionConsole(scratch)
    try checkSubagents(scratch)
    checkPairingAuthority()
    checkLocalNetwork()
    checkHTTPParser()
    try checkWireMapping()
    checkRoutes()
    try checkServer()
    if CommandLine.arguments.contains("--bonjour") { try MainActor.assumeIsolated { try checkBonjour() } }
    try checkReadme()
    try checkPerf(scratch)
    try checkColdStartPerf(scratch)
    try checkSessionCaches(scratch)
    checkNotifications()
    checkNotificationRecovery()
    try checkClaudeNotificationGaps(scratch)
    try checkSteps(scratch)
    try checkClaudeSteps(scratch)
    try checkContextUsage(scratch)
    try checkQuotas(scratch)
    checkPanelWork()
    try checkDaemon()
    try checkAGY(scratch)
    checkDetailModel()
    checkPanelFilter()
    try checkExecutionAndPulse(scratch)
} catch { print("FAIL 读取合成夹具（\(error)）"); failed += 1 }
print("合计 \(passed) PASS，\(failed) FAIL")
exit(failed == 0 ? 0 : 1)
