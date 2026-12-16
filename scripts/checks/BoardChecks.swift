import AppKit
import Carbon.HIToolbox
import Foundation
import TaskPulseCore

// PanelInteraction restricts its event monitor to the application's panel class.
final class GlassPanel: NSPanel {}

@main enum Check {
    @MainActor static func main() async throws {
        func row(_ id: String, _ agent: AgentKind, child: Bool = false, parent: String? = nil, waiting: Bool = false) -> TaskRow {
            var row = TaskRow(threadId: id, turnId: id, title: id, hosting: .terminal, source: child ? "子代理" : "终端",
                              approvalReadable: true, lastEventAt: 10, cwd: "/work", activity: "进行中", waiting: waiting,
                              startedAt: 10, elapsedSeconds: 0)
            row.agent = agent
            row.isSubagent = child
            row.parentThreadID = parent
            return row
        }
        let viewport = PanelViewport(visibleFrame: CGRect(x: 1200, y: 0, width: 1512, height: 900))
        precondition(viewport.width == 1200 && PanelViewport(visibleFrame: CGRect(x: 0, y: 0, width: 800, height: 600)).width == 784)
        let visible = CGRect(x: 1200, y: -350, width: 800, height: 500)
        let narrow = PanelViewport(visibleFrame: visible, rowDepth: 30)
        let panelFrame = narrow.frame(in: visible, below: CGRect(x: 1195, y: 80, width: 20, height: 20))
        precondition(visible.insetBy(dx: 8, dy: 8).contains(panelFrame) && narrow.height == 484)
        precondition(PanelViewport(visibleFrame: visible, rowDepth: 0).height < narrow.height)
        let tallScreen = CGRect(x: 0, y: 0, width: 1512, height: 920)
        let compactFrame = PanelViewport(visibleFrame: tallScreen, rowDepth: 2).frame(in: tallScreen, below: nil)
        let busyFrame = PanelViewport(visibleFrame: tallScreen, rowDepth: 6).frame(in: tallScreen, below: nil)
        precondition(busyFrame.height == 820 && busyFrame.minY < compactFrame.minY && busyFrame.maxY == compactFrame.maxY)
        let largeScreen = CGRect(x: -200, y: 0, width: 2000, height: 1300)
        let initial = CGRect(x: 200, y: 500, width: 1000, height: 650)
        let enlarged = PanelViewport.resizedFrame(initial, by: CGSize(width: 360, height: -400), corner: .right, in: largeScreen)
        precondition(enlarged.width == 1360 && enlarged.height == 1050 && enlarged.maxY == initial.maxY)
        let shrunk = PanelViewport.resizedFrame(initial, by: CGSize(width: 900, height: 600), corner: .left, in: largeScreen)
        precondition(shrunk.width == 780 && shrunk.height == 420 && shrunk.maxX == initial.maxX && shrunk.maxY == initial.maxY)
        let restored = PanelViewport(visibleFrame: largeScreen, rowDepth: 0, preferredSize: enlarged.size)
        precondition(restored.width == enlarged.width && restored.height == enlarged.height)
        print("PASS 长列表窗口限制在当前屏幕内，空列表使用更紧凑的窗口")
        print("PASS 手动拉伸可超过自动宽高，左右角固定对边，缩小受最小宽高限制")
        let snapshot = Snapshot(tasks: [row("a", .codex), row("b", .codex), row("c", .claude), row("g", .agy)],
                                interrupted: [], sessionsReadable: true, daemon: "未使用", collectMs: 0)
        let columns = AgentColumn.all(in: snapshot, now: 20)
        let (codex, claude, agy) = (columns[0], columns[1], columns[2])
        precondition(agy.count == 1 && agy.rows.map(\.id) == ["g"])
        let ui = PanelInteraction()
        ui.reconcile([codex.rows, claude.rows, agy.rows])
        ui.move(vertical: 1); ui.move(vertical: 1)
        precondition(ui.selected == "b")
        ui.toggle("b"); ui.move(horizontal: 1); ui.move(horizontal: 1); ui.move(vertical: 1)
        precondition(ui.selected == "g" && ui.expanded == ui.selected)
        ui.reconcile([codex.rows, [], agy.rows]); ui.move(horizontal: -1)
        precondition(ui.selected == "a")
        ui.reconcile([[], [], []]); precondition(ui.selected == nil && ui.expanded == nil)
        print("PASS 固定窗口宽度、三列分组、三列仅呈现活动会话、跨列选择和展开")

        let space = PanelViewport(size: CGSize(width: 780, height: 420)).laneSpace
        let even = PanelViewport.laneWidths(available: space, populated: [true, true, true])
        precondition(space == 742 && Set(even).count == 1 && abs(even.reduce(0, +) - space) < 0.01)
        precondition(PanelViewport.laneWidths(available: space, populated: [false, false, false]) == even)
        let idleLane = PanelViewport.laneWidths(available: space, populated: [true, true, false])
        precondition(idleLane[2] == PanelViewport.idleLane && idleLane[0] == idleLane[1] && idleLane[0] > even[0])
        precondition(abs(idleLane.reduce(0, +) - space) < 0.01)
        let cramped = PanelViewport.laneWidths(available: 556, populated: [true, false, false])
        precondition(cramped == [PanelViewport.minimumLane, PanelViewport.minimumLane, PanelViewport.minimumLane])
        let short = PanelViewport(size: CGSize(width: PanelViewport.minimumWidth, height: PanelViewport.minimumHeight))
        precondition(short.compactHeight && short.metricColumns == 4 && !short.compactDetail && short.showsPulse)
        precondition(!PanelViewport().compactHeight && PanelViewport(size: CGSize(width: 600, height: 500)).metricColumns == 2)
        print("PASS 空列收窄、有任务的列分得余下宽度，过窄时三列等宽横向滚动，矮窗口压缩性能区")

        // Quick controls: menu in every column of the minimum and narrowest panels, inline on the default wide one.
        let inline = { (width: CGFloat) in width >= PanelViewport.inlineControlsRow }
        precondition(!inline(PanelViewport.minimumLane) && !inline(even[0]) && !inline(idleLane[0]))
        let wide = PanelViewport.laneWidths(available: PanelViewport().laneSpace, populated: [true, true, true])
        precondition(inline(wide[0]) && !inline(wide[0] - PanelViewport.childIndent - 10))
        // Header keeps the left edge; the trace is fixed at the right and shrinks on narrow panels.
        precondition(PanelViewport().pulseWidth == 420 && short.pulseWidth == 220)
        precondition(PanelViewport(size: CGSize(width: 620, height: 500)).pulseWidth == 180)
        let blank = Snapshot(tasks: [], interrupted: [], sessionsReadable: true, daemon: "未使用", collectMs: 0)
        precondition(PanelViewport.rowDepth(for: nil) == 1 && PanelViewport.rowDepth(for: blank) == 0)
        precondition(PanelViewport.rowDepth(for: snapshot) == 2)
        let emptyPanel = PanelViewport(visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 944),
                                       rowDepth: PanelViewport.rowDepth(for: blank))
        precondition(emptyPanel.width == 1200 && emptyPanel.height == PanelViewport.minimumHeight)
        print("PASS 窄列快捷操作收为菜单、宽列内联；标题区左对齐脉冲定宽；空态使用自动最小高度")

