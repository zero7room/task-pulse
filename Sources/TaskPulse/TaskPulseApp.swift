import AppKit
import Carbon.HIToolbox
import Observation
import SwiftUI
import TaskPulseCore

@Observable final class Monitor {
    private(set) var snapshot: Snapshot?
    private(set) var menu = MenuStatus(nil)
    /// True while the panel is on screen. Task collection also runs while it is hidden.
    var panelVisible = false
    var viewport = PanelViewport()
    @ObservationIgnored let panelInteraction = PanelInteraction()
    /// Times of new rollout records seen in the last 90 seconds (any task). Drives the header pulse.
    private(set) var pulses: [TimeInterval] = []
    @ObservationIgnored private var lastEvents: [String: TimeInterval] = [:]
    @ObservationIgnored var onMenuChange: ((MenuStatus) -> Void)?
    @ObservationIgnored var onSnapshotChange: (() -> Void)?
    @ObservationIgnored private let timer: DispatchSourceTimer
    /// 004: task controls check PIDs against what this collector last saw.
    @ObservationIgnored let collector: Collector

    init(collector: Collector = Collector()) {
        let queue = DispatchQueue(label: "local.taskpulse.collect", qos: .utility)
        self.collector = collector
        timer = DispatchSource.makeTimerSource(queue: queue)
        var previous: Snapshot?
        timer.setEventHandler { [weak self] in
            let next = collector.collect()
            guard previous != next else { return }
            previous = next
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                snapshot = next
                recordPulses(next)
                let label = MenuStatus(PanelPreview.liveDemo?.snapshot ?? next)
                if menu != label {
                    menu = label
                    onMenuChange?(label)
                }
                onSnapshotChange?()
            }
        }
        timer.schedule(deadline: .now(), repeating: .seconds(2), leeway: .milliseconds(80))
        timer.resume()
    }
    deinit { timer.cancel() }

    private func recordPulses(_ snapshot: Snapshot) {
        let now = Date().timeIntervalSince1970
        var seen: [String: TimeInterval] = [:]
        for task in snapshot.tasks {
            seen[task.threadId] = task.lastEventAt
            // A known task whose latest record moved forward wrote something new.
            if let before = lastEvents[task.threadId], task.lastEventAt > before { pulses.append(task.lastEventAt) }
        }
        lastEvents = seen
        pulses.removeAll { now - $0 > 90 }
    }
}

/// Live panel content: renders only while visible.
private struct LivePanel: View {
    let monitor: Monitor
    var body: some View {
        if PanelWork.plan(panelVisible: monitor.panelVisible).buildPanelModel {
            let demo = PanelPreview.liveDemo
            PanelView(snapshot: demo?.snapshot ?? monitor.snapshot, pulses: demo?.pulses ?? monitor.pulses,
                      interaction: monitor.panelInteraction, viewport: monitor.viewport)
        } else {
            Color.clear.frame(width: monitor.viewport.width, height: 1)
        }
    }
}

/// Status item, glass panel anchored under it, and global hot key.
final class AppDelegate: NSObject, NSApplicationDelegate {
    static let showNotification = Notification.Name("local.taskpulse.show")
    static let hideNotification = Notification.Name("local.taskpulse.hide")
    static let autosaveName = "TaskPulse"
    /// Points from the right screen edge. Puts a first-time item just left of the system
    /// icons instead of the far left, where a crowded menu bar hides it behind the notch.
    /// A position the user later sets by Command-dragging is stored under the same key.
    static let initialPosition = 380.0

    private let monitor = Monitor()
    /// 004: interrupt / terminate / reveal, injected into the panel as `panelActions`.
    private lazy var actions = TaskActions(collector: monitor.collector)
    private var item: NSStatusItem!
    private var panel: GlassPanel!
    private var hotKey: EventHotKeyRef?
    private var outsideClick: Any?
    /// 002: read-only LAN service for the iPhone and Apple Watch apps.
    private var lan: LANService?
    /// 006: "等你确认" system notifications.
    private let notifier = WaitingNotifier()
    private let panelSizeKey = "TaskPulsePanelSize"

