import AppKit
import Carbon.HIToolbox
import Observation
import SwiftUI
import TaskPulseCore

@Observable final class Monitor {
    private(set) var snapshot: Snapshot?
    private(set) var menu = MenuStatus(nil)
    /// True while the panel is on screen. Hidden panels render nothing, so no timers run.
    var panelVisible = false
    /// Times of new rollout records seen in the last 90 seconds (any task). Drives the header pulse.
    private(set) var pulses: [TimeInterval] = []
    @ObservationIgnored private var lastEvents: [String: TimeInterval] = [:]
    @ObservationIgnored var onMenuChange: ((MenuStatus) -> Void)?
    @ObservationIgnored var onSnapshotChange: (() -> Void)?
    @ObservationIgnored private let timer: DispatchSourceTimer
    /// 004: task controls check PIDs against what this collector last saw.
    @ObservationIgnored let collector: Collector

    init() {
        let queue = DispatchQueue(label: "local.taskpulse.collect", qos: .utility)
        let collector = Collector()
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
                onSnapshotChange?()
                let label = MenuStatus(next)
                if menu != label {
                    menu = label
                    onMenuChange?(label)
                }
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
            if let demo = PanelPreview.liveDemo { PanelView(snapshot: demo.snapshot, pulses: demo.pulses) }
            else { PanelView(snapshot: monitor.snapshot, pulses: monitor.pulses) }
        } else {
            Color.clear.frame(width: 400, height: 1)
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

    func applicationDidFinishLaunching(_ notification: Notification) {
        let key = "NSStatusItem Preferred Position \(Self.autosaveName)"
        if UserDefaults.standard.object(forKey: key) == nil {
            UserDefaults.standard.set(Self.initialPosition, forKey: key)
        }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = Self.autosaveName
        item.behavior = []
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        item.button?.imagePosition = .imageLeading
        update(monitor.menu)
        monitor.onMenuChange = { [weak self] in self?.update($0) }
        lan = LANService()
        lan?.update(monitor.snapshot)
        monitor.onSnapshotChange = { [weak self] in
            guard let self else { return }
            // 005: a hidden panel skips its model and window work; LAN and notifications always run.
            PanelWork.perform(PanelWork.plan(panelVisible: monitor.panelVisible)) { item in
                switch item {
                case .pushLAN: self.lan?.update(self.monitor.snapshot)
                case .evaluateNotifications: self.notifier.update(self.monitor.snapshot)
                // LivePanel builds the model from the observed snapshot under the same plan.
                case .buildPanelModel: break
                // Grow or shrink with the task list while keeping the top edge under the menu bar.
                case .fitWindow: DispatchQueue.main.async { [weak self] in self?.refit() }
                }
            }
        }

        panel = GlassPanel(content: LivePanel(monitor: monitor).environment(lan).environment(notifier)
            .environment(\.panelActions, actions.panelActions).environment(actions))
        panel.onClose = { [weak self] in self?.hide() }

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
        button.title = menu.suffix
        button.setAccessibilityLabel(menu.accessibilityLabel)
        button.toolTip = menu.accessibilityLabel + "（⌃⌥⌘T 打开）"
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

    @objc private func togglePanel() {
        // A click on the status item first takes key focus away from the panel and hides it.
        if panel.isVisible { hide() } else if Date().timeIntervalSince(hiddenAt) > 0.3 { show() }
    }

    private func refit() {
        // The panel follows its own content with the top edge fixed; this only catches up
        // if a height report is still pending.
        guard panel.isVisible else { return }
        panel.fit()
    }
    @objc private func showFromElsewhere() { show() }
    @objc private func hideFromElsewhere() { hide() }

    func show() {
        guard !panel.isVisible else { return }
        // The hidden panel renders nothing; switch the content on first and position the window
        // on the next run-loop turn, once it has its real height (otherwise it is measured empty).
        monitor.panelVisible = true
        DispatchQueue.main.async { [weak self] in self?.present() }
    }

    private func present() {
        guard monitor.panelVisible else { return }
        panel.fit()
        let size = panel.frame.size
        let screen = item.button?.window?.screen ?? NSScreen.main ?? NSScreen.screens[0]
        let visible = screen.visibleFrame
        var origin: NSPoint
        if itemVisible, let anchor = item.button?.window?.frame {
            // Centered under the status item, kept inside the screen.
            origin = NSPoint(x: anchor.midX - size.width / 2, y: anchor.minY - 6 - size.height)
        } else {
            origin = NSPoint(x: visible.maxX - size.width - 10, y: visible.maxY - 6 - size.height)
        }
        origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
        panel.setFrameOrigin(origin)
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
    private let hosting: PanelHostingView
    /// Height the content last asked for.
    private var wantedHeight: CGFloat = 0

    init<Content: View>(content: Content) {
        // The content reports its own height, so the window follows rows that expand in place.
        let relay = HeightRelay()
        // It is pinned to the top of the hosting view, so it never shifts when the two sizes
        // differ for a moment, and the report is handled at once, not on a later run-loop turn:
        // the window frame and the new layout then reach the screen in the same commit.
        // fixedSize: the content is always measured at its own ideal height, never stretched to
        // the window, so the report cannot echo the window height back (no feedback loop).
        hosting = PanelHostingView(rootView: AnyView(content
            .fixedSize(horizontal: false, vertical: true)
            .background(GeometryReader { proxy in
                Color.clear.preference(key: PanelHeightKey.self, value: proxy.size.height)
            })
            .onPreferenceChange(PanelHeightKey.self) { height in relay.onChange?(height) }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)))
        hosting.sizingOptions = []
        super.init(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .statusBar
        hasShadow = true
        isOpaque = false
        backgroundColor = .clear
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        appearance = NSAppearance(named: .darkAqua)

        let glass = NSVisualEffectView()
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
        let tint = NSView()
        tint.wantsLayer = true
        let wash = CAGradientLayer()
        wash.colors = [NSColor(srgbRed: 0.062, green: 0.066, blue: 0.078, alpha: 0.76).cgColor,
                       NSColor(srgbRed: 0.027, green: 0.029, blue: 0.035, alpha: 0.86).cgColor]
        wash.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        wash.frame = tint.bounds
        tint.layer?.addSublayer(wash)
        tint.translatesAutoresizingMaskIntoConstraints = false
        hosting.translatesAutoresizingMaskIntoConstraints = false
        glass.addSubview(tint)
        glass.addSubview(hosting)
        NSLayoutConstraint.activate([
            tint.leadingAnchor.constraint(equalTo: glass.leadingAnchor),
            tint.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
            tint.topAnchor.constraint(equalTo: glass.topAnchor),
            tint.bottomAnchor.constraint(equalTo: glass.bottomAnchor),
            hosting.leadingAnchor.constraint(equalTo: glass.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: glass.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: glass.bottomAnchor),
        ])
        contentView = glass
        relay.onChange = { [weak self] height in
            guard let self else { return }
            wantedHeight = height
            // Inside a layout pass the frame is changed right after it (see afterLayout).
            if !hosting.inLayout { followContent() }
        }
        hosting.afterLayout = { [weak self] in self?.followContent() }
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

    /// Sets the window to the height the content asked for, top edge fixed. A row that
    /// expands animates its own height frame by frame (RevealLayout), so this runs once per
    /// frame of that animation and the window grows with the content.
    private func followContent() {
        let height = max(60, wantedHeight.rounded(.up))
        guard isVisible, wantedHeight > 1, abs(frame.height - height) > 0.5 else { return }
        setFrame(NSRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height), display: false)
        relayout()
    }

    /// Lays the content out at the window's current size. A frame change made inside a layout
    /// pass is not guaranteed a second pass, which left stale content on screen; so force one,
    /// right away when possible, otherwise as soon as the current pass ends.
    private func relayout() {
        if hosting.inLayout {
            DispatchQueue.main.async { [weak self] in self?.relayout() }
            return
        }
        hosting.needsLayout = true
        contentView?.layoutSubtreeIfNeeded()
        displayIfNeeded()
    }

    /// Self-heal: if the window, the hosting view and the content disagree on height, fix it.
    /// Called on every snapshot change while visible.
    func reconcile() {
        guard isVisible else { return }
        let height = max(60, wantedHeight.rounded(.up))
        if wantedHeight > 1, abs(frame.height - height) > 0.5 { followContent(); return }
        if abs(hosting.frame.height - (contentView?.bounds.height ?? hosting.frame.height)) > 0.5 { relayout() }
    }

    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onClose?() }
    override func resignKey() {
        super.resignKey()
        onClose?()
    }

    /// Size the window to the SwiftUI content.
    func fit() {
        // On screen the content's own report is authoritative and the top edge stays put.
        if isVisible { reconcile(); return }
        // Measure with the hosting view's size constraints on, then drop them again: left on,
        // they are recomputed on every clock tick of the open panel (a quarter of its CPU).
        hosting.sizingOptions = [.intrinsicContentSize]
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        hosting.sizingOptions = []
        setContentSize(NSSize(width: 400, height: max(60, size.height)))
    }
}

/// Tells the panel when a layout pass has finished, so a height change found during the
/// pass is applied before anything is drawn.
private final class PanelHostingView: NSHostingView<AnyView> {
    private(set) var inLayout = false
    var afterLayout: (() -> Void)?

    override func layout() {
        inLayout = true
        super.layout()
        inLayout = false
        afterLayout?()
    }
}

private final class HeightRelay {
    var onChange: ((CGFloat) -> Void)?
}

private struct PanelHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