        var pointer = CGPoint(x: 5, y: 5)
        let keys = PanelInteraction()
        keys.pointer = { pointer }
        keys.reconcile([codex.rows, claude.rows, agy.rows])
        keys.move(vertical: 1)
        precondition(keys.selected == "a" && keys.keyboardSelection)
        // A row scrolled under the resting pointer reports hover; it must not take the selection.
        keys.hover("b", inside: true)
        keys.hover("a", inside: false)
        precondition(keys.selected == "a" && keys.keyboardSelection)
        pointer.x += 3
        keys.hover("b", inside: true)
        precondition(keys.selected == "b" && !keys.keyboardSelection)
        keys.hover("b", inside: false)
        precondition(keys.selected == nil)
        print("PASS 方向键选中不被静止指针抢走，指针移动后由指针接管")

        precondition(!keys.openConsole() && keys.consoleID == nil)
        keys.toggle("b")
        var stoppable = row("b", .codex)
        stoppable.controls = [.terminate]
        keys.reconcile([[stoppable]])
        keys.request(.terminate, on: stoppable)
        precondition(keys.confirming == "b")
        precondition(!keys.openConsole() && keys.consoleID == nil)
        keys.cancelTermination()
        precondition(keys.openConsole() && keys.consoleID == "b")
        keys.closeDetails()
        precondition(keys.consoleID == nil && keys.expanded == nil && keys.selected == "b")
        print("PASS T 只在详情中且没有结束确认时打开只读终端，返回列表后终端关闭")

