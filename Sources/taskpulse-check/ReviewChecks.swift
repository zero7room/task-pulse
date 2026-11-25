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
