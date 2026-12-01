import AppKit
import SwiftUI
import TaskPulseCore

// MARK: - Activity parsing (display only)

struct ActivityLine {
    let symbol: String
    let verb: String
    let detail: String?
    let monospaced: Bool

    /// `text` is `PanelRow.activity`: Core has already moved the quiet note into its own field.
    init(_ text: String, waiting: Bool) {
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
    var roleLabel: String { isSubagent ? "子代理" : "主代理" }

    func metaLine(directory: String) -> String {
        [roleLabel, sourceLabel == roleLabel ? "" : sourceLabel, directory]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

extension PanelGroup {
    /// Colour of the status light; the group itself comes from Core.
    var color: Color {
        switch self {
        case .waiting: return Theme.amber
        case .running: return Theme.jade
        case .forgotten: return Theme.mist
        }
    }
}

extension AgentKind {
    var tileTint: Color {
        switch self {
        case .codex: return Theme.codexTint
        case .claude: return Theme.claudeTint
        case .agy: return Theme.agyTint
        }
    }
}

// MARK: - Row

struct TaskRowView: View {
    /// Grouping and the worded fields come from Core (`PanelModel`); this view only renders.
    let item: PanelRow
    let selected: Bool
    let sent: TaskControl?
    let ui: PanelInteraction
    /// Narrow column: quick controls fold into one menu in the title line's reserved slot.
    /// Wide column: they sit inline at the end of the activity line. Neither covers text,
    /// and the space for either is reserved whether or not the row is selected.
    var compactControls = false
    @Environment(TaskActions.self) private var taskActions: TaskActions?

    private var row: TaskRow { item.task }
    private var quick: [TaskControl] { [TaskControl.reveal, .interrupt, .terminate, .dismiss].filter(row.controls.contains) }
    private var isPending: Bool { taskActions?.pending.contains(row.threadId) == true }
    /// Width of the title line's trailing slot: the chevron, or the action menu in a narrow column.
    private var slotWidth: CGFloat { compactControls && !quick.isEmpty ? QuickMenu.size : 10 }
    private var activity: ActivityLine { ActivityLine(item.activity, waiting: row.waiting) }
    private var orphan: Bool { item.forgottenHint != nil }
    private var directory: String { item.directory }

    var body: some View {
        summary
            .background { background }
            .overlay { outline }
            .contentShape(RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous))
            .onHover { ui.hover(row.id, inside: $0) }
            .pointingHand()
            .contextMenu { rowContextMenu }
            .animation(.easeOut(duration: 0.14), value: selected)
            .help(row.help)
    }

    @ViewBuilder private var rowContextMenu: some View {
        Button {
            ui.toggle(row.id)
        } label: {
            Label("查看详情", systemImage: "info.circle")
        }
        Button {
            ui.expanded = row.id
            ui.selected = row.id
            ui.confirming = nil
            ui.consoleID = row.id
        } label: {
            Label("打开只读终端", systemImage: "terminal")
        }
        Divider()
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(row.cwd, forType: .string)
        } label: {
            Label("复制工作目录", systemImage: "doc.on.doc")
        }
        Button {
            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: row.cwd)
        } label: {
            Label("在 Finder 中显示目录", systemImage: "folder")
        }
        if !quick.isEmpty {
            Divider()
            ForEach(quick, id: \.self) { control in
                Button(role: control == .terminate ? .destructive : nil) {
                    ui.request(control, on: row)
                } label: {
                    Label(control == .terminate ? control.title + "…" : control.title, systemImage: control.symbol)
                }
                .disabled(isPending || sent == control)
            }
        }
    }

    // MARK: Summary (always visible)

