/// 005: what one snapshot change does, depending on whether the panel is on screen.
/// A hidden panel renders nothing, so building its model and fitting its window are skipped;
/// the LAN push and the notification decision run every round regardless of the panel.

/// One piece of work done after a snapshot change. Cases are listed in execution order.
public enum PanelWorkItem: String, CaseIterable, Sendable {
    /// Push the snapshot to the LAN service (iPhone and Apple Watch).
    case pushLAN
    /// Let the notifier decide whether a "等你确认" notification is due.
    case evaluateNotifications
    /// Build the panel's display model (`PanelModel`) for rendering.
    case buildPanelModel
    /// Resize the panel window to its content.
    case fitWindow
}

/// Which work items run this round.
public struct PanelWorkPlan: Equatable, Sendable {
    public var fitWindow: Bool
    public var buildPanelModel: Bool
    public var pushLAN: Bool
    public var evaluateNotifications: Bool

    public init(fitWindow: Bool, buildPanelModel: Bool, pushLAN: Bool, evaluateNotifications: Bool) {
        self.fitWindow = fitWindow
        self.buildPanelModel = buildPanelModel
        self.pushLAN = pushLAN
        self.evaluateNotifications = evaluateNotifications
    }

    public func includes(_ item: PanelWorkItem) -> Bool {
        switch item {
        case .pushLAN: pushLAN
        case .evaluateNotifications: evaluateNotifications
        case .buildPanelModel: buildPanelModel
        case .fitWindow: fitWindow
        }
    }

    /// Included items in execution order.
    public var items: [PanelWorkItem] { PanelWorkItem.allCases.filter(includes) }
}

public enum PanelWork {
    /// Plan for one snapshot change.
    public static func plan(panelVisible: Bool) -> PanelWorkPlan {
        PanelWorkPlan(fitWindow: panelVisible, buildPanelModel: panelVisible,
                      pushLAN: true, evaluateNotifications: true)
    }

    /// Runs `action` once for every included item, in `PanelWorkItem` order.
    public static func perform(_ plan: PanelWorkPlan, _ action: (PanelWorkItem) -> Void) {
        for item in plan.items { action(item) }
    }
}

/// Counts how often each work item actually ran. Inject it into `PanelWork.perform`'s action
/// to observe the plan without touching the window, the LAN service or notifications.
public struct PanelWorkTally: Equatable, Sendable {
    public private(set) var counts: [PanelWorkItem: Int] = [:]

    public init() {}

    public mutating func record(_ item: PanelWorkItem) { counts[item, default: 0] += 1 }

    public func count(_ item: PanelWorkItem) -> Int { counts[item] ?? 0 }
}
