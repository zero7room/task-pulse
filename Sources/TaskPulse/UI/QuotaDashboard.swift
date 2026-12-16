import AppKit
import SwiftUI
import TaskPulseCore

private func quotaTint(_ used: Double) -> Color { used >= 80 ? Theme.amber : Theme.jade }

private struct QuotaBar: View {
    let used: Double

    var body: some View {
        GeometryReader { geo in
            Capsule().fill(Theme.track).overlay(alignment: .leading) {
                Capsule().fill(quotaTint(used)).frame(width: geo.size.width * used / 100)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The compact surface shows the most constrained live window, never a cross-period average.
struct QuotaStrip: View {
    let monitor: QuotaMonitor
    let width: CGFloat
    let open: () -> Void
    @State private var hovered = false

    var body: some View {
        Ticking(interval: 1) { now in
            let readings = monitor.readings(at: now)
            let extra = readings.keys.filter { !ProviderQuota.builtins.contains($0) }.count
            Button(action: open) {
                HStack(spacing: width < 900 ? 10 : 18) {
                    Label("额度已用", systemImage: "gauge.with.dots.needle.50percent")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(hovered ? Theme.ink : Theme.secondary)
                        .fixedSize()
                    ForEach(ProviderQuota.builtins, id: \.self) { id in
                        Rectangle().fill(Theme.hairlineStrong).frame(width: 1, height: 12)
                        summary(id, reading: readings[id], now: now)
                    }
                    if extra > 0 {
                        Text(verbatim: "+\(extra)").fontWeight(.medium).foregroundStyle(Theme.secondary)
                    }
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(hovered ? Theme.ink : Theme.tertiary)
                }
                .font(.system(size: 11))
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 8).fill(hovered ? Theme.surfaceHover : Theme.surface))
                .contentShape(Rectangle())
            }
            .buttonStyle(TactileButtonStyle())
            .onHover { hovered = $0 }
            .pointingHand()
            .help("各供应商已用比例最高的窗口。点击查看所有周期和重置时间（U）")
            .accessibilityHint("打开供应商额度详情")
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 7)
    }

    private func summary(_ id: String, reading: ProviderQuota?, now: TimeInterval) -> some View {
        HStack(spacing: 7) {
            Text(verbatim: id == "claude" && width < 900 ? "Claude" : ProviderQuota.name(id))
                .fontWeight(.medium).foregroundStyle(Theme.secondary)
            Spacer(minLength: 0)
            if let reading, let window = reading.highest(at: now) {
                if reading.isOld(at: now) || monitor.errors[id] != nil {
                    Text("上次").foregroundStyle(Theme.tertiary)
                } else if width >= 870 {
                    Text(verbatim: width >= 1100 ? window.label : window.period)
                        .foregroundStyle(Theme.tertiary)
                }
                if width >= 760 {
                    QuotaBar(used: window.used).frame(width: width >= 1000 ? 60 : 34, height: 3)
                }
                Text(verbatim: QuotaWindow.percent(window.used))
                    .monospacedDigit().fontWeight(.semibold)
                    .foregroundStyle(window.used >= 80 ? Theme.amber : Theme.ink).fixedSize()
            } else {
                Text(verbatim: reading != nil ? "待更新" : (monitor.loading.contains(id) ? "读取中" : "暂无数据"))
                    .foregroundStyle(Theme.tertiary)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

struct QuotaDashboard: View {
    let monitor: QuotaMonitor
    @Binding var online: Bool
    let width: CGFloat
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                BarButton(title: "任务", symbol: "chevron.left", key: "esc", action: close)
                Text("供应商额度").font(.system(size: 16, weight: .semibold)).fixedSize()
                Spacer(minLength: 0)
                Toggle("联网更新 Codex 和 Antigravity", isOn: $online)
                    .toggleStyle(.switch).controlSize(.small)
                    .font(.system(size: 11.5)).foregroundStyle(Theme.secondary)
                    .help("通过 Codex 守护进程和 agy usage 查询已登录账号。打开面板期间每 5 分钟更新一次。")
                BarButton(title: monitor.refreshing ? "刷新中" : "刷新", symbol: "arrow.clockwise", action: monitor.refresh)
                    .disabled(monitor.refreshing)
                    .help("重读本机数据，并刷新已开启的联网来源")
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
            Hairline()
            ScrollView {
                Ticking(interval: 1) { now in
                    let readings = monitor.readings(at: now)
                    let extras = readings.keys.filter { !ProviderQuota.builtins.contains($0) }.sorted()
                    let columns = width >= 760 ? 3 : (width >= 540 ? 2 : 1)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top),
                                             count: columns), spacing: 12) {
                        ForEach(ProviderQuota.builtins + extras, id: \.self) { id in
                            ProviderCard(id: id, reading: readings[id], error: monitor.errors[id], now: now,
                                         online: online, refreshing: monitor.loading.contains(id))
                        }
                    }
                }
                .padding(.horizontal, 18).padding(.top, 16)
                VStack(alignment: .leading, spacing: 5) {
                    Text("进度条表示已用比例，达到 80% 时变为琥珀色。重置时间按本机时区显示。")
                    Text("更多供应商可在 CodexBar 中开启 shareUsageWithCLI，TaskPulse 会读取最近 1 小时的共享额度。")
                }
                .font(.system(size: 11)).foregroundStyle(Theme.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 22).padding(.vertical, 14)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

private struct ProviderCard: View {
    let id: String
    let reading: ProviderQuota?
    let error: String?
    let now: TimeInterval
    let online: Bool
    let refreshing: Bool
    @State private var copied = false

    private var agent: AgentKind? { id == "antigravity" ? .agy : AgentKind(rawValue: id) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 7) {
                if let agent {
                    AgentEmblem(agent: agent, size: 21)
                } else {
                    Image(systemName: "square.stack.3d.up").foregroundStyle(Theme.mist)
                }
                Text(verbatim: ProviderQuota.name(id)).font(.system(size: 14, weight: .semibold))
                    .lineLimit(1).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if let reading, let peak = reading.highest(at: now), peak.used >= 80 {
                    Text(peak.used == 100 ? "已用尽" : "余量偏低")
                        .font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.amber)
                        .padding(.horizontal, 6).padding(.vertical, 3).background(Capsule().fill(Theme.amber.opacity(0.12)))
                }
            }
            if let reading {
                ForEach(reading.windows.indices, id: \.self) { index in
                    Hairline()
                    let window = reading.windows[index]
                    meter(window, valid: reading.valid(window, at: now))
                }
                let old = reading.isOld(at: now) || error != nil
                Text(verbatim: "\(old ? "上次读数 · " : "")\(reading.source.rawValue) · \(time(reading.observedAt))")
                    .font(.system(size: 10.5)).monospacedDigit()
                    .foregroundStyle(old ? Theme.amber : Theme.tertiary)
            } else {
                Hairline()
                Text(refreshing ? "正在读取额度…" : "暂无额度数据")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.secondary)
                if !refreshing { guidance }
            }
            if let error, !refreshing {
                Text(verbatim: error).font(.system(size: 11)).foregroundStyle(Theme.amber)
            }
        }
        .font(.system(size: 11.5)).foregroundStyle(Theme.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(shape.fill(Theme.surface))
        .overlay(shape.strokeBorder(Theme.surfaceBorder))
        .accessibilityElement(children: .contain)
    }

    private func time(_ timestamp: TimeInterval) -> String {
        Date(timeIntervalSince1970: timestamp).formatted(.dateTime.month(.twoDigits).day(.twoDigits)
            .hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(Locale(identifier: "zh_CN")))
    }

    private func meter(_ window: QuotaWindow, valid: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: window.label).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.ink)
                Spacer(minLength: 0)
                if valid {
                    Text(verbatim: "已用 \(QuotaWindow.percent(window.used))")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(window.used >= 80 ? Theme.amber : Theme.ink).fixedSize()
                }
            }
            if valid {
                QuotaBar(used: window.used).frame(height: 5)
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: "剩余 \(QuotaWindow.percent(100 - window.used))").fixedSize()
                    Spacer(minLength: 0)
                    Text(verbatim: window.countdown(now: now)).multilineTextAlignment(.trailing)
                }
                if let reset = window.reset {
                    Text(verbatim: "重置于 \(time(reset))").foregroundStyle(Theme.tertiary)
                }
            } else {
                Text(window.reset == nil ? "读数已过期，等待更新" : "已到重置时间，等待更新")
            }
        }
        .font(.system(size: 11)).monospacedDigit()
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var guidance: some View {
        switch id {
        case "codex":
            Text("完成一次 Codex 对话后刷新。仅显示会话或守护进程提供的额度窗口。")
        case "claude":
            Text("接入 Claude Code 状态栏后，等待支持额度报告的账号收到第一条回复。")
            if let script = Bundle.main.url(forResource: "claude-statusline", withExtension: "py") {
                BarButton(title: copied ? "已复制接入命令" : "复制接入命令", symbol: "doc.on.doc") {
                    let path = script.path.replacingOccurrences(of: "'", with: "'\\''")
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setString("/usr/bin/python3 '\(path)' --install", forType: .string)
                }
                .help("在终端执行此命令可备份设置并接入 Claude Code 状态栏。")
            }
        case "antigravity":
            if !online {
                Text("登录 agy 1.5.22 或以上版本后，开启上方的联网更新，或使用 CodexBar 共享额度。")
            }
        default: EmptyView()
        }
    }
}