        // 012: search focus (/ and ⌘F), text editing passthrough, and layered Esc unwinding.
        var editing = false
        var focusCount = 0
        var clearCount = 0
        let filterKeys = PanelInteraction()
        var forgotten = row("f", .claude)
        forgotten.orphanReasons = ["长时间无新记录"]
        var waiting = row("a", .codex, waiting: true)
        waiting.controls = [.terminate]
        filterKeys.reconcile([[waiting, row("b", .codex)], [forgotten], []])
        filterKeys.isEditingText = { editing }
        filterKeys.onFocusFilter = { focusCount += 1; editing = true }
        filterKeys.onClearFilter = {
            clearCount += 1
            editing = false
            filterKeys.filter.clear()
        }
        // '/' focuses search when on list and not editing text.
        precondition(filterKeys.handleKey(keyCode: kVK_ANSI_Slash, modifiers: []) && focusCount == 1 && editing)
        // While editing text, plain chars, '/', arrows, Return, Space, Tab are not intercepted.
        precondition(!filterKeys.handleKey(keyCode: kVK_ANSI_Slash, modifiers: []))
        precondition(!filterKeys.handleKey(keyCode: kVK_ANSI_W, modifiers: []))
        precondition(!filterKeys.handleKey(keyCode: kVK_ANSI_U, modifiers: []) && !filterKeys.showingQuotas)
        precondition(!filterKeys.handleKey(keyCode: kVK_ANSI_F, modifiers: []))
        precondition(!filterKeys.handleKey(keyCode: kVK_ANSI_1, modifiers: []))
        precondition(!filterKeys.handleKey(keyCode: kVK_DownArrow, modifiers: []))
        precondition(!filterKeys.handleKey(keyCode: kVK_RightArrow, modifiers: []))
        precondition(!filterKeys.handleKey(keyCode: kVK_Return, modifiers: []))
        precondition(!filterKeys.handleKey(keyCode: kVK_Space, modifiers: []))
        precondition(!filterKeys.handleKey(keyCode: kVK_Tab, modifiers: []))
        precondition(filterKeys.selected == nil && filterKeys.expanded == nil)
        // ⌘F still focuses search even while editing text.
        precondition(filterKeys.handleKey(keyCode: kVK_ANSI_F, modifiers: .command) && focusCount == 2)
        // Esc exits text editing first, then falls through to close the panel.
        precondition(filterKeys.handleKey(keyCode: kVK_Escape, modifiers: []) && clearCount == 1 && !editing)
        precondition(!filterKeys.handleKey(keyCode: kVK_Escape, modifiers: []))
        // Plain 'f' without editing jumps to forgotten task instead of focusing search.
        precondition(filterKeys.handleKey(keyCode: kVK_ANSI_F, modifiers: []) && filterKeys.selected == "f" && focusCount == 2)
        // ⌘F works from list when not editing text.
        precondition(filterKeys.handleKey(keyCode: kVK_ANSI_F, modifiers: .command) && focusCount == 3 && editing)
        editing = false
        // Active filter without text focus: Esc unwinds console -> confirming -> details -> filter -> close.
        filterKeys.filter.attentionOnly = true
        precondition(filterKeys.handleKey(keyCode: kVK_ANSI_U, modifiers: []) && filterKeys.showingQuotas)
        precondition(!filterKeys.handleKey(keyCode: kVK_ANSI_1, modifiers: []) && filterKeys.selected == "f")
        filterKeys.request(.terminate, on: waiting)
        precondition(filterKeys.confirming == nil && filterKeys.expanded == nil)
        precondition(filterKeys.handleKey(keyCode: kVK_Escape, modifiers: []) && !filterKeys.showingQuotas)
        precondition(filterKeys.hasActiveFilter && filterKeys.selected == "f")
        print("PASS 额度页 U 打开，Esc 返回保留筛选和选中状态，隐藏任务不可操作")
        filterKeys.toggle("a")
        filterKeys.request(.terminate, on: waiting)
        filterKeys.consoleID = "a"
        // In details/console, '/' and ⌘F do not trigger filter focus.
        precondition(!filterKeys.handleKey(keyCode: kVK_ANSI_Slash, modifiers: []) && focusCount == 3)
        precondition(!filterKeys.handleKey(keyCode: kVK_ANSI_F, modifiers: .command) && focusCount == 3)
        precondition(filterKeys.handleKey(keyCode: kVK_Escape, modifiers: []) && filterKeys.consoleID == nil && filterKeys.confirming == "a")
        precondition(filterKeys.handleKey(keyCode: kVK_Escape, modifiers: []) && filterKeys.confirming == nil && filterKeys.expanded == "a")
        precondition(!filterKeys.handleKey(keyCode: kVK_ANSI_F, modifiers: .command) && focusCount == 3)
        precondition(filterKeys.handleKey(keyCode: kVK_Escape, modifiers: []) && filterKeys.expanded == nil && filterKeys.hasActiveFilter)
        precondition(filterKeys.handleKey(keyCode: kVK_Escape, modifiers: []) && clearCount == 2 && !filterKeys.hasActiveFilter)
        precondition(!filterKeys.handleKey(keyCode: kVK_Escape, modifiers: []))
        filterKeys.filter.attentionOnly = true
        filterKeys.showingQuotas = true
        filterKeys.openNotification(nil, tasks: nil)
        precondition(!filterKeys.showingQuotas)
        filterKeys.filter.attentionOnly = true
        filterKeys.showingQuotas = true
        filterKeys.close()
        precondition(!filterKeys.hasActiveFilter && !filterKeys.showingQuotas)
        print("PASS 搜索框编辑时不拦截输入与方向键，/ 与 ⌘F 聚焦搜索，Esc 逐层清空筛选后再收起面板")