    private var summary: some View {
        let line = activity
        return HStack(alignment: .top, spacing: row.isSubagent ? 10 : 12) {
            AgentTile(agent: row.agent, group: item.group, quiet: item.quiet != nil, lastEventAt: row.lastEventAt,
                      compact: row.isSubagent)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: row.title)
                        .font(.system(size: row.isSubagent ? 12.5 : 13.5, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(2)
                    Spacer(minLength: 6)
                    ElapsedText(startedAt: row.startedAt)
                        .foregroundStyle(row.waiting ? Theme.amber : Theme.ink.opacity(0.84))
                    // The chevron has its own reserved column on the title line, so it can
                    // never sit on top of text in the lines below. In a narrow column the
                    // action menu floats over that column; the chevron keeps the line's layout.
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(selected ? Theme.secondary : Theme.tertiary)
                        .opacity(selected && !showsMenu ? 1 : 0)
                        .frame(width: slotWidth)
                        .overlay {
                            if showsMenu {
                                QuickMenu(row: row, controls: quick, sent: sent, pending: isPending, ui: ui)
                                    .transition(.opacity)
                            }
                        }
                        .accessibilityHidden(true)
                }
                Text(verbatim: row.metaLine(directory: directory))
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    // Keeps the menu's column clear of the line below the title.
                    .padding(.trailing, compactControls && !quick.isEmpty ? slotWidth + 8 : 0)
                    .padding(.top, 2)
                activityRow(line).padding(.top, 7)
                if item.contextUsage != nil || row.isSubagent || row.agent == .agy {
                    ContextMeter(usage: item.contextUsage).padding(.top, 7)
                }
                if let hint = item.waitingHint {
                    waitingNote(text: hint)
                }
                if let hint = item.forgottenHint {
                    note(symbol: "moon.zzz.fill", tint: Theme.mist, text: hint)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, row.isSubagent ? 7 : 10)
        .contentShape(Rectangle())
        .onTapGesture { ui.toggle(row.id) }
        // Pointer-only shortcuts; VoiceOver uses the actions below, keys use ⌘O ⌘. ⌘⌫.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spokenSummary))
        .accessibilityHint(Text(verbatim: "按回车查看详情和操作"))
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
                .foregroundStyle(row.waiting ? Theme.amber : (orphan ? Theme.mist.opacity(0.85) : Theme.jade.opacity(0.92)))
                .frame(width: 14, alignment: .leading)
            Text(verbatim: line.verb)
                .font(.system(size: 12, weight: row.waiting ? .semibold : .regular))
                .foregroundStyle(row.waiting ? Theme.amber : Theme.secondary)
                .lineLimit(1)
                .layoutPriority(line.detail == nil ? 0 : 1)
            if let detail = line.detail {
                Text(verbatim: detail)
                    .font(.system(size: 11, design: line.monospaced ? .monospaced : .default))
                    .foregroundStyle(Theme.ink.opacity(0.92))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 6.5).padding(.vertical, 2.5)
                    .background(RoundedRectangle(cornerRadius: 5.5, style: .continuous).fill(Theme.well))
                    .overlay(RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                        .strokeBorder(row.waiting ? Theme.amber.opacity(0.22) : Theme.hairline))
            }
            Spacer(minLength: 0)
            if let quiet = item.quiet {
                HStack(spacing: 3) {
                    Image(systemName: "clock")
                    Text(verbatim: quiet)
                }
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.tertiary)
                .lineLimit(1)
                .fixedSize()
            }
            // Inline, after everything else on the line: the verb and command truncate to make
            // room, nothing is covered, and the reserved height keeps the column still.
            if showsInline {
                QuickControls(row: row, controls: quick, sent: sent, pending: isPending, ui: ui)
                    .transition(.opacity)
            }
        }
        .frame(minHeight: !compactControls && !quick.isEmpty ? QuickControls.height : nil)
    }

    private var showsMenu: Bool { compactControls && selected && !quick.isEmpty }
    private var showsInline: Bool { !compactControls && selected && !quick.isEmpty }

    private func waitingNote(text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "arrow.uturn.backward")
                .font(.system(size: 9, weight: .bold))
            Text(verbatim: text)
                .font(.system(size: 10.5, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(Theme.amber.opacity(0.92))
        .padding(.horizontal, 7)
        .padding(.vertical, 3.5)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.amber.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.amber.opacity(0.20), lineWidth: 1))
        .padding(.top, 7)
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

    // MARK: Surface

    @ViewBuilder private var background: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous)
        if row.waiting {
            shape.fill(LinearGradient(colors: [Theme.amber.opacity(selected ? 0.18 : 0.13), Theme.amberDeep.opacity(0.045)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
        } else if orphan {
            shape.fill(LinearGradient(colors: [Theme.mist.opacity(selected ? 0.11 : 0.055), Theme.mist.opacity(0.018)],
                                      startPoint: .top, endPoint: .bottom))
        } else {
            shape.fill(selected ? Theme.surfaceHover : Theme.surface)
        }
    }

    @ViewBuilder private var outline: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous)
        if row.waiting {
            shape.strokeBorder(LinearGradient(colors: [Theme.amber.opacity(selected ? 0.68 : 0.52), Theme.amberDeep.opacity(0.18)],
                                              startPoint: .top, endPoint: .bottom), lineWidth: 1)
                .allowsHitTesting(false)
        } else if orphan {
            shape.strokeBorder(Theme.mist.opacity(selected ? 0.36 : 0.20), lineWidth: 1)
                .allowsHitTesting(false)
        } else {
            shape.strokeBorder(selected ? Theme.surfaceBorderHover : Theme.surfaceBorder, lineWidth: 1)
                .allowsHitTesting(false)
        }
        // Arrow-key focus gets a crisp neutral ring; pointer hover keeps the quieter rim only.
        if selected && ui.keyboardSelection {
            shape.strokeBorder(Theme.focusRing, lineWidth: 1.5).allowsHitTesting(false)
        }
    }

    private var spokenSummary: String {
        let source = row.sourceLabel == row.roleLabel ? "" : row.sourceLabel
        var parts = ["\(row.agent.displayName) \(row.roleLabel)", row.title, source, directory, row.activity].filter { !$0.isEmpty }
        if item.contextUsage != nil || row.isSubagent || row.agent == .agy {
            parts.append("上下文 \(ContextMeter.value(item.contextUsage))")
        }
        let seconds = row.elapsedSeconds
        parts.append(seconds < 60 ? "已用时 \(seconds) 秒" : "已用时 \(seconds / 60) 分 \(seconds % 60) 秒")
        if row.waiting { parts.append("等你确认") }
        if orphan { parts.append("可能被遗忘：" + row.orphanReasons.joined(separator: "；")) }
        return parts.joined(separator: "，")
    }
}

