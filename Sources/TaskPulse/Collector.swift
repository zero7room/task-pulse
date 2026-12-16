import Foundation
import TaskPulseCore

// A Collector belongs to a single polling queue.
final class Collector {
    private let home: URL
    private var scanner: LockScanner
    private let daemon: DaemonClient
    private var codex: CodexSessions
    private var summary = TaskSummary()
    private let claude: ClaudeCollector
    private var agy: [AGYSessions]
    private var management = TaskManagement()
    private let hostsLock = NSLock()
    private var actionTargets = TaskActionTargets([])
    private var actionSessions: CodexSessions?
    private let threadFiles: (Int32) -> OpenThreadFiles
    private static let dismissalsKey = "dismissedClaudeSubagents"
    private let defaults: UserDefaults
    private var dismissedChildren: [String: TimeInterval]
    private var quietChildren: [String: TimeInterval] = [:]
    private let clock: () -> Date

    init(environment: [String: String] = ProcessInfo.processInfo.environment, clock: @escaping () -> Date = Date.init,
         defaults: UserDefaults = .standard) {
        let paths = AgentPaths(environment)
        home = paths.codex
        agy = AGYSessions.Client.allCases.map { AGYSessions(client: $0, environment: environment) }
        scanner = LockScanner(home: home, agySessions: agy)
        // Bind the immutable path prefixes, not the polling queue's mutable scanner.
        threadFiles = scanner.threadFiles
        codex = CodexSessions(home: home)
        claude = ClaudeCollector(environment: environment)
        daemon = DaemonClient(path: paths.socket)
        self.clock = clock
        self.defaults = defaults
        dismissedChildren = defaults.dictionary(forKey: Self.dismissalsKey) as? [String: TimeInterval] ?? [:]
    }

    func collect(includingSubagents: Bool = true) -> Snapshot {
        let start = DispatchTime.now().uptimeNanoseconds
        let owners = scanner.owners(includingSubagents: includingSubagents)
        let daemonIDs = Set(owners.compactMap { $0.value.hosting == .daemon ? $0.key : nil })
        let status = daemon.status(for: daemonIDs)
        var readable = true
        var tasks: [TaskRow] = []
        var interrupted: [InterruptedRow] = []
        do {
            let candidates = owners.merging(scanner.rolloutOwners) { locked, _ in locked }
            let provisional = Set(scanner.rolloutOwners.keys).subtracting(owners.keys)
            // Cache expiry and the visible interruption must share one deadline.
            let pollTime = clock()
            let states = try codex.poll(open: candidates.mapValues(\.openRollouts), now: pollTime,
                                        includingSubagents: includingSubagents, subagentOnly: provisional)
            let confirmed = candidates.filter { owners[$0.key] != nil || states[$0.key]?.meta.isSubagent == true }
            let lostAt = codex.lostAt
            let monitored = states.filter {
                codex.gaps[$0.key] == nil && (confirmed[$0.key] != nil || lostAt[$0.key] != nil)
            }
            let list = summary.collect(states: monitored, owners: confirmed, daemon: status,
                                       titles: codex.titles, now: pollTime.timeIntervalSince1970, lostAt: lostAt)
            tasks = list.tasks
            interrupted = list.interrupted
            let held = Set(candidates.keys).subtracting(lostAt.keys)
            codex.retain(held.union(interrupted.map(\.threadId)).union(codex.gaps.keys))
        } catch { readable = false }
        // 003: Claude sessions are a separate source; an unreadable ~/.claude only affects its own rows.
        let claudeList = claude.collect(now: clock().timeIntervalSince1970, includingSubagents: includingSubagents)
        let now = clock().timeIntervalSince1970
        tasks += claudeList.tasks
        interrupted += claudeList.interrupted
        var unreadableAGYClients = Set<AGYSessions.Client>()
        for index in agy.indices {
            let hosts = scanner.agyHosts[agy[index].client] ?? [:]
            do {
                let list = try agy[index].poll(hosts: hosts, now: now, includingSubagents: includingSubagents)
                tasks += list.tasks
                interrupted += list.interrupted
            } catch { unreadableAGYClients.insert(agy[index].client) }
        }
        tasks.sort {
            if $0.waiting != $1.waiting { return $0.waiting }
            return ($0.startedAt, $0.threadId) < ($1.startedAt, $1.threadId)
        }
        interrupted.sort { ($0.interruptedAt, $0.threadId) > ($1.interruptedAt, $1.threadId) }
        tasks = visibleRows(manage(tasks, owners: owners))
        let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        return Snapshot(tasks: tasks, interrupted: interrupted, sessionsReadable: readable, daemon: status.label,
                        collectMs: (ms * 100).rounded() / 100, claudeReadable: claudeList.readable,
                        unverifiedClaudeIDs: claudeList.unverifiedIDs, unreadableAGYClients: unreadableAGYClients,
                        codexGaps: codex.gaps)
    }