        checkTermination()
        checkDismissal()
        checkNotificationNavigation(snapshot, child: row("sub", .codex, child: true, parent: "a"))

        // The reset confirmation is local to this panel. No actual LAN service or
        // clipboard is involved in the checks.
        let pairing = PanelInteraction(selected: "a", expanded: "a")
        var task = row("a", .codex)
        task.controls = [.terminate, .interrupt, .reveal]
        pairing.reconcile([[task]])
        pairing.filter.query = "a"
        pairing.isEditingText = { false }
        pairing.perform = { _, _ in preconditionFailure("重置确认期间触发了任务操作") }
        var resets = 0
        func reset() { resets += 1 }
        pairing.request(.terminate, on: task)
        pairing.requestPairingReset(code: "123456")
        precondition(!pairing.confirmingPairingReset && pairing.confirming == "a")
        precondition(pairing.handleKey(keyCode: kVK_Escape, modifiers: []))
        precondition(pairing.openConsole())
        pairing.requestPairingReset(code: "123456")
        for key in [kVK_ANSI_Period, kVK_Delete, kVK_ANSI_O, kVK_Return, kVK_ANSI_KeypadEnter] {
            precondition(pairing.handleKey(keyCode: key, modifiers: .command))
        }
        precondition(pairing.handleKey(keyCode: kVK_Return, modifiers: []))
        for control in task.controls { pairing.request(control, on: task) }
        precondition(pairing.confirmingPairingReset && pairing.confirming == nil)
        precondition(pairing.handleKey(keyCode: kVK_Escape, modifiers: []))
        precondition(!pairing.confirmingPairingReset && pairing.consoleID == "a")
        precondition(pairing.expanded == "a" && pairing.filter.query == "a")
        pairing.confirmPairingReset(currentCode: "123456", reset: reset)
        precondition(resets == 0)
        print("PASS 配对重置和结束确认互斥，任务操作不穿透，Esc 取消重置保留终端、详情和筛选")

