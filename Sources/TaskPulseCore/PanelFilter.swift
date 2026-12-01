import Foundation

/// Live search and attention-only filter for the task panel (012).
/// Pure core logic: does not change menu bar counts, `--snapshot`, or persistence.
public struct PanelFilter: Equatable, Sendable {
    public var query: String
    public var attentionOnly: Bool

    public init(query: String = "", attentionOnly: Bool = false) {
        self.query = query
        self.attentionOnly = attentionOnly
    }

    public var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var isActive: Bool {
        attentionOnly || !trimmedQuery.isEmpty
    }

    public mutating func clear() {
        query = ""
        attentionOnly = false
    }

    /// True when `row` directly satisfies both `attentionOnly` and every whitespace-separated token in `query`.
    public func matches(_ row: TaskRow) -> Bool {
        if attentionOnly, !(row.waiting || !row.orphanReasons.isEmpty) {
            return false
        }
        let trimmed = trimmedQuery
        guard !trimmed.isEmpty else { return true }
        let tokens = trimmed.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        let fields = [
            row.title,
            row.cwd,
            row.activity,
            row.source,
            row.agent.displayName,
            row.agent.rawValue,
            row.orphanReasons.joined(separator: " "),
        ]
        return tokens.allSatisfy { token in
            fields.contains { $0.localizedCaseInsensitiveContains(token) }
        }
    }

    /// Filters `tasks` in original order. When a subagent matches, its active ancestor chain
    /// in `tasks` is retained so column grouping keeps parent-child structure intact.
    public func apply(to tasks: [TaskRow]) -> [TaskRow] {
        guard isActive else { return tasks }
        let byID = Dictionary(tasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var included = Set<String>()
        var matchedSubagents: [TaskRow] = []

        for row in tasks where matches(row) {
            included.insert(row.id)
            if row.isSubagent {
                matchedSubagents.append(row)
            }
        }

        for row in matchedSubagents {
            var current = row
            var visited: Set<String> = [row.id]
            while let parentID = current.parentThreadID, visited.insert(parentID).inserted {
                guard let parent = byID[parentID] else { break }
                included.insert(parent.id)
                if !parent.isSubagent { break }
                current = parent
            }
        }

        return tasks.filter { included.contains($0.id) }
    }
}
