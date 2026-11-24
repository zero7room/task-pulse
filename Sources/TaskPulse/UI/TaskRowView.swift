import SwiftUI
import TaskPulseCore

// MARK: - Activity parsing (display only)

struct ActivityLine {
    let symbol: String
    let verb: String
    let detail: String?
    let monospaced: Bool
    let stale: String?

    init(_ raw: String, waiting: Bool) {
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
            symbol = "pencil.line"; verb = "修改文件"; detail = tail; monospaced = tail != nil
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

extension AgentKind {
    var displayName: String { self == .codex ? "Codex" : "Claude" }
}

extension TaskRow {
    /// `source` without a leading agent name: the row already names the agent once.
    var sourceLabel: String {
        var text = source
        for name in [agent.displayName, "Codex", "Claude"] {
            for separator in [" · ", "·", " - ", " "] where text.hasPrefix(name + separator) {
                text = String(text.dropFirst(name.count + separator.count))
            }
        }
        return text == agent.displayName ? "" : text.trimmingCharacters(in: .whitespaces)
    }
    /// "Codex · 终端 · billing", skipping empty parts.
    func metaLine(directory: String) -> String {
        [agent.displayName, sourceLabel, directory].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// What the status light on a row says.
enum RowPhase: Equatable {
    case waiting, running, quiet, orphan

    init(_ row: TaskRow, stale: Bool) {
        if row.waiting { self = .waiting }
        else if !row.orphanReasons.isEmpty { self = .orphan }
        else if stale { self = .quiet }
        else { self = .running }
    }
    var color: Color {
        switch self {
        case .waiting: return Theme.amber
        case .running, .quiet: return Theme.jade
        case .orphan: return Theme.mist
        }
    }
}

// MARK: - Row

struct TaskRowView: View {
    let row: TaskRow
    let selected: Bool
    let expanded: Bool
    let confirming: Bool
    let sent: TaskControl?
    /// Other tasks hosted by the same process; they would end with it.
    let sharedHost: Int
    let ui: PanelInteraction

    @Environment(\.panelLive) private var live
    private var activity: ActivityLine { ActivityLine(row.activity, waiting: row.waiting) }
    private var orphan: Bool { !row.orphanReasons.isEmpty }
    private var directory: String { URL(fileURLWithPath: row.cwd).lastPathComponent }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            summary
            // Always in the tree and revealed by a layout whose height is animated frame by
            // frame, so the row, the rows below it and the window all grow together.
            RevealLayout(progress: expanded ? 1 : 0) { details }
                .clipped()
                .opacity(expanded ? 1 : 0)
                .allowsHitTesting(expanded)
                .accessibilityHidden(!expanded)
                .animation(live ? .easeOut(duration: 0.18) : nil, value: expanded)
        }
        .background { background }
        .overlay { outline }
        .contentShape(RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous))
        .onHover { ui.hover(row.id, inside: $0) }
        .animation(.easeOut(duration: 0.12), value: selected)
        .help(expanded ? "" : row.help)
    }

    // MARK: Summary (always visible)

    private var summary: some View {
        let line = activity
        let phase = RowPhase(row, stale: line.stale != nil)
        return HStack(alignment: .top, spacing: 12) {
            AgentTile(agent: row.agent, phase: phase, lastEventAt: row.lastEventAt)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: row.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    ElapsedText(startedAt: row.startedAt)
                        .foregroundStyle(row.waiting ? Theme.amber : Theme.ink.opacity(0.86))
                    // The chevron has its own reserved column on the title line, so it can
                    // never sit on top of text in the lines below.
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(Theme.tertiary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .opacity(selected || expanded ? 1 : 0)
                        .frame(width: 10)
                        .accessibilityHidden(true)
                }
                Text(verbatim: row.metaLine(directory: directory))
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.top, 2)
                activityRow(line).padding(.top, 8)
                if row.waiting, !expanded {
                    note(symbol: "arrow.uturn.backward", tint: Theme.amber.opacity(0.78),
                         text: row.hosting == .client ? "回到客户端回应后继续" : "回到终端窗口确认后继续")
                }
                if orphan, !expanded {
                    let extra = row.orphanReasons.count - 1
                    note(symbol: "moon.zzz.fill", tint: Theme.mist,
                         text: "可能被遗忘 · " + row.orphanReasons[0] + (extra > 0 ? "，另有 \(extra) 条" : ""))
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
        .onTapGesture { ui.toggle(row.id) }
        .overlay(alignment: .bottomTrailing) {
            if selected, !expanded, !row.controls.isEmpty {
                QuickControls(row: row, sent: sent, ui: ui)
                    .padding(.trailing, 8).padding(.bottom, 7)
                    .transition(.opacity)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spokenSummary))
        .accessibilityHint(Text(verbatim: expanded ? "按回车收起详情" : "按回车展开详情和操作"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { ui.toggle(row.id) }
        .accessibilityActions {
            ForEach(row.controls, id: \.self) { control in
                Button(control.title) { ui.request(control, on: row) }
            }
        }
    }

    private func activityRow(_ line: ActivityLine) -> some View {
        HStack(spacing: 6) {
            Image(systemName: line.symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(row.waiting ? Theme.amber : (orphan ? Theme.tertiary : Theme.jade.opacity(0.9)))
                .frame(width: 14, alignment: .leading)
            Text(verbatim: line.verb)
                .font(.system(size: 12, weight: row.waiting ? .semibold : .regular))
                .foregroundStyle(row.waiting ? Theme.amber : Theme.secondary)
                .lineLimit(1)
                .layoutPriority(line.detail == nil ? 0 : 1)
            if let detail = line.detail {
                Text(verbatim: detail)
                    .font(.system(size: 11, design: line.monospaced ? .monospaced : .default))
                    .foregroundStyle(Theme.ink.opacity(0.9))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 6).padding(.vertical, 2.5)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Theme.well))
                    .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Theme.hairline))
            }
            Spacer(minLength: 0)
            if let stale = line.stale {
                HStack(spacing: 3) {
                    Image(systemName: "clock")
                    Text(verbatim: stale)
                }
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.tertiary)
                .lineLimit(1)
                .fixedSize()
            }
        }
    }

    private func note(symbol: String, tint: Color, text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 9.5, weight: .semibold)).frame(width: 14, alignment: .leading)
            Text(verbatim: text).lineLimit(1)
        }
        .font(.system(size: 11))
        .foregroundStyle(tint)
        .padding(.top, 6)
    }

    // MARK: Details (expanded)

    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            Hairline()
            if orphan {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Image(systemName: "moon.zzz.fill").font(.system(size: 10, weight: .semibold))
                        Text(verbatim: "可能被遗忘").font(.system(size: 11.5, weight: .semibold))
                    }
                    ForEach(row.orphanReasons, id: \.self) { reason in
                        HStack(alignment: .top, spacing: 7) {
                            Circle().fill(Theme.mist.opacity(0.7)).frame(width: 3, height: 3).padding(.top, 6).padding(.leading, 4)
                            Text(verbatim: reason).font(.system(size: 11.5)).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .foregroundStyle(Theme.mist)
                .accessibilityElement(children: .combine)
            }
            VStack(alignment: .leading, spacing: 5) {
                fact("活动", row.activity, mono: false, lines: 3)
                fact("目录", abbreviated(row.cwd), mono: true, lines: 2)
                if let pid = row.pid { fact("进程", ["PID \(pid)", row.sourceLabel].filter { !$0.isEmpty }.joined(separator: " · "), mono: true, lines: 1) }
                if !row.approvalReadable { fact("注意", "此任务的命令审批状态无法读取", mono: false, lines: 2) }
            }
            if confirming {
                TerminateConfirm(row: row, sharedHost: sharedHost, ui: ui)
            } else if !row.controls.isEmpty {
                HStack(spacing: 6) {
                    ForEach([TaskControl.reveal, .interrupt].filter(row.controls.contains), id: \.self) { control in
                        ControlButton(control: control, sent: sent == control, danger: false) { ui.request(control, on: row) }
                    }
                    Spacer(minLength: 0)
                    // The destructive control sits apart from the benign ones.
                    if row.controls.contains(.terminate) {
                        ControlButton(control: .terminate, sent: sent == .terminate, danger: true) { ui.request(.terminate, on: row) }
                    }
                }
            }
        }
        .padding(.leading, 56)
        .padding(.trailing, 12)
        .padding(.bottom, 12)
    }

    private func fact(_ label: String, _ value: String, mono: Bool, lines: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(verbatim: label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.tertiary)
                .frame(width: 24, alignment: .leading)
            Text(verbatim: value)
                .font(.system(size: 11, design: mono ? .monospaced : .default))
                .foregroundStyle(Theme.secondary)
                .lineLimit(lines)
                .truncationMode(.middle)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }

    private func abbreviated(_ path: String) -> String {
        let home = NSHomeDirectory()
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }

    // MARK: Surface

    @ViewBuilder private var background: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous)
        if row.waiting {
            shape.fill(LinearGradient(colors: [Theme.amber.opacity(selected || expanded ? 0.16 : 0.12), Theme.amberDeep.opacity(0.04)],
                                      startPoint: .top, endPoint: .bottom))
        } else if expanded {
            shape.fill(Theme.washStrong)
        } else if selected {
            shape.fill(Theme.wash)
        }
    }

    @ViewBuilder private var outline: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous)
        if row.waiting {
            shape.strokeBorder(LinearGradient(colors: [Theme.amber.opacity(0.55), Theme.amberDeep.opacity(0.16)],
                                              startPoint: .top, endPoint: .bottom), lineWidth: 1)
        } else if expanded {
            shape.strokeBorder(LinearGradient(colors: [Theme.hairlineStrong, Theme.hairline], startPoint: .top, endPoint: .bottom), lineWidth: 1)
        }
    }

    private var spokenSummary: String {
        var parts = ["\(row.agent.displayName) 任务", row.title, row.sourceLabel, directory, row.activity].filter { !$0.isEmpty }
        let seconds = row.elapsedSeconds
        parts.append(seconds < 60 ? "已用时 \(seconds) 秒" : "已用时 \(seconds / 60) 分 \(seconds % 60) 秒")
        if row.waiting { parts.append("等你确认") }
        if orphan { parts.append("可能被遗忘：" + row.orphanReasons.joined(separator: "；")) }
        return parts.joined(separator: "，")
    }
}