    private var savedPanelSize: CGSize? {
        guard let values = UserDefaults.standard.array(forKey: panelSizeKey) as? [Double],
              values.count == 2, values.allSatisfy({ $0.isFinite && $0 > 0 }) else { return nil }
        return CGSize(width: values[0], height: values[1])
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let key = "NSStatusItem Preferred Position \(Self.autosaveName)"
        if UserDefaults.standard.object(forKey: key) == nil {
            UserDefaults.standard.set(Self.initialPosition, forKey: key)
        }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = Self.autosaveName
        item.behavior = []
        item.button?.target = self
        item.button?.action = #selector(statusItemClicked(_:))
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        item.button?.imagePosition = .imageLeading
        update(monitor.menu)
        monitor.onMenuChange = { [weak self] in self?.update($0) }
        lan = LANService()
        lan?.update(monitor.snapshot?.mainSessions)
        monitor.onSnapshotChange = { [weak self] in
            guard let self else { return }
            // 005: a hidden panel skips its display model; LAN and notifications always run.
            PanelWork.perform(PanelWork.plan(panelVisible: monitor.panelVisible)) { item in
                switch item {
                case .pushLAN: self.lan?.update(self.monitor.snapshot?.mainSessions)
                case .evaluateNotifications: self.notifier.update(self.monitor.snapshot?.mainSessions)
                // LivePanel builds the model from the observed snapshot under the same plan.
                case .buildPanelModel: break
                }
            }
        }

        panel = GlassPanel(content: LivePanel(monitor: monitor).environment(lan).environment(notifier)
            .environment(\.panelActions, actions.panelActions).environment(actions))
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        panel.onClose = { [weak self] in self?.hide() }
        panel.onManualResize = { [weak self] size, finished in
            guard let self else { return }
            monitor.viewport = PanelViewport(size: size)
            if finished { UserDefaults.standard.set([Double(size.width), Double(size.height)], forKey: panelSizeKey) }
        }
        panel.onResetSize = { [weak self] in
            guard let self else { return }
            UserDefaults.standard.removeObject(forKey: panelSizeKey)
            positionPanel(on: panelScreen)
        }
        notifier.onOpenTask = { [weak self] threadId in self?.openTask(threadId) }

        registerHotKey()
        // An inactive app has distributed notifications suspended by default; ask for immediate delivery.
        let center = DistributedNotificationCenter.default()
        center.addObserver(self, selector: #selector(showFromElsewhere), name: Self.showNotification,
                           object: nil, suspensionBehavior: .deliverImmediately)
        center.addObserver(self, selector: #selector(hideFromElsewhere), name: Self.hideNotification,
                           object: nil, suspensionBehavior: .deliverImmediately)
        // Introduce the panel only on the very first launch; later launches (login, restarts)
        // stay silent in the menu bar so they never interrupt what the user is doing.
        if !UserDefaults.standard.bool(forKey: "introducedPanel") {
            UserDefaults.standard.set(true, forKey: "introducedPanel")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.show() }
        }
        if ProcessInfo.processInfo.environment["TASKPULSE_DEBUG"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self else { return }
                FileHandle.standardError.write(Data("status item frame=\(String(describing: item.button?.window?.frame)) visible=\(itemVisible) panel=\(panel.frame)\n".utf8))
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return false
    }

    private func update(_ menu: MenuStatus) {
        guard let button = item?.button else { return }
        let image = NSImage(systemSymbolName: menu.icon, accessibilityDescription: menu.accessibilityLabel)
        image?.isTemplate = true
        button.image = image
        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        button.attributedTitle = NSAttributedString(string: menu.suffix, attributes: [.font: font])
        button.setAccessibilityLabel(menu.accessibilityLabel)
        button.toolTip = menu.accessibilityLabel + "（左键打开 · 右键菜单 · ⌃⌥⌘T）"
    }

