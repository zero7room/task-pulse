import AppKit
import SwiftUI
import TaskPulseCore

// MARK: - Category Visual Mapping

extension ExecutionCategory {
    var symbol: String {
        switch self {
        case .explore: return "doc.text.magnifyingglass"
        case .edit: return "pencil.line"
        case .verify: return "checkmark.shield"
        case .command: return "terminal"
        case .skill: return "sparkles"
        case .subagent: return "person.2"
        case .git: return "arrow.triangle.branch"
        case .question: return "questionmark.bubble.fill"
        case .confirm: return "hand.raised.fill"
        case .commentary: return "text.bubble"
        case .result: return "checkmark.circle"
        case .agent: return "cpu"
        }
    }

    var color: Color {
        switch self {
        case .explore: return Theme.Exec.sky
        case .edit: return Theme.Exec.gold
        case .verify: return Theme.Exec.teal
        case .command: return Theme.Exec.indigo
        case .skill: return Theme.Exec.pink
        case .subagent: return Theme.Exec.violet
        case .git: return Theme.Exec.coral
        case .question, .confirm: return Theme.amber
        case .commentary: return Theme.secondary
        case .result: return Theme.jade
        case .agent: return Theme.Exec.violet
        }
    }
}

// MARK: - Live Execution Poller (stat-gated, zero persistent open FDs)

private actor ExecutionSessionReader {
    private var tail = SessionExecutionTail()

    func poll(url: URL, agent: AgentKind, turnStartedAt: TimeInterval?) -> SessionExecutionState? {
        do {
            _ = try tail.update(url, agent: agent, turnStartedAt: turnStartedAt)
            return tail.state
        } catch {
            return nil
        }
    }
}

// MARK: - Expanded Session View

struct ExecutionSessionView: View {
    let item: PanelRow
    let sharedHost: Int
    let compact: Bool
    var position: (index: Int, total: Int)? = nil
    let ui: PanelInteraction

    @Environment(\.panelLive) private var live
    @Environment(TaskActions.self) private var taskActions: TaskActions?

    @State private var execution = SessionExecutionState()
    @State private var historyOpen = true
    @State private var factsOpen = false
    @State private var expandedSeqs: Set<Int> = []
    @State private var following = true
    @State private var unreadCount = 0
    @State private var lastSeenSeq = 0
    @State private var copiedPath = false
    @State private var copiedThread = false
    @State private var showingQuickReply = false
    @State private var quickReplyText = ""
    @State private var deliveryMode: QuestionDeliveryMode?
    @State private var latestExpanded = false

    private var row: TaskRow { item.task }
    private var isPendingAction: Bool { taskActions?.pending.contains(row.threadId) == true }

    private var events: [ExecutionEvent] {
        if !execution.events.isEmpty { return execution.events }
        return ExecutionEvent.fromSteps(item.recentSteps)
    }

    private var latestEvent: ExecutionEvent? { events.last }
    private var previousEvents: [ExecutionEvent] {
        events.count > 1 ? Array(events.dropLast().reversed()) : []
    }

    private var activeQuestion: PendingQuestion? {
        execution.pendingQuestion ?? row.pendingQuestion
    }

    private var resolvedDeliveryMode: QuestionDeliveryMode {
        deliveryMode ?? QuestionDeliveryMode.resolve(for: row)
    }

    private var phaseTint: Color {
        if activeQuestion != nil || row.waiting { return Theme.amber }
        if !row.orphanReasons.isEmpty { return Theme.mist }
        return Theme.run
    }

    private var phaseLabel: String {
        if let q = activeQuestion {
            switch q.kind {
            case .approval: return "等待确认"
            case .question, .input: return "等待答复"
            }
        }
        if row.waiting { return "等待答复" }
        if !row.orphanReasons.isEmpty { return "可能被遗忘" }
        return "执行中"
    }

    private static let clockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            topBar
            Hairline()

            if ui.confirming == row.id {
                TerminateConfirm(row: row, sharedHost: sharedHost, ui: ui)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
            }

            // Pinned current status hero
            pinnedCurrentSection
                .background(Theme.surface)

            Hairline()

