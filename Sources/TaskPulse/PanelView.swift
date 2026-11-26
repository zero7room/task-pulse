import AppKit
import SwiftUI
import TaskPulseCore

// The panel is one continuous surface under one light. Tasks are rows on that surface,
// not stacked cards; only a task that needs the user is lifted with a key line.
// Theme and clock: UI/Theme.swift · rows and controls: UI/TaskRowView.swift ·
// pulse trace: UI/PulseStrip.swift · selection and keys: UI/PanelInteraction.swift.

struct PanelView: View {
    let snapshot: Snapshot?
    let pulses: [TimeInterval]
    /// False for static preview rendering: no animation, fixed clock.
    let live: Bool
    let previewNow: TimeInterval?
    /// Sample "interrupted" entries for preview rendering (the Core type cannot be built here).
    var previewInterrupted: [InterruptedItem] = []

    @State private var ui: PanelInteraction
    @Environment(\.panelActions) private var actions

    init(snapshot: Snapshot?, pulses: [TimeInterval] = [], live: Bool = true, previewNow: TimeInterval? = nil,
         interaction: PanelInteraction? = nil) {
        self.snapshot = snapshot
        self.pulses = pulses
        self.live = live
        self.previewNow = previewNow
        _ui = State(initialValue: interaction ?? PanelInteraction())
    }

    private var tasks: [TaskRow] { snapshot?.tasks ?? [] }
    /// The header number uses the menu bar's count: reopened turns are listed but not counted.
    private var counted: [TaskRow] { snapshot?.countedTasks ?? [] }
    /// Groups, order and row fields from Core. Sorting ignores `now`; it only words `quiet`.
    private var model: PanelModel { PanelModel(tasks: tasks, now: previewNow ?? Date().timeIntervalSince1970) }
    /// Display order, which keyboard selection follows.
    private var orderedTasks: [TaskRow] { model.rows.map(\.task) }
    private var waitingCount: Int { tasks.filter(\.waiting).count }
    private var orphanCount: Int { tasks.filter { !$0.orphanReasons.isEmpty }.count }
    private var mood: PanelMood { waitingCount > 0 ? .waiting : (tasks.isEmpty ? .idle : .running) }
    /// The trace shows records from running work; it turns amber only when everything waits.
    private var pulseColor: Color {
        tasks.isEmpty ? Theme.slate : (waitingCount == tasks.count ? Theme.amber : Theme.jade)
    }