    /// False when the system hid the item, e.g. behind the notch on a crowded menu bar.
    private var itemVisible: Bool {
        // Judge by geometry only: occlusionState is not settled right after launch.
        guard let window = item.button?.window, window.isVisible, let screen = window.screen else { return false }
        let frame = window.frame
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            let notch = (screen.frame.minX + left.maxX)...(screen.frame.minX + right.minX)
            if notch.contains(frame.midX) { return false }
        }
        return screen.frame.contains(NSPoint(x: frame.midX, y: frame.midY))
    }

    private var hiddenAt = Date.distantPast

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        if let event = NSApp.currentEvent, event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showStatusMenu(from: sender)
            return
        }
        togglePanel()
    }

    private func showStatusMenu(from button: NSStatusBarButton) {
        let menu = NSMenu()
        let toggleItem = NSMenuItem(title: panel.isVisible ? "收起面板" : "打开面板", action: #selector(togglePanel), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)

        if savedPanelSize != nil {
            let resetItem = NSMenuItem(title: "恢复自动面板尺寸", action: #selector(resetPanelSizeFromMenu), keyEquivalent: "")
            resetItem.target = self
            menu.addItem(resetItem)
        }

        let logItem = NSMenuItem(title: "在 Finder 中查看操作日志", action: #selector(revealActionLog), keyEquivalent: "")
        logItem.target = self
        menu.addItem(logItem)

        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "退出 TaskPulse", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quitItem)

        item.menu = menu
        button.performClick(nil)
        item.menu = nil
    }

    @objc private func resetPanelSizeFromMenu() {
        UserDefaults.standard.removeObject(forKey: panelSizeKey)
        if panel.isVisible { positionPanel(on: panelScreen) }
    }

    @objc private func revealActionLog() {
        let log = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/TaskPulse/actions.log")
        if FileManager.default.fileExists(atPath: log.path) {
            NSWorkspace.shared.activateFileViewerSelecting([log])
        } else {
            let folder = log.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            NSWorkspace.shared.open(folder)
        }
    }

    @objc private func togglePanel() {
        // A click on the status item first takes key focus away from the panel and hides it.
        if panel.isVisible { hide() } else if Date().timeIntervalSince(hiddenAt) > 0.3 { show() }
    }

    @objc private func showFromElsewhere() { show() }
    @objc private func hideFromElsewhere() { hide() }

    /// 013: opens the panel and jumps directly to the task from a clicked system notification.
    private func openTask(_ threadId: String) {
        if !panel.isVisible {
            show()
        } else {
            panel.makeKeyAndOrderFront(nil)
        }
        let tasks = (PanelPreview.liveDemo?.snapshot ?? monitor.snapshot)?.tasks ?? []
        if tasks.contains(where: { $0.threadId == threadId }) {
            monitor.panelInteraction.confirming = nil
            monitor.panelInteraction.consoleID = nil
            monitor.panelInteraction.selected = threadId
            monitor.panelInteraction.expanded = threadId
        } else if monitor.panelInteraction.expanded != nil && monitor.panelInteraction.expanded != threadId {
            monitor.panelInteraction.closeDetails()
        }
    }

    func show() {
        guard !panel.isVisible else { return }
        positionPanel(on: panelScreen)
        monitor.panelVisible = true
        DispatchQueue.main.async { [weak self] in self?.present() }
    }

    private var panelScreen: NSScreen { item.button?.window?.screen ?? NSScreen.main ?? NSScreen.screens[0] }

    @objc private func screenChanged() {
        guard monitor.panelVisible else { return }
        positionPanel(on: panelScreen)
    }

    private func positionPanel(on screen: NSScreen) {
        let visible = screen.visibleFrame
        let snapshot = PanelPreview.liveDemo?.snapshot ?? monitor.snapshot
        monitor.viewport = PanelViewport(visibleFrame: visible, rowDepth: PanelViewport.rowDepth(for: snapshot),
                                         preferredSize: savedPanelSize)
        let anchor = itemVisible ? item.button?.window?.frame : nil
        panel.setFrame(monitor.viewport.frame(in: visible, below: anchor), display: true)
    }

    private func present() {
        guard monitor.panelVisible else { return }
        panel.alphaValue = 0
        // Never activate TaskPulse: the panel is non-activating, so it takes key focus for Esc
        // and arrow keys while the user's current app stays frontmost.
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            panel.animator().alphaValue = 1
        }
        item.button?.highlight(true)
        if outsideClick == nil {
            outsideClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                self?.hide()
            }
        }
    }

    func hide() {
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        hiddenAt = Date()
        item.button?.highlight(false)
        monitor.panelVisible = false
        if let outsideClick { NSEvent.removeMonitor(outsideClick) }
        outsideClick = nil
    }

    private func toggle() { panel.isVisible ? hide() : show() }

    private func registerHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let me = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, _, data in
            guard let data else { return noErr }
            let delegate = Unmanaged<AppDelegate>.fromOpaque(data).takeUnretainedValue()
            DispatchQueue.main.async { delegate.toggle() }
            return noErr
        }, 1, &spec, me, nil)
        let id = EventHotKeyID(signature: OSType(0x5450_4C53), id: 1) // "TPLS"
        RegisterEventHotKey(UInt32(kVK_ANSI_T), UInt32(controlKey | optionKey | cmdKey), id,
                            GetApplicationEventTarget(), 0, &hotKey)
    }
}

