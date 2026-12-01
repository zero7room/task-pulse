import AppKit
import Carbon.HIToolbox
import Observation
import TaskPulseCore

/// Selection, task details and group disclosure for the panel.
@Observable final class PanelInteraction {
    /// Row under the pointer or chosen with the arrow keys.
    var selected: String?
    /// Row whose details and controls are shown.
    var expanded: String? { didSet { if oldValue != expanded { consoleID = nil } } }
    var consoleID: String?
    /// Row showing the "end process" confirmation.
    var confirming: String?
    /// Control just sent for a row; shown as a short acknowledgement.
    private(set) var sent: Sent?
    private(set) var collapsedGroups: Set<AgentTaskGroup.ID> = []
    /// Whether the panel's live filter/search is currently active.
    var hasActiveFilter = false

    struct Sent: Equatable {
        let row: String
        let control: TaskControl
    }

    @ObservationIgnored private var columns: [[TaskRow]] = []
    private var rows: [TaskRow] { columns.flatMap { $0 } }
    @ObservationIgnored var perform: (TaskControl, TaskRow) -> Void = { _, _ in }
    @ObservationIgnored var isEditingText: () -> Bool = { NSApp.keyWindow?.firstResponder is NSTextView }
    @ObservationIgnored var onFocusFilter: (() -> Void)?
    @ObservationIgnored var onClearFilter: (() -> Void)?
    @ObservationIgnored private var keyMonitor: Any?
    /// True while the selection came from the arrow keys; rows draw a focus ring for it.
    /// Observed, but it only changes on input events, never on the collection cycle.
    private(set) var keyboardSelection = false
    /// Screen position of the pointer at the last arrow key. Injectable for checks.
    @ObservationIgnored var pointer: () -> CGPoint = { NSEvent.mouseLocation }
    @ObservationIgnored private var pointerAtKey: CGPoint?

    /// 1-based position of a task across all visible rows (for the detail view stepper).
    func position(of id: String) -> (index: Int, total: Int)? {
        let all = rows
        guard let idx = all.firstIndex(where: { $0.id == id }) else { return nil }
        return (idx + 1, all.count)
    }

    /// Steps sequentially through all visible rows across columns (Tab / prev-next buttons).
    func step(by delta: Int) {
        let all = rows
        guard !all.isEmpty else { return }
        if !keyboardSelection { keyboardSelection = true }
        pointerAtKey = pointer()
        confirming = nil
        let currentIndex = selected.flatMap { id in all.firstIndex(where: { $0.id == id }) }
        let nextIndex: Int
        if let currentIndex {
            nextIndex = (currentIndex + delta + all.count) % all.count
        } else {
            nextIndex = delta < 0 ? all.count - 1 : 0
        }
        let next = all[nextIndex].id
        selected = next
        if expanded != nil { expanded = next }
    }

    /// Jumps to the next matching task across columns (e.g. clicking the waiting / forgotten badge).
    func focusNext(where predicate: (TaskRow) -> Bool, openIfAlreadySelected: Bool = false) {
        let matching = rows.filter(predicate)
        guard !matching.isEmpty else { return }
        confirming = nil
        consoleID = nil
        if let selected, let current = matching.firstIndex(where: { $0.id == selected }) {
            if openIfAlreadySelected && matching.count == 1 && expanded == nil {
                expanded = selected
                return
            }
            let next = matching[(current + 1) % matching.count].id
            if !keyboardSelection { keyboardSelection = true }
            pointerAtKey = pointer()
            self.selected = next
            if expanded != nil { expanded = next }
        } else {
            let first = matching[0].id
            if !keyboardSelection { keyboardSelection = true }
            pointerAtKey = pointer()
            selected = first
            if expanded != nil { expanded = first }
        }
    }

    /// Jumps to a specific column by 0-based index (1/2/3 keys for Codex/Claude/Antigravity).
    func focusColumn(_ index: Int) {
        guard columns.indices.contains(index), let first = columns[index].first else { return }
        if !keyboardSelection { keyboardSelection = true }
        pointerAtKey = pointer()
        confirming = nil
        selected = first.id
        if expanded != nil { expanded = first.id }
    }

