import Foundation

/// Elapsed time in the same format as the Mac panel: m:ss under an hour, h:mm:ss beyond.
public enum ElapsedFormat {
    // A wire value or clock difference can exceed the integer range, even when both dates are finite.
    private static func wholeSeconds(_ interval: TimeInterval) -> Int64? {
        guard let seconds = Int64(exactly: interval.rounded(.down)) else { return nil }
        return max(0, seconds)
    }

    public static func text(startedAt: TimeInterval, now: TimeInterval) -> String {
        guard let seconds = wholeSeconds(now - startedAt) else { return "—" }
        if seconds < 3600 { return String(format: "%lld:%02lld", seconds / 60, seconds % 60) }
        return String(format: "%lld:%02lld:%02lld", seconds / 3600, (seconds / 60) % 60, seconds % 60)
    }

    /// "刚刚", "12 秒前", "3 分钟前": how stale the last good data is.
    public static func ago(_ seconds: TimeInterval) -> String {
        guard let s = wholeSeconds(seconds) else { return "未知" }
        if s < 5 { return "刚刚" }
        if s < 60 { return "\(s) 秒前" }
        if s < 3600 { return "\(s / 60) 分钟前" }
        return "\(s / 3600) 小时前"
    }
}

/// Converts between the local clock and the Mac clock, so elapsed time does not drift
/// when the phone or watch clock is a few seconds off.
public struct MacClock: Equatable, Sendable {
    /// Mac time minus local time at the moment a snapshot arrived.
    public let offset: TimeInterval
    public init(serverTime: TimeInterval, receivedAt: TimeInterval) { offset = serverTime - receivedAt }
    public init(offset: TimeInterval = 0) { self.offset = offset }
    public func macNow(local: TimeInterval) -> TimeInterval { local + offset }
}

/// Splits the Mac's activity text into an icon, a verb and an optional detail, like the Mac panel.
/// Display only: it never invents state the Mac did not report.
public struct ActivitySummary: Equatable, Sendable {
    public let symbol: String
    public let verb: String
    public let detail: String?
    public let monospaced: Bool
    /// "3 分钟无新记录" when the Mac flagged a quiet task.
    public let stale: String?

    public init(_ raw: String, waiting: Bool) {
        var text = raw
        var stale: String?
        if let range = text.range(of: " · ", options: .backwards), text[range.upperBound...].hasSuffix("无新记录") {
            stale = String(text[range.upperBound...])
            text = String(text[..<range.lowerBound])
        }
        self.stale = stale
        let parts = text.split(separator: "：", maxSplits: 1).map(String.init)
        let head = parts.first ?? text
        let tail = parts.count > 1 ? parts[1] : nil
        switch head {
        case _ where waiting:
            symbol = "hand.raised.fill"
            verb = tail == nil ? "等你回应" : "请求运行"
            detail = tail.map { $0.hasPrefix("运行 ") ? String($0.dropFirst(3)) : $0 }
            monospaced = tail != nil
        case "正在运行测试":
            symbol = "checkmark.seal"; verb = "运行测试"; detail = tail; monospaced = true
        case "正在执行":
            symbol = "terminal"; verb = "执行"; detail = tail; monospaced = true
        case "正在生成图像":
            symbol = "photo"; verb = "生成图像"; detail = nil; monospaced = false
        case "正在修改文件":
            symbol = "pencil.line"; verb = "修改文件"; detail = nil; monospaced = false
        case "正在启动子代理", "正在等待子代理":
            symbol = "person.2"; verb = String(head.dropFirst(2)); detail = nil; monospaced = false
        case "正在等待工具输出", "正在读取命令输出":
            symbol = "hourglass"; verb = String(head.dropFirst(2)); detail = nil; monospaced = false
        case "进行中", "正在使用工具", "正在发送提问":
            symbol = "sparkles"; verb = head == "进行中" ? "进行中" : String(head.dropFirst(2)); detail = nil; monospaced = false
        default:
            symbol = "text.bubble"; verb = text; detail = nil; monospaced = false
        }
    }
}

public extension WireTask {
    /// SF Symbol for where the task runs, matching the Mac panel badges.
    var sourceSymbol: String {
        switch hosting {
        case "client": return "macwindow"
        case "exec": return "chevron.left.forwardslash.chevron.right"
        default: return "terminal"
        }
    }
}