    var body: some View {
        // Live: each moving part subscribes to its own clock (Ticking); static parts never redraw.
        content
            .environment(\.panelNow, live ? 0 : (previewNow ?? Date().timeIntervalSince1970))
            .environment(\.panelLive, live)
            .onAppear {
                guard live else { return }
                ui.perform = actions.perform
                ui.reconcile(orderedTasks)
                ui.startKeys()
            }
            .onDisappear { ui.stopKeys() }
            // The order does not depend on the clock, so any `now` gives the same rows.
            .onChange(of: tasks) { _, rows in ui.reconcile(PanelModel(tasks: rows, now: 0).rows.map(\.task)) }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let snapshot {
                header(snapshot)
                PulseStrip(pulses: pulses, color: pulseColor, active: !tasks.isEmpty)
                    .padding(.horizontal, 20)
                    .padding(.top, 10)
                    .padding(.bottom, 12)
                if !snapshot.sessionsReadable {
                    EmptyState(kind: .unreadable)
                } else if tasks.isEmpty {
                    EmptyState(kind: .quiet)
                } else {
                    taskList
                }
                let lost = snapshot.interrupted.map { InterruptedItem(id: $0.id, title: $0.title, reason: $0.reason, at: $0.interruptedAt) }
                    + previewInterrupted
                if !lost.isEmpty { interrupted(lost) }
                footer(snapshot)
            } else {
                EmptyState(kind: .loading).padding(.vertical, 22)
            }
        }
        .frame(width: 400)
        .background(alignment: .top) { AmbientLight(mood: mood) }
        .overlay { rim }
        .foregroundStyle(Theme.ink)
        .environment(\.colorScheme, .dark)
    }

    /// Specular rim: brighter along the top edge, like light catching the glass.
    private var rim: some View {
        RoundedRectangle(cornerRadius: Theme.windowRadius, style: .continuous)
            .strokeBorder(LinearGradient(stops: [.init(color: Color.white.opacity(0.26), location: 0),
                                                 .init(color: Color.white.opacity(0.08), location: 0.25),
                                                 .init(color: Color.white.opacity(0.05), location: 1)],
                                         startPoint: .top, endPoint: .bottom), lineWidth: 1)
            .allowsHitTesting(false)
    }

    // MARK: Header

    private func header(_ snapshot: Snapshot) -> some View {
        let agents = Set(counted.map(\.agent))
        let headline: String = {
            if !snapshot.sessionsReadable { return "读不到会话记录" }
            if counted.isEmpty { return "没有进行中的任务" }
            return agents.count == 1 ? "项 \(agents.first!.displayName) 任务进行中" : "项任务进行中"
        }()
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                Text(verbatim: "TASKPULSE")
                    .font(.system(size: 9.5, weight: .semibold))
                    .tracking(1.8)
                    .foregroundStyle(Theme.tertiary)
                Spacer()
                if agents.count > 1 {
                    ForEach([AgentKind.codex, .claude], id: \.self) { agent in
                        let count = counted.filter { $0.agent == agent }.count
                        HStack(spacing: 4) {
                            Text(verbatim: agent.displayName).foregroundStyle(Theme.tertiary)
                            Text(verbatim: "\(count)").foregroundStyle(Theme.secondary).monospacedDigit()
                        }
                        .font(.system(size: 10.5, weight: .medium))
                    }
                }
            }
            HStack(alignment: .center, spacing: 12) {
                Text(verbatim: snapshot.sessionsReadable ? "\(counted.count)" : "?")
                    .font(.system(size: 46, weight: .light, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.snappy(duration: 0.35), value: counted.count)
                    .foregroundStyle(LinearGradient(colors: [Theme.ink, Theme.ink.opacity(0.62)], startPoint: .top, endPoint: .bottom))
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: headline).font(.system(size: 14, weight: .semibold))
                    if waitingCount > 0 || orphanCount > 0 {
                        HStack(spacing: 10) {
                            if waitingCount > 0 {
                                HeaderFlag(symbol: "hand.raised.fill", text: "\(waitingCount) 项等你确认", tint: Theme.amber)
                            }
                            if orphanCount > 0 {
                                HeaderFlag(symbol: "moon.zzz.fill", text: "\(orphanCount) 项可能被遗忘", tint: Theme.mist)
                            }
                        }
                    } else {
                        Text(verbatim: !snapshot.sessionsReadable ? "数量暂时无法统计"
                             : (tasks.isEmpty ? "TaskPulse 正在留意本机" : "都在自行推进"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.secondary)
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .accessibilityElement(children: .combine)
    }

    // MARK: Tasks

    private var taskList: some View {
        let hostCounts = Dictionary(grouping: tasks.compactMap(\.pid), by: { $0 }).mapValues(\.count)
        let model = self.model
        let rows = VStack(spacing: 2) {
            ForEach(model.sections) { section in
                if let title = section.title {
                    SectionLabel(text: title)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20 - Theme.rowInset)
                        .padding(.top, section.group == model.sections.first?.group ? 0 : 8)
                        .padding(.bottom, 4)
                        .accessibilityAddTraits(.isHeader)
                }
                ForEach(section.rows) { item in
                    let row = item.task
                    TaskRowView(item: item, selected: ui.selected == row.id, expanded: ui.expanded == row.id,
                                confirming: ui.confirming == row.id,
                                sent: ui.sent?.row == row.id ? ui.sent?.control : nil,
                                sharedHost: row.pid.map { (hostCounts[$0] ?? 1) - 1 } ?? 0, ui: ui)
                        .id(row.id)
                }
            }
        }
        .padding(.horizontal, Theme.rowInset)
        return Group {
            // Five rows fit on any screen; beyond that the list scrolls and follows the selection.
            if tasks.count <= 5 || !live {
                rows
            } else {
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) { rows }
                        .frame(height: 430)
                        .onChange(of: ui.selected) { _, id in
                            if let id { proxy.scrollTo(id) }
                        }
                }
            }
        }
    }

    // MARK: Interrupted

    private func interrupted(_ rows: [InterruptedItem]) -> some View {
        let now = previewNow ?? Date().timeIntervalSince1970
        return VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: "异常中断")
            ForEach(rows) { row in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "bolt.slash")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.tertiary)
                        .frame(width: 32, height: 28)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Theme.hairlineStrong, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: row.title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.secondary).lineLimit(1)
                        Text(verbatim: "\(row.reason) · \(ago(now - row.at))")
                            .font(.system(size: 11)).foregroundStyle(Theme.tertiary)
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
            }
            Text(verbatim: "不计入数量，10 分钟后移出")
                .font(.system(size: 10.5)).foregroundStyle(Theme.faint)
                .padding(.leading, 44)
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
    }

    private func ago(_ seconds: TimeInterval) -> String {
        seconds < 60 ? "刚刚" : "\(durationText(minutes: Int(seconds / 60)))前"
    }

    // MARK: Footer

    private func footer(_ snapshot: Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Hairline().padding(.top, 12)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(snapshot.approvalNotes, id: \.self) { note in
                    HStack(spacing: 6) {
                        Image(systemName: "eye.slash").font(.system(size: 9.5, weight: .semibold))
                        Text(verbatim: note)
                    }
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.tertiary)
                }
                PairingFooter() // 002: iPhone/Watch pairing code
                NotificationFooter() // 006: "等你确认" notification switch
            }
            .padding(.horizontal, 20)
            .padding(.top, 9)
            HStack(alignment: .center, spacing: 10) {
                if !tasks.isEmpty {
                    KeyHint(keys: "↑↓", text: "选择")
                    KeyHint(keys: "↩", text: "详情")
                }
                KeyHint(keys: "esc", text: "收起")
                Spacer(minLength: 4)
                KeyHint(keys: "⌃⌥⌘T", text: "")
                    .help("随时打开或收起 TaskPulse")
                    .accessibilityLabel(Text(verbatim: "快捷键 Control Option Command T 打开或收起"))
                QuitButton()
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 10)
        }
    }
}