// MARK: - Detail View

struct TaskDetailView: View {
    let item: PanelRow
    let sharedHost: Int
    let compact: Bool
    var position: (index: Int, total: Int)? = nil
    let ui: PanelInteraction
    @Environment(TaskActions.self) private var taskActions: TaskActions?
    @State private var copiedPath = false
    @State private var copiedThread = false

    private var row: TaskRow { item.task }
    private var isPending: Bool { taskActions?.pending.contains(row.threadId) == true }
    private var statusTint: Color { item.group.color }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            topBar
            Hairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    titleHeader
                    if compact {
                        overview
                        recent
                    } else {
                        HStack(alignment: .top, spacing: 18) {
                            overview.frame(minWidth: 270, maxWidth: 380, alignment: .leading)
                            recent.frame(maxWidth: .infinity, alignment: .topLeading)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .onChange(of: row.id) {
            copiedPath = false
            copiedThread = false
        }
    }

    private var topBar: some View {
        let pos = position ?? ui.position(of: row.id)
        return HStack(spacing: 10) {
            BarButton(title: "任务列表", symbol: "chevron.left", key: "esc") { ui.closeDetails() }
                .help("回到三列任务列表（esc）")
            if let pos, pos.total > 1 {
                Divider().frame(height: 14)
                TaskStepper(index: pos.index, total: pos.total,
                            previous: { ui.step(by: -1) },
                            next: { ui.step(by: 1) })
            }
            Spacer(minLength: 8)
            BarButton(title: "打开只读终端", symbol: "terminal", key: "T", tint: Theme.jade, prominent: true) {
                ui.consoleID = row.id
            }
            .help("查看这项任务的输入、回复和工具输出，不会写回会话（T）")
        }
        .padding(.leading, 12).padding(.trailing, 16)
        .frame(height: 44)
    }

    private var titleHeader: some View {
        HStack(alignment: .top, spacing: 12) {
            AgentTile(agent: row.agent, group: item.group, quiet: item.quiet != nil,
                      lastEventAt: row.lastEventAt, compact: false)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: row.title)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(2)
                    .textSelection(.enabled)
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: 8) {
                    Text(verbatim: [row.agent.displayName, row.metaLine(directory: "")].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.tertiary)
                    statusPill
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 5) {
                Image(systemName: "timer")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(row.waiting ? Theme.amber.opacity(0.85) : Theme.tertiary)
                ElapsedText(startedAt: row.startedAt)
                    .foregroundStyle(row.waiting ? Theme.amber : Theme.ink)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(row.waiting ? Theme.amber.opacity(0.12) : Theme.surface))
            .overlay(Capsule().strokeBorder(row.waiting ? Theme.amber.opacity(0.30) : Theme.surfaceBorder, lineWidth: 1))
        }
    }

    private var statusPill: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(statusTint)
                .frame(width: 5.5, height: 5.5)
            Text(verbatim: item.group.name)
                .font(.system(size: 10, weight: .semibold))
        }
        .foregroundStyle(statusTint)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(Capsule().fill(statusTint.opacity(0.13)))
        .overlay(Capsule().strokeBorder(statusTint.opacity(0.25), lineWidth: 1))
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 12) {
            statusCard
            metadataCard
            if item.contextUsage != nil || !row.isSubagent || row.agent == .agy {
                contextCard
            }
            if ui.confirming == row.id {
                TerminateConfirm(row: row, sharedHost: sharedHost, ui: ui)
                    .transition(.opacity)
            } else if !row.controls.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { controls }
                    VStack(alignment: .leading, spacing: 8) { controls }
                }
            }
            if row.controls.contains(.dismiss) {
                Text("移除只影响 TaskPulse 的列表，有新记录时自动恢复。要停止后台任务，请在所属 Claude 会话打开 /tasks。")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.tertiary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var statusCard: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        let fill: Color = row.waiting ? Theme.amber.opacity(0.10)
            : (!row.orphanReasons.isEmpty ? Theme.mist.opacity(0.08) : Theme.surface)
        let border: Color = row.waiting ? Theme.amber.opacity(0.32)
            : (!row.orphanReasons.isEmpty ? Theme.mist.opacity(0.26) : Theme.surfaceBorder)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: row.waiting ? "hand.raised.fill" : (!row.orphanReasons.isEmpty ? "moon.zzz.fill" : "waveform"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(statusTint)
                    .padding(.top, 2)
                Text(verbatim: row.activity)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(row.waiting ? Theme.amber : Theme.ink)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if let hint = item.waitingHint {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.uturn.backward").font(.system(size: 10, weight: .semibold))
                    Text(verbatim: hint).font(.system(size: 11.5, weight: .medium))
                }
                .foregroundStyle(Theme.amber.opacity(0.92))
                .padding(.horizontal, 8).padding(.vertical, 4.5)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.amber.opacity(0.10)))
            }
            if !row.orphanReasons.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(row.orphanReasons, id: \.self) { reason in
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "moon.zzz.fill").font(.system(size: 10)).padding(.top, 2)
                            Text(verbatim: reason).font(.system(size: 11.5)).fixedSize(horizontal: false, vertical: true)
                        }
                        .foregroundStyle(Theme.mist)
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(fill))
        .overlay(shape.strokeBorder(border, lineWidth: 1))
    }

    private var metadataCard: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 10) {
                Text(verbatim: "目录")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.tertiary)
                    .frame(width: 36, alignment: .leading)
                Text(verbatim: abbreviated(row.cwd))
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Spacer(minLength: 4)
                HStack(spacing: 4) {
                    MicroIconButton(
                        symbol: copiedPath ? "checkmark" : "doc.on.doc",
                        tint: copiedPath ? Theme.jade : Theme.tertiary,
                        help: copiedPath ? "已复制路径" : "复制完整目录路径"
                    ) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(row.cwd, forType: .string)
                        copiedPath = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { copiedPath = false }
                    }
                    MicroIconButton(symbol: "folder", tint: Theme.tertiary, help: "在 Finder 中显示目录") {
                        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: row.cwd)
                    }
                }
            }
            if row.observesActivity && row.lastEventAt > 0 {
                Hairline()
                Ticking(interval: PanelClock.beat) { now in
                    fact("最近", PanelRow.recencyText(since: row.lastEventAt, now: now,
                                                      observesActivity: row.observesActivity) ?? "")
                }
            }
            if let pid = row.pid {
                Hairline()
                fact("进程", "PID \(pid)", mono: true)
            }
            if !row.threadId.isEmpty {
                Hairline()
                HStack(alignment: .center, spacing: 10) {
                    Text(verbatim: "会话")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.tertiary)
                        .frame(width: 36, alignment: .leading)
                    Text(verbatim: PanelRow.shortSessionID(row.threadId))
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(row.threadId)
                        .textSelection(.enabled)
                    Spacer(minLength: 4)
                    MicroIconButton(
                        symbol: copiedThread ? "checkmark" : "doc.on.doc",
                        tint: copiedThread ? Theme.jade : Theme.tertiary,
                        help: copiedThread ? "已复制会话标识" : "复制完整会话标识"
                    ) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(row.threadId, forType: .string)
                        copiedThread = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { copiedThread = false }
                    }
                }
            }
            if !row.approvalReadable && !row.isSubagent {
                Hairline()
                HStack(spacing: 6) {
                    Image(systemName: "eye.slash").font(.system(size: 10))
                    Text(verbatim: "此任务的命令审批状态无法读取").font(.system(size: 11))
                }
                .foregroundStyle(Theme.tertiary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(Theme.surface))
        .overlay(shape.strokeBorder(Theme.surfaceBorder, lineWidth: 1))
    }

    private var contextCard: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        let usage = item.contextUsage
        let percent = usage?.percent
        let tint = ContextMeter.tint(for: usage)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                HStack(spacing: 5) {
                    Image(systemName: "gauge.medium")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.tertiary)
                    Text(verbatim: "上下文窗口")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Theme.secondary)
                }
                Spacer(minLength: 4)
                Text(verbatim: ContextMeter.value(usage))
                    .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(usage == nil ? Theme.tertiary : tint)
            }
            if let percent {
                GeometryReader { geo in
                    let ratio = min(1, max(0, Double(percent) / 100))
                    Capsule().fill(Theme.track)
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(LinearGradient(colors: [tint.opacity(0.72), tint], startPoint: .leading, endPoint: .trailing))
                                .frame(width: max(ratio > 0 ? 4 : 0, geo.size.width * ratio))
                        }
                }
                .frame(height: 5)
            }
            if let usage, let tokens = usage.usedTokens {
                let count = usage.windowTokens.map { "\(tokens.formatted()) / \($0.formatted())" } ?? tokens.formatted()
                let detail = usage.estimated == true ? "\(count) tokens（按公开上限估算）" : "\(count) tokens"
                Text(verbatim: detail)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Theme.tertiary)
                    .textSelection(.enabled)
            } else {
                Text(verbatim: "当前任务尚未上报上下文用量")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.tertiary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(Theme.surface))
        .overlay(shape.strokeBorder(percent.map { $0 >= 85 } == true ? Theme.amber.opacity(0.28) : Theme.surfaceBorder, lineWidth: 1))
    }

    private var recent: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        return RecentSteps(steps: item.recentSteps, pageSize: compact ? 6 : 10, onOpenConsole: { ui.consoleID = row.id })
            .id(row.turnId)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(shape.fill(Theme.surface))
            .overlay(shape.strokeBorder(Theme.surfaceBorder, lineWidth: 1))
    }

    private var controls: some View {
        ForEach(row.controls, id: \.self) { control in
            ControlButton(control: control,
                          sent: ui.sent?.row == row.id && ui.sent?.control == control,
                          pending: isPending,
                          danger: control == .terminate) { ui.request(control, on: row) }
        }
    }

    private func fact(_ label: String, _ value: String, mono: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(verbatim: label).foregroundStyle(Theme.tertiary)
                .frame(width: 36, alignment: .leading)
            Text(verbatim: value)
                .font(.system(size: 11.5, design: mono ? .monospaced : .default))
                .foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .font(.system(size: 11))
        .accessibilityElement(children: .combine)
    }

    private func abbreviated(_ path: String) -> String {
        let home = NSHomeDirectory()
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}