            // Main scrollable area: interactive Q&A panel + collapsible execution timeline
            ScrollViewReader { proxy in
                ZStack(alignment: .bottom) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            Color.clear.frame(height: 1).id("top")

                            if let question = activeQuestion {
                                QuestionAnswerCard(
                                    row: row,
                                    question: question,
                                    deliveryMode: resolvedDeliveryMode,
                                    responder: QuestionResponder.shared
                                )
                                .id("question-\(question.id)")
                                .transition(.opacity.combined(with: .move(edge: .top)))
                            }

                            if !row.orphanReasons.isEmpty {
                                orphanBanner
                            }

                            if execution.partialHistory {
                                HStack(spacing: 6) {
                                    Image(systemName: "clock.arrow.circlepath")
                                        .font(.system(size: 10))
                                    Text(verbatim: "仅保留近期执行进度，较早记录已压缩")
                                        .font(.system(size: 11))
                                }
                                .foregroundStyle(Theme.faint)
                                .padding(.horizontal, 4)
                            }

                            historySection
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 14)
                    }
                    .background(Theme.ground.opacity(0.65))
                    .scrollBounceBehavior(.basedOnSize)
                    .modifier(ExecutionFollowObserver(following: $following))

                    if !following && unreadCount > 0 {
                        Button {
                            following = true
                            unreadCount = 0
                            withAnimation(.easeOut(duration: 0.18)) {
                                proxy.scrollTo("top", anchor: .top)
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.up.circle.fill")
                                    .font(.system(size: 11, weight: .semibold))
                                Text(verbatim: "\(unreadCount) 条新动作 · 回到最新")
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                            .foregroundStyle(Theme.selectionInk)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(Theme.surfaceSelected))
                            .overlay(Capsule().strokeBorder(Theme.selectionBorder.opacity(0.75), lineWidth: 1))
                            .shadow(color: Color.black.opacity(0.45), radius: 10, y: 4)
                        }
                        .buttonStyle(TactileButtonStyle())
                        .pointingHand()
                        .padding(.bottom, 12)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                }
                .animation(.easeOut(duration: 0.16), value: unreadCount > 0 && !following)
            }
            .frame(maxHeight: .infinity)

            if factsOpen {
                Hairline()
                factsDrawer
                    .transition(.opacity)
            }

            if showingQuickReply && activeQuestion == nil {
                Hairline()
                quickReplyBar
                    .transition(.opacity)
            }

            Hairline()
            bottomLinksBar
        }
        .background(Theme.surface)
        .onChange(of: row.id) { _, _ in
            copiedPath = false
            copiedThread = false
            expandedSeqs.removeAll()
            latestExpanded = false
            factsOpen = false
            showingQuickReply = false
            quickReplyText = ""
            following = true
            unreadCount = 0
            lastSeenSeq = 0
            execution = SessionExecutionState()
            deliveryMode = QuestionDeliveryMode.resolve(for: row)
        }
        .task(id: row.id) {
            deliveryMode = QuestionDeliveryMode.resolve(for: row)
            guard live, let url = row.transcriptURL else { return }
            let reader = ExecutionSessionReader()
            while !Task.isCancelled {
                if let next = await reader.poll(url: url, agent: row.agent, turnStartedAt: row.startedAt) {
                    guard !Task.isCancelled else { return }
                    if next != execution {
                        let newLatestSeq = next.latestEvent?.seq ?? 0
                        if lastSeenSeq > 0, newLatestSeq > lastSeenSeq, !following {
                            unreadCount += (newLatestSeq - lastSeenSeq)
                        }
                        lastSeenSeq = max(lastSeenSeq, newLatestSeq)
                        execution = next
                    }
                }
                do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
            }
        }
    }

    // MARK: Top Identity & Action Bar (.execution-panel-bar)

    private var topBar: some View {
        let pos = position ?? ui.position(of: row.id)
        return HStack(spacing: 10) {
            BarButton(title: "任务列表", symbol: "chevron.left", key: "esc") { ui.closeDetails() }
                .help("回到三列任务列表（esc）")

            if let pos, pos.total > 1 {
                Divider().frame(height: 14)
                ExecutionStepper(index: pos.index, total: pos.total,
                                 previous: { ui.step(by: -1) },
                                 next: { ui.step(by: 1) })
            }

            Divider().frame(height: 14)

            HStack(spacing: 6) {
                AgentEmblem(agent: row.agent, size: 18)
                Text(verbatim: row.agent == .claude ? "Claude Code" : row.agent.displayName)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                if !row.sourceLabel.isEmpty {
                    Text(verbatim: "· \(row.sourceLabel)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.tertiary)
                        .lineLimit(1)
                }
            }
            .lineLimit(1)

            Spacer(minLength: 8)

            if ui.confirming == nil && !row.controls.isEmpty {
                HStack(spacing: 6) {
                    ForEach(row.controls, id: \.self) { control in
                        CompactControlChip(
                            row: row,
                            control: control,
                            sent: ui.sent?.row == row.id && ui.sent?.control == control,
                            pending: isPendingAction,
                            danger: control == .terminate
                        ) {
                            ui.request(control, on: row)
                        }
                    }
                }
            }

            BarButton(title: "原始终端", symbol: "terminal", key: "T", tint: Theme.run, prominent: true) {
                ui.openConsole()
            }
            .disabled(ui.confirming != nil)
            .help("查看原始只读会话记录或终端画面（T）")
        }
        .padding(.leading, 12)
        .padding(.trailing, 16)
        .frame(height: 46)
        .background(Theme.rail)
    }

    // MARK: Pinned Current Status Hero (.execution-current)

    private var pinnedCurrentSection: some View {
        VStack(alignment: .leading, spacing: 11) {
            // Goal title & workspace link
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: row.title)
                        .font(.system(size: compact ? 15.5 : 17.5, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(2)
                        .textSelection(.enabled)
                        .accessibilityAddTraits(.isHeader)

                    HStack(spacing: 6) {
                        Image(systemName: "folder.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.Exec.gold)
                        Text(verbatim: abbreviated(row.cwd))
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(Theme.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                        SessionMicroButton(
                            symbol: copiedPath ? "checkmark" : "doc.on.doc",
                            tint: copiedPath ? Theme.jade : Theme.faint,
                            help: copiedPath ? "已复制路径" : "复制目录路径"
                        ) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(row.cwd, forType: .string)
                            copiedPath = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { copiedPath = false }
                        }
                        SessionMicroButton(symbol: "arrow.up.forward.square", tint: Theme.faint, help: "在 Finder 中显示目录") {
                            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: row.cwd)
                        }
                    }
                }
                Spacer(minLength: 8)
            }

            // Phase row: spinner/icon + phase text + live elapsed clock + timing stamps
            HStack(spacing: 8) {
                if activeQuestion != nil || row.waiting {
                    Image(systemName: "questionmark.bubble.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Theme.amber)
                } else if !row.orphanReasons.isEmpty {
                    Image(systemName: "moon.zzz.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.mist)
                } else {
                    ExecutionSpinner(tint: Theme.run, live: live)
                }

                Text(verbatim: phaseLabel)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(phaseTint)

                ElapsedText(startedAt: row.startedAt)
                    .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(phaseTint)

                if let count = events.count > 0 ? events.count : nil {
                    Text(verbatim: "· 已监听 \(count) 步")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.faint)
                }

                Spacer(minLength: 8)

                HStack(spacing: 8) {
                    Text(verbatim: "开始 \(Self.clockFormatter.string(from: Date(timeIntervalSince1970: row.startedAt)))")
                    if row.observesActivity && row.lastEventAt > 0 {
                        Ticking(interval: PanelClock.beat) { now in
                            Text(verbatim: "· \(PanelRow.recencyText(since: max(row.lastEventAt, execution.lastOutputAt ?? 0), now: now, observesActivity: true) ?? "")")
                        }
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(Theme.faint)
            }

            // Current Action Hero Card (.execution-latest)
            currentActionHero
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var currentActionHero: some View {
        let cat: ExecutionCategory = latestEvent?.category ?? (row.waiting ? .confirm : .agent)
        let actionTitle = latestEvent?.title ?? item.statusActivity
        let actionDetail = latestEvent?.detail
        let isErr = latestEvent?.isError == true
        let badgeTint = isErr ? Theme.coral : cat.color
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                        .fill(badgeTint.opacity(0.15))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                                .strokeBorder(badgeTint.opacity(0.28), lineWidth: 1)
                        )
                    Image(systemName: isErr ? "exclamationmark.triangle.fill" : cat.symbol)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(badgeTint)
                }
                .frame(width: 28, height: 28)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(verbatim: "当前动作")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Theme.faint)
                        Text(verbatim: cat.label)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(badgeTint)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(badgeTint.opacity(0.14)))
                    }
                    Text(verbatim: actionTitle)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }

                Spacer(minLength: 8)

                if let stamp = latestEvent?.startedAt {
                    Text(verbatim: Self.clockFormatter.string(from: Date(timeIntervalSince1970: stamp)))
                        .font(.system(size: 11, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Theme.faint)
                }

                if actionDetail != nil {
                    Button {
                        withAnimation(.easeOut(duration: 0.14)) { latestExpanded.toggle() }
                    } label: {
                        Image(systemName: latestExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Theme.tertiary)
                            .frame(width: 22, height: 22)
                            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Theme.surfaceTray))
                    }
                    .buttonStyle(TactileButtonStyle())
                    .pointingHand()
                    .help(latestExpanded ? "收起详情" : "展开完整内容")
                }
            }

            if latestExpanded, let detail = actionDetail {
                Text(verbatim: detail)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Theme.secondary)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.well))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(shape.fill(Theme.surfacePure))
        .overlay(shape.strokeBorder(activeQuestion != nil ? Theme.amber.opacity(0.32) : Theme.hairline, lineWidth: 1))
    }

    // MARK: Orphan Warning

    private var orphanBanner: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return VStack(alignment: .leading, spacing: 5) {
            ForEach(row.orphanReasons, id: \.self) { reason in
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "moon.zzz.fill")
                        .font(.system(size: 10.5))
                        .padding(.top, 2)
                    Text(verbatim: reason)
                        .font(.system(size: 12))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(Theme.mist)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(Theme.mistDeep.opacity(0.45)))
        .overlay(shape.strokeBorder(Theme.mist.opacity(0.32), lineWidth: 1))
    }

    // MARK: Collapsible History Timeline (.execution-history)

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeOut(duration: 0.16)) { historyOpen.toggle() }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(Theme.tertiary)
                        .rotationEffect(.degrees(historyOpen ? 90 : 0))
                    Text(verbatim: previousEvents.isEmpty ? "执行时间线" : "之前的动作 · \(previousEvents.count)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.secondary)
                    Spacer()
                    if live && row.transcriptURL != nil {
                        HStack(spacing: 4) {
                            Circle().fill(Theme.jade).frame(width: 5, height: 5)
                            Text(verbatim: "实时监听")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(Theme.faint)
                        }
                    }
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointingHand()

            if historyOpen {
                if previousEvents.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: 18, weight: .light))
                            .foregroundStyle(Theme.faint)
                        Text(verbatim: events.isEmpty ? "等待会话写入新的执行步骤…" : "当前为本轮首条动作，后续步骤会实时展示在这里")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.tertiary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                } else {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(previousEvents.enumerated()), id: \.element.seq) { idx, event in
                            ExecutionTimelineRow(
                                event: event,
                                isLast: idx == previousEvents.count - 1,
                                expanded: expandedSeqs.contains(event.seq),
                                clockFormatter: Self.clockFormatter
                            ) {
                                withAnimation(.easeOut(duration: 0.14)) {
                                    if expandedSeqs.contains(event.seq) {
                                        expandedSeqs.remove(event.seq)
                                    } else {
                                        expandedSeqs.insert(event.seq)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.top, 4)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
    }

    // MARK: Bottom Links & Facts Drawer (.execution-links + .execution-facts)

    private var bottomLinksBar: some View {
        let usage = item.contextUsage
        return HStack(spacing: 12) {
            Button {
                withAnimation(.easeOut(duration: 0.16)) { factsOpen.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.Exec.sky)
                    Text(verbatim: "运行详情")
                        .font(.system(size: 11.5, weight: .medium))
                    if let percent = usage?.percent {
                        Text(verbatim: "· 上下文 \(usage?.estimated == true ? "约 " : "")\(percent)%")
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundStyle(percent >= 85 ? Theme.amber : Theme.tertiary)
                    }
                    Image(systemName: factsOpen ? "chevron.down" : "chevron.up")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Theme.faint)
                }
                .foregroundStyle(Theme.secondary)
                .padding(.horizontal, 9)
                .frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(factsOpen ? Theme.surfaceHover : Color.clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(TactileButtonStyle())
            .pointingHand()

            if activeQuestion == nil {
                Button {
                    withAnimation(.easeOut(duration: 0.16)) { showingQuickReply.toggle() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(resolvedDeliveryMode.isDirect ? Theme.jade : Theme.run)
                        Text(verbatim: resolvedDeliveryMode.isDirect ? "发送消息到终端" : "发送快捷回复")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(showingQuickReply ? Theme.ink : Theme.secondary)
                    .padding(.horizontal, 9)
                    .frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(showingQuickReply ? Theme.surfaceSelected : Color.clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(TactileButtonStyle())
                .pointingHand()
            }

            Spacer(minLength: 8)

            if row.controls.contains(.dismiss) {
                Text(verbatim: "子代理可在 Claude 会话 /tasks 中停止")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.faint)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 38)
        .background(Theme.rail)
    }

    private var quickReplyBar: some View {
        let mode = resolvedDeliveryMode
        let responder = QuestionResponder.shared
        let submitting = responder.submittingThreadID == row.threadId
        return HStack(spacing: 8) {
            TextField("输入要发送给当前会话的内容…", text: $quickReplyText)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.well))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.hairlineStrong, lineWidth: 1))
                .onSubmit { sendQuickReply(mode: mode) }

            Button {
                sendQuickReply(mode: mode)
            } label: {
                HStack(spacing: 5) {
                    if submitting {
                        ProgressView().controlSize(.mini).scaleEffect(0.75)
                    } else {
                        Image(systemName: "paperplane.fill").font(.system(size: 10, weight: .semibold))
                    }
                    Text(verbatim: mode.isDirect ? "发送" : "复制并切回")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .foregroundStyle(Theme.selectionInk)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.surfaceSelected))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.selectionBorder, lineWidth: 1))
            }
            .buttonStyle(TactileButtonStyle())
            .disabled(submitting || quickReplyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .pointingHand()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(Theme.surfacePure)
    }

    private func sendQuickReply(mode: QuestionDeliveryMode) {
        let text = quickReplyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        QuestionResponder.shared.submit(
            row: row,
            questionId: "quick-\(Int(Date().timeIntervalSince1970))",
            terminalText: text,
            clipboardText: text,
            summary: text.shortened(to: 48),
            mode: mode
        )
        quickReplyText = ""
    }

    private var factsDrawer: some View {
        let usage = item.contextUsage
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 18) {
                if let pid = row.pid {
                    factChip(label: "进程", value: "PID \(pid)")
                }
                factChip(label: "来源", value: row.source)
                if let usage, let tokens = usage.usedTokens {
                    let text = usage.windowTokens.map { "\(tokens.formatted()) / \($0.formatted())" } ?? tokens.formatted()
                    factChip(label: "上下文", value: usage.estimated == true ? "约 \(text) tokens" : "\(text) tokens")
                } else {
                    factChip(label: "上下文", value: "暂无数据")
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 8) {
                Text(verbatim: "会话 ID")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.faint)
                Text(verbatim: PanelRow.shortSessionID(row.threadId))
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Theme.secondary)
                    .help(row.threadId)
                    .textSelection(.enabled)
                SessionMicroButton(
                    symbol: copiedThread ? "checkmark" : "doc.on.doc",
                    tint: copiedThread ? Theme.jade : Theme.faint,
                    help: copiedThread ? "已复制会话标识" : "复制完整会话标识"
                ) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(row.threadId, forType: .string)
                    copiedThread = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { copiedThread = false }
                }
                Spacer(minLength: 0)
                if !row.approvalReadable && !row.isSubagent {
                    HStack(spacing: 5) {
                        Image(systemName: "eye.slash").font(.system(size: 10))
                        Text(verbatim: "此任务的命令审批状态无法读取").font(.system(size: 11))
                    }
                    .foregroundStyle(Theme.faint)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(Theme.surfacePure)
    }

    private func factChip(label: String, value: String) -> some View {
        HStack(spacing: 6) {
            Text(verbatim: label)
                .font(.system(size: 11))
                .foregroundStyle(Theme.faint)
            Text(verbatim: value)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(Theme.secondary)
                .textSelection(.enabled)
        }
    }

    private func abbreviated(_ path: String) -> String {
        let home = NSHomeDirectory()
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}