    /// Expands or collapses every collapsible subagent group in a column at once.
    func setGroups(_ groups: [AgentTaskGroup], collapsed: Bool) {
        if collapsed {
            for group in groups {
                collapsedGroups.insert(group.id)
                let children = Set(group.children.map(\.id))
                if let selected, children.contains(selected) { self.selected = group.parent?.id }
                if let expanded, children.contains(expanded) { self.expanded = nil }
                if let confirming, children.contains(confirming) { self.confirming = nil }
            }
        } else {
            for group in groups { collapsedGroups.remove(group.id) }
        }
    }

    init(selected: String? = nil, expanded: String? = nil, confirming: String? = nil, keyboard: Bool = false) {
        self.selected = selected
        self.expanded = expanded
        self.confirming = confirming
        keyboardSelection = keyboard && selected != nil
    }

    // MARK: Pointer

    func hover(_ id: String, inside: Bool) {
        // Arrow keys scroll rows under a resting pointer, which reports hover too. Only a
        // pointer that actually moved takes the selection back from the keyboard.
        if keyboardSelection, let at = pointerAtKey, at == pointer() { return }
        if inside {
            if keyboardSelection { keyboardSelection = false }
            pointerAtKey = nil
            if selected != id { selected = id }
        } else if selected == id, !keyboardSelection {
            selected = nil
        }
    }

    /// Opens the read-only terminal of the task whose details are shown. Not while a
    /// process-ending confirmation is open, so a stray key cannot hide that question.
    @discardableResult func openConsole() -> Bool {
        guard let expanded, confirming == nil else { return false }
        consoleID = expanded
        return true
    }

    func toggle(_ id: String) {
        if expanded == id {
            closeDetails()
        } else {
            expanded = id
            selected = id
            confirming = nil
        }
    }

    func closeDetails() {
        if let expanded { selected = expanded }
        expanded = nil
        confirming = nil
    }

    func toggleGroup(_ group: AgentTaskGroup) {
        if collapsedGroups.remove(group.id) != nil { return }
        collapsedGroups.insert(group.id)
        let children = Set(group.children.map(\.id))
        if let selected, children.contains(selected) { self.selected = group.parent?.id }
        if let expanded, children.contains(expanded) { self.expanded = nil }
        if let confirming, children.contains(confirming) { self.confirming = nil }
    }

    func retainGroups(_ ids: Set<AgentTaskGroup.ID>) {
        let retained = collapsedGroups.intersection(ids)
        if retained != collapsedGroups { collapsedGroups = retained }
    }

