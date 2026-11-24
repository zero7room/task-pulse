import AppKit
import Carbon.HIToolbox
import Observation
import TaskPulseCore

/// Selection, expansion and the terminate confirmation for the open panel.
/// Lives only while the panel is visible; a reopened panel starts clean.
@Observable final class PanelInteraction {
    /// Row under the pointer or chosen with the arrow keys.
    var selected: String?
    /// Row whose details and controls are shown.
    var expanded: String?
    /// Row showing the "end process" confirmation.
    var confirming: String?
    /// Control just sent for a row; shown as a short acknowledgement.
    private(set) var sent: Sent?

    struct Sent: Equatable {
        let row: String
        let control: TaskControl
    }

    @ObservationIgnored var rows: [TaskRow] = []
    @ObservationIgnored var perform: (TaskControl, TaskRow) -> Void = { _, _ in }
    @ObservationIgnored private var keyMonitor: Any?
    @ObservationIgnored private var byKeyboard = false

    init(selected: String? = nil, expanded: String? = nil, confirming: String? = nil) {
        self.selected = selected
        self.expanded = expanded
        self.confirming = confirming
    }

    // MARK: Pointer

    func hover(_ id: String, inside: Bool) {
        if inside {
            byKeyboard = false
            selected = id
        } else if selected == id, !byKeyboard {
            selected = nil
        }
    }

    func toggle(_ id: String) {
        if expanded == id {
            expanded = nil
            confirming = nil
        } else {
            expanded = id
            selected = id
            confirming = nil
        }
    }

    /// Runs a control from a button or a shortcut. Ending a process only opens the confirmation.
    func request(_ control: TaskControl, on row: TaskRow) {
        guard row.controls.contains(control) else { return }
        if control == .terminate {
            expanded = row.id
            selected = row.id
            confirming = row.id
            return
        }
        send(control, row)
    }

    func confirmTerminate(_ row: TaskRow) {
        guard confirming == row.id, row.controls.contains(.terminate) else { return }
        confirming = nil
        send(.terminate, row)
    }

    private func send(_ control: TaskControl, _ row: TaskRow) {
        perform(control, row)
        let mark = Sent(row: row.id, control: control)
        sent = mark
        // One-shot: the acknowledgement clears itself; nothing keeps running.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            if self?.sent == mark { self?.sent = nil }
        }
    }

    /// Drops state that points at rows which have gone.
    func reconcile(_ rows: [TaskRow]) {
        self.rows = rows
        let ids = Set(rows.map(\.id))
        if let selected, !ids.contains(selected) { self.selected = nil }
        if let expanded, !ids.contains(expanded) { self.expanded = nil }
        if let confirming, rows.first(where: { $0.id == confirming })?.controls.contains(.terminate) != true {
            self.confirming = nil
        }
    }

    // MARK: Keyboard
    // A local monitor only runs when this app receives a key, so it costs nothing while idle.

    func startKeys() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window is GlassPanel else { return event }
            return handle(event) ? nil : event
        }
    }

    func stopKeys() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    deinit { stopKeys() }

    /// True when the key was used here. Esc falls through to close the panel when nothing is open.
    private func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let command = flags == .command
        let current = rows.first { $0.id == selected }
        switch Int(event.keyCode) {
        case kVK_DownArrow where flags.isEmpty: move(1); return true
        case kVK_UpArrow where flags.isEmpty: move(-1); return true
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if let id = confirming, let row = rows.first(where: { $0.id == id }) {
                // Plain Return never ends a process; it takes ⌘↩.
                if command { confirmTerminate(row) }
                return true
            }
            guard flags.isEmpty, let current else { return false }
            toggle(current.id)
            return true
        case kVK_Space where flags.isEmpty:
            guard confirming == nil, let current else { return false }
            toggle(current.id)
            return true
        case kVK_Escape:
            if confirming != nil { confirming = nil; return true }
            if expanded != nil { expanded = nil; return true }
            return false
        case kVK_ANSI_O where command:
            guard let current else { return false }
            request(.reveal, on: current); return true
        case kVK_ANSI_Period where command:
            guard let current else { return false }
            request(.interrupt, on: current); return true
        case kVK_Delete where command:
            guard let current else { return false }
            request(.terminate, on: current); return true
        default:
            return false
        }
    }

    private func move(_ step: Int) {
        guard !rows.isEmpty else { return }
        byKeyboard = true
        confirming = nil
        guard let selected, let index = rows.firstIndex(where: { $0.id == selected }) else {
            self.selected = step > 0 ? rows.first?.id : rows.last?.id
            return
        }
        let next = min(max(index + step, 0), rows.count - 1)
        self.selected = rows[next].id
        // Details follow the selection once the user has opened any.
        if expanded != nil { expanded = rows[next].id }
    }
}

extension TaskControl {
    var title: String {
        switch self {
        case .interrupt: return "中断本轮"
        case .terminate: return "结束进程"
        case .reveal: return "打开所在窗口"
        }
    }
    var sentTitle: String {
        switch self {
        case .interrupt: return "已请求中断"
        case .terminate: return "已请求结束"
        case .reveal: return "正在打开"
        }
    }
    var symbol: String {
        switch self {
        case .interrupt: return "stop.fill"
        case .terminate: return "xmark.octagon"
        case .reveal: return "arrow.up.forward.app"
        }
    }
    var shortcut: String {
        switch self {
        case .interrupt: return "⌘."
        case .terminate: return "⌘⌫"
        case .reveal: return "⌘O"
        }
    }
    var explanation: String {
        switch self {
        case .interrupt: return "停止当前这一轮，对话保留"
        case .terminate: return "结束托管这项任务的进程，需再次确认"
        case .reveal: return "把这项任务所在的窗口带到前面"
        }
    }
}