/// Shows its content at a fraction of its natural height. The fraction is animatable, so
/// the real layout height changes on every frame of the animation (a plain transition
/// would jump the layout to its final size and only animate the drawing).
private struct RevealLayout: Layout {
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let size = child.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: proposal.width ?? size.width, height: size.height * min(max(progress, 0), 1))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading,
                              proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

// MARK: - Agent tile
// Text monograms, no third-party marks: Codex is a rounded square with a monospaced
// "Cx"; Claude is a circle with a serif "Cl" on a warmer tint.

private struct AgentTile: View {
    let agent: AgentKind
    let phase: RowPhase
    let lastEventAt: TimeInterval

    var body: some View {
        let claude = agent == .claude
        let tint = claude ? Color(red: 1.0, green: 0.93, blue: 0.84) : Color(red: 0.88, green: 0.93, blue: 1.0)
        let fill = LinearGradient(colors: [tint.opacity(0.16), tint.opacity(0.04)], startPoint: .topLeading, endPoint: .bottomTrailing)
        let rim = LinearGradient(colors: [tint.opacity(0.34), tint.opacity(0.06)], startPoint: .top, endPoint: .bottom)
        return ZStack {
            if claude {
                Circle().fill(fill)
                Circle().strokeBorder(rim, lineWidth: 1)
                Text(verbatim: "Cl").font(.system(size: 14, weight: .medium, design: .serif)).italic()
            } else {
                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(fill)
                RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(rim, lineWidth: 1)
                Text(verbatim: "Cx").font(.system(size: 12, weight: .semibold, design: .monospaced))
            }
        }
        .foregroundStyle(tint.opacity(0.92))
        .frame(width: 32, height: 32)
        .overlay(alignment: .bottomTrailing) {
            StatusLight(phase: phase, lastEventAt: lastEventAt).offset(x: 5, y: 5)
        }
        .padding(.top, 1)
        .accessibilityHidden(true)
    }
}

