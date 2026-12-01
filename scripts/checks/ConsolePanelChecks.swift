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

        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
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
        final class Toggle: ObservableObject { @Published var visible = true }
        struct Root: View {
            @ObservedObject var toggle: Toggle
            let snapshot: Snapshot; let ui: PanelInteraction; let viewport: PanelViewport
            var body: some View {
                if toggle.visible { PanelView(snapshot: snapshot, interaction: ui, viewport: viewport) }
                else { Color.clear.frame(width: viewport.width, height: 1) }
            }
        }
        let toggle = Toggle()
        let win = GlassPanel(content: Root(toggle: toggle, snapshot: snap, ui: ui, viewport: viewport))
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
        ui.toggle(a.id); verify([], "只展开详情")
        ui.consoleID = a.id; verify(["one.jsonl"], "打开第一个只读终端")
        let writer = try FileHandle(forWritingTo: first); try writer.seekToEnd(); try writer.write(contentsOf: data); try writer.close()
        verify(["one.jsonl"], "追加数据只监听当前文件")
        ui.toggle(b.id); verify([], "切换详情停止前一个订阅")
        ui.consoleID = b.id; verify(["two.jsonl"], "从 Claude 列直接打开子任务终端")
        ui.consoleID = nil; verify([], "返回详情")
        ui.toggle(c.id); ui.consoleID = c.id; verify(["three.jsonl"], "从 AGI CLI 列直接打开子任务终端")
        toggle.visible = false; verify([], "收起面板")
        win.orderOut(nil)
        print("PASS 详情、切换和终端使用相同窗口尺寸，内容与窗口边界对齐")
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