/// Borderless dark glass panel with continuous corners. Takes key focus so Esc closes it.
final class GlassPanel: NSPanel {
    var onClose: (() -> Void)?
    var onManualResize: ((CGSize, Bool) -> Void)?
    var onResetSize: (() -> Void)?
    init<Content: View>(content: Content) {
        let bounds = NSRect(x: 0, y: 0, width: PanelViewport.preferredWidth, height: PanelViewport.preferredHeight)
        let hosting = NSHostingView(rootView: content)
        hosting.sizingOptions = []
        super.init(contentRect: bounds, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .statusBar
        hasShadow = true
        isOpaque = false
        backgroundColor = .clear
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        appearance = NSAppearance(named: .darkAqua)

        let glass = NSVisualEffectView(frame: bounds)
        glass.material = .hudWindow
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.cornerRadius = Theme.windowRadius
        glass.layer?.cornerCurve = .continuous
        glass.layer?.masksToBounds = true
        // No layer border: the SwiftUI content draws a specular rim along the same curve.

        // Obsidian tint (canvasTop → canvasBottom) keeps text contrast steady over bright
        // wallpapers while the blur behind it still lets a little of the desktop through.
        let tint = NSView(frame: bounds)
        tint.wantsLayer = true
        let wash = CAGradientLayer()
        wash.colors = [NSColor(srgbRed: 0.062, green: 0.066, blue: 0.078, alpha: 0.76).cgColor,
                       NSColor(srgbRed: 0.027, green: 0.029, blue: 0.035, alpha: 0.86).cgColor]
        wash.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        wash.frame = tint.bounds
        tint.layer?.addSublayer(wash)
        tint.autoresizingMask = [.width, .height]
        hosting.frame = glass.bounds
        hosting.autoresizingMask = [.width, .height]
        glass.addSubview(tint)
        glass.addSubview(hosting)
        for corner in [PanelViewport.Corner.left, .right] {
            let grip = PanelResizeGrip(corner: corner)
            let left = corner == .left
            grip.frame = NSRect(x: left ? 4 : bounds.width - 24, y: 4, width: 20, height: 20)
            grip.autoresizingMask = [left ? .maxXMargin : .minXMargin, .maxYMargin]
            glass.addSubview(grip)
        }
        contentView = glass
        // TASKPULSE_UI_SHOT=<file prefix>: writes the panel's own drawing (without the desktop
        // blur behind it) to <prefix>-<n>.png every 4 seconds while open. For checking the live
        // panel where screen recording is not permitted.
        if let prefix = ProcessInfo.processInfo.environment["TASKPULSE_UI_SHOT"] {
            var count = 0
            Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
                guard let self, isVisible, let view = contentView,
                      let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                view.cacheDisplay(in: view.bounds, to: bitmap)
                count += 1
                try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(prefix)-\(count).png"))
            }
        }
    }

    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onClose?() }
    override func resignKey() {
        super.resignKey()
        onClose?()
    }
}

