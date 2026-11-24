import AppKit
import SwiftUI
import TaskPulseCore

// Preview rendering for review (no live data, no screen capture).

enum PanelPreview {
    /// Sample rows: Codex and Claude mixed, one waiting, one possibly forgotten, with controls.
    static func sampleRows(now: TimeInterval) -> (waiting: TaskRow, testing: TaskRow, image: TaskRow, forgotten: TaskRow, client: TaskRow) {
        func row(_ id: String, _ agent: AgentKind, _ title: String, _ hosting: Hosting, _ source: String, _ cwd: String,
                 _ activity: String, waiting: Bool = false, seconds: Double, pid: Int32? = nil,
                 orphan: [String] = [], controls: [TaskControl] = []) -> TaskRow {
            var row = TaskRow(threadId: id, turnId: id, title: title, hosting: hosting, source: source,
                              approvalReadable: hosting != .client, lastEventAt: now, cwd: cwd, activity: activity,
                              waiting: waiting, startedAt: now - seconds, elapsedSeconds: Int(seconds))
            row.agent = agent
            row.pid = pid
            row.orphanReasons = orphan
            row.controls = controls
            return row
        }
        let home = NSHomeDirectory()
        return (
            row("a", .codex, "修复导入失败", .daemon, "终端", "\(home)/code/billing",
                "等你确认：运行 touch probe.txt", waiting: true, seconds: 68, pid: 4821,
                controls: [.reveal, .interrupt, .terminate]),
            row("b", .claude, "检查导出结果", .terminal, "Claude · 终端", "\(home)/code/billing",
                "正在运行测试：make check", seconds: 192, pid: 5108, controls: [.reveal, .interrupt, .terminate]),
            row("c", .codex, "T6 封面合成", .exec, "终端 · exec", "\(home)/code/teaching-design",
                "正在生成图像", seconds: 888, pid: 4821, controls: [.interrupt, .terminate]),
            // Long title, activity and a source that already carries the agent name (as 003 sends it).
            row("d", .claude, "整理发布说明并核对每一条变更对应的提交与截图是否齐全", .terminal, "Claude · 终端",
                "\(home)/code/task-pulse-release-notes-and-screenshots",
                "正在核对变更记录里每一条对应的提交和截图是否都能找到 · 26 分钟无新记录", seconds: 3184, pid: 3977,
                orphan: ["所在终端窗口已关闭", "26 分钟没有新记录"], controls: [.interrupt, .terminate]),
            row("e", .codex, "重构计费报表", .client, "客户端", "\(home)/code/billing",
                "正在修改文件 · 3 分钟无新记录", seconds: 431, pid: 2210, controls: [.reveal])
        )
    }

    /// `TASKPULSE_UI_DEMO=1`: the live panel shows the sample rows with a beat every few
    /// seconds instead of real tasks, so motion and CPU can be checked on a known load.
    /// Controls do nothing useful there; the rows are not real.
    static let liveDemo: (snapshot: Snapshot, pulses: [TimeInterval])? = {
        guard ProcessInfo.processInfo.environment["TASKPULSE_UI_DEMO"] != nil else { return nil }
        let now = Date().timeIntervalSince1970
        let rows = sampleRows(now: now)
        let snapshot = Snapshot(tasks: [rows.waiting, rows.testing, rows.image, rows.forgotten],
                                interrupted: [], sessionsReadable: true, daemon: "已连接", collectMs: 0)
        // Beats for the next half hour, 3–8 seconds apart; the trace only draws those already past.
        var pulses: [TimeInterval] = [], t = now - 55
        while t < now + 1800 { pulses.append(t); t += Double(3 + Int(t) % 6) }
        return (snapshot, pulses)
    }()

    /// Renders sample states to PNG files: `TaskPulse --render-preview <dir>`.
    @MainActor static func render(to directory: URL) throws {
        let now = Date().timeIntervalSince1970
        let (waiting, testing, image, forgotten, client) = sampleRows(now: now)

        func snapshot(_ tasks: [TaskRow], readable: Bool = true) -> Snapshot {
            Snapshot(tasks: tasks, interrupted: [], sessionsReadable: readable, daemon: "已连接", collectMs: 0)
        }
        let busy = snapshot([waiting, testing, image, forgotten])
        let lost = InterruptedItem(id: "x", title: "同步设计稿", reason: "进程已退出，未正常结束", at: now - 190)
        let pulses = [now - 52, now - 41, now - 33, now - 20, now - 9, now - 3]

        struct Shot {
            let name: String
            let snapshot: Snapshot?
            var pulses: [TimeInterval] = []
            var ui = PanelInteraction()
            var interrupted: [InterruptedItem] = []
        }
        let shots = [
            Shot(name: "busy", snapshot: busy, pulses: pulses),
            Shot(name: "hover", snapshot: busy, pulses: pulses, ui: PanelInteraction(selected: "b")),
            Shot(name: "expanded", snapshot: busy, pulses: pulses, ui: PanelInteraction(selected: "d", expanded: "d")),
            Shot(name: "confirm", snapshot: busy, pulses: pulses,
                 ui: PanelInteraction(selected: "a", expanded: "a", confirming: "a")),
            Shot(name: "running", snapshot: snapshot([testing, client]), pulses: pulses, interrupted: [lost]),
            Shot(name: "empty", snapshot: snapshot([])),
            Shot(name: "unreadable", snapshot: snapshot([], readable: false)),
            Shot(name: "loading", snapshot: nil),
        ]
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for shot in shots {
            let shape = RoundedRectangle(cornerRadius: Theme.windowRadius, style: .continuous)
            var panel = PanelView(snapshot: shot.snapshot, pulses: shot.pulses, live: false, previewNow: now, interaction: shot.ui)
            panel.previewInterrupted = shot.interrupted
            let view = panel
                .background(LinearGradient(colors: [Theme.canvasTop, Theme.canvasBottom], startPoint: .top, endPoint: .bottom))
                .clipShape(shape)
                .padding(28)
                .background(LinearGradient(colors: [Color(red: 0.22, green: 0.40, blue: 0.62), Color(red: 0.46, green: 0.36, blue: 0.52)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing))
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
                  let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { continue }
            try png.write(to: directory.appendingPathComponent("ui-v3-\(shot.name).png"))
        }
    }
}
