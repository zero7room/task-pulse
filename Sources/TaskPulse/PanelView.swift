import AppKit
import SwiftUI
import TaskPulseCore

// The panel is one continuous surface under one light. Tasks are rows on that surface,
// not stacked cards; only a task that needs the user is lifted with a key line.
// Theme and clock: UI/Theme.swift · rows and controls: UI/TaskRowView.swift ·
// pulse trace: UI/PulseStrip.swift · selection and keys: UI/PanelInteraction.swift ·
// sizes and column widths: UI/AgentColumn.swift (PanelViewport).

struct PanelView: View {
    let snapshot: Snapshot?
    var viewport = PanelViewport()
    let pulses: [TimeInterval]
    /// False for static preview rendering: no animation, fixed clock.
    let live: Bool
    let previewNow: TimeInterval?
    /// Sample "interrupted" entries for preview rendering (the Core type cannot be built here).
    var previewInterrupted: [InterruptedItem] = []

    @State private var ui: PanelInteraction
    private let quotas: QuotaMonitor
    private let pollsQuotas: Bool
    @AppStorage("quotaOnline") private var quotaOnline = false
    private struct QuotaRequest: Equatable {
        let online: Bool
        let revision: Int
    }
    @State private var dismissedResultID: UUID?
    @FocusState private var searchFocused: Bool
    @Environment(\.panelActions) private var actions
    @Environment(TaskActions.self) private var taskActions: TaskActions?

    init(snapshot: Snapshot?, pulses: [TimeInterval] = [], live: Bool = true, previewNow: TimeInterval? = nil,
         interaction: PanelInteraction? = nil, viewport: PanelViewport = PanelViewport(), quotas: QuotaMonitor? = nil) {
        self.viewport = viewport
        self.snapshot = snapshot
        self.pulses = pulses
        self.live = live
        self.previewNow = previewNow
        self.quotas = quotas ?? QuotaMonitor()
        self.pollsQuotas = live && quotas != nil && PanelPreview.liveDemo == nil
        _ui = State(initialValue: interaction ?? PanelInteraction())
    }

    private var filter: PanelFilter { ui.filter }
    private var tasks: [TaskRow] { snapshot?.tasks ?? [] }
    /// The header number uses the menu bar's count: reopened turns are listed but not counted.
    private var counted: [TaskRow] { snapshot?.countedTasks ?? [] }
    private var waitingCount: Int { tasks.filter(\.waiting).count }
    private var orphanCount: Int { tasks.filter { !$0.waiting && !$0.orphanReasons.isEmpty }.count }
    private var mood: PanelMood { waitingCount > 0 ? .waiting : (tasks.isEmpty ? .idle : .running) }
    /// The trace shows records from running work; it turns amber only when everything waits.
    private var pulseColor: Color {
        tasks.isEmpty ? Theme.slate : (waitingCount == tasks.count ? Theme.amber : Theme.jade)
    }
    /// Short, fast transitions for the user's own navigation; collection never drives them.
    private var navigation: Animation? { live ? .easeOut(duration: 0.14) : nil }

    private var activeToast: ActionResult? {
        guard let result = taskActions?.lastResult, result.id != dismissedResultID else { return nil }
        return result
    }

    private func clearFilter() {
        ui.filter.clear()
        searchFocused = false
        NSApp.keyWindow?.makeFirstResponder(nil)
    }

    /// A hidden duplicate still invalidates a control on a visible row.
    private struct PanelRows: Equatable {
        let all: [TaskRow]
        let visible: [[TaskRow]]
    }