        for staleCode in [nil, "654321"] {
            pairing.requestPairingReset(code: "123456")
            pairing.confirmPairingReset(currentCode: staleCode, reset: reset)
            precondition(!pairing.confirmingPairingReset && resets == 0)
        }
        pairing.requestPairingReset(code: "123456")
        pairing.close()
        pairing.confirmPairingReset(currentCode: "123456", reset: reset)
        precondition(resets == 0)
        pairing.requestPairingReset(code: "123456")
        pairing.confirmPairingReset(currentCode: "123456", reset: reset)
        pairing.confirmPairingReset(currentCode: "123456", reset: reset)
        precondition(resets == 1 && !pairing.confirmingPairingReset)
        print("PASS 配对码变更、连接失效、面板收起均令旧确认失效，有效确认仅执行一次")

        let tree = Snapshot(tasks: [row("nested", .codex, child: true, parent: "child"),
            row("no-link", .codex, child: true), row("b", .codex), row("a", .codex),
            row("child", .codex, child: true, parent: "a", waiting: true),
            row("idle-child", .codex, child: true, parent: "idle"),
            row("cycle", .codex, child: true, parent: "cycle")],
            interrupted: [], sessionsReadable: true, daemon: "未使用", collectMs: 0)
        let grouped = AgentColumn.all(in: tree, now: 20)[0]
        let firstGroup = grouped.groups[0]
        precondition(firstGroup.parent?.id == "a" && firstGroup.children.map(\.id) == ["child", "nested"])
        precondition(firstGroup.waitingChildren == 1 && grouped.sections.first?.id == .waiting)
        precondition(grouped.groupsWithoutActiveParent.map(\.id) == [.parent("idle"), .unassigned(.codex)])
        precondition(grouped.rows.map(\.id) == ["a", "child", "nested", "b", "idle-child", "cycle", "no-link"])
        ui.reconcile([grouped.rows])
        ui.toggle("child")
        ui.toggleGroup(firstGroup)
        precondition(ui.selected == "a" && ui.expanded == nil)
        let collapsed = grouped.visibleTasks(collapsed: ui.collapsedGroups)
        precondition(collapsed.map(\.id) == ["a", "b", "idle-child", "cycle", "no-link"] && grouped.count == 7)
        ui.reconcile([collapsed])
        ui.move(vertical: 1)
        precondition(ui.selected == "b")
        ui.close()
        precondition(ui.selected == nil && ui.collapsedGroups.contains(firstGroup.id))
        ui.toggleGroup(firstGroup)
        precondition(grouped.visibleTasks(collapsed: ui.collapsedGroups) == grouped.rows)
        print("PASS 主代理下平铺子代理、缺失上级独立分组、收起后跳过隐藏行并保留计数")

