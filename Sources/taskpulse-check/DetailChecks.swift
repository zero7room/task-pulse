import Foundation
import TaskPulseCore

/// 010: detail recency text, `PanelRow.lastEvent` passthrough, and compact session id formatting.
func checkDetailModel() {
    check("最近记录距今 0 秒与不足 1 分钟显示刚刚有新记录",
          PanelRow.recencyText(since: 1000, now: 1000) == "刚刚有新记录"
          && PanelRow.recencyText(since: 1000, now: 1059) == "刚刚有新记录"
          && PanelRow.recencyText(since: 1000, now: 1059.999) == "刚刚有新记录")

    check("最近记录满 60 秒显示 1 分钟前有新记录，分钟数向下取整",
          PanelRow.recencyText(since: 1000, now: 1060) == "1 分钟前有新记录"
          && PanelRow.recencyText(since: 1000, now: 1119.9) == "1 分钟前有新记录"
          && PanelRow.recencyText(since: 1000, now: 1180) == "3 分钟前有新记录")

    check("最近记录满 3600 秒显示 1 小时前有新记录，整小时省略零分钟",
          PanelRow.recencyText(since: 1000, now: 4600) == "1 小时前有新记录"
          && PanelRow.recencyText(since: 1000, now: 8200) == "2 小时前有新记录")

    check("最近记录超过 1 小时且有余分钟经 durationText 格式化",
          PanelRow.recencyText(since: 1000, now: 4900) == "1 小时 5 分钟前有新记录"
          && PanelRow.recencyText(since: 1000, now: 8500) == "\(durationText(minutes: 125))前有新记录")

    check("最近记录晚于当前时刻时钳位为刚刚有新记录",
          PanelRow.recencyText(since: 1200, now: 1000) == "刚刚有新记录"
          && PanelRow.recencyText(since: 1000.5, now: 1000) == "刚刚有新记录")

    check("不观测活动的任务不生成最近记录文案",
          PanelRow.recencyText(since: 1000, now: 1180, observesActivity: false) == nil)

    check("最近记录时间戳小于等于 0 时不生成文案",
          PanelRow.recencyText(since: 0, now: 1000) == nil
          && PanelRow.recencyText(since: -10, now: 1000) == nil)

    func makeTask(_ id: String, agent: AgentKind = .codex, waiting: Bool = false, reasons: [String] = [],
                  started: Double = 100, last: Double, observesActivity: Bool = true) -> TaskRow {
        var row = TaskRow(threadId: id, turnId: "t-" + id, title: id, hosting: .terminal, source: "终端",
                          approvalReadable: true, lastEventAt: last, cwd: "/work/garden", activity: "进行中",
                          waiting: waiting, startedAt: started, elapsedSeconds: 0)
        row.agent = agent
        row.orphanReasons = reasons
        row.observesActivity = observesActivity
        return row
    }

    let observed = PanelRow(makeTask("obs", last: 1000), now: 1180)
    let unobserved = PanelRow(makeTask("unobs", last: 1000, observesActivity: false), now: 1180)
    let noStamp = PanelRow(makeTask("zero", last: 0), now: 1180)
    check("PanelRow 按当前时刻填充 lastEvent，不可观测或无时间戳时为 nil",
          observed.lastEvent == "3 分钟前有新记录"
          && unobserved.lastEvent == nil
          && noStamp.lastEvent == nil)

    let recentRunning = PanelRow(makeTask("recent", last: 1000), now: 1060)
    let waitingTask = PanelRow(makeTask("wait", waiting: true, last: 1000), now: 1300)
    check("PanelRow 的 lastEvent 独立于 quiet，静默不足 2 分钟或等待中仍提供最近记录文案",
          recentRunning.quiet == nil && recentRunning.lastEvent == "1 分钟前有新记录"
          && waitingTask.quiet == nil && waitingTask.lastEvent == "5 分钟前有新记录")

    let model = PanelModel(tasks: [
        makeTask("wait-1", waiting: true, last: 1000),
        makeTask("lost-1", agent: .claude, reasons: ["启动方已退出"], last: 100),
        makeTask("run-1", agent: .agy, last: 4880),
        makeTask("run-unobs", agent: .claude, last: 4000, observesActivity: false),
    ], now: 4900)
    let byID = Dictionary(uniqueKeysWithValues: model.rows.map { ($0.id, $0) })
    check("PanelModel 透传各分组任务的 lastEvent 字段",
          byID["wait-1"]?.lastEvent == "1 小时 5 分钟前有新记录"
          && byID["lost-1"]?.lastEvent == "1 小时 20 分钟前有新记录"
          && byID["run-1"]?.lastEvent == "刚刚有新记录"
          && byID["run-unobs"].map { $0.lastEvent == nil } == true)

    let exact16 = "0123456789abcdef"
    let longPlain = "01948d5e-1234-7000-8000-abcdef123456"
    check("普通会话标识超过 16 字符保留前 16 位加省略号，16 字符以内原样返回",
          PanelRow.shortSessionID("short-id") == "short-id"
          && PanelRow.shortSessionID(exact16) == exact16
          && PanelRow.shortSessionID(longPlain) == "01948d5e-1234-70…")

    let claudeLong = "claude/550e8400-e29b-41d4-a716-446655440000"
    let agyLong = "agy/550e8400-e29b-41d4-a716-446655440000"
    let desktopLong = "agy-desktop/550e8400-e29b-41d4-a716-446655440000"
    check("带斜杠前缀的长会话标识保留前缀并将后半段截短为前 12 位加省略号",
          PanelRow.shortSessionID(claudeLong) == "claude/550e8400-e29…"
          && PanelRow.shortSessionID(agyLong) == "agy/550e8400-e29…"
          && PanelRow.shortSessionID(desktopLong) == "agy-desktop/550e8400-e29…")

    check("带斜杠前缀且后半段不超过 16 字符的会话标识原样返回",
          PanelRow.shortSessionID("claude/abc123") == "claude/abc123"
          && PanelRow.shortSessionID("agy/" + exact16) == "agy/" + exact16)
}
