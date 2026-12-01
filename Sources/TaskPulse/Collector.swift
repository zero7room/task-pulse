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
    private var hosts = [String: (pid: Int32, startedAt: TimeInterval)]()
    private static let dismissalsKey = "dismissedClaudeSubagents"
    private let defaults: UserDefaults
    private var dismissedChildren: [String: TimeInterval]
    private var quietChildren: [String: TimeInterval] = [:]
    private let clock: () -> Date

    init(environment: [String: String] = ProcessInfo.processInfo.environment, clock: @escaping () -> Date = Date.init,
         defaults: UserDefaults = .standard) {
        home = environment["TASKPULSE_CODEX_HOME"].map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
        agy = AGYSessions.Client.allCases.map { AGYSessions(client: $0, environment: environment) }
        scanner = LockScanner(home: home, agySessions: agy)
        codex = CodexSessions(home: home)
        claude = ClaudeCollector(environment: environment)
        daemon = DaemonClient(path: environment["TASKPULSE_DAEMON_SOCK"] ??
                              home.appendingPathComponent("app-server-control/app-server-control.sock").path)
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
            let states = try codex.poll(open: candidates.mapValues(\.openRollouts), now: clock(),
                                        includingSubagents: includingSubagents, subagentOnly: provisional)
            let confirmed = candidates.filter { owners[$0.key] != nil || states[$0.key]?.meta.isSubagent == true }
            let monitored = states.filter { scanner.rolloutOwners[$0.key] == nil || confirmed[$0.key] != nil }
            let list = summary.collect(states: monitored, owners: confirmed, daemon: status,
                                       titles: codex.titles, now: clock().timeIntervalSince1970)
            tasks = list.tasks
            interrupted = list.interrupted
            codex.retain(Set(candidates.keys).union(interrupted.map(\.threadId)))
        } catch { readable = false }
        // 003: Claude sessions are a separate source; an unreadable ~/.claude only affects its own rows.
        let claudeList = claude.collect(now: clock().timeIntervalSince1970, includingSubagents: includingSubagents)
        let now = clock().timeIntervalSince1970
        tasks += claudeList.tasks
        interrupted += claudeList.interrupted
        var agyReadable = true
        for index in agy.indices {
            let hosts = scanner.agyHosts[agy[index].client] ?? [:]
            do {
                let list = try agy[index].poll(hosts: hosts, now: now, includingSubagents: includingSubagents)
                tasks += list.tasks
                interrupted += list.interrupted
            } catch { agyReadable = false }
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
                        agyReadable: agyReadable)
    }

    /// PID and process start recorded when `threadId` was last collected (004: guards against PID reuse).
    func host(of threadId: String) -> (pid: Int32, startedAt: TimeInterval)? {
        hostsLock.lock()
        defer { hostsLock.unlock() }
        return hosts[threadId]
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
        return visible
    }

    // 004: fill pid, orphan reasons and controls. Rows without a lock owner (Claude) bring their own pid.
    private func manage(_ rows: [TaskRow], owners: [String: LockOwner]) -> [TaskRow] {
        var facts = [String: HostFacts]()
        var recorded = [String: (pid: Int32, startedAt: TimeInterval)]()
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
                    known.terminalAttached = scanner.clients.contains { $0.matches(threadId: row.threadId, cwd: row.cwd) }
                }
                facts[row.threadId] = known
            } else if let pid = row.pid {
                facts[row.threadId] = LockScanner.facts(pid: pid)
            }
            if let pid = row.pid, let start = facts[row.threadId]?.startedAt {
                recorded[row.threadId] = (pid, start)
                row.hostStartedAt = start
            }
            return row
        }
        hostsLock.lock()
        hosts = recorded
        hostsLock.unlock()
        return management.annotate(rows, facts: facts, now: clock().timeIntervalSince1970)
    }

}
