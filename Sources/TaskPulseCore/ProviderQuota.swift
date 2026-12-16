import Foundation

/// A provider limit belongs to an account, never to a task or its context window.
package struct QuotaWindow: Equatable, Sendable {
    package let group: String?
    package let period: String
    package let used: Double
    package let reset: TimeInterval?

    package init(group: String? = nil, period: String, used: Double, reset: TimeInterval? = nil) {
        self.group = group
        self.period = period
        self.used = used
        self.reset = reset
    }

    package var label: String { [group, period].compactMap { $0 }.joined(separator: " · ") }

    // Do not round a tiny remaining fraction to zero or announce exhaustion early.
    package static func percent(_ value: Double) -> String {
        if value > 0 && value <= 0.5 { return "<1%" }
        if value >= 99.5 && value < 100 { return ">99%" }
        return "\(Int(value.rounded(.toNearestOrEven)))%"
    }

    package func countdown(now: TimeInterval) -> String {
        guard let reset else { return "未提供重置时间" }
        guard reset > now else { return "已到重置时间，等待读数" }
        let minutes = Int(ceil((reset - now) / 60))
        if minutes >= 1440 {
            let hours = minutes % 1440 / 60
            return "\(minutes / 1440) 天" + (hours == 0 ? "" : " \(hours) 小时") + "后重置"
        }
        return durationText(minutes: minutes) + "后重置"
    }
}

package struct ProviderQuota: Equatable, Sendable, Identifiable {
    package enum Source: String, Sendable {
        case rollout = "Codex 会话"
        case daemon = "Codex 服务"
        case statusLine = "Claude 状态栏"
        case agy = "agy usage"
        case codexBar = "CodexBar"
    }

    package let id: String
    package let source: Source
    package let observedAt: TimeInterval
    package let windows: [QuotaWindow]

    package init(id: String, source: Source, observedAt: TimeInterval, windows: [QuotaWindow]) {
        self.id = id
        self.source = source
        self.observedAt = observedAt
        self.windows = windows
    }

    package static let builtins = ["codex", "claude", "antigravity"]

    package static func name(_ id: String) -> String {
        switch id {
        case "codex": return "Codex"
        case "claude": return "Claude Code"
        case "antigravity": return "Antigravity"
        case "copilot": return "GitHub Copilot"
        case "openrouter": return "OpenRouter"
        case "opencode": return "OpenCode"
        case "zai": return "Z.ai"
        default: return id.prefix(1).uppercased() + id.dropFirst()
        }
    }

    package func isOld(at now: TimeInterval) -> Bool { now - observedAt >= 900 }

    package func valid(_ window: QuotaWindow, at now: TimeInterval) -> Bool {
        if let reset = window.reset { return reset > now }
        return now - observedAt < 3600
    }

    package func highest(at now: TimeInterval) -> QuotaWindow? {
        windows.filter { valid($0, at: now) }.max { $0.used < $1.used }
    }

    /// Pick one complete observation per provider. Never sum windows or blend accounts.
    package static func latest(_ readings: [Self], now: TimeInterval) -> [String: Self] {
        var result: [String: Self] = [:]
        for item in readings {
            let age = now - item.observedAt
            guard age >= 0, age < (item.source == .codexBar ? 3600 : 7 * 86400),
                  !item.windows.isEmpty else { continue }
            if let old = result[item.id], old.observedAt >= item.observedAt { continue }
            result[item.id] = item
        }
        return result
    }
}

