import Foundation
import TaskPulseCore

func checkOpenFiles() {
    let root = "/example/sessions/"
    let locks = "/example/thread-writer-locks/"
    var files = OpenThreadFiles(locksPrefix: locks, sessionsPrefix: root)
    let segment = root + "2001/03/04/rollout-abc_segment.jsonl"
    for path in [segment, root + "2026/11/22/rollout-def.jsonl", locks + "abc.lock", locks + "def.lock",
                 locks + "temporary.lock", locks + "nested/other.lock", segment + ".bak",
                 "/example/sessions-old/rollout-abc.jsonl", root + "abc/rollout-other.jsonl", segment] {
        files.insert(path)
    }
    check("同一进程的锁只取锁目录的直接子项", files.ids == ["abc", "def", "temporary"])
    check("打开的旧分段文件按文件名归属各自的线程", files.rollouts(for: "abc").map(\.path) == [segment]
          && files.rollouts(for: "def").map(\.lastPathComponent) == ["rollout-def.jsonl"])
    check("临时对话没有 rollout 候选", files.rollouts(for: "temporary").isEmpty)
    checkPanelModel()
}

/// 005: grouping, stable order and row fields of the panel model.
func checkPanelModel() {
    func task(_ id: String, agent: AgentKind = .codex, waiting: Bool = false, reasons: [String] = [],
              started: Double, last: Double, hosting: Hosting = .terminal, cwd: String = "/work/garden",
              activity: String = "进行中") -> TaskRow {
        var row = TaskRow(threadId: id, turnId: "t-" + id, title: id, hosting: hosting, source: "", approvalReadable: true,
                          lastEventAt: last, cwd: cwd, activity: activity, waiting: waiting, startedAt: started, elapsedSeconds: 0)
        row.agent = agent
        row.orphanReasons = reasons
        return row
    }
    func order(_ model: PanelModel) -> [String] { model.rows.map(\.id) }

    let mixed = [
        task("run-b", started: 100, last: 900),
        task("lost-late", agent: .claude, reasons: ["启动方已退出"], started: 50, last: 700),
        task("wait-new", waiting: true, started: 10, last: 800),
        task("run-a", agent: .claude, started: 100, last: 950),
        task("wait-old-orphan", agent: .claude, waiting: true, reasons: ["等你确认已 12 分钟"], started: 300, last: 200),
        task("lost-early", reasons: ["已 31 分钟无新记录"], started: 400, last: 300),
        task("run-early", started: 20, last: 990),
        task("lost-tie-b", reasons: ["没有控制终端"], started: 60, last: 300),
        task("lost-tie-a", agent: .claude, reasons: ["没有控制终端"], started: 60, last: 300),
    ]
    let model = PanelModel(tasks: mixed, now: 1000)
    let groupOf = Dictionary(uniqueKeysWithValues: model.rows.map { ($0.id, $0.group) })
    check("等你确认的任务即使带遗忘原因也归入等你确认组", groupOf["wait-old-orphan"] == .waiting && groupOf["wait-new"] == .waiting)
    check("不在等待且有遗忘原因的任务归入可能被遗忘组", groupOf["lost-late"] == .forgotten && groupOf["lost-early"] == .forgotten)
    check("没有等待也没有遗忘原因的任务归入运行中组", groupOf["run-a"] == .running && groupOf["run-early"] == .running)
    check("分组函数与面板模型给出同一结果", mixed.allSatisfy { PanelGroup($0) == groupOf[$0.threadId] })
    check("组间顺序为等你确认、可能被遗忘、运行中", model.sections.map(\.group) == [.waiting, .forgotten, .running])
    check("等你确认组按最近记录时间升序", model.sections[0].rows.map(\.id) == ["wait-old-orphan", "wait-new"])
    check("可能被遗忘组按最近记录、开始时间、线程 id 升序，Codex 与 Claude 合并排序",
          model.sections[1].rows.map(\.id) == ["lost-tie-a", "lost-tie-b", "lost-early", "lost-late"])
    check("运行中组按开始时间再按线程 id 升序，不看最近记录",
          model.sections[2].rows.map(\.id) == ["run-early", "run-a", "run-b"])
    check("同一组任务在不同时刻和不同输入顺序下排序相同",
          [0.0, 1000, 5000, 86_400].allSatisfy { order(PanelModel(tasks: Array(mixed.reversed()), now: $0)) == order(model) }
          && order(PanelModel(tasks: mixed.shuffled(), now: 2_000_000)) == order(model))
    check("组标题写组名和任务数", model.sections.map(\.title) == ["等你确认 2", "可能被遗忘 4", "运行中 3"])

    let runningOnly = PanelModel(tasks: [task("r1", started: 1, last: 990), task("r2", started: 2, last: 990)], now: 1000)
    check("只有运行中一组时不显示组标题", runningOnly.sections.count == 1 && runningOnly.sections[0].title == nil)
    let noForgotten = PanelModel(tasks: [task("w", waiting: true, started: 1, last: 1), task("r", started: 2, last: 990)], now: 1000)
    check("空组不出现，其余组照常显示标题", noForgotten.sections.map(\.title) == ["等你确认 1", "运行中 1"])
    let forgottenOnly = PanelModel(tasks: [task("f", reasons: ["启动方已退出"], started: 1, last: 990)], now: 1000)
    check("只有可能被遗忘一组时仍显示标题", forgottenOnly.sections.map(\.title) == ["可能被遗忘 1"])
    check("没有任务时没有分组", PanelModel(tasks: [], now: 1000).sections.isEmpty)

    func row(_ task: TaskRow, now: Double = 1000) -> PanelRow { PanelRow(task, now: now) }
    check("目录取工作目录的最后一级", row(task("d", started: 0, last: 1000, cwd: "/Users/me/src/billing")).directory == "billing"
          && row(task("d", started: 0, last: 1000, cwd: "/Users/me/src/billing/")).directory == "billing")
    let quiet = task("q", started: 0, last: 1000, activity: "正在执行：make check · 2 分钟无新记录")
    check("不足 2 分钟没有静默字段", row(quiet, now: 1119.999).quiet == nil)
    check("满 2 分钟给出静默字段，分钟向下取整", row(quiet, now: 1120).quiet == "2 分钟无新记录"
          && row(quiet, now: 1000 + 179.9).quiet == "2 分钟无新记录")
    check("静默字段的时长经过 durationText", row(quiet, now: 1000 + 3600).quiet == "1 小时无新记录"
          && row(quiet, now: 1000 + 7500).quiet == "\(durationText(minutes: 125))无新记录")
    check("等待中的任务不显示静默字段", row(task("qw", waiting: true, started: 0, last: 0), now: 1000).quiet == nil)
    check("活动文字去掉采集时拼接的静默提示，其余保留", row(quiet).activity == "正在执行：make check"
          && row(task("a", started: 0, last: 1000, activity: "正在执行：echo a · b")).activity == "正在执行：echo a · b")
    check("在客户端等待时提示回到客户端",
          row(task("wc", waiting: true, started: 0, last: 0, hosting: .client)).waitingHint == "回到客户端回应后继续")
    check("在终端等待时提示回到终端窗口", [Hosting.terminal, .daemon, .exec].allSatisfy {
        row(task("wt", waiting: true, started: 0, last: 0, hosting: $0)).waitingHint == "回到终端窗口确认后继续" })
    check("不在等待时没有等待提示", row(task("nw", started: 0, last: 1000, hosting: .client)).waitingHint == nil)
    check("只有一条遗忘原因时只写这一条", row(task("f1", reasons: ["启动方已退出"], started: 0, last: 1000)).forgottenHint == "启动方已退出")
    check("多条遗忘原因时取第一条并写另有 N 条",
          row(task("f3", reasons: ["启动方已退出", "没有控制终端", "已 31 分钟无新记录"], started: 0, last: 1000)).forgottenHint
              == "启动方已退出，另有 2 条")
    check("没有遗忘原因时没有遗忘提示", row(task("f0", started: 0, last: 1000)).forgottenHint == nil)
    check("等待中的任务带遗忘原因时也给出遗忘提示",
          row(task("wf", waiting: true, reasons: ["等你确认已 12 分钟"], started: 0, last: 0)).forgottenHint == "等你确认已 12 分钟")
}

