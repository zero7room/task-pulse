import AppKit
import SwiftUI
import TaskPulseCore

// Preview rendering for review (no live data, no screen capture).

enum PanelPreview {
    static func quotas(now: TimeInterval) -> QuotaMonitor {
        QuotaMonitor(samples: [
            ProviderQuota(id: "codex", source: .rollout, observedAt: now - 45, windows: [
                QuotaWindow(period: "5 小时", used: 32, reset: now + 3900),
                QuotaWindow(period: "7 天", used: 68, reset: now + 216000)
            ]),
            ProviderQuota(id: "claude", source: .statusLine, observedAt: now - 300, windows: [
                QuotaWindow(period: "5 小时", used: 86, reset: now + 1680),
                QuotaWindow(period: "7 天", used: 51, reset: now + 398000)
            ]),
            ProviderQuota(id: "antigravity", source: .agy, observedAt: now - 180, windows: [
                QuotaWindow(group: "Gemini", period: "5 小时", used: 21, reset: now + 10800),
                QuotaWindow(group: "Gemini", period: "7 天", used: 38, reset: now + 306000),
                QuotaWindow(group: "Claude + GPT", period: "5 小时", used: 0),
                QuotaWindow(group: "Claude + GPT", period: "7 天", used: 72, reset: now + 107000)
            ])
        ])
    }