    /// Recheck the user's selection against the latest collection on the control queue.
    func currentTarget(_ control: TaskControl, on row: TaskRow) -> TaskActionTarget? {
        hostsLock.lock()
        defer { hostsLock.unlock() }
        return actionTargets.current(control, on: row)
    }

    /// A local Codex terminal may finish a turn and start another between polls.
    /// Read off the lock, then recheck the latest inventory in case a poll finished.
    func confirmsTarget(_ control: TaskControl, on row: TaskRow) -> Bool {
        if row.agent == .codex && (row.hosting == .terminal || row.hosting == .exec) {
            let sessions = hostsLock.withLock {
                actionTargets.current(control, on: row) == nil ? nil : actionSessions
            }
            guard let sessions, let pid = row.pid else { return false }
            let files = threadFiles(pid)
            guard files.ids.contains(row.threadId),
                  sessions.confirmsTurn(row, open: files.rollouts(for: row.threadId), now: clock()) else { return false }
        }
        return currentTarget(control, on: row) != nil
    }

    func dismissSubagent(_ row: TaskRow) -> Bool {
        hostsLock.lock()
        defer { hostsLock.unlock() }
        // Verify the user selected the currently quiet revision of this specific child.
        guard quietChildren[row.threadId] == row.lastEventAt else { return false }
        dismissedChildren[row.threadId] = row.lastEventAt
        defaults.set(dismissedChildren, forKey: Self.dismissalsKey)
        return true
    }

    private func visibleRows(_ rows: [TaskRow]) -> [TaskRow] {
        hostsLock.lock()
        defer { hostsLock.unlock() }
        quietChildren.removeAll(keepingCapacity: true)
        var changed = false
        let visible = rows.filter { row in
            guard row.isSubagent, row.agent == .claude else { return true }
            if dismissedChildren[row.threadId] == row.lastEventAt { return false }
            if dismissedChildren.removeValue(forKey: row.threadId) != nil { changed = true }
            if row.controls.contains(.dismiss) { quietChildren[row.threadId] = row.lastEventAt }
            return true
        }
        if changed { defaults.set(dismissedChildren, forKey: Self.dismissalsKey) }
        actionTargets = TaskActionTargets(visible)
        actionSessions = codex
        return visible
    }

    // 004: fill pid, orphan reasons and controls. Rows without a lock owner (Claude) bring their own pid.
    private func manage(_ rows: [TaskRow], owners: [String: LockOwner]) -> [TaskRow] {
        var facts = [String: HostFacts]()
        let rows = rows.map { row -> TaskRow in
            var row = row
            if row.isSubagent {
                if row.agent == .codex { row.transcriptURL = codex.transcriptURL(for: row.threadId) }
                return row
            }
            if row.agent == .codex, let owner = owners[row.threadId] {
                row.pid = owner.pid
                row.transcriptURL = codex.transcriptURL(for: row.threadId)
                var known = owner.facts
                if owner.hosting == .daemon {
                    let matching = scanner.clients.filter { $0.matches(threadId: row.threadId, cwd: row.cwd) }
                    known.terminalAttached = !matching.isEmpty
                    if matching.count == 1 {
                        row.terminalPID = matching[0].pid
                    }
                }
                facts[row.threadId] = known
            } else if let pid = row.pid {
                facts[row.threadId] = LockScanner.facts(pid: pid)
            }
            if row.pid != nil, let start = facts[row.threadId]?.startedAt { row.hostStartedAt = start }
            return row
        }
        return management.annotate(rows, facts: facts, now: clock().timeIntervalSince1970)
    }

}