func checkQuietTurns(_ dir: URL) throws {
    let url = dir.appendingPathComponent("quiet.jsonl")
    try FileManager.default.copyItem(at: fixtures.appendingPathComponent("client.jsonl"), to: url)
    var reader = RolloutReader()
    try reader.update(from: url)

    func record(_ type: String, _ extra: [String: Any], stamp: Any?, modified: Double = 600) throws {
        var payload = extra
        payload["type"] = type
        var envelope: [String: Any] = ["type": "event_msg", "payload": payload]
        envelope["timestamp"] = stamp
        var bytes = try JSONSerialization.data(withJSONObject: envelope)
        bytes.append(10)
        try append(bytes, to: url)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: modified)], ofItemAtPath: url.path)
        try reader.update(from: url)
    }
    func row(at now: Double, waiting: Bool = false) throws -> TaskRow {
        guard let state = reader.state else { throw FixtureError.invalid("轮次") }
        let id = state.meta.id
        let owner = LockOwner(pid: 1, executable: "/bin/codex", arguments: ["app-server"])
        var summary = TaskSummary()
        let list = summary.collect(states: [id: state], owners: [id: owner],
                                   daemon: DaemonStatus(connected: true, userInput: waiting ? [id] : []),
                                   titles: [:], now: now)
        guard list.count == 1, let row = list.tasks.first else { throw FixtureError.invalid("计数") }
        return row
    }
    try record("agent_message", ["phase": "commentary", "message": "  ::browser-complete{title=\"示例\"}\n\n正在核对。随后关闭。"],
               stamp: "1970-01-01T00:02:00.125Z")
    check("指令与空行清除后取第一句", try row(at: 200).activity == "正在核对。")
    check("优先使用行内的毫秒时间", try row(at: 200).lastEventAt == 120.125)
    check("119.999 秒没有静默提示", try row(at: 240.124).activity == "正在核对。")
    check("恰好 120 秒追加提示且继续计数", try row(at: 240.125).activity == "正在核对。 · 2 分钟无新记录")
    check("分钟向下取整", try row(at: 359.99).activity.hasSuffix(" · 3 分钟无新记录"))
    check("Codex 静默满一小时按小时显示，零分钟省略", try row(at: 3720.125).activity == "正在核对。 · 1 小时无新记录"
          && row(at: 7620.124).activity == "正在核对。 · 2 小时 4 分钟无新记录"
          && row(at: 7620.125).activity == "正在核对。 · 2 小时 5 分钟无新记录")
    check("等待状态抑制静默提示", try row(at: 1000, waiting: true).activity == "等你确认")
    try record("agent_message", ["phase": "commentary", "message": "::a\n\n  ::b"], stamp: "1970-01-01T00:05:59Z")
    check("全是指令时保留上次过程说明，新记录清除静默提示", try row(at: 360).activity == "正在核对。")
    try record("item_completed", ["item": ["type": "AgentMessage", "phase": "commentary",
                                          "content": [["text": "::directive"], ["text": "已分拣。继续。"]]]], stamp: 365)
    check("跨内容块跳过指令后仍能取正文", try row(at: 365).activity == "已分拣。")
    for punctuation in ["！", "？", "；", ". ", "! ", "? "] {
        try record("agent_message", ["phase": "commentary", "message": "检查 v1.2\(punctuation)继续"], stamp: 370)
        check("首句保留分隔符「\(punctuation)」和内部小数点", try row(at: 370).activity == "检查 v1.2" + punctuation.trimmingCharacters(in: .whitespaces))
    }
    try record("token_count", [:], stamp: "1970-01-01T00:07:00+00:00")
    check("不改变文案的已解析事件也刷新时间", try row(at: 421).lastEventAt == 420)
    try record("agent_message", ["turn_id": "other", "phase": "commentary", "message": "旧轮次。"], stamp: 500)
    check("其他轮次的记录不刷新本轮时间", try row(at: 501).lastEventAt == 420)
    try record("token_count", [:], stamp: "bad-date", modified: 505)
    check("无效时间回退到文件修改时间", try row(at: 506).lastEventAt == 505)
    try record("token_count", [:], stamp: nil, modified: 510)
    check("缺少时间戳回退到文件修改时间", try row(at: 511).lastEventAt == 510)
    try append(Data("broken json\n".utf8), to: url)
    try reader.update(from: url)
    check("解析失败的整行不推动最后事件时间", try row(at: 511).lastEventAt == 510)
    try record("task_started", ["turn_id": "new", "started_at": 530], stamp: 531)
    let new = try row(at: 540)
    check("新轮次单独记录最后事件时间、起点和过程说明", new.lastEventAt == 531 && new.startedAt == 530 && new.activity == "进行中")
}