        let foldable = grouped.groups.filter { !$0.children.isEmpty }
        ui.setGroups(foldable, collapsed: true)
        let original = ui.collapsedGroups
        precondition(original == [.parent("a"), .parent("idle"), .unassigned(.codex)])
        ui.filter.query = "子代理 /work"
        precondition(ui.collapsedGroups.isEmpty)
        ui.toggleGroup(firstGroup)
        ui.filter.query = "  /WORK   子代理 "
        precondition(ui.collapsedGroups == [firstGroup.id])
        ui.setGroups(foldable, collapsed: true)
        precondition(ui.collapsedGroups == original)
        ui.setGroups(foldable, collapsed: false)
        precondition(ui.collapsedGroups.isEmpty)
        ui.toggleGroup(firstGroup)
        ui.filter.attentionOnly = true
        precondition(ui.collapsedGroups.isEmpty)
        ui.toggleGroup(firstGroup)
        ui.filter.query = "nested"
        precondition(ui.collapsedGroups.isEmpty)
        ui.retainGroups([.parent("idle")])
        ui.close()
        precondition(!ui.hasActiveFilter && ui.collapsedGroups == [.parent("idle")])
        print("PASS 筛选中的单组和整列折叠仅在同一条件下生效，收起面板只保留仍存在的原始组")