private struct TaskStepper: View {
    let index: Int
    let total: Int
    let previous: () -> Void
    let next: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            StepperButton(symbol: "chevron.up", help: "上一项任务（⇧Tab / ↑）", action: previous)
            Text(verbatim: "\(index) / \(total)")
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Theme.secondary)
                .padding(.horizontal, 5)
            StepperButton(symbol: "chevron.down", help: "下一项任务（Tab / ↓）", action: next)
        }
        .padding(.horizontal, 4)
        .frame(height: 26)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.surfaceBorder, lineWidth: 1))
    }
}

private struct StepperButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(hovering ? Theme.ink : Theme.tertiary)
                .frame(width: 20, height: 20)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(hovering ? Theme.washStrong : .clear))
                .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(TactileButtonStyle())
        .onHover { hovering = $0 }
        .pointingHand()
        .help(help)
        .accessibilityLabel(Text(verbatim: help))
    }
}

private struct MicroIconButton: View {
    let symbol: String
    let tint: Color
    let help: String
    var accessibilityLabel: String? = nil
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(hovering ? Theme.ink : tint)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering ? Theme.washStrong : Theme.wash))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(TactileButtonStyle())
        .onHover { hovering = $0 }
        .pointingHand()
        .help(help)
        .accessibilityLabel(Text(verbatim: accessibilityLabel ?? help))
    }
}