/// The lower corners resize the borderless panel while keeping its top edge fixed.
/// Double-click or the right-click menu returns to the automatic size.
final class PanelResizeGrip: NSView {
    private let corner: PanelViewport.Corner
    private var drag: (frame: CGRect, pointer: CGPoint, visible: CGRect)?
    private var changed = false
    /// Brightens the grip under the pointer and while dragging; redraws only on change.
    private var lit = false { didSet { if oldValue != lit { needsDisplay = true } } }

    init(corner: PanelViewport.Corner) {
        self.corner = corner
        super.init(frame: .zero)
        toolTip = "拖动调整面板大小；双击或右键恢复自动尺寸"
        setAccessibilityLabel(corner == .left ? "左下角调整面板大小" : "右下角调整面板大小")
        let options = NSMenu()
        let reset = NSMenuItem(title: "恢复自动尺寸", action: #selector(resetSize), keyEquivalent: "")
        reset.target = self
        options.addItem(reset)
        menu = options
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() {
        if #available(macOS 15.0, *) {
            addCursorRect(bounds, cursor: .frameResize(position: corner == .left ? .bottomLeft : .bottomRight,
                                                       directions: .all))
        } else {
            addCursorRect(bounds, cursor: .crosshair)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { lit = true }
    override func mouseExited(with event: NSEvent) { if drag == nil { lit = false } }

    override func draw(_ dirtyRect: NSRect) {
        let lines = NSBezierPath()
        for offset: CGFloat in [5, 9] {
            let x: CGFloat = corner == .left ? 5 : bounds.width - 5
            lines.move(to: CGPoint(x: x, y: 5 + offset))
            lines.line(to: CGPoint(x: x + (corner == .left ? offset : -offset), y: 5))
        }
        NSColor.white.withAlphaComponent(lit ? 0.72 : 0.36).setStroke()
        lines.lineWidth = lit ? 1.5 : 1
        lines.lineCapStyle = .round
        lines.stroke()
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            drag = nil
            resetSize()
            return
        }
        guard let window, let visible = window.screen?.visibleFrame else { return }
        drag = (window.frame, window.convertPoint(toScreen: event.locationInWindow), visible)
        changed = false
        lit = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag, let panel = window as? GlassPanel else { return }
        let point = panel.convertPoint(toScreen: event.locationInWindow)
        let movement = CGSize(width: point.x - drag.pointer.x, height: point.y - drag.pointer.y)
        let frame = PanelViewport.resizedFrame(drag.frame, by: movement, corner: corner, in: drag.visible)
        guard panel.frame != frame else { return }
        changed = true
        panel.onManualResize?(frame.size, false)
        panel.setFrame(frame, display: true)
    }

    override func mouseUp(with event: NSEvent) {
        drag = nil
        if changed, let panel = window as? GlassPanel { panel.onManualResize?(panel.frame.size, true) }
        changed = false
        lit = bounds.contains(convert(event.locationInWindow, from: nil))
    }

    @objc private func resetSize() { (window as? GlassPanel)?.onResetSize?() }
}