    var body: some View {
        // Live: each moving part subscribes to its own clock (Ticking); static parts never redraw.
        let filteredTasks = filter.apply(to: tasks)
        let displaySnapshot = snapshot.map { snap in
            filter.isActive
                ? Snapshot(tasks: filteredTasks, interrupted: snap.interrupted, sessionsReadable: snap.sessionsReadable,
                           daemon: snap.daemon, collectMs: snap.collectMs, claudeReadable: snap.claudeReadable,
                           agyReadable: snap.agyReadable)
                : snap
        }
        let now = previewNow ?? Date().timeIntervalSince1970
        let columns = AgentColumn.all(in: displaySnapshot, now: now)
        let visibleTasks = columns.map { $0.visibleTasks(collapsed: ui.collapsedGroups) }
        content(columns: columns, filteredCount: filteredTasks.count, visibleTasks: visibleTasks)
            .environment(\.panelNow, live ? 0 : (previewNow ?? Date().timeIntervalSince1970))
            .environment(\.panelLive, live)
            .task(id: QuotaRequest(online: quotaOnline, revision: quotas.revision)) {
                guard pollsQuotas else { return }
                await quotas.poll(online: quotaOnline)
            }
            .onAppear {
                guard live else { return }
                ui.perform = actions.perform
                ui.onFocusFilter = { searchFocused = true }
                ui.onClearFilter = { clearFilter() }
                ui.startKeys()
            }
            .onDisappear {
                searchFocused = false
                ui.close()
            }
            .onChange(of: ui.expanded) { _, newValue in if newValue != nil { searchFocused = false } }
            .onChange(of: ui.showingQuotas) { _, open in if open { searchFocused = false } }
            .onChange(of: tasks, initial: true) { _, _ in
                guard live else { return }
                if pollsQuotas { quotas.activeRollouts = tasks.filter { $0.agent == .codex }.compactMap(\.transcriptURL) }
                // A group is gone only when it disappears from the full snapshot.
                let all = filter.isActive ? AgentColumn.all(in: snapshot, now: now) : columns
                ui.retainGroups(Set(all.flatMap { $0.groups.map(\.id) }))
            }
            .onChange(of: PanelRows(all: tasks, visible: visibleTasks), initial: true) { _, rows in
                ui.reconcile(rows.visible, allTasks: rows.all)
            }
            .onChange(of: taskActions?.lastResult?.id) { _, newID in
                guard live, let newID, let result = taskActions?.lastResult else { return }
                dismissedResultID = nil
                if result.succeeded {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                        if taskActions?.lastResult?.id == newID {
                            withAnimation(.easeOut(duration: 0.18)) { dismissedResultID = newID }
                        }
                    }
                }
            }
    }

    private func content(columns: [AgentColumn], filteredCount: Int, visibleTasks: [[TaskRow]]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let snapshot {
                let focused = ui.detailTask(in: tasks)
                VStack(spacing: 0) {
                    // Header from the left edge (same 20-point inset as the metrics below),
                    // trace pinned right at a fixed width; the headline truncates, never the trace.
                    HStack(alignment: .center, spacing: 24) {
                        header(snapshot)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if viewport.showsPulse {
                            PulseStrip(pulses: pulses, color: pulseColor, active: !tasks.isEmpty)
                                .frame(width: viewport.pulseWidth).padding(.trailing, 20)
                                .padding(.top, viewport.compactHeight ? 4 : 8)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // Kept mounted under details so its sampler does not restart at "采样中"
                    // every time the user comes back to the list.
                    ResourceStrip(live: live, columns: viewport.metricColumns, compact: viewport.compactHeight)
                        .frame(height: focused == nil ? nil : 0, alignment: .top)
                        .clipped()
                        .opacity(focused == nil ? 1 : 0)
                        .accessibilityHidden(focused != nil)
                    if focused == nil && !ui.showingQuotas {
                        QuotaStrip(monitor: quotas, width: viewport.width) { ui.showingQuotas = true }
                    }
                    if focused == nil && (!tasks.isEmpty || filter.isActive) {
                        filterBar(matched: filteredCount, total: tasks.count)
                    }
                    Hairline()
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(height: ui.showingQuotas ? 0 : nil)
                .clipped()
                .allowsHitTesting(!ui.showingQuotas)
                .disabled(ui.showingQuotas || ui.confirmingPairingReset || ui.confirming != nil)
                .accessibilityHidden(ui.showingQuotas)
                ZStack {
                    board(snapshot, columns: columns, filteredCount: filteredCount)
                        .opacity(focused == nil && !ui.showingQuotas ? 1 : 0)
                        .allowsHitTesting(focused == nil && !ui.showingQuotas)
                        .accessibilityHidden(focused != nil || ui.showingQuotas)
                        .disabled(ui.showingQuotas)
                    if ui.showingQuotas {
                        QuotaDashboard(monitor: quotas, online: pollsQuotas ? $quotaOnline : .constant(false),
                                       width: viewport.width) { ui.showingQuotas = false }
                    } else if let row = focused {
                        let hostCount = row.pid.map { pid in tasks.filter { $0.pid == pid }.count } ?? 0
                        if ui.consoleID == row.id {
                            SessionConsoleView(row: row, exclusiveHost: hostCount == 1) { ui.consoleID = nil }
                                .id(row.id)
                                .transition(.opacity)
                        } else {
                            let ordered = visibleTasks.flatMap { $0 }
                            let pos = ordered.firstIndex(where: { $0.id == row.id }).map { (index: $0 + 1, total: ordered.count) }
                            TaskDetailView(item: PanelRow(row, now: previewNow ?? Date().timeIntervalSince1970),
                                           sharedHost: max(0, hostCount - 1), compact: viewport.compactDetail,
                                           position: pos, ui: ui)
                                .id(row.id)
                                .transition(.opacity)
                        }
                    }
                }
                .disabled(ui.confirmingPairingReset)
                .animation(navigation, value: focused?.id)
                .animation(navigation, value: ui.consoleID)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                if let toast = activeToast {
                    ActionToast(result: toast) {
                        withAnimation(.easeOut(duration: 0.16)) { dismissedResultID = toast.id }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
                if !ui.showingQuotas {
                    footer(snapshot, visibleTasks: visibleTasks).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                EmptyState(kind: .loading).frame(maxHeight: .infinity)
            }
        }
        .frame(width: viewport.width, height: viewport.height, alignment: .topLeading)
        .clipped()
        .background(alignment: .top) { AmbientLight(mood: mood) }
        .overlay { rim }
        .foregroundStyle(Theme.ink)
        .environment(\.colorScheme, .dark)
    }

    /// Crisp hairline border for dark glass surfaces.
    private var rim: some View {
        RoundedRectangle(cornerRadius: Theme.windowRadius, style: .continuous)
            .strokeBorder(LinearGradient(stops: [.init(color: Theme.hairlineStrong, location: 0),
                                                 .init(color: Theme.hairline, location: 0.35),
                                                 .init(color: Theme.hairline.opacity(0.8), location: 1)],
                                         startPoint: .top, endPoint: .bottom), lineWidth: 1)
            .allowsHitTesting(false)
    }

    // MARK: Header

    private func header(_ snapshot: Snapshot) -> some View {
        let agents = Set(counted.map(\.agent))
        let compact = viewport.compactHeight
        let headline: String = {
            if !snapshot.sessionsReadable && counted.isEmpty { return "读不到会话记录" }
            if snapshot.count == nil && counted.isEmpty { return "部分会话状态不可读" }
            if counted.isEmpty { return "没有进行中的任务" }
            return agents.count == 1 ? "项 \(agents.first!.displayName) 任务进行中" : "项任务进行中"
        }()
        return VStack(alignment: .leading, spacing: 2) {
            if !compact {
                Text(verbatim: "TASKPULSE")
                    .font(.system(size: 9.5, weight: .semibold))
                    .tracking(1.8)
                    .foregroundStyle(Theme.tertiary)
            }
            HStack(alignment: .center, spacing: 12) {
                Text(verbatim: snapshot.count.map(String.init) ?? (counted.isEmpty ? "?" : "\(counted.count)?"))
                    .font(.system(size: compact ? 38 : 46, weight: .light, design: .rounded))
                    .monospacedDigit()
                    .fixedSize()
                    .contentTransition(.numericText())
                    .animation(live ? .snappy(duration: 0.35) : nil, value: counted.count)
                    .foregroundStyle(LinearGradient(colors: [Theme.ink, Theme.ink.opacity(0.64)], startPoint: .top, endPoint: .bottom))
                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: headline).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    if waitingCount > 0 || orphanCount > 0 {
                        HStack(spacing: 8) {
                            if waitingCount > 0 {
                                HeaderFlag(symbol: "hand.raised.fill", text: "\(waitingCount) 项等你确认",
                                           tint: Theme.amber, help: "点击定位到等你确认的任务（W）") {
                                    ui.focusNext(where: \.waiting, openIfAlreadySelected: true)
                                }
                            }
                            if orphanCount > 0 {
                                HeaderFlag(symbol: "moon.zzz.fill", text: "\(orphanCount) 项可能被遗忘",
                                           tint: Theme.mist, help: "点击定位到可能被遗忘的任务（F）") {
                                    ui.focusNext(where: { !$0.waiting && !$0.orphanReasons.isEmpty },
                                                 openIfAlreadySelected: true)
                                }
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
        .padding(.top, compact ? 10 : 14)
        .padding(.bottom, compact ? 4 : 2)
        .accessibilityElement(children: .contain)
    }

    // MARK: Filter

    private func filterBar(matched: Int, total: Int) -> some View {
        let attentionCount = waitingCount + orphanCount
        let attentionTint = waitingCount > 0 ? Theme.amber : Theme.mist
        let fieldShape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        let segmentShape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(searchFocused ? Theme.ink : Theme.tertiary)
                    .accessibilityHidden(true)
                TextField("搜索任务、目录或活动（/）", text: $ui.filter.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.ink)
                    .focused($searchFocused)
                    .accessibilityLabel(Text(verbatim: "搜索任务、目录或活动"))
                if !filter.query.isEmpty {
                    Button { ui.filter.query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.tertiary)
                            .frame(width: 18, height: 18)
                            .contentShape(Circle())
                    }
                    .buttonStyle(TactileButtonStyle())
                    .pointingHand()
                    .help("清空搜索词")
                    .accessibilityLabel(Text(verbatim: "清空搜索词"))
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 26)
            .frame(maxWidth: .infinity)
            .background(fieldShape.fill(Theme.well))
            .overlay(fieldShape.strokeBorder(searchFocused ? Theme.focusRing : Theme.hairlineStrong, lineWidth: 1))

            HStack(spacing: 2) {
                FilterModeButton(title: "全部", active: !filter.attentionOnly,
                                 accessibility: "显示全部任务") {
                    ui.filter.attentionOnly = false
                }
                FilterModeButton(title: "需关注", active: filter.attentionOnly,
                                 badge: attentionCount, badgeTint: attentionTint,
                                 accessibility: attentionCount > 0 ? "仅看需关注任务，共 \(attentionCount) 项" : "仅看需关注任务") {
                    ui.filter.attentionOnly = true
                }
            }
            .padding(2)
            .frame(height: 26)
            .background(segmentShape.fill(Theme.surface))
            .overlay(segmentShape.strokeBorder(Theme.hairline, lineWidth: 1))

            if filter.isActive {
                Text(verbatim: "\(matched) / \(total)")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Theme.secondary)
                    .fixedSize()
                    .accessibilityLabel(Text(verbatim: "筛选结果 \(matched) 项，共 \(total) 项"))
                if matched > 0 {
                    Button(action: clearFilter) {
                        Text(verbatim: "清除")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.secondary)
                            .padding(.horizontal, 7)
                            .frame(height: 24)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.wash))
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
                    }
                    .buttonStyle(TactileButtonStyle())
                    .pointingHand()
                    .help("清除当前筛选（Esc）")
                    .accessibilityLabel(Text(verbatim: "清除筛选"))
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, viewport.compactHeight ? 6 : 8)
    }

    // MARK: Tasks

    private func board(_ snapshot: Snapshot, columns: [AgentColumn], filteredCount: Int) -> some View {
        let noMatch = filter.isActive && filteredCount == 0
        let lost: [[InterruptedItem]] = filter.isActive
            ? columns.map { _ in [] }
            : columns.map { column in
                let recorded: [InterruptedItem] = snapshot.interrupted.filter { $0.agent == column.agent }
                    .map { InterruptedItem(id: $0.id, title: $0.title, reason: $0.reason, at: $0.interruptedAt) }
                return column.agent == .codex ? recorded + previewInterrupted : recorded
            }
        let populated: [Bool] = columns.indices.map { !columns[$0].groups.isEmpty || !lost[$0].isEmpty }
        // Nothing anywhere: one note for the whole board instead of three "暂无任务".
        // A column whose own records are unreadable still says so in place.
        let quiet = !noMatch && !populated.contains(true) && snapshot.claudeReadable && snapshot.agyReadable
        let widths = PanelViewport.laneWidths(available: viewport.laneSpace, populated: populated)
        let scrolls = widths.reduce(0, +) > viewport.laneSpace + 0.5
        let lanes = HStack(alignment: .top, spacing: PanelViewport.laneGap) {
            ForEach(columns.indices, id: \.self) { index in
                lane(columns[index], width: widths[index], lost: lost[index], snapshot: snapshot, notesEmpty: !quiet && !noMatch)
                    .frame(width: widths[index], alignment: .topLeading)
                    .overlay(alignment: .trailing) {
                        if index < columns.count - 1 && !quiet && !noMatch {
                            Rectangle().fill(Theme.hairline).frame(width: 1)
                                .padding(.vertical, 6)
                                .offset(x: PanelViewport.laneGap / 2 + 0.5)
                                .allowsHitTesting(false)
                        }
                    }
                    .id(columns[index].agent)
            }
        }
        .padding(.horizontal, PanelViewport.lanePadding).padding(.vertical, 6)
        return Group {
            if scrolls {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) { lanes }
                        .onChange(of: ui.expanded == nil ? ui.selected : nil, initial: true) { _, id in
                            if ui.keyboardSelection, let id, let column = columns.first(where: { $0.rows.contains { $0.id == id } }) {
                                proxy.scrollTo(column.agent, anchor: .center)
                            }
                        }
                }
            } else { lanes }
        }
        .overlay {
            if noMatch {
                NoMatchState(query: filter.trimmedQuery, attentionOnly: filter.attentionOnly, clear: clearFilter)
                    .padding(.top, 36)
            } else if quiet {
                EmptyState(kind: snapshot.sessionsReadable ? .quiet : .unreadable)
                    .padding(.top, 36)
            }
        }
    }

    private func lane(_ column: AgentColumn, width: CGFloat, lost: [InterruptedItem], snapshot: Snapshot,
                      notesEmpty: Bool) -> some View {
        let readable = column.agent == .codex ? snapshot.sessionsReadable
            : (column.agent == .claude ? snapshot.claudeReadable : snapshot.agyReadable)
        return VStack(alignment: .leading, spacing: 6) {
            laneHeader(column)
            Hairline().padding(.horizontal, 9)
            let rows = VStack(alignment: .leading, spacing: 6) {
                ForEach(column.sections) { section in
                    if let title = section.title { groupTitle(title, group: section.id) }
                    ForEach(section.groups) { group in
                        taskGroup(group, width: width)
                    }
                }
                ForEach(column.groupsWithoutActiveParent) { group in
                    taskGroup(group, width: width)
                }
                if !lost.isEmpty { interrupted(lost) }
                if column.groups.isEmpty && lost.isEmpty && notesEmpty {
                    emptyLane(readable: readable)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            ScrollViewReader { proxy in
                ScrollView { rows.padding(.bottom, 10) }
                    .scrollBounceBehavior(.basedOnSize)
                    // The board stays mounted behind details. Wait for its normal height
                    // before revealing the keyboard selection, including a notification target.
                    .onChange(of: ui.expanded == nil ? ui.selected : nil, initial: true) { _, id in
                        if ui.keyboardSelection, let id, column.rows.contains(where: { $0.id == id }) {
                            withAnimation(navigation) { proxy.scrollTo(id) }
                        }
                    }
            }
        }
    }

    private func laneHeader(_ column: AgentColumn) -> some View {
        let name = column.agent == .claude ? "Claude Code" : column.agent.displayName
        let waiting = column.waitingCount
        let collapsible = column.groups.filter { !$0.children.isEmpty }
        let allCollapsed = !collapsible.isEmpty && collapsible.allSatisfy { ui.collapsedGroups.contains($0.id) }
        return HStack(spacing: 7) {
            HStack(spacing: 7) {
                AgentEmblem(agent: column.agent, size: 18)
                Text(verbatim: name)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(column.count > 0 ? Theme.ink : Theme.secondary)
                    .lineLimit(1)
                // The count turns amber when something in this column waits; the section title
                // below says how many, so the header does not repeat it in words.
                Text(verbatim: "\(column.count)").font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(waiting > 0 ? Theme.amber : (column.count > 0 ? Theme.ink : Theme.tertiary))
                    .padding(.horizontal, 6.5).padding(.vertical, 2)
                    .background(Capsule().fill(waiting > 0 ? Theme.amber.opacity(0.16) : Theme.washStrong))
                    .overlay(Capsule().strokeBorder(waiting > 0 ? Theme.amber.opacity(0.32) : .clear, lineWidth: 1))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: name))
            .accessibilityValue(Text(verbatim: waiting > 0 ? "进行中 \(column.count) 项，\(waiting) 项等你确认" : "进行中 \(column.count) 项"))
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if !collapsible.isEmpty {
                LaneFoldButton(columnName: name, collapsed: allCollapsed) {
                    withAnimation(live ? .easeOut(duration: 0.16) : nil) {
                        ui.setGroups(collapsible, collapsed: !allCollapsed)
                    }
                }
            }
        }
        .padding(.horizontal, 10).frame(height: 30)
    }

    private func emptyLane(readable: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: readable ? "tray" : "eye.slash").font(.system(size: 10.5, weight: .medium))
            Text(verbatim: readable ? (filter.isActive ? "无匹配任务" : "暂无任务") : "会话记录不可读")
        }
        .font(.system(size: 11.5))
        .foregroundStyle(readable ? Theme.tertiary : Theme.amber.opacity(0.9))
        .frame(maxWidth: .infinity, minHeight: 42)
        .background(RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous)
            .strokeBorder(readable ? Theme.hairline : Theme.amber.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
        .padding(.horizontal, Theme.rowInset).padding(.top, 6)
        .accessibilityElement(children: .combine)
    }

    private func groupTitle(_ text: String, group: PanelGroup) -> some View {
        let tint: Color = group == .running ? Theme.tertiary : group.color.opacity(0.88)
        return HStack(spacing: 5) {
            Circle()
                .fill(group == .running ? Theme.jade.opacity(0.6) : group.color)
                .frame(width: 5, height: 5)
            SectionLabel(text: text, tint: tint)
        }
        .padding(.leading, 12).padding(.top, 4)
        .accessibilityAddTraits(.isHeader)
    }

    private func taskGroup(_ group: AgentTaskGroup, width: CGFloat) -> some View {
        let collapsed = ui.collapsedGroups.contains(group.id)
        return VStack(alignment: .leading, spacing: 4) {
            if let parent = group.parent { taskRow(parent, width: width) }
            if !group.children.isEmpty {
                GroupToggle(group: group, collapsed: collapsed) {
                    withAnimation(live ? .easeOut(duration: 0.16) : nil) { ui.toggleGroup(group) }
                }
                .padding(.leading, group.parent == nil ? 10 : 18).padding(.trailing, 10)
                if !collapsed {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(group.children.enumerated()), id: \.element.id) { index, child in
                            let isLast = index == group.children.count - 1
                            taskRow(child, width: width - PanelViewport.childIndent)
                                .padding(.leading, 16)
                                .background(alignment: .topLeading) {
                                    TreeBranch(isLast: isLast)
                                        .frame(width: 16)
                                        .allowsHitTesting(false)
                                }
                        }
                    }
                    .padding(.leading, 25)
                    .transition(.opacity)
                }
            }
        }
    }

    private func taskRow(_ item: PanelRow, width: CGFloat) -> some View {
        let row = item.task
        return TaskRowView(item: item, selected: ui.selected == row.id,
                           sent: ui.sent?.row == row.id ? ui.sent?.control : nil, ui: ui,
                           compactControls: width < PanelViewport.inlineControlsRow)
            .id(row.id)
    }

    // MARK: Interrupted

    private func interrupted(_ rows: [InterruptedItem]) -> some View {
        let now = previewNow ?? Date().timeIntervalSince1970
        let shape = RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous)
        return VStack(alignment: .leading, spacing: 7) {
            SectionLabel(text: "异常中断").padding(.leading, 4)
            ForEach(rows) { row in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "bolt.slash")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.tertiary)
                        .frame(width: 30, height: 28)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Theme.hairlineStrong, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: row.title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.secondary)
                            .lineLimit(2)
                        Text(verbatim: "\(row.reason) · \(ago(now - row.at))")
                            .font(.system(size: 11)).foregroundStyle(Theme.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(shape.fill(Theme.surface.opacity(0.65)))
                .overlay(shape.strokeBorder(Theme.hairline, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                .accessibilityElement(children: .combine)
            }
            Text(verbatim: "不计入数量，10 分钟后移出")
                .font(.system(size: 10.5)).foregroundStyle(Theme.faint)
                .padding(.leading, 4)
        }
        .padding(.horizontal, 8)
        .padding(.top, 10)
    }

    private func ago(_ seconds: TimeInterval) -> String {
        seconds < 60 ? "刚刚" : "\(durationText(minutes: Int(seconds / 60)))前"
    }

    // MARK: Footer

    private func footer(_ snapshot: Snapshot, visibleTasks: [[TaskRow]]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Hairline()
            let notes = VStack(alignment: .leading, spacing: 4) {
                ForEach(snapshot.approvalNotes, id: \.self) { note in
                    Label(note, systemImage: "eye.slash").font(.system(size: 10.5)).foregroundStyle(Theme.tertiary)
                }
                PairingFooter(ui: ui)
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top) {
                    notes
                    Spacer(minLength: 15)
                    NotificationFooter().frame(width: 240, alignment: .trailing)
                }
                VStack(alignment: .leading, spacing: 5) { notes; NotificationFooter() }
            }
            .padding(.horizontal, 20)
            .padding(.top, 9)
            HStack(alignment: .center, spacing: 10) {
                // Hints follow the current layer: list → details → terminal.
                if ui.confirmingPairingReset {
                    KeyHint(keys: "esc", text: "取消重置")
                } else if ui.consoleID != nil {
                    KeyHint(keys: "esc", text: "返回详情")
                } else if ui.confirming != nil {
                    KeyHint(keys: "⌘↩", text: "确认结束")
                    KeyHint(keys: "esc", text: "取消确认")
                } else if ui.expanded != nil {
                    KeyHint(keys: "←↑↓→", text: "切换任务")
                    KeyHint(keys: "T", text: "只读终端")
                    KeyHint(keys: "esc", text: "返回列表")
                } else {
                    if visibleTasks.contains(where: { !$0.isEmpty }) {
                        KeyHint(keys: "←↑↓→", text: "选择")
                        KeyHint(keys: "↩", text: "详情")
                        KeyHint(keys: "/", text: "搜索")
                        if visibleTasks.contains(where: { $0.contains(where: \.waiting) }) {
                            KeyHint(keys: "W", text: "等你确认")
                        }
                    }
                    KeyHint(keys: "esc", text: filter.isActive ? "清除筛选" : "收起")
                }
                Spacer(minLength: 4)
                KeyHint(keys: "⌃⌥⌘T", text: "")
                    .help("随时打开或收起 TaskPulse")
                    .accessibilityLabel(Text(verbatim: "快捷键 Control Option Command T 打开或收起"))
                QuitButton()
            }
            // Clears the resize grips in both lower corners.
            .padding(.horizontal, 28)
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