// MARK: - Context Meter

private struct ContextMeter: View {
    let usage: ContextUsage?

    static func value(_ usage: ContextUsage?) -> String {
        if let percent = usage?.percent {
            let value = percent == 0 && (usage?.usedTokens ?? 0) > 0 ? "<1%" : "\(percent)%"
            return usage?.estimated == true ? "约 \(value)" : value
        }
        if let tokens = usage?.usedTokens { return "\(tokens.formatted()) tokens" }
        return "暂无数据"
    }

    static func tint(for usage: ContextUsage?) -> Color {
        guard let percent = usage?.percent else { return Theme.jade }
        if percent >= 85 { return Theme.amber }
        if percent >= 70 { return Theme.amber.opacity(0.84) }
        return Theme.jade
    }

    private var tooltipText: String {
        guard let usage, let tokens = usage.usedTokens else { return "上下文用量暂无数据" }
        if let window = usage.windowTokens {
            let base = "上下文：\(tokens.formatted()) / \(window.formatted()) tokens"
            return usage.estimated == true ? "\(base)（按公开上限估算）" : base
        }
        return "上下文：\(tokens.formatted()) tokens"
    }

    var body: some View {
        let tint = Self.tint(for: usage)
        HStack(spacing: 7) {
            Text("上下文")
            if let percent = usage?.percent {
                let ratio = min(1, max(0, Double(percent) / 100))
                Capsule()
                    .fill(Theme.track)
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(LinearGradient(colors: [tint.opacity(0.75), tint], startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(ratio > 0 ? 3 : 0, 62 * ratio))
                    }
                    .frame(width: 62, height: 4.5)
            }
            Text(verbatim: Self.value(usage))
                .monospacedDigit()
                .foregroundStyle(usage == nil ? Theme.tertiary : tint)
        }
        .font(.system(size: 10.5, weight: .medium))
        .foregroundStyle(Theme.tertiary)
        .help(tooltipText)
    }
}

// MARK: - Recent Steps Timeline