/// Only the fields used for display leave this parser. Invalid sibling windows are independent.
package enum QuotaParser {
    typealias Object = [String: Any]

    private static func number(_ value: Any?) -> Double? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
              n.doubleValue.isFinite else { return nil }
        return n.doubleValue
    }

    private static func timestamp(_ value: Any?) -> TimeInterval? {
        if let text = value as? String {
            return try? Date.ISO8601FormatStyle(includingFractionalSeconds: text.contains("."))
                .parse(text).timeIntervalSince1970
        }
        guard let seconds = number(value), seconds > 0, SessionTime.seconds.contains(seconds) else { return nil }
        return seconds
    }

    private static func title(_ value: Any?) -> String? {
        guard let text = value as? String, !text.isEmpty, text.utf8.count <= 120,
              text.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return text
    }

    private static func duration(_ value: Any?, fallback: String) -> String {
        guard let n = number(value), let m = Int(exactly: n), m > 0, m <= 525600 else { return fallback }
        if m.isMultiple(of: 1440) { return "\(m / 1440) 天" }
        return durationText(minutes: m)
    }

    private static func window(_ value: Any?, group: String?, fallback: String) -> QuotaWindow? {
        guard let fields = value as? Object, fields["usageKnown"] as? Bool != false,
              let used = number(fields["usedPercent"] ?? fields["used_percent"] ?? fields["used_percentage"]),
              (0...100).contains(used) else { return nil }
        let minutes = fields["windowDurationMins"] ?? fields["window_minutes"] ?? fields["windowMinutes"]
        let rawReset = fields["resetsAt"] ?? fields["resets_at"]
        let reset = timestamp(rawReset)
        guard rawReset == nil || rawReset is NSNull || reset != nil else { return nil }
        return QuotaWindow(group: group, period: duration(minutes, fallback: fallback), used: used, reset: reset)
    }

    private static func codexWindows(_ fields: Object, key: String) -> [QuotaWindow] {
        let id = title(fields["limitId"] ?? fields["limit_id"]) ?? key
        let name = title(fields["limitName"] ?? fields["limit_name"]) ?? (id == "codex" ? nil : id)
        return [window(fields["primary"], group: name, fallback: "主窗口"),
                window(fields["secondary"], group: name, fallback: "次窗口")].compactMap { $0 }
    }

    static func codexEvent(_ line: Data) -> ProviderQuota? {
        guard let event = try? JSONSerialization.jsonObject(with: line) as? Object,
              event["type"] as? String == "event_msg", let date = timestamp(event["timestamp"]),
              let payload = event["payload"] as? Object, payload["type"] as? String == "token_count",
              let limits = payload["rate_limits"] as? Object else { return nil }
        let windows = codexWindows(limits, key: "codex")
        guard !windows.isEmpty else { return nil }
        return ProviderQuota(id: "codex", source: .rollout, observedAt: date, windows: windows)
    }

    static func daemon(_ result: Object, now: TimeInterval) -> ProviderQuota? {
        let buckets = result["rateLimitsByLimitId"] as? Object ?? [:]
        var windows = buckets.keys.sorted().flatMap { key in
            codexWindows(buckets[key] as? Object ?? [:], key: title(key) ?? "其他")
        }
        if windows.isEmpty, let limits = result["rateLimits"] as? Object {
            windows = codexWindows(limits, key: "codex")
        }
        guard !windows.isEmpty else { return nil }
        return ProviderQuota(id: "codex", source: .daemon, observedAt: now, windows: windows)
    }

    package static func claude(_ data: Data) -> ProviderQuota? {
        guard let sample = try? JSONSerialization.jsonObject(with: data) as? Object,
              let date = timestamp(sample["observedAt"]), let limits = sample["rate_limits"] as? Object else { return nil }
        let windows = [("five_hour", "5 小时"), ("seven_day", "7 天"), ("spend_limit", "预算")].compactMap {
            window(limits[$0.0], group: nil, fallback: $0.1)
        }
        guard !windows.isEmpty else { return nil }
        return ProviderQuota(id: "claude", source: .statusLine, observedAt: date, windows: windows)
    }

    package static func antigravity(_ data: Data, now: TimeInterval) -> ProviderQuota? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? Object else { return nil }
        let payload: Object
        if let command = root["command"] as? Object {
            guard command["name"] as? String == "usage", let data = command["data"] as? Object else { return nil }
            payload = data
        } else { payload = root }
        var windows: [QuotaWindow] = []
        for case let group as Object in payload["groups"] as? [Any] ?? [] {
            guard var name = title(group["name"] ?? group["displayName"]) else { continue }
            switch name.lowercased() {
            case "gemini models": name = "Gemini"
            case "claude and gpt models": name = "Claude + GPT"
            default: break
            }
            for case let bucket as Object in group["buckets"] as? [Any] ?? [] {
                guard bucket["disabled"] as? Bool != true,
                      let fraction = number(bucket["remaining_fraction"] ?? bucket["remainingFraction"]),
                      (0...1).contains(fraction) else { continue }
                let period: String
                switch bucket["window"] as? String {
                case "5h": period = "5 小时"
                case "weekly": period = "7 天"
                default: period = title(bucket["window"]) ?? "额度"
                }
                let rawReset = bucket["reset_time"] ?? bucket["resetTime"]
                let reset = timestamp(rawReset)
                guard rawReset == nil || rawReset is NSNull || reset != nil else { continue }
                windows.append(QuotaWindow(group: name, period: period, used: (1 - fraction) * 100, reset: reset))
            }
        }
        guard !windows.isEmpty else { return nil }
        return ProviderQuota(id: "antigravity", source: .agy, observedAt: now, windows: windows)
    }

    package static func codexBar(_ data: Data) -> [ProviderQuota] {
        guard let cache = try? JSONSerialization.jsonObject(with: data) as? Object,
              let entries = cache["entries"] as? [Any] else { return [] }
        var result: [ProviderQuota] = []
        for case let item as Object in entries {
            guard let id = item["provider"] as? String, id.range(of: #"^[A-Za-z0-9_-]{1,48}$"#, options: .regularExpression) != nil,
                  let usage = item["usage"] as? Object, let date = timestamp(usage["updatedAt"]) else { continue }
            var windows = [("primary", "主窗口"), ("secondary", "次窗口"), ("tertiary", "第三窗口")].compactMap {
                window(usage[$0.0], group: nil, fallback: $0.1)
            }
            for case let extra as Object in usage["extraRateWindows"] as? [Any] ?? [] {
                if let row = window(extra["window"], group: title(extra["title"]), fallback: "额度") {
                    windows.append(row)
                }
            }
            if !windows.isEmpty {
                result.append(ProviderQuota(id: id.lowercased(), source: .codexBar, observedAt: date, windows: windows))
            }
        }
        return result
    }
}