    /// Sample rows: Codex and Claude mixed, one waiting, one possibly forgotten, with controls.
    static func sampleRows(now: TimeInterval) -> (waiting: TaskRow, testing: TaskRow, image: TaskRow, forgotten: TaskRow, client: TaskRow) {
        func row(_ id: String, _ agent: AgentKind, _ title: String, _ hosting: Hosting, _ source: String, _ cwd: String,
                 _ activity: String, waiting: Bool = false, seconds: Double, pid: Int32? = nil,
                 orphan: [String] = [], controls: [TaskControl] = [], context: ContextUsage? = nil,
                 activitySteps: [Step] = []) -> TaskRow {
            var row = TaskRow(threadId: id, turnId: id, title: title, hosting: hosting, source: source,
                              approvalReadable: hosting != .client, lastEventAt: now, cwd: cwd, activity: activity,
                              waiting: waiting, startedAt: now - seconds, elapsedSeconds: Int(seconds))
            row.agent = agent
            row.pid = pid
            row.orphanReasons = orphan
            row.controls = controls
            row.contextUsage = context
            if agent == .claude { row.claudeSteps = activitySteps } else { row.steps = activitySteps }
            return row
        }
        let home = NSHomeDirectory()
        return (
            row("a", .codex, "修复导入失败", .daemon, "终端", "\(home)/code/billing",
                "等你确认：运行 touch probe.txt", waiting: true, seconds: 68, pid: 4821,
                controls: [.reveal, .interrupt, .terminate], context: ContextUsage(tokens: 111520, window: 272000)),
            row("b", .claude, "检查导出结果", .terminal, "Claude · 终端", "\(home)/code/billing",
                "正在运行测试：make check", seconds: 192, pid: 5108, controls: [.reveal, .interrupt, .terminate],
                context: ContextUsage(tokens: 82000, window: 200000)),
            row("c", .codex, "T6 封面合成", .exec, "终端 · exec", "\(home)/code/teaching-design",
                "正在生成图像", seconds: 888, pid: 4821, controls: [.interrupt, .terminate]),
            // Long title, activity and a source that already carries the agent name (as 003 sends it).
            row("d", .claude, "整理发布说明并核对每一条变更对应的提交与截图是否齐全", .terminal, "Claude · 终端",
                "\(home)/code/task-pulse-release-notes-and-screenshots",
                "正在核对变更记录里每一条对应的提交和截图是否都能找到 · 26 分钟无新记录", seconds: 3184, pid: 3977,
                orphan: ["所在终端窗口已关闭", "26 分钟没有新记录"], controls: [.interrupt, .terminate],
                context: ContextUsage(tokens: 182000, window: 200000), activitySteps: [
                    Step(kind: .fileChange, at: now - 1610, text: "checklist.md"),
                    Step(kind: .commentary, at: now - 1605, text: "先核对发布清单，再检查有截图的条目。"),
                    Step(kind: .toolCall, at: now - 1604, text: "Read"),
                    Step(kind: .fileChange, at: now - 1588, text: "release-notes.md"),
                    Step(kind: .command, at: now - 1582, text: "make check"),
                    Step(kind: .result, at: now - 1570, text: "退出码 0：发布清单检查通过"),
                    Step(kind: .commentary, at: now - 1560, text: "正在逐项核对截图。"),
                ]),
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
        var agy = TaskRow(threadId: "preview-agy", turnId: "preview-turn", title: "核对教学设计清单",
                             hosting: .terminal, source: "交互式终端", approvalReadable: false,
                             lastEventAt: now, cwd: "/work/teaching-design", activity: "正在使用工具：read_file",
                             waiting: false, startedAt: now - 83, elapsedSeconds: 83)
        agy.agent = .agy
        func child(_ id: String, title: String, agent: AgentKind, parent: String, parentTitle: String? = nil) -> TaskRow {
            var row = TaskRow(threadId: id, turnId: id, title: title, hosting: .terminal, source: "子代理",
                              approvalReadable: false, lastEventAt: now, cwd: "/work/billing", activity: "正在核对记录",
                              waiting: false, startedAt: now - 28, elapsedSeconds: 28)
            row.agent = agent
            row.isSubagent = true
            row.parentThreadID = parent
            row.parentTitle = parentTitle
            row.contextUsage = ContextUsage(tokens: 121_300, window: 1_000_000)
            return row
        }
        let sampleChildren = [
            child("reproduce", title: "核对失败日志", agent: .codex, parent: waiting.id),
            child("review", title: "复查边界输入", agent: .codex, parent: waiting.id),
            child("audit", title: "检查导出字段", agent: .claude, parent: testing.id),
            child("sources", title: "整理资料索引", agent: .agy, parent: "previous", parentTitle: "汇总资料")
        ]
        let board = Snapshot(tasks: [waiting, testing, image, forgotten, agy] + sampleChildren,
                             interrupted: [], sessionsReadable: true,
                             daemon: "已连接", collectMs: 0)
        let collapsed = PanelInteraction()
        if let group = AgentColumn.all(in: board, now: now).first?.groups.first(where: { $0.parent?.id == waiting.id }) {
            collapsed.toggleGroup(group)
        }
        let lost = InterruptedItem(id: "x", title: "同步设计稿", reason: "进程已退出，未正常结束", at: now - 190)
        let pulses = [now - 52, now - 41, now - 33, now - 20, now - 9, now - 3]

        struct Shot {
            let name: String
            let snapshot: Snapshot?
            var pulses: [TimeInterval] = []
            var ui = PanelInteraction()
            var interrupted: [InterruptedItem] = []
            var viewport = PanelViewport()
        }
        // A 14-inch MacBook's visible area. Empty, unreadable and loading use the size the app
        // itself picks for them (PanelViewport.rowDepth), not the busy default.
        let laptop = CGRect(x: 0, y: 0, width: 1512, height: 944)
        func automatic(_ snapshot: Snapshot?) -> PanelViewport {
            PanelViewport(visibleFrame: laptop, rowDepth: PanelViewport.rowDepth(for: snapshot))
        }
        let empty = snapshot([]), unreadable = snapshot([], readable: false)
        let confirmation = PanelInteraction()
        confirmation.reconcile([busy.tasks])
        confirmation.request(.terminate, on: waiting)
        let quotaUI = PanelInteraction()
        quotaUI.showingQuotas = true
        let shots = [
            Shot(name: "quotas", snapshot: board, ui: quotaUI,
                 viewport: PanelViewport(size: CGSize(width: 1100, height: 590))),
            Shot(name: "quotas-short", snapshot: empty, ui: quotaUI,
                 viewport: PanelViewport(size: CGSize(width: 780, height: 420))),
            Shot(name: "board", snapshot: board, pulses: pulses),
            Shot(name: "board-collapsed", snapshot: board, pulses: pulses, ui: collapsed),
            Shot(name: "busy", snapshot: busy, pulses: pulses),
            // Minimum manual size: compact metrics, no eyebrow, columns keep the height.
            Shot(name: "board-short", snapshot: board, pulses: pulses,
                 viewport: PanelViewport(size: CGSize(width: PanelViewport.minimumWidth, height: PanelViewport.minimumHeight))),
            Shot(name: "board-wide", snapshot: board, pulses: pulses,
                 viewport: PanelViewport(size: CGSize(width: 1680, height: 900))),
            // Wide columns: quick controls inline at the end of the activity line.
            Shot(name: "hover", snapshot: busy, pulses: pulses, ui: PanelInteraction(selected: "b")),
            // Narrowest real columns (238 points on a 768-point-wide screen): the pointer is on a
            // row with a context bar and three controls, which fold into the title-line menu.
            Shot(name: "hover-narrow", snapshot: board, pulses: pulses, ui: PanelInteraction(selected: "b"),
                 viewport: PanelViewport(visibleFrame: CGRect(x: 0, y: 0, width: 768, height: 600),
                                         rowDepth: PanelViewport.rowDepth(for: board))),
            // Arrow-key focus draws a ring; pointer hover above does not.
            Shot(name: "keyboard", snapshot: busy, pulses: pulses, ui: PanelInteraction(selected: "d", keyboard: true)),
            Shot(name: "expanded", snapshot: busy, pulses: pulses, ui: PanelInteraction(selected: "d", expanded: "d")),
            Shot(name: "expanded-narrow", snapshot: busy, pulses: pulses, ui: PanelInteraction(selected: "d", expanded: "d"),
                 viewport: PanelViewport(visibleFrame: CGRect(x: 0, y: 0, width: 610, height: 570))),
            Shot(name: "confirm", snapshot: busy, pulses: pulses,
                 ui: confirmation),
            Shot(name: "running", snapshot: snapshot([testing, client]), pulses: pulses, interrupted: [lost]),
            Shot(name: "empty", snapshot: empty, viewport: automatic(empty)),
            Shot(name: "unreadable", snapshot: unreadable, viewport: automatic(unreadable)),
            Shot(name: "loading", snapshot: nil, viewport: automatic(nil)),
        ]
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        NSApplication.shared.setActivationPolicy(.prohibited)
        for shot in shots {
            let shape = RoundedRectangle(cornerRadius: Theme.windowRadius, style: .continuous)
            var panel = PanelView(snapshot: shot.snapshot, pulses: shot.pulses, live: false,
                                  previewNow: now, interaction: shot.ui, viewport: shot.viewport,
                                  quotas: quotas(now: now))
            panel.previewInterrupted = shot.interrupted
            let view = panel
                .background(LinearGradient(colors: [Theme.canvasTop, Theme.canvasBottom], startPoint: .top, endPoint: .bottom))
                .clipShape(shape)
                .padding(28)
                .background(LinearGradient(colors: [Color(red: 0.22, green: 0.40, blue: 0.62), Color(red: 0.46, green: 0.36, blue: 0.52)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing))
            let rect = CGRect(x: 0, y: 0, width: shot.viewport.width + 56, height: shot.viewport.height + 56)
            let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
            window.alphaValue = 0
            let hosting = NSHostingView(rootView: view)
            hosting.sizingOptions = []
            window.contentView = hosting
            window.orderBack(nil)
            defer { window.orderOut(nil) }
            // AppKit-backed scroll views render only when hosted by a window.
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            hosting.layoutSubtreeIfNeeded()
            guard let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { continue }
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]) else { continue }
            try png.write(to: directory.appendingPathComponent("ui-v3-\(shot.name).png"))
        }
    }
}
