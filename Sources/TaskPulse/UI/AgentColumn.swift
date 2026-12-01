import Foundation
import TaskPulseCore

struct PanelViewport: Equatable {
    static let preferredWidth: CGFloat = 1200
    static let preferredHeight: CGFloat = 820
    static let minimumWidth: CGFloat = 780
    static let minimumHeight: CGFloat = 420
    var width: CGFloat = preferredWidth
    var height: CGFloat = preferredHeight

    init() {}
    init(size: CGSize) {
        width = size.width
        height = size.height
    }

    init(visibleFrame: CGRect, rowDepth: Int = 6, preferredSize: CGSize? = nil) {
        let automaticHeight = rowDepth == 0 ? Self.minimumHeight : min(Self.preferredHeight, 438 + 64 * CGFloat(rowDepth))
        width = Self.bounded(preferredSize?.width ?? Self.preferredWidth, min: Self.minimumWidth, max: visibleFrame.width - 16)
        height = Self.bounded(preferredSize?.height ?? automaticHeight, min: Self.minimumHeight, max: visibleFrame.height - 16)
    }

    // MARK: Layout
    // Every size-dependent choice in the panel reads these, so views, previews and checks agree.

    static let lanePadding: CGFloat = 10
    static let laneGap: CGFloat = 9
    /// Narrowest a column with tasks may get before the three columns scroll sideways.
    static let minimumLane: CGFloat = 238
    /// An empty column keeps its header and note in this width while the others have tasks.
    static let idleLane: CGFloat = 196

    /// A row at least this wide shows its quick controls inline; narrower rows use one menu.
    static let inlineControlsRow: CGFloat = 340
    /// Indent of a subagent row inside its column (guide line + row inset).
    static let childIndent: CGFloat = 41

    /// Width shared by the three columns.
    var laneSpace: CGFloat { width - 2 * Self.lanePadding - 2 * Self.laneGap }
    var showsPulse: Bool { width >= 620 }
    /// The trace keeps a fixed width at the right; the header takes the rest from the left edge.
    var pulseWidth: CGFloat { min(420, max(180, width - 560)) }

    /// Depth used for the automatic height: the longest column, counting interrupted entries.
    /// No snapshot yet counts as one row so the loading note has room.
    static func rowDepth(for snapshot: Snapshot?) -> Int {
        guard let snapshot else { return 1 }
        let active = Dictionary(grouping: snapshot.tasks, by: \.agent).mapValues(\.count)
        let interrupted = Dictionary(grouping: snapshot.interrupted, by: \.agent).mapValues(\.count)
        return active.merging(interrupted, uniquingKeysWith: +).values.max() ?? 0
    }
    var metricColumns: Int { width < 680 ? 2 : 4 }
    var compactDetail: Bool { width < 720 }
    /// Short panels keep the task columns tall: metrics drop their detail line, the header its eyebrow.
    var compactHeight: Bool { height < 560 }

    /// Column widths. Columns with tasks share what empty ones do not need; when that would
    /// not help (all busy, all empty, or too narrow) the three stay equal.
    static func laneWidths(available: CGFloat, populated: [Bool]) -> [CGFloat] {
        guard !populated.isEmpty else { return [] }
        let equal = max(minimumLane, available / CGFloat(populated.count))
        let idle = populated.filter { !$0 }.count
        guard idle > 0, idle < populated.count else { return populated.map { _ in equal } }
        let busy = (available - CGFloat(idle) * idleLane) / CGFloat(populated.count - idle)
        guard busy >= equal else { return populated.map { _ in equal } }
        return populated.map { $0 ? busy : idleLane }
    }

    enum Corner { case left, right }

    static func resizedFrame(_ initial: CGRect, by movement: CGSize, corner: Corner, in visible: CGRect) -> CGRect {
        let leading = corner == .left
        let fixedX = leading ? initial.maxX : initial.minX
        let availableWidth = leading ? fixedX - visible.minX - 8 : visible.maxX - fixedX - 8
        let availableHeight = initial.maxY - visible.minY - 8
        let width = bounded(initial.width + (leading ? -movement.width : movement.width),
                            min: minimumWidth, max: availableWidth)
        let height = bounded(initial.height - movement.height, min: minimumHeight, max: availableHeight)
        return CGRect(x: leading ? fixedX - width : fixedX, y: initial.maxY - height, width: width, height: height)
    }

    private static func bounded(_ value: CGFloat, min minimum: CGFloat, max maximum: CGFloat) -> CGFloat {
        min(max(value, minimum), max(1, maximum))
    }