/// Steady light for the task state. For two seconds after the task writes a new record it
/// wears a ring; the ring is switched on the panel's shared one-second beat, not animated.
private struct StatusLight: View {
    let phase: RowPhase
    let lastEventAt: TimeInterval
    /// When the latest record reached the panel (its own timestamp is older: collection runs every two seconds).
    @State private var arrivedAt: TimeInterval = 0

    var body: some View {
        Group {
            if phase == .running {
                Ticking(interval: PanelClock.beat) { now in light(fresh: now - arrivedAt < 2) }
            } else {
                light(fresh: false)
            }
        }
        .onChange(of: lastEventAt) { arrivedAt = Date().timeIntervalSince1970 }
    }

    private func light(fresh: Bool) -> some View {
        let color = phase.color
        return ZStack {
            // Knocks the light out of the tile behind it.
            Circle().fill(Theme.canvasBottom).frame(width: 11, height: 11)
            switch phase {
            case .running, .waiting:
                Circle().fill(color.opacity(0.22)).frame(width: 13, height: 13)
                Circle().fill(color).frame(width: 7, height: 7)
                if fresh { Circle().strokeBorder(color.opacity(0.55), lineWidth: 1).frame(width: 17, height: 17) }
            case .quiet:
                Circle().fill(color.opacity(0.45)).frame(width: 7, height: 7)
            case .orphan:
                Circle().strokeBorder(color, lineWidth: 1.4).frame(width: 7.5, height: 7.5)
            }
        }
        .frame(width: 18, height: 18)
    }
}