    func close() {
        stopKeys()
        reconcile([])
        consoleID = nil
        sent = nil
        hasActiveFilter = false
        if keyboardSelection { keyboardSelection = false }
        pointerAtKey = nil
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
    func reconcile(_ columns: [[TaskRow]]) {
        self.columns = columns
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
        handleKey(keyCode: Int(event.keyCode), modifiers: event.modifierFlags)
    }

    /// Key dispatch extracted for direct unit checks.
    func handleKey(keyCode: Int, modifiers: NSEvent.ModifierFlags) -> Bool {
        let flags = modifiers.intersection([.command, .option, .control, .shift])
        let command = flags == .command
        if consoleID != nil, keyCode != kVK_Escape { return false }

        if expanded == nil && consoleID == nil {
            if keyCode == kVK_ANSI_F && command {
                onFocusFilter?()
                return true
            }
            if keyCode == kVK_ANSI_Slash && flags.isEmpty && !isEditingText() {
                onFocusFilter?()
                return true
            }
        }

        if keyCode == kVK_Escape {
            if consoleID != nil { consoleID = nil; return true }
            if confirming != nil { confirming = nil; return true }
            if expanded != nil { closeDetails(); return true }
            if isEditingText() || hasActiveFilter {
                onClearFilter?()
                return true
            }
            return false
        }

        if isEditingText() { return false }

        let current = rows.first { $0.id == selected }
        switch keyCode {
        case kVK_DownArrow where flags.isEmpty: move(vertical: 1); return true
        case kVK_RightArrow where flags.isEmpty: move(horizontal: 1); return true
        case kVK_LeftArrow where flags.isEmpty: move(horizontal: -1); return true
        case kVK_UpArrow where flags.isEmpty: move(vertical: -1); return true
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
        case kVK_ANSI_T where flags.isEmpty:
            return openConsole()
        case kVK_ANSI_W where flags.isEmpty:
            guard confirming == nil else { return false }
            focusNext(where: \.waiting)
            return true
        case kVK_ANSI_F where flags.isEmpty:
            guard confirming == nil else { return false }
            focusNext(where: { !$0.waiting && !$0.orphanReasons.isEmpty })
            return true
        case kVK_Tab where flags.isEmpty || flags == .shift:
            guard confirming == nil else { return false }
            step(by: flags == .shift ? -1 : 1)
            return true
        case kVK_ANSI_1 where flags.isEmpty:
            guard confirming == nil else { return false }
            focusColumn(0); return true
        case kVK_ANSI_2 where flags.isEmpty:
            guard confirming == nil else { return false }
            focusColumn(1); return true
        case kVK_ANSI_3 where flags.isEmpty:
            guard confirming == nil else { return false }
            focusColumn(2); return true
        case kVK_ANSI_O where command:
            guard let current else { return false }
            request(.reveal, on: current); return true
        case kVK_ANSI_Period where command:
            guard let current else { return false }
            request(.interrupt, on: current); return true
        case kVK_Delete where command:
            guard let current else { return false }
            request(current.controls.contains(.dismiss) ? .dismiss : .terminate, on: current); return true
        default:
            return false
        }
    }

    func move(vertical: Int = 0, horizontal: Int = 0) {
        let populated = columns.filter { !$0.isEmpty }
        guard !populated.isEmpty else { return }
        if !keyboardSelection { keyboardSelection = true }
        pointerAtKey = pointer()
        confirming = nil
        guard let selected, let col = populated.firstIndex(where: { $0.contains { $0.id == selected } }),
              let index = populated[col].firstIndex(where: { $0.id == selected }) else {
            self.selected = (vertical < 0 || horizontal < 0) ? populated.last?.last?.id : populated.first?.first?.id
            return
        }
        let target = populated[min(max(0, col + horizontal), populated.count - 1)]
        let next = target[min(max(0, index + vertical), target.count - 1)].id
        self.selected = next
        if expanded != nil { expanded = next }
    }

}

extension TaskControl {
    var title: String {
        switch self {
        case .interrupt: return "中断本轮"
        case .terminate: return "结束进程"
        case .reveal: return "打开所在窗口"
        case .dismiss: return "从面板移除"
        }
    }
    var sentTitle: String {
        switch self {
        case .interrupt: return "已请求中断"
        case .terminate: return "已请求结束"
        case .reveal: return "正在打开"
        case .dismiss: return "正在移除"
        }
    }
    var symbol: String {
        switch self {
        case .interrupt: return "stop.fill"
        case .terminate: return "xmark.octagon"
        case .reveal: return "arrow.up.forward.app"
        case .dismiss: return "eye.slash"
        }
    }
    var shortcut: String {
        switch self {
        case .interrupt: return "⌘."
        case .terminate: return "⌘⌫"
        case .reveal: return "⌘O"
        case .dismiss: return "⌘⌫"
        }
    }
    var explanation: String {
        switch self {
        case .interrupt: return "停止当前这一轮，对话保留"
        case .terminate: return "结束托管这项任务的进程，需再次确认"
        case .reveal: return "把这项任务所在的窗口带到前面"
        case .dismiss: return "仅隐藏这条监控项，有新记录时自动恢复显示"
        }
    }
}
