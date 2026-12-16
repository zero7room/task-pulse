import Foundation
import TaskPulseCore

func checkQuotas(_ scratch: URL) throws {
    let home = scratch.appendingPathComponent("quota")
    let files = FileManager.default
    let date = try Date.ISO8601FormatStyle().parse("2026-12-13T12:00:00Z")
    let now = date.timeIntervalSince1970
    let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
    let day = home.appendingPathComponent(String(format: "sessions/%04d/%02d/%02d", parts.year!, parts.month!, parts.day!))
    try files.createDirectory(at: day, withIntermediateDirectories: true)
    let context = home.appendingPathComponent(".quota.json")
    let shared = home.appendingPathComponent("usage.json")
    var local = LocalQuotas(paths: AgentPaths(["TASKPULSE_CODEX_HOME": home.path, "TASKPULSE_CLAUDE_CONTEXT_DIR": home.path,
                                               "TASKPULSE_CODEXBAR_CACHE": shared.path]))
    func sample() -> [String: ProviderQuota] { ProviderQuota.latest(local.read(now: date), now: now) }
    check("没有本机额度来源时无虚构读数", sample().isEmpty)

    let rollout = day.appendingPathComponent("rollout-example.jsonl")
    func event(_ used: Int, time: Double = 0) -> String {
        #"{"timestamp":\#(now+time),"type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":\#(used),"window_minutes":10080,"resets_at":\#(now+3600)},"secondary":null}}}"#
    }
    let other = day.appendingPathComponent("rollout-other.jsonl")
    try Data((event(7, time: -30) + "\n").utf8).write(to: other)
    let data = String(repeating: "z", count: 300_000) + "\n" + event(21, time: -1) + "\n" +
        event(45, time: 200) + "\n" + event(101) + "\n" + event(38)
    try Data(data.utf8).write(to: rollout)
    let first = sample()["codex"]
    check("Codex 周窗口可为第一项，忽略未来记录、越界与未写完的尾行",
          first?.windows == [QuotaWindow(period: "7 天", used: 21, reset: now + 3600)])
    let bytes = local.bytesRead
    check("额度只读有限文件尾，未变化的会话不再读取", bytes < 270_000 && sample()["codex"] == first && bytes == local.bytesRead)
    try append(Data("\n".utf8), to: rollout)
    // The older sample's mtime is newer. Only the actual observation date should win.
    try append(Data("invalid\n".utf8), to: other)
    check("跨会话按额度时间取最新，补完行即可更新", sample()["codex"]?.windows.first?.used == 38)
    try Data("""
    {"timestamp":"2026-12-13T11:59:59.900Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":0,"window_minutes":300},"secondary":{"used_percent":90.5,"window_minutes":10080}}}}

    """.utf8).write(to: rollout, options: .atomic)
    let updated = sample()["codex"]
    check("Codex 原子替换后重读两个周期与真实零值", updated?.windows.map(\.used) == [0, 90.5] &&
          updated?.windows.map(\.period) == ["5 小时", "7 天"])
    try files.removeItem(at: rollout)
    try files.removeItem(at: other)
    check("额度读数随会话记录移除", sample().isEmpty)

    let claude = Data("""
    {"observedAt":\(now),"rate_limits":{"five_hour":{"used_percentage":94,"resets_at":\(now+120)},
     "seven_day":{"used_percentage":13.2,"resets_at":\(now+345600)},"spend_limit":{"used_percentage":true}}}
    """.utf8)
    try claude.write(to: context)
    try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: context.path)
    let current = sample()["claude"]
    check("Claude 状态栏支持多窗口，拒绝布尔型伪百分比", current?.windows.map(\.used) == [94, 13.2])
    check("摘要取已用比例最高的窗口，重置瞬间改用仍有效的周期",
          current?.highest(at: now)?.used == 94 && current?.highest(at: now + 120)?.used == 13.2 &&
          current?.highest(at: now + 345600) == nil)
    check("较旧额度标注上次读数，无重置时间的读数一小时后失效",
          current?.isOld(at: now + 899) == false && current?.isOld(at: now + 900) == true &&
          updated?.highest(at: now + 3600) == nil)
    check("小时与天的重置倒计时以及临界百分比",
          current?.windows.first?.countdown(now: now) == "2 分钟后重置" &&
          current?.windows.last?.countdown(now: now) == "4 天后重置" &&
          [0, 0.3, 99.8, 100].map(QuotaWindow.percent) == ["0%", "<1%", ">99%", "100%"])

    let agy = #"{"command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"window":"weekly","remaining_fraction":0.125,"reset_time":"2026-12-13T13:00:00Z"},{"window":"5h","remaining_fraction":1}]},{"name":"Claude and GPT models","buckets":[{"window":"5h","remainingFraction":0},{"window":"weekly","remaining_fraction":-0.1},{"window":"weekly"}]}]}}}"#
    let api = QuotaParser.antigravity(Data(agy.utf8), now: now)
    check("agy 以模型组分开显示，剩余比例反算已用百分比，不把缺失读成耗尽",
          api?.windows.map(\.used) == [87.5, 0, 100] && api?.windows.first?.reset == now + 3600 &&
          api?.windows.map(\.label) == ["Gemini · 7 天", "Gemini · 5 小时", "Claude + GPT · 5 小时"])
    let invalid = #"{"groups":[{"name":"Gemini","buckets":[{"remaining_fraction":false},{"remaining_fraction":2},{"remaining_fraction":0.3,"reset_time":"invalid"}]}]}"#
    check("agy 忽略无效时间和错误比例", QuotaParser.antigravity(Data(invalid.utf8), now: now) == nil)

    let cache = Data("""
    {"entries":[
        {"provider":"cursor","usage":{"updatedAt":"2026-12-13T11:45:00Z","primary":{"usedPercent":80,"windowMinutes":1440},
         "extraRateWindows":[{"title":"Auto","window":{"usedPercent":33,"windowMinutes":60}},
                             {"title":"Unknown","window":{"usedPercent":100,"usageKnown":false}}]}},
        {"provider":"claude","usage":{"updatedAt":\(now-10),"primary":{"usedPercent":16}}},
        {"provider":"old","usage":{"updatedAt":\(now-3600),"primary":{"usedPercent":1}}},
        {"provider":"future","usage":{"updatedAt":\(now+1),"primary":{"usedPercent":2}}}
    ]}
    """.utf8)
    try cache.write(to: shared)
    try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: shared.path)
    let combined = sample()
    check("CodexBar 兼容扩展额度，忽略过期、未来、未知值，同厂商不拼接不同来源",
          combined.count == 2 && combined["claude"] == current &&
          combined["cursor"]?.windows.map(\.label) == ["1 天", "Auto · 1 小时"])
    try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: shared.path)
    check("不接收公开可读的共享缓存，单一来源失败不影响其他供应商", sample().count == 1 && sample()["claude"] == current)
    try files.removeItem(at: shared)
    try files.createSymbolicLink(at: shared, withDestinationURL: context)
    try files.removeItem(at: context)
    try cache.write(to: context)
    try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: context.path)
    check("不跟随额度文件软链接", sample().isEmpty)

    // No client, credentials, model calls or network needed.
    let cli = home.appendingPathComponent("agy")
    func script(_ version: String, _ command: String) throws {
        let text = """
        #!/bin/sh
        if [ "$*" = "--version" ]; then echo '\(version)'; exit 0; fi
        [ "$*" = "usage --json" ] || exit 2
        \(command)
        """
        try Data(text.utf8).write(to: cli, options: .atomic)
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
    }
    try script("1.5.29", "echo '\(agy)'")
    let good = try waitFor { try await AGYQuotaClient.fetch(executable: cli) }
    check("agy 仅通过专用只读命令获取额度", good.windows == api?.windows)
    func failure(timeout: Duration = .seconds(3)) -> AGYQuotaClient.Failure? {
        do { _ = try waitFor { try await AGYQuotaClient.fetch(executable: cli, timeout: timeout) } }
        catch { return error as? AGYQuotaClient.Failure }
        return nil
    }
    try script("1.5.21", "echo '\(agy)'")
    check("旧版 agy 不尝试把子命令作为提示词发送", failure() == .upgrade)
    try script("1.5.29", "exec /bin/sleep 10")
    check("agy 查询在超时后退出", failure(timeout: .milliseconds(500)) == .timedOut)
}