struct ElapsedText: View {
    let startedAt: TimeInterval
    var body: some View {
        Ticking(interval: PanelClock.beat) { now in
            Text(verbatim: elapsedText(startedAt: startedAt, now: now))
                .font(.system(size: 15, weight: .regular, design: .rounded))
                .monospacedDigit()
                .fixedSize()
        }
    }
}

// MARK: - Controls

/// Icon-only controls that float over the end of a hovered row.
private struct QuickControls: View {
    let row: TaskRow
    let sent: TaskControl?
    let ui: PanelInteraction

    var body: some View {
        HStack(spacing: 2) {
            ForEach([TaskControl.reveal, .interrupt, .terminate].filter(row.controls.contains), id: \.self) { control in
                QuickButton(control: control, sent: sent == control) { ui.request(control, on: row) }
            }
        }
        .padding(2)
        .background(Capsule().fill(Color(red: 0.10, green: 0.105, blue: 0.125)))
        .overlay(Capsule().strokeBorder(Theme.hairlineStrong))
        .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
    }
}

private struct QuickButton: View {
    let control: TaskControl
    let sent: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let danger = control == .terminate
        Button(action: action) {
            Image(systemName: sent ? "checkmark" : control.symbol)
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 26, height: 22)
                .foregroundStyle(hovering ? (danger ? Theme.coral : Theme.ink) : Theme.secondary)
                .background(Capsule().fill(hovering ? (danger ? Theme.coral.opacity(0.16) : Theme.washStrong) : .clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(sent)
        .onHover { hovering = $0 }
        .help("\(control.title)（\(control.shortcut)）：\(control.explanation)")
        .accessibilityLabel(Text(verbatim: control.title))
        .accessibilityHint(Text(verbatim: control.explanation))
    }
}

private struct ControlButton: View {
    let control: TaskControl
    let sent: Bool
    let danger: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let tint = danger ? Theme.coral : Theme.ink
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: sent ? "checkmark" : control.symbol).font(.system(size: 9.5, weight: .semibold))
                Text(verbatim: sent ? control.sentTitle : control.title).font(.system(size: 11.5, weight: .medium))
                if !sent { KeyCap(text: control.shortcut, tint: tint.opacity(0.55)) }
            }
            .foregroundStyle(tint.opacity(danger ? (hovering ? 1 : 0.85) : (hovering ? 1 : 0.82)))
            .padding(.leading, 9).padding(.trailing, 6)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(danger ? Theme.coral.opacity(hovering ? 0.16 : 0.0) : Color.white.opacity(hovering ? 0.12 : 0.06)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(danger ? Theme.coral.opacity(hovering ? 0.5 : 0.28) : Theme.hairlineStrong))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(sent)
        .onHover { hovering = $0 }
        .help(control.explanation)
        .accessibilityLabel(Text(verbatim: control.title))
        .accessibilityHint(Text(verbatim: control.explanation))
    }
}

