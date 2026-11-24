import Foundation
import TaskPulseCore

// A Collector belongs to a single polling queue.
final class Collector {
    private struct Watched {
        let url: URL
        var reader: RolloutReader
        var lost = false
    }
    private let home: URL
    private var scanner: LockScanner
    private let daemon: DaemonClient
    private var catalog = RolloutCatalog()
    private var watched = [String: Watched]()
    private var names = ThreadNames()
    private var summary = TaskSummary()
    private let claude: ClaudeCollector
    private var management = TaskManagement()
    private let hostsLock = NSLock()
    private var hosts = [String: (pid: Int32, startedAt: TimeInterval)]()
    private let clock: () -> Date

    init(environment: [String: String] = ProcessInfo.processInfo.environment, clock: @escaping () -> Date = Date.init) {
        home = environment["TASKPULSE_CODEX_HOME"].map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
        scanner = LockScanner(home: home)
        claude = ClaudeCollector(environment: environment)
        daemon = DaemonClient(path: environment["TASKPULSE_DAEMON_SOCK"] ??
                              home.appendingPathComponent("app-server-control/app-server-control.sock").path)
        self.clock = clock
    }

    func collect() -> Snapshot {
        let start = DispatchTime.now().uptimeNanoseconds
        let owners = scanner.owners()
        let daemonIDs = Set(owners.compactMap { $0.value.hosting == .daemon ? $0.key : nil })
        let status = daemon.status(for: daemonIDs)
        var readable = true
        var tasks: [TaskRow] = []
        var interrupted: [InterruptedRow] = []
        do {
            let root = home.appendingPathComponent("sessions")
            _ = try FileManager.default.contentsOfDirectory(atPath: root.path)
            var missing = Set<String>()
            for (id, owner) in owners {
                if let found = readLocked(id, candidates: RolloutCatalog.newestFirst(owner.openRollouts)) {
                    watched[id] = found
                } else {
                    missing.insert(id)
                }
            }
            if !missing.isEmpty {
                try catalog.refresh(root: root, now: clock(), ids: missing)
                for id in missing {
                    watched[id] = readLocked(id, candidates: catalog.candidates(for: id))
                }
            }
            try? names.update(from: home.appendingPathComponent("session_index.jsonl"))
            // Drain the last bytes once on lock loss. A normal completion and process
            // exit often both happen between two polls.
            for (id, var previous) in watched where owners[id] == nil && !previous.lost {
                try? previous.reader.update(from: previous.url, expectedID: id, allowColdStart: false)
                previous.lost = true
                watched[id] = previous
            }
            let states = watched.compactMapValues { $0.reader.state }
            let list = summary.collect(states: states, owners: owners, daemon: status,
                                       titles: names.titles, now: clock().timeIntervalSince1970)
            tasks = list.tasks
            interrupted = list.interrupted
            let visibleLosses = Set(interrupted.map(\.threadId))
            watched = watched.filter { owners[$0.key] != nil || visibleLosses.contains($0.key) }
        } catch { readable = false }
        // 003: Claude sessions are a separate source; an unreadable ~/.claude only affects its own rows.
        let claudeList = claude.collect(now: clock().timeIntervalSince1970)
        tasks = (tasks + claudeList.tasks).sorted {
            if $0.waiting != $1.waiting { return $0.waiting }
            return ($0.startedAt, $0.threadId) < ($1.startedAt, $1.threadId)
        }
        interrupted = (interrupted + claudeList.interrupted).sorted {
            ($0.interruptedAt, $0.threadId) > ($1.interruptedAt, $1.threadId)
        }
        tasks = manage(tasks, owners: owners)
        let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        return Snapshot(tasks: tasks, interrupted: interrupted, sessionsReadable: readable, daemon: status.label,
                        collectMs: (ms * 100).rounded() / 100, claudeReadable: claudeList.readable)
    }

    /// PID and process start recorded when `threadId` was last collected (004: guards against PID reuse).
    func host(of threadId: String) -> (pid: Int32, startedAt: TimeInterval)? {
        hostsLock.lock()
        defer { hostsLock.unlock() }
        return hosts[threadId]
    }

    // 004: fill pid, orphan reasons and controls. Rows without a lock owner (Claude) bring their own pid.
    private func manage(_ rows: [TaskRow], owners: [String: LockOwner]) -> [TaskRow] {
        var facts = [String: HostFacts]()
        var recorded = [String: (pid: Int32, startedAt: TimeInterval)]()
        let rows = rows.map { row -> TaskRow in
            var row = row
            if row.agent == .codex, let owner = owners[row.threadId] {
                row.pid = owner.pid
                var known = owner.facts
                if owner.hosting == .daemon {
                    known.terminalAttached = scanner.clients.contains { $0.matches(threadId: row.threadId, cwd: row.cwd) }
                }
                facts[row.threadId] = known
            } else if let pid = row.pid {
                facts[row.threadId] = LockScanner.facts(pid: pid)
            }
            if let pid = row.pid, let start = facts[row.threadId]?.startedAt { recorded[row.threadId] = (pid, start) }
            return row
        }
        hostsLock.lock()
        hosts = recorded
        hostsLock.unlock()
        return management.annotate(rows, facts: facts, now: clock().timeIntervalSince1970)
    }

    private func readLocked(_ id: String, candidates: [URL]) -> Watched? {
        for url in candidates {
            var reader = watched[id]?.url == url ? watched[id]!.reader : RolloutReader()
            do {
                try reader.update(from: url, expectedID: id)
                if reader.state?.meta.id == id { return Watched(url: url, reader: reader) }
            } catch { continue }
        }
        return nil
    }
}