    func frame(in visible: CGRect, below anchor: CGRect?) -> CGRect {
        let x = anchor.map { $0.midX - width / 2 } ?? (visible.maxX - width - 8)
        let y = (anchor?.minY ?? visible.maxY) - height - 6
        return CGRect(x: min(max(x, visible.minX + 8), max(visible.minX, visible.maxX - width - 8)),
                      y: min(max(y, visible.minY + 8), max(visible.minY, visible.maxY - height - 8)),
                      width: width, height: height)
    }
}

struct AgentTaskGroup: Identifiable {
    enum ID: Hashable {
        case parent(String)
        case unassigned(AgentKind)
    }

    let id: ID
    let parent: PanelRow?
    let title: String
    let children: [PanelRow]

    var rows: [PanelRow] { parent.map { [$0] + children } ?? children }
    var waitingChildren: Int { children.filter { $0.group == .waiting }.count }
    var priority: PanelGroup { rows.map(\.group).min() ?? .running }

    func visibleTasks(collapsed: Set<ID>) -> [TaskRow] {
        if collapsed.contains(id) { return parent.map { [$0.task] } ?? [] }
        return rows.map(\.task)
    }
}

struct AgentColumn {
    struct Section: Identifiable {
        let id: PanelGroup
        let title: String?
        let groups: [AgentTaskGroup]
    }

    let agent: AgentKind
    let count: Int
    let sections: [Section]
    let groupsWithoutActiveParent: [AgentTaskGroup]
    var groups: [AgentTaskGroup] { sections.flatMap(\.groups) + groupsWithoutActiveParent }
    var rows: [TaskRow] { groups.flatMap { $0.rows.map(\.task) } }
    var waitingCount: Int { groups.flatMap(\.rows).filter { $0.group == .waiting }.count }

    func visibleTasks(collapsed: Set<AgentTaskGroup.ID>) -> [TaskRow] {
        groups.flatMap { $0.visibleTasks(collapsed: collapsed) }
    }

    static func all(in snapshot: Snapshot?, now: TimeInterval) -> [Self] {
        let tasks = Dictionary(grouping: snapshot?.tasks ?? [], by: \.agent)
        return AgentKind.allCases.map { Self(agent: $0, tasks: tasks[$0, default: []], now: now) }
    }

    private init(agent: AgentKind, tasks: [TaskRow], now: TimeInterval) {
        self.agent = agent
        count = tasks.filter(TaskManagement.isCounted).count
        let ordered = PanelModel(tasks: tasks, now: now).rows
        let byID = Dictionary(ordered.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var childrenByParent: [String: [PanelRow]] = [:]
        var parentTitles: [String: String] = [:]
        var unassigned: [PanelRow] = []
        for row in ordered where row.task.isSubagent {
            if let parent = Self.rootParent(for: row, in: byID) {
                childrenByParent[parent.id, default: []].append(row)
                if parentTitles[parent.id] == nil { parentTitles[parent.id] = parent.title }
            } else {
                unassigned.append(row)
            }
        }

        let active = ordered.filter { !$0.task.isSubagent }.map { row in
            AgentTaskGroup(id: .parent(row.id), parent: row, title: row.task.title,
                           children: childrenByParent.removeValue(forKey: row.id) ?? [])
        }
        let byPriority = Dictionary(grouping: active, by: \.priority)
        let priorities = PanelGroup.allCases.filter { byPriority[$0] != nil }
        sections = priorities.map { priority in
            let groups = byPriority[priority, default: []]
            let count = groups.flatMap(\.rows).filter { $0.group == priority }.count
            return Section(id: priority, title: priorities == [.running] ? nil : "\(priority.name) \(count)", groups: groups)
        }
        var remaining = childrenByParent.keys.sorted().map { id in
            let session = id.split(separator: "/").dropFirst().first.map(String.init) ?? id
            let title = parentTitles[id].map { "上级 · \($0)" } ?? "上级会话 · \(session.prefix(8))"
            return AgentTaskGroup(id: .parent(id), parent: nil, title: title,
                                  children: childrenByParent[id, default: []])
        }
        if !unassigned.isEmpty {
            remaining.append(AgentTaskGroup(id: .unassigned(agent), parent: nil, title: "归属未确认", children: unassigned))
        }
        groupsWithoutActiveParent = remaining
    }

    /// Follow explicit links to the main task, keeping the child list flat.
    private static func rootParent(for row: PanelRow, in byID: [String: PanelRow]) -> (id: String, title: String?)? {
        var current = row
        var visited: Set<String> = [row.id]
        while let id = current.task.parentThreadID, visited.insert(id).inserted {
            guard let parent = byID[id] else { return (id, current.task.parentTitle) }
            if !parent.task.isSubagent { return (id, parent.task.title) }
            current = parent
        }
        return nil
    }
}