private struct RecentSteps: View {
    let steps: [Step]
    var pageSize: Int = 10
    var onOpenConsole: () -> Void = {}
    @State private var showingEarlier = false
    @State private var hoverToggle = false

    private static let time: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    var body: some View {
        let olderCount = max(0, steps.count - pageSize)
        let visible = showingEarlier && olderCount > 0 ? Array(steps.prefix(olderCount)) : Array(steps.suffix(pageSize))
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("本轮活动")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.ink.opacity(0.88))
                    .accessibilityAddTraits(.isHeader)
                if !steps.isEmpty {
                    Text(verbatim: "\(steps.count) 条")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Theme.tertiary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Theme.wash))
                }
                Spacer(minLength: 0)
                if olderCount > 0 {
                    Button {
                        withAnimation(.easeOut(duration: 0.14)) { showingEarlier.toggle() }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: showingEarlier ? "arrow.down.to.line" : "clock.arrow.circlepath")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text(verbatim: showingEarlier ? "回到最新" : "更早 \(olderCount) 条")
                        }
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(hoverToggle ? Theme.ink : Theme.jade)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Theme.jade.opacity(hoverToggle ? 0.18 : 0.10)))
                    }
                    .buttonStyle(TactileButtonStyle())
                    .onHover { hoverToggle = $0 }
                    .pointingHand()
                    .accessibilityLabel(Text(verbatim: showingEarlier ? "回到最新活动记录" : "查看更早的 \(olderCount) 条活动记录"))
                }
            }
            if steps.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "text.alignleft")
                        .font(.system(size: 18, weight: .light))
                        .foregroundStyle(Theme.faint)
                    Text("等待新的活动记录")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.secondary)
                    Button(action: onOpenConsole) {
                        HStack(spacing: 5) {
                            Image(systemName: "terminal").font(.system(size: 10))
                            Text("打开只读终端查看原始输出")
                        }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.jade)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Theme.jade.opacity(0.10)))
                        .overlay(Capsule().strokeBorder(Theme.jade.opacity(0.22), lineWidth: 1))
                    }
                    .buttonStyle(TactileButtonStyle())
                    .pointingHand()
                    .accessibilityLabel(Text(verbatim: "打开只读终端查看原始输出"))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(visible.indices, id: \.self) { index in
                        stepRow(visible[index], isFirst: index == 0, isLast: index == visible.count - 1)
                    }
                }
            }
        }
    }

    private func stepStyle(_ kind: StepKind) -> (label: String, icon: String, tint: Color) {
        switch kind {
        case .toolCall: return ("工具", "wrench", Theme.jade)
        case .command: return ("命令", "terminal", Theme.amber)
        case .fileChange: return ("文件", "pencil.line", Theme.codexTint)
        case .commentary: return ("说明", "text.bubble", Theme.mist)
        case .result: return ("结果", "arrow.turn.down.right", Theme.secondary)
        }
    }

    private func stepRow(_ step: Step, isFirst: Bool, isLast: Bool) -> some View {
        let style = stepStyle(step.kind)
        let time = Self.time.string(from: Date(timeIntervalSince1970: step.at))
        let isMono = step.kind == .command || step.kind == .fileChange
        return HStack(alignment: .top, spacing: 9) {
            Text(verbatim: time)
                .font(.system(size: 10.5, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(Theme.tertiary)
                .frame(width: 54, alignment: .leading)
                .padding(.top, 8)

            // Continuous vertical timeline dot + rail spanning the full row height.
            VStack(spacing: 0) {
                Rectangle()
                    .fill(isFirst ? .clear : Theme.hairlineStrong)
                    .frame(width: 1, height: 11)
                Circle()
                    .fill(style.tint.opacity(0.92))
                    .frame(width: 6, height: 6)
                Rectangle()
                    .fill(isLast ? .clear : Theme.hairlineStrong)
                    .frame(width: 1)
                    .frame(maxHeight: .infinity)
            }
            .frame(width: 8)

            HStack(spacing: 4) {
                Image(systemName: style.icon).font(.system(size: 9, weight: .semibold))
                Text(verbatim: style.label).font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(style.tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(style.tint.opacity(0.11)))
            .frame(width: 50, alignment: .leading)
            .padding(.top, 6)

            Text(verbatim: step.text)
                .font(.system(size: 11.5, design: isMono ? .monospaced : .default))
                .foregroundStyle(isMono ? Theme.ink.opacity(0.88) : Theme.secondary)
                .lineLimit(3)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .padding(.top, 6.5)
                .padding(.bottom, 7.5)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Agent tile
// Text monograms, no third-party marks: Codex is a rounded square with a monospaced
// "Cx"; Claude is a circle with a serif "Cl" on a warmer tint; Antigravity is a sparkle.

struct AgentEmblem: View {
    let agent: AgentKind
    var size: CGFloat = 18

    var body: some View {
        let claude = agent == .claude
        let tint = agent.tileTint
        let radius = size * 0.28
        let fill = LinearGradient(colors: [tint.opacity(0.20), tint.opacity(0.05)], startPoint: .topLeading, endPoint: .bottomTrailing)
        let rim = LinearGradient(colors: [tint.opacity(0.38), tint.opacity(0.08)], startPoint: .top, endPoint: .bottom)
        ZStack {
            if claude {
                Circle().fill(fill)
                Circle().strokeBorder(rim, lineWidth: 1)
                Text(verbatim: "Cl").font(.system(size: size * 0.44, weight: .semibold, design: .serif)).italic()
            } else {
                RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill)
                RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(rim, lineWidth: 1)
                if agent == .agy {
                    Image(systemName: "sparkle").font(.system(size: size * 0.48, weight: .semibold))
                } else {
                    Text(verbatim: "Cx").font(.system(size: size * 0.39, weight: .semibold, design: .monospaced))
                }
            }
        }
        .foregroundStyle(tint.opacity(0.94))
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private struct AgentTile: View {
    let agent: AgentKind
    let group: PanelGroup
    let quiet: Bool
    let lastEventAt: TimeInterval
    let compact: Bool

    var body: some View {
        let size: CGFloat = compact ? 24 : 32
        AgentEmblem(agent: agent, size: size)
            .overlay(alignment: .bottomTrailing) {
                StatusLight(group: group, quiet: quiet, lastEventAt: lastEventAt)
                    .scaleEffect(compact ? 0.8 : 1).offset(x: compact ? 4 : 5, y: compact ? 4 : 5)
            }
            .padding(.top, 1)
            .accessibilityHidden(true)
    }
}

/// Steady light for the task state. For two seconds after the task writes a new record it
/// wears a ring; the ring is switched on the panel's shared one-second beat, not animated.
private struct StatusLight: View {
    let group: PanelGroup
    /// Core's `PanelRow.quiet` is present: running, but no new record for a while.
    let quiet: Bool
    let lastEventAt: TimeInterval
    /// When the latest record reached the panel (its own timestamp is older: collection runs every two seconds).
    @State private var arrivedAt: TimeInterval = 0

    var body: some View {
        Group {
            if group == .running, !quiet {
                Ticking(interval: PanelClock.beat) { now in light(fresh: now - arrivedAt < 2) }
            } else {
                light(fresh: false)
            }
        }
        .onChange(of: lastEventAt) { arrivedAt = Date().timeIntervalSince1970 }
    }

    private func light(fresh: Bool) -> some View {
        let color = group.color
        return ZStack {
            // Knocks the light out of the tile behind it.
            Circle().fill(Theme.canvasBottom).frame(width: 11, height: 11)
            switch group {
            case .running where quiet:
                Circle().fill(color.opacity(0.45)).frame(width: 7, height: 7)
            case .running, .waiting:
                Circle().fill(color.opacity(0.24)).frame(width: 13, height: 13)
                Circle().fill(color).frame(width: 7, height: 7)
                if fresh { Circle().strokeBorder(color.opacity(0.58), lineWidth: 1).frame(width: 17, height: 17) }
            case .forgotten:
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
                .font(.system(size: 14.5, weight: .regular, design: .rounded))
                .monospacedDigit()
                .fixedSize()
        }
    }
}

// MARK: - Controls

/// Icon-only controls at the end of a selected row's activity line (wide columns).
private struct QuickControls: View {
    /// Rows with controls reserve this height on the activity line, selected or not.
    static let height: CGFloat = 22
    let row: TaskRow
    let controls: [TaskControl]
    let sent: TaskControl?
    let pending: Bool
    let ui: PanelInteraction

    var body: some View {
        HStack(spacing: 1) {
            if pending {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.75)
                    .frame(width: 24, height: 18)
            } else {
                ForEach(controls, id: \.self) { control in
                    QuickButton(control: control, sent: sent == control) { ui.request(control, on: row) }
                }
            }
        }
        .padding(.horizontal, 2)
        .padding(.vertical, 1)
        .frame(height: Self.height)
        .background(Capsule().fill(Color(red: 0.11, green: 0.115, blue: 0.14)))
        .overlay(Capsule().strokeBorder(Theme.hairlineStrong))
        .fixedSize()
    }
}

/// One menu in place of the three buttons when the column is narrow. Ending a process
/// from here still opens the confirmation in details.
private struct QuickMenu: View {
    static let size: CGFloat = 20
    let row: TaskRow
    let controls: [TaskControl]
    let sent: TaskControl?
    let pending: Bool
    let ui: PanelInteraction
    @State private var hovering = false

    var body: some View {
        Group {
            if pending {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.7)
                    .frame(width: Self.size, height: Self.size)
            } else {
                Menu {
                    ForEach(controls, id: \.self) { control in
                        Button(role: control == .terminate ? .destructive : nil) {
                            ui.request(control, on: row)
                        } label: {
                            Label(control == .terminate ? control.title + "…" : control.title, systemImage: control.symbol)
                        }
                        .disabled(sent == control)
                    }
                } label: {
                    Image(systemName: sent == nil ? "ellipsis" : "checkmark")
                        .font(.system(size: 9.5, weight: .bold))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .frame(width: Self.size, height: Self.size)
                .background(Circle().fill(hovering ? Theme.washStrong : Theme.wash))
                .overlay(Circle().strokeBorder(Theme.hairlineStrong))
                .contentShape(Circle())
                .onHover { hovering = $0 }
                .pointingHand()
                .help(controls.map { "\($0.title)（\($0.shortcut)）" }.joined(separator: "、"))
            }
        }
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
                .font(.system(size: 9.5, weight: .semibold))
                .frame(width: 24, height: 18)
                .foregroundStyle(sent ? Theme.jade : (hovering ? (danger ? Theme.coral : Theme.ink) : Theme.secondary))
                .background(Capsule().fill(hovering ? (danger ? Theme.coral.opacity(0.18) : Theme.washStrong) : .clear))
                .contentShape(Capsule())
        }
        .buttonStyle(TactileButtonStyle())
        .disabled(sent)
        .onHover { hovering = $0 }
        .pointingHand()
        .help("\(control.title)（\(control.shortcut)）：\(control.explanation)")
        .accessibilityLabel(Text(verbatim: control.title))
        .accessibilityHint(Text(verbatim: control.explanation))
    }
}

private struct ControlButton: View {
    let control: TaskControl
    let sent: Bool
    let pending: Bool
    let danger: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let tint = danger ? Theme.coral : Theme.ink
        let disabled = sent || pending
        Button(action: action) {
            HStack(spacing: 6) {
                if pending && sent {
                    ProgressView().controlSize(.mini).scaleEffect(0.75).frame(width: 12, height: 12)
                } else {
                    Image(systemName: sent ? "checkmark" : control.symbol).font(.system(size: 10, weight: .semibold))
                }
                Text(verbatim: sent ? control.sentTitle : control.title).font(.system(size: 11.5, weight: .medium))
                if !sent && !pending { KeyCap(text: control.shortcut, tint: tint.opacity(0.58)) }
            }
            .foregroundStyle(sent ? Theme.jade : tint.opacity(danger ? (hovering ? 1 : 0.88) : (hovering ? 1 : 0.86)))
            .padding(.leading, 10).padding(.trailing, !sent && !pending ? 6 : 10)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(danger ? Theme.coral.opacity(hovering ? 0.18 : 0.05) : Color.white.opacity(hovering ? 0.13 : 0.065)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(danger ? Theme.coral.opacity(hovering ? 0.56 : 0.30) : (hovering ? Theme.hairlineStrong : Theme.surfaceBorderHover)))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .opacity(pending && !sent ? 0.48 : 1)
        }
        .buttonStyle(TactileButtonStyle())
        .disabled(disabled)
        .onHover { hovering = $0 }
        .pointingHand()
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
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11, weight: .semibold))
                Text(verbatim: question).font(.system(size: 12.5, weight: .semibold))
            }
            .foregroundStyle(Theme.coral)
            Text(verbatim: consequence)
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.ink.opacity(0.84))
                .lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button { ui.confirming = nil } label: {
                    HStack(spacing: 5) {
                        Text(verbatim: "取消").font(.system(size: 11.5, weight: .medium))
                        KeyCap(text: "esc")
                    }
                    .foregroundStyle(Theme.ink.opacity(hoverCancel ? 1 : 0.86))
                    .padding(.leading, 10).padding(.trailing, 6)
                    .frame(height: 28)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(hoverCancel ? 0.14 : 0.08)))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.hairlineStrong))
                }
                .buttonStyle(TactileButtonStyle())
                .onHover { hoverCancel = $0 }
                .pointingHand()
                .accessibilityLabel(Text(verbatim: "取消，不结束进程"))
                Button { ui.confirmTerminate(row) } label: {
                    HStack(spacing: 5) {
                        Text(verbatim: "结束进程").font(.system(size: 11.5, weight: .semibold))
                        KeyCap(text: "⌘↩", tint: Color.black.opacity(0.65))
                    }
                    .foregroundStyle(Color.black.opacity(0.88))
                    .padding(.leading, 10).padding(.trailing, 6)
                    .frame(height: 28)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.coral.opacity(hoverConfirm ? 1 : 0.90)))
                }
                .buttonStyle(TactileButtonStyle())
                .onHover { hoverConfirm = $0 }
                .pointingHand()
                .accessibilityLabel(Text(verbatim: question))
                .accessibilityHint(Text(verbatim: consequence))
            }
            .padding(.top, 2)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Theme.coral.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Theme.coral.opacity(0.32)))
    }
}
