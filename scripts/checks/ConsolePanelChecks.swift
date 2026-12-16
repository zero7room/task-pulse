import AppKit
import SwiftUI
import Darwin
import TaskPulseCore
@testable import TaskPulse

@main enum Probe {
    @MainActor static func main() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("taskpulse-read-scope-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try checkTaskCount(in: dir)
        try checkDismissal(in: dir.appendingPathComponent("dismissal"))
        try checkConsoleRecovery(in: dir)

        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        checkDiskLabels()
        checkActivityRows()
        guard let display = NSScreen.main else { print("SKIP 原生窗口测试需要图形会话"); return }
        let viewport = PanelViewport(visibleFrame: display.visibleFrame)
        let first = dir.appendingPathComponent("one.jsonl"), second = dir.appendingPathComponent("two.jsonl")
        let other = dir.appendingPathComponent("three.jsonl")
        let data = Data("{\"type\":\"event_msg\",\"payload\":{\"type\":\"user_message\",\"message\":\"fixture\"}}\n".utf8)
        for url in [first, second, other] { try data.write(to: url) }
        let examples = PanelPreview.sampleRows(now: Date().timeIntervalSince1970)
        var a = examples.waiting, b = examples.testing, c = examples.image
        a.transcriptURL = first; b.transcriptURL = second; c.transcriptURL = other
        b.isSubagent = true; b.controls = []; b.pid = nil
        c.isSubagent = true; c.agent = .agy; c.controls = []; c.pid = nil
        let snap = Snapshot(tasks: [a,b,c], interrupted: [], sessionsReadable: true, daemon: "未使用", collectMs: 0)
        let columns = AgentColumn.all(in: snap, now: Date().timeIntervalSince1970)
        precondition(columns.map { $0.rows.map(\.id) } == [[a.id], [b.id], [c.id]])
        let ui = PanelInteraction()
        let quotaHome = dir.appendingPathComponent("isolated-quota")
        try FileManager.default.createDirectory(at: quotaHome, withIntermediateDirectories: true)
        let quotas = QuotaMonitor(paths: AgentPaths([
            "TASKPULSE_CODEX_HOME": quotaHome.path, "TASKPULSE_CLAUDE_CONTEXT_DIR": quotaHome.path,
            "TASKPULSE_CODEXBAR_CACHE": quotaHome.appendingPathComponent("usage.json").path
        ]))
        func quotaFile(_ percent: Int) throws {
            let file = quotaHome.appendingPathComponent(".quota.json")
            let payload = #"{"observedAt":\#(Date().timeIntervalSince1970),"rate_limits":{"five_hour":{"used_percentage":\#(percent)}}}"#
            try Data(payload.utf8).write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        }
        func used() -> Double? {
            quotas.readings(at: Date().timeIntervalSince1970)["claude"]?.windows.first?.used
        }
        try quotaFile(17)
        final class Toggle: ObservableObject {
            @Published var visible = true
            @Published var snapshot: Snapshot
            init(_ snapshot: Snapshot) { self.snapshot = snapshot }
        }
        struct Root: View {
            @ObservedObject var toggle: Toggle
            let ui: PanelInteraction; let viewport: PanelViewport
            let quotas: QuotaMonitor
            var body: some View {
                if toggle.visible { PanelView(snapshot: toggle.snapshot, interaction: ui, viewport: viewport, quotas: quotas) }
                else { Color.clear.frame(width: viewport.width, height: 1) }
            }
        }
        let toggle = Toggle(snap)
        let win = GlassPanel(content: Root(toggle: toggle, ui: ui, viewport: viewport, quotas: quotas))
        win.alphaValue = 0
        win.setFrame(viewport.frame(in: display.visibleFrame, below: nil), display: true)
        win.orderBack(nil)
        let frame = win.frame
        func subscribed() -> Set<String> {
            var paths = Set<String>()
            for fd: Int32 in 0..<256 {
                var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
                if fcntl(fd,F_GETPATH,&path) == 0 {
                    let u = URL(fileURLWithPath: String(cString: path))
                    if u.deletingLastPathComponent().lastPathComponent == dir.lastPathComponent { paths.insert(u.lastPathComponent) }
                }
            }
            return paths
        }
        func verify(_ expected: Set<String>, _ label: String) {
            let end = Date().addingTimeInterval(0.7)
            while Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
            let got = subscribed()
            precondition(win.frame == frame)
            if let content = win.contentView {
                precondition(content.subviews.filter { !($0 is PanelResizeGrip) }.allSatisfy { $0.frame == content.bounds })
            }
            precondition(got == expected, "\(label): \(got) != \(expected)")
            print("PASS \(label): \(got.count) 份会话记录打开")
        }
        verify([], "面板显示三个任务")
        precondition(used() == 17 && quotas.errors.isEmpty)
        ui.showingQuotas = true
        verify([], "查看本机额度不订阅任务终端")
        try quotaFile(31)
        quotas.refresh()
        verify([], "手动刷新额度不改变窗口尺寸")
        precondition(used() == 31 && quotas.errors.isEmpty)
        ui.showingQuotas = false
        ui.toggle(a.id); verify([], "只展开详情")
        ui.consoleID = a.id; verify(["one.jsonl"], "打开第一个只读终端")
        let writer = try FileHandle(forWritingTo: first); try writer.seekToEnd(); try writer.write(contentsOf: data); try writer.close()
        verify(["one.jsonl"], "追加数据只监听当前文件")
        ui.toggle(b.id); verify([], "切换详情停止前一个订阅")
        ui.consoleID = b.id; verify(["two.jsonl"], "从 Claude 列直接打开子任务终端")
        ui.consoleID = nil; verify([], "返回详情")
        ui.toggle(c.id); ui.consoleID = c.id; verify(["three.jsonl"], "从 AGI CLI 列直接打开子任务终端")
        toggle.visible = false; verify([], "收起面板")
        try quotaFile(48)
        quotas.refresh()
        verify([], "收起后不会因刷新标记重启额度读取")
        precondition(used() == 31 && !quotas.refreshing)
        win.orderOut(nil)
        print("PASS 详情、切换和终端使用相同窗口尺寸，内容与窗口边界对齐")

        // Drive the mounted panel, including reconciliation when a group vanishes
        // from the snapshot while none of its rows match the current query.
        func expect(_ condition: @autoclosure () -> Bool) {
            let deadline = Date().addingTimeInterval(2)
            while !condition() && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
            precondition(condition())
        }
        let parent = examples.client
        var child = examples.waiting
        child.isSubagent = true
        child.parentThreadID = parent.id
        let tree = Snapshot(tasks: [parent, child, b], interrupted: [], sessionsReadable: true, daemon: "未使用", collectMs: 0)
        let group = AgentColumn.all(in: tree, now: Date().timeIntervalSince1970)[0].groups[0]
        ui.toggleGroup(group)
        toggle.snapshot = tree
        toggle.visible = true
        win.orderBack(nil)
        expect(ui.position(of: parent.id)?.total == 2)
        expect(used() == 48)
        print("PASS 面板打开读取额度，手动刷新生效，收起暂停，重开读取新样本")
        ui.filter.query = child.title
        expect(ui.position(of: child.id)?.index == 2)
        ui.focusNext(where: \.waiting)
        precondition(ui.selected == child.id && ui.position(of: child.id)?.total == 2)
        ui.onClearFilter?()
        expect(ui.selected == nil && ui.position(of: child.id) == nil)
        ui.filter.attentionOnly = true
        expect(ui.position(of: child.id) != nil)
        ui.toggleGroup(group)
        expect(ui.position(of: child.id) == nil)
        ui.filter.query = "no-match-987"
        expect(ui.position(of: parent.id) == nil)
        ui.onClearFilter?()
        expect(ui.position(of: parent.id) != nil && ui.collapsedGroups.contains(group.id))
        ui.filter.query = b.title
        expect(ui.position(of: b.id)?.total == 1)
        toggle.snapshot = Snapshot(tasks: [], interrupted: [], sessionsReadable: true, daemon: "未使用", collectMs: 0)
        expect(ui.position(of: b.id) == nil)
        toggle.snapshot = tree
        ui.onClearFilter?()
        expect(ui.position(of: child.id) != nil)
        toggle.visible = false
        win.orderOut(nil)
        print("PASS 搜索与需关注可定位折叠子任务，清空恢复原状态，真实离开的分组不残留")

        let resizePanel = GlassPanel(content: Color.clear)
        resizePanel.alphaValue = 0
        let screen = display.visibleFrame
        let minimum = CGSize(width: PanelViewport.minimumWidth, height: PanelViewport.minimumHeight)
        let initial = PanelViewport(visibleFrame: screen, preferredSize: minimum).frame(in: screen, below: nil)
        resizePanel.setFrame(initial, display: true)
        resizePanel.orderBack(nil)
        let grips = resizePanel.contentView?.subviews.compactMap { $0 as? PanelResizeGrip }
        let leftGrip = grips?.first
        let expected = PanelViewport.resizedFrame(initial, by: CGSize(width: -55, height: -90), corner: .left, in: screen)
        let start = CGPoint(x: 10, y: 10)
        func event(_ type: NSEvent.EventType, at point: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                               windowNumber: resizePanel.windowNumber, context: nil, eventNumber: 1,
                               clickCount: 1, pressure: 1)!
        }
        var sizes: [CGSize] = []
        resizePanel.onManualResize = { size, finished in if finished { sizes.append(size) } }
        leftGrip?.mouseDown(with: event(.leftMouseDown, at: start))
        leftGrip?.mouseDragged(with: event(.leftMouseDragged, at: CGPoint(x: -45, y: -80)))
        leftGrip?.mouseUp(with: event(.leftMouseUp, at: start))
        precondition(grips?.count == 2 && resizePanel.frame == expected)
        if initial != expected { precondition(sizes == [expected.size]) }
        resizePanel.orderOut(nil)
        print("PASS 原生面板拖动左下角并在释放时提交新宽高")
    }

    @MainActor private static func checkDiskLabels() {
        let strip = ResourceStrip(live: false, columns: 4)
        for (bytes, label) in [(0.0, "0.0 GB"), (1, "<1 MB"), (999_999, "<1 MB"), (1e6, "1 MB"),
                               (24e6, "24 MB"), (999_999_999, "999 MB"), (1e9, "1.0 GB"), (1e12, "1.0 TB")] {
            precondition(strip.storage(bytes) == label)
        }
        let low = SystemResources(readRate: 256, writeRate: 0)
        let mixed = SystemResources(readRate: 999.9, writeRate: 1e3)
        let normal = SystemResources(readRate: 2_340_000, writeRate: 860_000)
        precondition(strip.diskActivity(low) == "读 <1 KB/s · 写 0 KB/s")
        precondition(strip.diskActivity(mixed) == "读 <1 KB/s · 写 1 KB/s")
        precondition(strip.diskActivity(normal) == "读 2.3 MB/s · 写 860 KB/s")
        print("PASS 磁盘小额可用空间和低速读写与真实零值分开显示")
    }

    @MainActor private static func checkActivityRows() {
        let now: TimeInterval = 1_770_000_000
        func item(_ text: String, agent: AgentKind = .codex, waiting: Bool = false, hosting: Hosting = .daemon,
                  child: Bool = false, minutes: Int = 0) -> PanelRow {
            var task = TaskRow(threadId: "activity", turnId: "t", title: "导出", hosting: hosting, source: "终端",
                               approvalReadable: true, lastEventAt: now - Double(minutes * 60), cwd: "/demo",
                               activity: text, waiting: waiting, startedAt: now - 460_000, elapsedSeconds: 460_000)
            task.agent = agent
            task.isSubagent = child
            var management = TaskManagement()
            return PanelRow(management.annotate([task], facts: [:], now: now)[0], now: now)
        }

        for reason in ["回答提问", "工具权限", "沙箱请求", "运行 git status"] {
            let label = "等你确认：\(reason)"
            let line = ActivityLine(item(label, agent: .claude, waiting: true, hosting: .terminal))
            precondition(line.verb == label && line.detail == nil && !line.monospaced)
        }
        for text in ["等你确认", "等你确认：运行 ", "等你确认：运行时长", "等你确认：未知：值"] {
            let line = ActivityLine(item(text, waiting: true))
            precondition(line.verb == text && line.detail == nil && !line.monospaced)
        }
        let command = "echo 示例：值 · 2 分钟无新记录"
        let pending = item("等你确认：运行 " + command, waiting: true)
        let run = ActivityLine(pending)
        precondition(run.verb == "请求运行" && run.detail == command && run.monospaced)
        precondition(pending.statusActivity == pending.task.activity && pending.summaryQuiet == nil)
        let freshCommand = item("正在执行：" + command)
        precondition(ActivityLine(freshCommand).detail == command && freshCommand.statusActivity == freshCommand.task.activity)
        precondition(item(command, agent: .agy).activity == command)
        precondition(item("等你确认", agent: .claude, waiting: true, hosting: .exec).waitingHint == "回应后继续")
        let tool = ActivityLine(item("正在使用工具：命名空间：read_file", agent: .claude))
        precondition(tool.verb == "使用工具" && tool.detail == "命名空间：read_file")
        precondition(ActivityLine(item("正在使用工具： ", agent: .claude)).detail == nil)
        print("PASS 等待原因与运行命令分开，保留工具名、冒号和命令本身的静默字样")

        let stale = item("正在执行：ls · 1 小时 23 分钟无新记录", minutes: 83)
        precondition(stale.quiet != nil && stale.summaryQuiet == nil && stale.statusActivity == "正在执行：ls")
        let child = item("状态未知", agent: .claude, child: true, minutes: 83)
        precondition(child.summaryQuiet == nil && child.forgottenHint == "1 小时 23 分钟没有新记录")
        var several = stale.task
        several.orphanReasons.insert("启动方已退出", at: 0)
        let multiple = PanelRow(several, now: now)
        precondition(multiple.forgottenHint == "启动方已退出，另有 1 条" && multiple.summaryQuiet == stale.quiet)
        precondition(multiple.statusActivity == stale.statusActivity)
        print("PASS 列表与详情只合并已展示的静默时长，保留其他原因和数量")

        guard NSScreen.main != nil else { return }
        func height(_ row: PanelRow, width: CGFloat, selected: Bool = false, keyboard: Bool = false) -> CGFloat {
            let ui = PanelInteraction(selected: selected ? row.id : nil, keyboard: keyboard)
            let view = TaskRowView(item: row, selected: selected, sent: nil, ui: ui,
                                   compactControls: width < PanelViewport.inlineControlsRow)
                .environment(\.panelLive, false).environment(\.panelNow, now)
            let size = NSHostingController(rootView: view).sizeThatFits(in: CGSize(width: width, height: 500))
            precondition(size.width <= width + 1)
            return size.height
        }
        let small = PanelViewport(size: CGSize(width: PanelViewport.minimumWidth, height: PanelViewport.minimumHeight))
        let narrow = small.laneSpace / 3 - PanelViewport.childIndent
        let file = "正在修改文件：docs.md"
        let fresh = height(item(file, child: true), width: narrow)
        for minutes in [2, 83, 7611] {
            let sub = item(file, child: true, minutes: minutes)
            precondition(height(sub, width: narrow) > fresh)
        }
        let test = item("正在运行测试：swift test", minutes: 22)
        for width in [small.laneSpace / 3, PanelViewport.inlineControlsRow, PanelViewport().laneSpace / 3, 600] {
            let resting = height(test, width: width)
            precondition(height(test, width: width, selected: true) == resting)
            precondition(height(test, width: width, selected: true, keyboard: true) == resting)
        }
        print("PASS 窄列子任务静默时长换行且不越界，菜单和行内操作在悬停与键盘选中时不改变行高")
    }

    @MainActor private static func checkConsoleRecovery(in dir: URL) throws {
        let url = dir.appendingPathComponent("follow.jsonl")
        let data = Data("{\"type\":\"GENERIC\",\"content\":\"history\"}\n".utf8)
        try data.write(to: url)
        var status = ConsoleStatus.readingLog
        var history = [ConsoleLine]()
        var interruptions = 0
        let subscription = Task {
            await SessionConsoleView.followLog(url, agent: .agy) { lines, state in
                if let lines { history = lines }
                if state == .reconnecting { interruptions += 1 }
                status = state
            }
        }
        defer { subscription.cancel() }
        func expect(_ condition: @autoclosure () -> Bool) {
            let deadline = Date().addingTimeInterval(4)
            while !condition() && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
            precondition(condition())
        }
        expect(status.live && history.last?.text == "history")
        let next = Data("{\"type\":\"GENERIC\",\"content\":\"next\"}\n".utf8)
        try next.write(to: url, options: .atomic)
        expect(history.last?.text == "next")
        precondition(interruptions == 0)
        let moved = dir.appendingPathComponent("moved.jsonl")
        try FileManager.default.moveItem(at: url, to: moved)
        expect(status == .reconnecting)
        precondition(!status.live && history.last?.text == "next")
        precondition(status.badge(picker: true, history: true).contains("历史记录"))
        try FileManager.default.moveItem(at: moved, to: url)
        expect(status.live && history.last?.text == "next")
        let writer = try FileHandle(forWritingTo: url)
        defer { try? writer.close() }
        try writer.truncate(atOffset: 0)
        expect(status.live && history.isEmpty)
        try writer.write(contentsOf: data)
        expect(status.live && history.last?.text == "history")
        print("PASS 只读终端轮转不误报，断开时标记历史记录，恢复后响应同文件截断与新写入")

        var screen = ConsoleStatus.readingScreen
        screen.finishScreen()
        precondition(!screen.live && screen.screenText == nil)
        screen.receive(.init(text: " \n\t"))
        precondition(screen.live && screen.screenText == nil && screen.message == "终端画面为空")
        screen.receive(.init(text: "  sample  "))
        precondition(screen.screenText == "  sample  ")
        screen.finishScreen()
        precondition(!screen.live && screen.screenText == nil && screen.message.contains("停止更新"))
        screen.receive(.init(message: "明确的结束原因"))
        screen.finishScreen()
        precondition(screen.message == "明确的结束原因")
        print("PASS 原终端空白帧不可复制，意外结束清除旧画面，保留明确的结束原因")
    }

    @MainActor private static func checkTaskCount(in home: URL) throws {
        let sessions = home.appendingPathComponent("sessions")
        let children = home.appendingPathComponent("projects/-example/menu-check/subagents")
        for directory in [sessions, children] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let record: [String: Any] = ["pid": getpid(), "sessionId": "menu-check", "cwd": "/example",
                                     "startedAt": Date().timeIntervalSince1970 * 1000, "status": "busy"]
        try JSONSerialization.data(withJSONObject: record).write(to: sessions.appendingPathComponent("\(getpid()).json"))
        let monitor = Monitor(collector: Collector(environment: ["TASKPULSE_CODEX_HOME": home.path,
            "TASKPULSE_CLAUDE_HOME": home.path,
            "TASKPULSE_AGY_DIR": home.appendingPathComponent("agy").path,
            "TASKPULSE_AGY_DESKTOP_DIR": home.appendingPathComponent("agy-desktop").path,
            "TASKPULSE_CLAUDE_CONTEXT_DIR": home.appendingPathComponent("claude-context").path]))

        func expectClaudeCount(_ count: Int) {
            func matches() -> Bool {
                guard let snapshot = monitor.snapshot, let total = snapshot.count else { return false }
                return snapshot.countedTasks.filter { $0.agent == .claude }.count == count
                    && monitor.menu.suffix == " \(total)"
            }
            let deadline = Date().addingTimeInterval(5)
            while !matches() && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
            precondition(matches(), "Expected \(count) Claude tasks and matching menu and panel totals")
        }

        expectClaudeCount(1)
        let child = children.appendingPathComponent("agent-menu.meta.json")
        try Data(#"{"requestShape":"background"}"#.utf8).write(to: child)
        expectClaudeCount(2)
        monitor.panelVisible = true
        let columns = AgentColumn.all(in: monitor.snapshot, now: Date().timeIntervalSince1970)
        precondition(columns.first { $0.agent == .claude }?.count == 2)
        monitor.panelVisible = false
        try Data(#"{"requestShape":"background","finished":true}"#.utf8).write(to: child, options: .atomic)
        expectClaudeCount(1)
        print("PASS 菜单栏和面板共用任务计数，面板收起时仍跟踪子任务")
    }

    @MainActor private static func checkDismissal(in home: URL) throws {
        let sessions = home.appendingPathComponent("sessions")
        let children = home.appendingPathComponent("projects/-example/stale-check/subagents")
        for folder in [sessions, children] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        let record: [String: Any] = ["pid": getpid(), "sessionId": "stale-check", "cwd": "/example",
                                     "startedAt": Date().timeIntervalSince1970 * 1000, "status": "busy"]
        try JSONSerialization.data(withJSONObject: record).write(to: sessions.appendingPathComponent("\(getpid()).json"))
        let child = children.appendingPathComponent("agent-stale.meta.json")
        let sibling = children.appendingPathComponent("agent-live.meta.json")
        let metadata = Data(#"{"requestShape":"background"}"#.utf8)
        try metadata.write(to: child)
        try metadata.write(to: sibling)
        let now = Date().addingTimeInterval(TaskManagement.quietLimit + 30)
        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: sibling.path)
        let environment = ["TASKPULSE_CODEX_HOME": home.path, "TASKPULSE_CLAUDE_HOME": home.path,
                           "TASKPULSE_AGY_DIR": home.appendingPathComponent("agy").path,
                           "TASKPULSE_AGY_DESKTOP_DIR": home.appendingPathComponent("agy-desktop").path,
                           "TASKPULSE_ACTION_LOG": home.appendingPathComponent("actions.log").path]
        let suite = "local.taskpulse.dismissal-test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let collector = Collector(environment: environment, clock: { now }, defaults: defaults)
        let original = collector.collect()
        let stale = original.tasks.first { $0.turnId == "agent-stale" }!
        let live = original.tasks.first { $0.turnId == "agent-live" }!
        precondition(stale.controls == [.dismiss] && stale.activity == "状态未知" && live.controls.isEmpty)
        let controller = TaskController(collector: collector, environment: environment)
        precondition(controller.perform(.dismiss, stale).succeeded)
        precondition(collector.collect().count == 2 && (try? Data(contentsOf: child)) == metadata)
        let restarted = Collector(environment: environment, clock: { now }, defaults: defaults)
        precondition(restarted.collect().count == 2)
        let log = children.appendingPathComponent("agent-stale.jsonl")
        try Data((#"{"type":"assistant","isSidechain":true,"message":{"content":"继续处理"}}"# + "\n").utf8).write(to: log)
        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: log.path)
        precondition(restarted.collect().count == 3 && !restarted.dismissSubagent(stale))
        print("PASS 面板只移除选中的静默 Claude 子代理，保留父会话和另一子代理，重启后保留设置，新日志可恢复")
    }
}