/// Properly terminated L/T elbow connector for subagent rows (never dangles below the last child).
private struct TreeBranch: View {
    let isLast: Bool

    var body: some View {
        GeometryReader { geo in
            let midY: CGFloat = 20
            let radius: CGFloat = 5
            Path { path in
                // Vertical stem from top to elbow (or full height if another sibling follows).
                path.move(to: CGPoint(x: 0.5, y: -4))
                if isLast {
                    path.addLine(to: CGPoint(x: 0.5, y: midY - radius))
                    path.addQuadCurve(to: CGPoint(x: 0.5 + radius, y: midY),
                                      control: CGPoint(x: 0.5, y: midY))
                    path.addLine(to: CGPoint(x: geo.size.width - 2, y: midY))
                } else {
                    path.addLine(to: CGPoint(x: 0.5, y: geo.size.height + 4))
                    path.move(to: CGPoint(x: 0.5, y: midY - radius))
                    path.addQuadCurve(to: CGPoint(x: 0.5 + radius, y: midY),
                                      control: CGPoint(x: 0.5, y: midY))
                    path.addLine(to: CGPoint(x: geo.size.width - 2, y: midY))
                }
            }
            .stroke(Theme.hairlineStrong, style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round))
        }
    }
}

/// Compact disclosure chip for subagent groups.
private struct GroupToggle: View {
    let group: AgentTaskGroup
    let collapsed: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let orphanGroup = group.parent == nil
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        Button(action: action) {
            HStack(alignment: .center, spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold)).frame(width: 10)
                    .rotationEffect(.degrees(collapsed ? 0 : 90))
                if orphanGroup {
                    Text(verbatim: group.title).font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                }
                Text(verbatim: "\(group.children.count) 个子代理")
                    .font(.system(size: 11, weight: .medium)).lineLimit(1).fixedSize()
                if collapsed, group.waitingChildren > 0 {
                    HStack(spacing: 3) {
                        Image(systemName: "hand.raised.fill").font(.system(size: 8.5, weight: .bold))
                        Text(verbatim: "\(group.waitingChildren) 项等你确认").font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(Theme.amber)
                    .padding(.horizontal, 6).padding(.vertical, 1.5)
                    .background(Capsule().fill(Theme.amber.opacity(0.14)))
                }
                if orphanGroup { Spacer(minLength: 0) }
            }
            .foregroundStyle(hovering ? Theme.ink : Theme.secondary)
            .padding(.horizontal, 8)
            .frame(minHeight: 24)
            .background(shape.fill(hovering ? Theme.washStrong : (orphanGroup ? Theme.surface : Color.white.opacity(0.035))))
            .overlay(shape.strokeBorder(hovering ? Theme.surfaceBorderHover : Theme.hairline, lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(TactileButtonStyle())
        .onHover { hovering = $0 }
        .pointingHand()
        .help(collapsed ? "展开子代理" : "收起子代理")
        .accessibilityLabel(Text(verbatim: "\(group.title)，\(group.children.count) 个子代理"))
        .accessibilityValue(Text(verbatim: collapsed && group.waitingChildren > 0
            ? "已收起，\(group.waitingChildren) 项等你确认" : (collapsed ? "已收起" : "已展开")))
    }
}

private struct LaneFoldButton: View {
    let columnName: String
    let collapsed: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: collapsed ? "rectangle.expand.vertical" : "rectangle.compress.vertical")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(hovering ? Theme.ink : Theme.tertiary)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering ? Theme.washStrong : .clear))
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(TactileButtonStyle())
        .onHover { hovering = $0 }
        .pointingHand()
        .help(collapsed ? "展开本列全部子代理" : "收起本列全部子代理")
        .accessibilityLabel(Text(verbatim: collapsed ? "展开 \(columnName) 全部子代理" : "收起 \(columnName) 全部子代理"))
    }
}