/// Second step before ending a process: names the process and what is lost.
private struct TerminateConfirm: View {
    let row: TaskRow
    let sharedHost: Int
    let ui: PanelInteraction
    @State private var hoverCancel = false
    @State private var hoverConfirm = false

    private var question: String {
        row.pid.map { "结束进程 PID \($0)？" } ?? "结束托管这项任务的进程？"
    }

    private var consequence: String {
        let source = row.sourceLabel.isEmpty ? "" : "，\(row.sourceLabel)"
        let who = row.pid.map { "\(row.agent.displayName) 进程（PID \($0)\(source)）" }
            ?? "托管这项任务的 \(row.agent.displayName) 进程\(row.sourceLabel.isEmpty ? "" : "（\(row.sourceLabel)）")"
        var text = "会立即结束\(who)。「\(row.title)」正在进行的这一轮随之中止，无法撤销。"
        if sharedHost > 0 { text += "同一进程托管的另外 \(sharedHost) 项任务也会一起结束。" }
        return text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.circle.fill").font(.system(size: 11, weight: .semibold))
                Text(verbatim: question).font(.system(size: 12.5, weight: .semibold))
            }
            .foregroundStyle(Theme.coral)
            Text(verbatim: consequence)
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.ink.opacity(0.82))
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                Button { ui.confirming = nil } label: {
                    HStack(spacing: 5) {
                        Text(verbatim: "取消").font(.system(size: 11.5, weight: .medium))
                        KeyCap(text: "esc")
                    }
                    .foregroundStyle(Theme.ink.opacity(hoverCancel ? 1 : 0.85))
                    .padding(.leading, 10).padding(.trailing, 6)
                    .frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(hoverCancel ? 0.14 : 0.08)))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.hairlineStrong))
                }
                .buttonStyle(.plain)
                .onHover { hoverCancel = $0 }
                .accessibilityLabel(Text(verbatim: "取消，不结束进程"))
                Button { ui.confirmTerminate(row) } label: {
                    HStack(spacing: 5) {
                        Text(verbatim: "结束进程").font(.system(size: 11.5, weight: .semibold))
                        KeyCap(text: "⌘↩", tint: Color.black.opacity(0.6))
                    }
                    .foregroundStyle(Color.black.opacity(0.86))
                    .padding(.leading, 10).padding(.trailing, 6)
                    .frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.coral.opacity(hoverConfirm ? 1 : 0.88)))
                }
                .buttonStyle(.plain)
                .onHover { hoverConfirm = $0 }
                .accessibilityLabel(Text(verbatim: question))
                .accessibilityHint(Text(verbatim: consequence))
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.coral.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.coral.opacity(0.26)))
    }
}