// MARK: - Pieces

struct InterruptedItem: Identifiable {
    let id: String
    let title: String
    let reason: String
    let at: TimeInterval
}

/// State-tinted light falling from the top edge: a key colour from the left, a deeper
/// companion from the right. It changes only when the panel's state changes.
private struct AmbientLight: View {
    let mood: PanelMood

    var body: some View {
        let light = mood.light
        ZStack(alignment: .top) {
            RadialGradient(colors: [light.key.opacity(light.strength), light.key.opacity(0)],
                           center: UnitPoint(x: 0.12, y: -0.12), startRadius: 0, endRadius: 320)
            RadialGradient(colors: [light.fill.opacity(light.strength * 0.62), light.fill.opacity(0)],
                           center: UnitPoint(x: 1.0, y: -0.05), startRadius: 0, endRadius: 250)
            // Sheen just under the top edge.
            LinearGradient(colors: [Color.white.opacity(0.05), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 44)
        }
        .frame(height: 280)
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.8), value: mood)
    }
}

private struct HeaderFlag: View {
    let symbol: String
    let text: String
    let tint: Color
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 9.5, weight: .bold))
            Text(verbatim: text).font(.system(size: 11.5, weight: .semibold))
        }
        .foregroundStyle(tint)
    }
}

private struct KeyHint: View {
    let keys: String
    let text: String
    var body: some View {
        HStack(spacing: 4) {
            KeyCap(text: keys)
            if !text.isEmpty { Text(verbatim: text).font(.system(size: 10.5)).foregroundStyle(Theme.faint) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(keys) \(text)"))
    }
}

private struct QuitButton: View {
    @State private var hovering = false
    var body: some View {
        Button { NSApplication.shared.terminate(nil) } label: {
            Image(systemName: "power").font(.system(size: 10, weight: .semibold))
                .frame(width: 22, height: 22)
                .foregroundStyle(hovering ? Theme.ink : Theme.tertiary)
                .background(Circle().fill(Color.white.opacity(hovering ? 0.12 : 0.06)))
                .overlay(Circle().strokeBorder(Theme.hairline))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("退出 TaskPulse（⌘Q）")
        .keyboardShortcut("q")
        .accessibilityLabel(Text(verbatim: "退出 TaskPulse"))
    }
}

/// Quiet, unreadable and loading share one composition: resting rings where rows would be.
private struct EmptyState: View {
    enum Kind { case quiet, unreadable, loading }
    let kind: Kind

    private var title: String {
        switch kind {
        case .quiet: return "此刻很安静"
        case .unreadable: return "需要读取权限"
        case .loading: return "正在读取会话记录"
        }
    }
    private var subtitle: String? {
        switch kind {
        case .quiet: return "在 Codex 或 Claude 里开始任务后，会出现在这里"
        case .unreadable: return "请检查 ~/.codex/sessions 的读取权限，恢复后会自动继续"
        case .loading: return nil
        }
    }

    var body: some View {
        let tint = kind == .unreadable ? Theme.amber : Theme.slate
        VStack(spacing: 6) {
            ZStack {
                ForEach(0..<3, id: \.self) { ring in
                    Circle().strokeBorder(tint.opacity(0.34 - Double(ring) * 0.10), lineWidth: 1)
                        .frame(width: CGFloat(22 + ring * 20), height: CGFloat(22 + ring * 20))
                }
                Image(systemName: kind == .unreadable ? "lock.fill" : "circle.fill")
                    .font(.system(size: kind == .unreadable ? 10 : 5))
                    .foregroundStyle(tint.opacity(0.9))
            }
            .frame(height: 64)
            .padding(.bottom, 6)
            .accessibilityHidden(true)
            Text(verbatim: title).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.secondary)
            if let subtitle {
                Text(verbatim: subtitle).font(.system(size: 11)).foregroundStyle(Theme.tertiary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 28)
        .padding(.top, 8)
        .padding(.bottom, 14)
        .accessibilityElement(children: .combine)
    }
}