        typealias CPU = SystemResourceSampler.CPU
        let first = CPU(busyTicks: [100, 50, 0], idle: 200)
        precondition(CPU(busyTicks: [120, 60, 0], idle: 270).utilization(since: first) == 30)
        precondition(first.utilization(since: first) == nil)
        typealias IO = SystemResourceSampler.IO
        let rates = SystemResourceSampler.diskRates([1: IO(read: 100, written: 100), 2: IO(read: 9999, written: 9999)],
                                                    previous: [1: IO(read: 80, written: 50)], seconds: 2)
        precondition(rates?.0 == 10 && rates?.1 == 25)
        precondition(SystemResourceSampler.diskRates([1: IO(read: 1, written: 1)], previous: [1: IO(read: 2, written: 2)], seconds: 2) == nil)
        let sampler = SystemResourceSampler()
        let start = await sampler.sample()
        precondition(start.cpu == nil && start.readRate == nil && start.writeRate == nil)
        // macOS may return the same cached cumulative CPU ticks across short intervals.
        var current = start
        for _ in 0..<5 where current.cpu == nil {
            try await Task.sleep(for: .seconds(1))
            current = await sampler.sample()
        }
        precondition(current.cpu.map { (0...100).contains($0) } == true)
        precondition((current.memoryUsed ?? 0) > 0 && (current.memoryUsed ?? 0) <= (current.memoryTotal ?? 0))
        if let gpu = current.gpu { precondition((0...100).contains(gpu)) }
        precondition((current.diskTotal ?? 0) > 0 && (current.diskAvailable ?? -1) >= 0)
        print("PASS 整机性能采样、CPU 间隔、设备增减与磁盘速率")
        print("本机 CPU \(current.cpu.map { String(format: "%.1f%%", $0) } ?? "—")，GPU \(current.gpu.map { String(format: "%.0f%%", $0) } ?? "—")，内存 \(current.memoryUsed ?? 0)/\(current.memoryTotal ?? 0)，压力 \(current.pressure ?? -1)，磁盘可用 \(current.diskAvailable ?? -1)，读写 B/s \(Int(current.readRate ?? -1))/\(Int(current.writeRate ?? -1))")
    }

    private static func checkNotificationNavigation(_ snapshot: Snapshot, child: TaskRow) {
        let tasks = snapshot.tasks + [child]
        let a = NotificationTarget(threadId: "a", agent: .codex)
        let b = NotificationTarget(threadId: "b", agent: .codex)
        let ui = PanelInteraction()
        ui.pointer = { .zero }
        ui.isEditingText = { false }
        ui.perform = { _, _ in preconditionFailure("定位不应触发任务操作") }
        ui.openNotification(a, tasks: nil)
        ui.openNotification(b, tasks: nil)
        ui.reconcile([], allTasks: [])
        ui.resolvePendingNotification(in: tasks)
        precondition(ui.expanded == "b" && ui.selected == "b" && ui.keyboardSelection)
        ui.toggle("a")
        ui.resolvePendingNotification(in: tasks)
        precondition(ui.expanded == "a")
        ui.openNotification(b, tasks: nil)
        ui.resolvePendingNotification(in: [])
        ui.resolvePendingNotification(in: tasks)
        precondition(ui.expanded == nil && ui.selected == nil)
        ui.openNotification(a, tasks: nil)
        ui.cancelNotificationFocus()
        ui.resolvePendingNotification(in: tasks)
        precondition(ui.expanded == nil)
        ui.openNotification(a, tasks: nil)
        ui.filter.query = "b"
        ui.resolvePendingNotification(in: tasks)
        precondition(ui.expanded == nil && ui.filter.query == "b")
        ui.openNotification(a, tasks: nil)
        ui.toggle("b")
        ui.resolvePendingNotification(in: tasks)
        precondition(ui.expanded == "b")
        print("PASS 通知只在首份快照处理最近点击，空快照、关闭与手动导航不会被后续刷新覆盖")

        let tree = Snapshot(tasks: tasks, interrupted: [], sessionsReadable: true, daemon: "未使用", collectMs: 0)
        let group = AgentColumn.all(in: tree, now: 20)[0].groups.first { $0.parent?.id == "a" }!
        ui.toggleGroup(group)
        ui.filter.query = "other"
        ui.filter.attentionOnly = true
        ui.requestPairingReset(code: "sample")
        ui.openNotification(b, tasks: tasks)
        precondition(!ui.hasActiveFilter && ui.collapsedGroups == [group.id] && !ui.confirmingPairingReset)
        precondition(ui.expanded == "b" && ui.openConsole())
        ui.openNotification(b, tasks: tasks)
        precondition(ui.consoleID == nil && ui.expanded == "b")
        ui.openNotification(NotificationTarget(threadId: child.id, agent: child.agent), tasks: tasks)
        precondition(ui.expanded == nil && ui.selected == nil)
        print("PASS 通知定位退出临时筛选、配对确认和终端，保留原分组折叠，不定位子任务")

        var other = tasks[0]
        other.agent = .claude
        for replacement in [[], [other], [tasks[0], other], [other, tasks[0]]] {
            ui.openNotification(a, tasks: replacement)
            precondition(ui.expanded == nil && ui.selected == nil)
            ui.openNotification(NotificationTarget(threadId: "a", agent: nil), tasks: tasks)
            precondition(ui.detailTask(in: tasks)?.agent == .codex && ui.openConsole())
            precondition(ui.detailTask(in: replacement) == nil)
            ui.reconcile([Array(replacement.prefix(1))], allTasks: replacement)
            precondition(ui.expanded == nil && ui.consoleID == nil && ui.selected == nil && !ui.keyboardSelection)
        }
        var original = tasks[0]
        original.controls = [.terminate]
        ui.reconcile([[original]])
        ui.request(.terminate, on: original)
        precondition(ui.confirming == "a")
        ui.openNotification(a, tasks: [original])
        precondition(ui.confirming == nil && ui.expanded == "a")
        ui.openNotification(nil, tasks: tasks)
        precondition(ui.selected == nil && ui.expanded == nil)
        print("PASS 同任务通知撤销结束确认，来源变化或同号歧义在绘制前回总览")
    }

    /// Only in-memory callbacks. No process lookup or command execution.
    private static func checkTermination() {
        func sample(turn: String = "one", pid: Int32 = 701, birth: TimeInterval = 2,
                    start: TimeInterval = 3, last: TimeInterval = 3, title: String = "任务", hosting: Hosting = .exec) -> TaskRow {
            var task = TaskRow(threadId: "target", turnId: turn, title: title, hosting: hosting, source: "测试",
                               approvalReadable: true, lastEventAt: last, cwd: "/sample", activity: title,
                               waiting: false, startedAt: start, elapsedSeconds: 0)
            task.pid = pid
            task.hostStartedAt = birth
            task.controls = TaskManagement.controls(task)
            return task
        }
        let original = sample()
        var other = original
        other.agent = .claude
        var unavailable = original
        unavailable.controls = []
        var child = original
        child.isSubagent = true
        let ui = PanelInteraction()
        ui.isEditingText = { false }
        var sent: [TaskRow] = []
        ui.perform = { command, task in
            precondition(command == .terminate)
            sent.append(task)
        }
        for changed in [[], [other], [original, other], [sample(turn: "two")], [sample(start: 4)],
                        [sample(pid: 702)], [sample(birth: 2.000001)], [sample(hosting: .daemon)], [unavailable], [child]] {
            ui.reconcile([[original]])
            ui.request(.terminate, on: original)
            precondition(ui.confirming == original.id)
            ui.reconcile([changed])
            precondition(ui.confirming == nil)
            ui.confirmTerminate(original)
            _ = ui.handleKey(keyCode: kVK_Return, modifiers: .command)
            precondition(sent.isEmpty)
        }
        ui.reconcile([[original]], allTasks: [original, other])
        ui.request(.terminate, on: original)
        precondition(ui.confirming == nil)
        ui.reconcile([[original]])
        ui.request(.terminate, on: sample(turn: "stale"))
        precondition(ui.confirming == nil)
        ui.request(.terminate, on: original)
        ui.confirmTerminate(other)
        precondition(sent.isEmpty && ui.confirming == nil)
        print("PASS 目标变化、失去资格、同 ID 歧义和过期按钮均不能沿用结束确认")

        let updated = sample(last: 5, title: "新标题")
        for keyboard in [false, true] {
            ui.reconcile([[original]])
            ui.selected = original.id
            precondition(ui.handleKey(keyCode: kVK_Delete, modifiers: .command))
            ui.reconcile([[updated]])
            precondition(!ui.openConsole() && ui.consoleID == nil)
            precondition(ui.handleKey(keyCode: kVK_ANSI_Period, modifiers: .command))
            ui.request(.interrupt, on: updated)
            precondition(ui.handleKey(keyCode: kVK_Return, modifiers: []))
            precondition(ui.confirming == original.id && sent.isEmpty)
            if keyboard {
                precondition(ui.handleKey(keyCode: kVK_Return, modifiers: .command))
            } else {
                ui.confirmTerminate(original)
            }
            ui.confirmTerminate(updated)
            precondition(sent == [updated] && ui.confirming == nil)
            sent.removeAll()
        }
        let daemon = sample(hosting: .daemon)
        precondition(TaskControl.terminate.title(for: daemon) == "结束本轮")
        precondition(TaskControl.terminate.title(for: original) == "结束进程")
        print("PASS 等待确认时禁止其他控制和终端，标题更新后按钮和键盘均仅提交一次最新行")
    }

    private static func checkDismissal() {
        func child(last: TimeInterval) -> TaskRow {
            var task = TaskRow(threadId: "child", turnId: "agent", title: "子任务", hosting: .terminal,
                               source: "测试", approvalReadable: true, lastEventAt: last, cwd: "/sample",
                               activity: "测试", waiting: false, startedAt: 100, elapsedSeconds: 3900)
            task.agent = .claude
            task.isSubagent = true
            task.parentThreadID = "parent"
            task.orphanReasons = TaskManagement.orphanReasons(task, facts: nil, now: 4000)
            task.controls = TaskManagement.controls(task)
            return task
        }
        let old = child(last: 199), newer = child(last: 399), active = child(last: 3900)
        precondition(old.controls == [.dismiss] && newer.controls == [.dismiss] && active.controls.isEmpty)
        let ui = PanelInteraction()
        var sent: [TaskRow] = []
        ui.perform = { control, row in
            precondition(control == .dismiss)
            sent.append(row)
        }
        ui.reconcile([[old]])
        ui.request(.dismiss, on: old)
        ui.reconcile([[newer]])
        ui.request(.dismiss, on: old)
        precondition(sent == [old])
        ui.request(.dismiss, on: newer)
        ui.reconcile([[active]])
        ui.request(.dismiss, on: newer)
        precondition(sent == [old, newer])
        print("PASS 移除只对用户看到的静默记录生效，不会移除已有新活动的子任务")
    }
}