// MARK: - Interactive Question & Answer Card

private struct QuestionAnswerCard: View {
    let row: TaskRow
    let question: PendingQuestion
    let deliveryMode: QuestionDeliveryMode
    let responder: QuestionResponder

    @State private var selectedByItem: [String: [String]] = [:]
    @State private var noteByItem: [String: String] = [:]
    @State private var textByItem: [String: String] = [:]
    @State private var validationError: String?

    private var isSubmitting: Bool { responder.submittingThreadID == row.threadId }
    private var feedback: QuestionReplyFeedback? { responder.feedback(for: row.threadId, questionId: question.id) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(alignment: .leading, spacing: 12) {
            // Card header
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Theme.amber.opacity(0.18))
                    Image(systemName: question.kind == .approval ? "hand.raised.fill" : "questionmark.bubble.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.amber)
                }
                .frame(width: 26, height: 26)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(verbatim: question.kind == .approval ? "等待权限确认" : "会话向你提问 · 待答复")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.amber)
                    Text(verbatim: deliveryMode.isDirect
                         ? "在此直接作答并发送到当前终端会话"
                         : "在此整理答复，一键复制并切回原客户端提交")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.tertiary)
                }

                Spacer(minLength: 8)

                HStack(spacing: 4) {
                    Image(systemName: deliveryMode.isDirect ? "bolt.fill" : "doc.on.clipboard")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text(verbatim: deliveryMode.badgeText)
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .foregroundStyle(deliveryMode.isDirect ? Theme.jade : Theme.run)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(Capsule().fill((deliveryMode.isDirect ? Theme.jadeDeep : Theme.runBg).opacity(0.85)))
                .overlay(Capsule().strokeBorder((deliveryMode.isDirect ? Theme.jade : Theme.run).opacity(0.35), lineWidth: 1))
            }

            if let cmd = question.commandPreview, !cmd.isEmpty {
                Text(verbatim: cmd)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Theme.ink)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.well))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.amber.opacity(0.28), lineWidth: 1))
                    .textSelection(.enabled)
            }

            if let context = question.context, !context.isEmpty {
                Text(verbatim: context)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }

            if question.kind == .approval {
                approvalControls
            } else {
                structuredItemsForm
            }

            if let error = validationError {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 11))
                    Text(verbatim: error)
                        .font(.system(size: 11.5, weight: .medium))
                }
                .foregroundStyle(Theme.coral)
            }

            if let fb = feedback {
                HStack(spacing: 8) {
                    Image(systemName: fb.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(fb.succeeded ? Theme.jade : Theme.coral)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: fb.message)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Theme.ink)
                        if !fb.summary.isEmpty {
                            Text(verbatim: "已答复：\(fb.summary)")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.tertiary)
                                .lineLimit(2)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill((fb.succeeded ? Theme.jadeDeep : Theme.coralDeep).opacity(0.75)))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder((fb.succeeded ? Theme.jade : Theme.coral).opacity(0.38), lineWidth: 1))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(Theme.amberDeep.opacity(0.36)))
        .overlay(shape.strokeBorder(Theme.amber.opacity(0.42), lineWidth: 1))
    }

    private var approvalControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button {
                    submitApproval(approved: true)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 11.5, weight: .semibold))
                        Text(verbatim: deliveryMode.isDirect ? "批准继续 (y)" : "复制批准并切回")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(Theme.jade)
                    .padding(.horizontal, 14)
                    .frame(height: 32)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.jadeDeep))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.jade.opacity(0.45), lineWidth: 1))
                }
                .buttonStyle(TactileButtonStyle())
                .disabled(isSubmitting)
                .pointingHand()

                Button {
                    submitApproval(approved: false)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 11.5, weight: .semibold))
                        Text(verbatim: deliveryMode.isDirect ? "拒绝 (n)" : "复制拒绝并切回")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(Theme.coral)
                    .padding(.horizontal, 14)
                    .frame(height: 32)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.coralDeep))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.coral.opacity(0.45), lineWidth: 1))
                }
                .buttonStyle(TactileButtonStyle())
                .disabled(isSubmitting)
                .pointingHand()

                if isSubmitting {
                    ProgressView().controlSize(.small).scaleEffect(0.75)
                }
            }

            // Optional custom instruction instead of plain y/n
            HStack(spacing: 8) {
                TextField("或输入自定义答复/说明…", text: bindingForText("approval"))
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.well))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.hairlineStrong, lineWidth: 1))
                    .onSubmit { submitCustomApprovalNote() }

                Button {
                    submitCustomApprovalNote()
                } label: {
                    Text(verbatim: "发送说明")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Theme.ink)
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.surfaceTray))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.hairlineStrong, lineWidth: 1))
                }
                .buttonStyle(TactileButtonStyle())
                .disabled(isSubmitting || (textByItem["approval"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .pointingHand()
            }
        }
    }

    private var structuredItemsForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(question.items) { qItem in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        if let header = qItem.header {
                            Text(verbatim: header)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(Theme.amber)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Theme.amber.opacity(0.15)))
                        }
                        if qItem.type == .multiSelect {
                            Text(verbatim: "可多选")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Theme.faint)
                        }
                    }

                    Text(verbatim: qItem.prompt)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)

                    if qItem.type == .text {
                        TextField("输入你的回答…", text: bindingForText(qItem.id), axis: .vertical)
                            .textFieldStyle(.plain)
                            .lineLimit(2...5)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.ink)
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.well))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.hairlineStrong, lineWidth: 1))
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(qItem.options.enumerated()), id: \.element.id) { idx, option in
                                optionRow(item: qItem, option: option, ordinal: idx + 1)
                            }
                            if qItem.allowOther {
                                optionRow(
                                    item: qItem,
                                    option: QuestionOption(id: "__other__", label: "自定义答案", description: "手动输入其他选项或补充说明"),
                                    ordinal: qItem.options.count + 1
                                )
                            }
                        }

                        if qItem.allowOther && (selectedByItem[qItem.id] ?? []).contains("__other__") {
                            TextField("填写自定义答案…", text: bindingForNote(qItem.id), axis: .vertical)
                                .textFieldStyle(.plain)
                                .lineLimit(2...4)
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.ink)
                                .padding(9)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.well))
                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.selectionBorder, lineWidth: 1))
                        }
                    }
                }
            }

            HStack(spacing: 10) {
                Button {
                    submitStructuredAnswers()
                } label: {
                    HStack(spacing: 6) {
                        if isSubmitting {
                            ProgressView().controlSize(.mini).scaleEffect(0.75)
                        } else {
                            Image(systemName: deliveryMode.isDirect ? "paperplane.fill" : "doc.on.clipboard.fill")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        Text(verbatim: deliveryMode.submitLabel)
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(Theme.ground)
                    .padding(.horizontal, 14)
                    .frame(height: 32)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.amber))
                }
                .buttonStyle(TactileButtonStyle())
                .disabled(isSubmitting)
                .pointingHand()

                Spacer(minLength: 0)
            }
        }
    }

    private func optionRow(item: QuestionItem, option: QuestionOption, ordinal: Int) -> some View {
        let selected = (selectedByItem[item.id] ?? []).contains(option.id)
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return Button {
            validationError = nil
            toggleOption(item: item, optionID: option.id)
        } label: {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: item.type == .multiSelect
                      ? (selected ? "checkmark.square.fill" : "square")
                      : (selected ? "largecircle.fill.circle" : "circle"))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(selected ? Theme.run : Theme.faint)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(verbatim: "\(ordinal).")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(selected ? Theme.selectionInk.opacity(0.8) : Theme.faint)
                        Text(verbatim: option.label)
                            .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? Theme.selectionInk : Theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let desc = option.description, !desc.isEmpty {
                        Text(verbatim: desc)
                            .font(.system(size: 11))
                            .foregroundStyle(selected ? Theme.secondary : Theme.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(shape.fill(selected ? Theme.surfaceSelected : Theme.surface))
            .overlay(shape.strokeBorder(selected ? Theme.selectionBorder : Theme.hairline, lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(TactileButtonStyle())
        .pointingHand()
    }

    private func toggleOption(item: QuestionItem, optionID: String) {
        var current = selectedByItem[item.id] ?? []
        if item.type == .multiSelect {
            if let idx = current.firstIndex(of: optionID) {
                current.remove(at: idx)
            } else {
                current.append(optionID)
            }
        } else {
            current = [optionID]
        }
        selectedByItem[item.id] = current
    }

    private func bindingForText(_ id: String) -> Binding<String> {
        Binding(
            get: { textByItem[id] ?? "" },
            set: { textByItem[id] = $0; validationError = nil }
        )
    }

    private func bindingForNote(_ id: String) -> Binding<String> {
        Binding(
            get: { noteByItem[id] ?? "" },
            set: { noteByItem[id] = $0; validationError = nil }
        )
    }

    private func submitApproval(approved: Bool) {
        validationError = nil
        let terminalText = approved ? "y" : "n"
        let summary = approved ? "批准继续" : "拒绝"
        responder.submit(
            row: row,
            questionId: question.id,
            terminalText: terminalText,
            clipboardText: summary,
            summary: summary,
            mode: deliveryMode
        )
    }

    private func submitCustomApprovalNote() {
        let note = (textByItem["approval"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !note.isEmpty else { return }
        validationError = nil
        responder.submit(
            row: row,
            questionId: question.id,
            terminalText: note,
            clipboardText: note,
            summary: note.shortened(to: 48),
            mode: deliveryMode
        )
    }

    private func submitStructuredAnswers() {
        var formattedParts: [String] = []
        var terminalParts: [String] = []

        for qItem in question.items {
            if qItem.type == .text {
                let value = (textByItem[qItem.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if value.isEmpty {
                    validationError = "请先回答「\(qItem.prompt.shortened(to: 28))」"
                    return
                }
                formattedParts.append(question.items.count > 1 ? "\(qItem.prompt)：\(value)" : value)
                terminalParts.append(value)
            } else {
                let picked = selectedByItem[qItem.id] ?? []
                if picked.isEmpty {
                    validationError = "请先为「\(qItem.prompt.shortened(to: 28))」选择一个选项"
                    return
                }
                var labels: [String] = []
                var singleOrdinal: Int?
                for id in picked {
                    if id == "__other__" {
                        let custom = (noteByItem[qItem.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        if custom.isEmpty {
                            validationError = "请填写自定义答案"
                            return
                        }
                        labels.append(custom)
                    } else if let idx = qItem.options.firstIndex(where: { $0.id == id }) {
                        labels.append(qItem.options[idx].label)
                        if picked.count == 1 { singleOrdinal = idx + 1 }
                    }
                }
                let joined = labels.joined(separator: "、")
                formattedParts.append(question.items.count > 1 ? "\(qItem.prompt)：\(joined)" : joined)
                if question.items.count == 1, qItem.type == .singleSelect, let ordinal = singleOrdinal {
                    // Single-choice TUI prompts (Claude AskUserQuestion / Codex TUI) accept option ordinal or label.
                    terminalParts.append("\(ordinal)")
                } else {
                    terminalParts.append(joined)
                }
            }
        }

        validationError = nil
        let clipboardText = formattedParts.joined(separator: "\n")
        let terminalText = terminalParts.joined(separator: "\n")
        responder.submit(
            row: row,
            questionId: question.id,
            terminalText: terminalText,
            clipboardText: clipboardText,
            summary: clipboardText.singleLineActivity.shortened(to: 60),
            mode: deliveryMode
        )
    }
}

// MARK: - Execution History Row (.execution-events li)

private struct ExecutionTimelineRow: View {
    let event: ExecutionEvent
    let isLast: Bool
    let expanded: Bool
    let clockFormatter: DateFormatter
    let toggle: () -> Void
    @State private var hovering = false

    private var tint: Color { event.isError ? Theme.coral : event.category.color }
    private var hasDetail: Bool { event.detail != nil || event.finishedAt != nil }

    private var durationLabel: String? {
        guard let end = event.finishedAt, end >= event.startedAt else { return nil }
        let secs = end - event.startedAt
        if secs < 0.1 { return nil }
        if secs < 10 { return String(format: "%.1fs", secs) }
        if secs < 60 { return "\(Int(secs.rounded()))s" }
        return "\(Int(secs / 60))m\(Int(secs) % 60)s"
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            // Vertical rail + category glyph column (mirrors .execution-events li::before)
            VStack(spacing: 0) {
                ZStack {
                    RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                        .fill(tint.opacity(0.14))
                    Image(systemName: event.isError ? "xmark.circle.fill" : event.category.symbol)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(tint)
                }
                .frame(width: 22, height: 22)
                .padding(.top, 5)

                if !isLast {
                    Rectangle()
                        .fill(Theme.hairlineStrong)
                        .frame(width: 1)
                        .frame(maxHeight: .infinity)
                        .padding(.top, 3)
                }
            }
            .frame(width: 22)

            VStack(alignment: .leading, spacing: 5) {
                Button {
                    if hasDetail { toggle() }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: event.title)
                            .font(.system(size: 12, design: (event.category == .command || event.category == .edit || event.category == .verify) ? .monospaced : .default))
                            .foregroundStyle(event.isError ? Theme.coral : (hovering ? Theme.ink : Theme.secondary))
                            .lineLimit(expanded ? nil : 2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)

                        Spacer(minLength: 6)

                        if let dur = durationLabel {
                            Text(verbatim: dur)
                                .font(.system(size: 10, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(Theme.faint)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Theme.surfaceSunken))
                        }

                        Text(verbatim: clockFormatter.string(from: Date(timeIntervalSince1970: event.startedAt)))
                            .font(.system(size: 10.5, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(Theme.faint)

                        if hasDetail {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(Theme.faint)
                                .rotationEffect(.degrees(expanded ? 90 : 0))
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(hovering && hasDetail ? Theme.surfaceHover : Color.clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
                .pointingHand()

                if expanded {
                    VStack(alignment: .leading, spacing: 5) {
                        if let detail = event.detail {
                            Text(verbatim: detail)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(Theme.secondary)
                                .lineSpacing(2.5)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if let finished = event.finishedAt {
                            Text(verbatim: "完成于 \(clockFormatter.string(from: Date(timeIntervalSince1970: finished)))")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Theme.faint)
                        }
                    }
                    .padding(9)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.well))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
                    .padding(.leading, 8)
                    .padding(.bottom, 6)
                }
            }
            .padding(.bottom, isLast ? 2 : 4)
        }
    }
}

// MARK: - Supporting Controls

/// Smooth 1-second open-arc activity ring.
private struct ExecutionSpinner: View {
    let tint: Color
    let live: Bool

    var body: some View {
        if live {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                let angle = (timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.0)) * 360
                ring.rotationEffect(.degrees(angle))
            }
            .frame(width: 14, height: 14)
        } else {
            ring.frame(width: 14, height: 14)
        }
    }

    private var ring: some View {
        ZStack {
            Circle()
                .stroke(tint.opacity(0.24), lineWidth: 2)
            Circle()
                .trim(from: 0, to: 0.28)
                .stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
    }
}

private struct ExecutionFollowObserver: ViewModifier {
    @Binding var following: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y }, action: { _, offset in
                if offset <= 16 {
                    if !following { following = true }
                } else if offset > 48 {
                    if following { following = false }
                }
            })
        } else {
            content
        }
    }
}

private struct ExecutionStepper: View {
    let index: Int
    let total: Int
    let previous: () -> Void
    let next: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            stepButton("chevron.up", help: "上一项任务（⇧Tab / ↑）", action: previous)
            Text(verbatim: "\(index) / \(total)")
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Theme.secondary)
                .padding(.horizontal, 5)
            stepButton("chevron.down", help: "下一项任务（Tab / ↓）", action: next)
        }
        .padding(.horizontal, 4)
        .frame(height: 26)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
    }

    private func stepButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(Theme.tertiary)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(TactileButtonStyle())
        .pointingHand()
        .help(help)
    }
}

private struct SessionMicroButton: View {
    let symbol: String
    let tint: Color
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(hovering ? Theme.ink : tint)
                .frame(width: 20, height: 20)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(hovering ? Theme.surfaceHover : Theme.surfaceTray.opacity(0.65)))
                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(TactileButtonStyle())
        .onHover { hovering = $0 }
        .pointingHand()
        .help(help)
    }
}

private struct CompactControlChip: View {
    let row: TaskRow
    let control: TaskControl
    let sent: Bool
    let pending: Bool
    let danger: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let tint: Color = sent ? Theme.jade : (danger ? Theme.coral : Theme.secondary)
        let shape = RoundedRectangle(cornerRadius: 6.5, style: .continuous)
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: sent ? "checkmark" : control.symbol)
                    .font(.system(size: 10, weight: .semibold))
                Text(verbatim: sent ? control.sentTitle : control.title(for: row))
                    .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(hovering && !sent ? (danger ? Theme.coral : Theme.ink) : tint)
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(shape.fill(danger && hovering ? Theme.coralDeep : (hovering ? Theme.surfaceHover : Theme.surface)))
            .overlay(shape.strokeBorder(danger ? Theme.coral.opacity(hovering ? 0.48 : 0.28) : Theme.hairline, lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(TactileButtonStyle())
        .disabled(pending || sent)
        .onHover { hovering = $0 }
        .pointingHand()
        .help(control.explanation(for: row))
    }
}
