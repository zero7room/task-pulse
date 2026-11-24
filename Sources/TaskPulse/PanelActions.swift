import SwiftUI
import TaskPulseCore

/// Contract between the panel UI and task management (004).
/// The UI calls `perform` when the user picks a control on a row (after its own confirmation
/// for `.terminate`); AppDelegate injects the real implementation. Default does nothing.
struct PanelActions {
    var perform: (TaskControl, TaskRow) -> Void = { _, _ in }
}

private struct PanelActionsKey: EnvironmentKey { static let defaultValue = PanelActions() }

extension EnvironmentValues {
    var panelActions: PanelActions {
        get { self[PanelActionsKey.self] }
        set { self[PanelActionsKey.self] = newValue }
    }
}