/// Dismissible feedback bar for task controls (004).
private struct ActionToast: View {
    let result: ActionResult
    let dismiss: () -> Void
    @State private var hoverClose = false

    var body: some View {
        let tint = result.succeeded ? Theme.jade : Theme.coral
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        HStack(spacing: 8) {
            Image(systemName: result.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
            Text(verbatim: result.message)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Theme.ink.opacity(0.92))
                .lineLimit(2)
            Spacer(minLength: 6)
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(hoverClose ? Theme.ink : Theme.tertiary)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(hoverClose ? Theme.washStrong : .clear))
            }
            .buttonStyle(TactileButtonStyle())
            .onHover { hoverClose = $0 }
            .pointingHand()
            .help("关闭提示")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(shape.fill(tint.opacity(0.11)))
        .overlay(shape.strokeBorder(tint.opacity(0.30), lineWidth: 1))
    }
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
            LinearGradient(colors: [Color.white.opacity(0.055), .clear], startPoint: .top, endPoint: .bottom)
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
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4.5) {
                Image(systemName: symbol).font(.system(size: 9.5, weight: .bold))
                Text(verbatim: text).font(.system(size: 11, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(tint.opacity(hovering ? 0.20 : 0.12)))
            .overlay(Capsule().strokeBorder(tint.opacity(hovering ? 0.44 : 0.24), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(TactileButtonStyle())
        .onHover { hovering = $0 }
        .pointingHand()
        .help(help)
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
                .foregroundStyle(hovering ? Theme.coral : Theme.tertiary)
                .background(Circle().fill(hovering ? Theme.coral.opacity(0.14) : Color.white.opacity(0.06)))
                .overlay(Circle().strokeBorder(hovering ? Theme.coral.opacity(0.36) : Theme.hairline))
                .contentShape(Circle())
        }
        .buttonStyle(TactileButtonStyle())
        .onHover { hovering = $0 }
        .pointingHand()
        .help("退出 TaskPulse（⌘Q）")
        .keyboardShortcut("q")
        .accessibilityLabel(Text(verbatim: "退出 TaskPulse"))
    }
}

/// Quiet, unreadable and loading share one composition: resting rings where rows would be.
private struct EmptyState: View {
    enum Kind { case quiet, unreadable, loading }
    let kind: Kind

    // The header already says nothing is running; this note only says where tasks will appear.
    private var title: String {
        switch kind {
        case .quiet: return "三列都在等待新任务"
        case .unreadable: return "需要读取权限"
        case .loading: return "正在读取会话记录"
        }
    }
    private var subtitle: String? {
        switch kind {
        case .quiet: return "在 Codex、Claude Code 或 Antigravity 中开始任务后，会出现在对应列"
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

private struct FilterModeButton: View {
    let title: String
    let active: Bool
    var badge: Int = 0
    var badgeTint: Color = Theme.amber
    let accessibility: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Button(action: action) {
            HStack(spacing: 5) {
                Text(verbatim: title)
                    .font(.system(size: 11, weight: active ? .semibold : .medium))
                    .lineLimit(1)
                    .fixedSize()
                if badge > 0 {
                    Text(verbatim: "\(badge)")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(active ? badgeTint : badgeTint.opacity(0.85))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(badgeTint.opacity(active ? 0.22 : 0.14)))
                }
            }
            .foregroundStyle(active ? Theme.ink : (hovering ? Theme.ink.opacity(0.88) : Theme.secondary))
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(shape.fill(active ? Theme.washStrong : (hovering ? Theme.wash : .clear)))
            .overlay(shape.strokeBorder(active ? Theme.surfaceBorderHover : .clear, lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(TactileButtonStyle())
        .onHover { hovering = $0 }
        .pointingHand()
        .accessibilityLabel(Text(verbatim: accessibility))
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

private struct NoMatchState: View {
    let query: String
    let attentionOnly: Bool
    let clear: () -> Void
    @State private var hovering = false

    private var subtitle: String {
        if attentionOnly && !query.isEmpty {
            return "当前没有同时匹配「\(query)」且需要关注的任务"
        }
        if attentionOnly {
            return "目前没有等你确认或可能被遗忘的任务"
        }
        return "没有包含「\(query)」的任务，试试缩短关键词或清除筛选"
    }

    var body: some View {
        let shape = Capsule()
        VStack(spacing: 8) {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(Theme.tertiary)
                .accessibilityHidden(true)
            Text(verbatim: "没有匹配的任务")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.secondary)
            Text(verbatim: subtitle)
                .font(.system(size: 11))
                .foregroundStyle(Theme.tertiary)
                .multilineTextAlignment(.center)
            Button(action: clear) {
                HStack(spacing: 5) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .bold))
                    Text(verbatim: "清除筛选")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .foregroundStyle(hovering ? Theme.ink : Theme.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(shape.fill(hovering ? Theme.washStrong : Theme.wash))
                .overlay(shape.strokeBorder(hovering ? Theme.surfaceBorderHover : Theme.hairlineStrong, lineWidth: 1))
                .contentShape(shape)
            }
            .buttonStyle(TactileButtonStyle())
            .onHover { hovering = $0 }
            .pointingHand()
            .help("清除当前搜索与筛选（Esc）")
            .accessibilityLabel(Text(verbatim: "清除筛选"))
            .padding(.top, 2)
        }
        .frame(maxWidth: 360)
        .padding(.horizontal, 28)
        .padding(.top, 8)
        .padding(.bottom, 14)
    }
}
