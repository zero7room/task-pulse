import Darwin
import Foundation

// Per-poll caches of the two collectors, moved out of the TaskPulse target so their bounds and
// cleanup can be checked without live processes. Both only ever read under the agent homes.

/// Codex side: rollout readers keyed by thread id, the 14-day directory catalog and thread names.
public struct CodexSessions {
    private struct Watched {
        let url: URL
        var reader: RolloutReader
        var lostAt: TimeInterval?
        var drained = false
        var canDrain = true
    }

    // Candidate selection uses identity alone on a read gap. A verified idle file also
    // matters: an older segment must not bring back a turn that already ended.
    private struct LastVerified {
        let url: URL
        var turn: (id: String, start: TimeInterval)?

        init(_ watched: Watched) {
            url = watched.url
            turn = watched.reader.state?.turn.map { ($0.id, $0.startedAt) }
        }

        func accepts(_ candidate: Turn) -> Bool {
            guard let turn, !turn.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !candidate.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            return candidate.id == turn.id ? candidate.startedAt == turn.start : candidate.startedAt > turn.start
        }
    }

    private enum Candidate { case match(Watched), differentID, unavailable(failedReplay: Bool) }
    private let home: URL
    public private(set) var catalog = RolloutCatalog()
    private var watched = [String: Watched]()
    // A locked unreadable main thread keeps a cursor for lock loss only, never a row.
    private var suspended = [String: Watched]()
    /// Missing evidence holds notification edges. Expiry forgets them without an event.
    package enum Gap { case pending, discard }
    package private(set) var gaps = [String: Gap]()
    package var lostAt: [String: TimeInterval] { watched.compactMapValues(\.lostAt) }
    private var unresolved = [String: LastVerified]()
    public private(set) var names = ThreadNames()

    public init(home: URL) {
        self.home = home
    }

    /// Thread ids with a cached rollout reader.
    public var readerIDs: Set<String> { Set(watched.keys).union(suspended.keys) }
    package func transcriptURL(for id: String) -> URL? { gaps[id] == nil ? watched[id]?.url : nil }
    public var readerCount: Int { watched.count + suspended.count }
    public var titles: [String: String] { names.titles }
    /// Bytes read by the cached readers and the names index, cumulative per reader.
    public var bytesRead: UInt64 {
        let base = suspended.values.reduce(names.bytesRead) { $0 + $1.reader.bytesRead }
        return watched.values.reduce(base) { $0 + $1.reader.bytesRead }
    }

    /// One poll. `open` maps every thread id whose lock is held to the rollouts its owner has open.
    /// Throws when the sessions directory cannot be listed.
    public mutating func poll(open: [String: [URL]], now: Date, includingSubagents: Bool = true,
                              subagentOnly: Set<String> = []) throws -> [String: ThreadState] {
        let states = try selectRollouts(open: open, now: now, includingSubagents: includingSubagents, subagentOnly: subagentOnly)
        try? names.update(from: home.appendingPathComponent("session_index.jsonl"))
        return states
    }

    /// Recheck only this host's selection on a copy. Never advance the polling cursor,
    /// drain another thread or update notifications while confirming an action.
    package func confirmsTurn(_ row: TaskRow, open: [URL], now: Date) -> Bool {
        let id = row.threadId
        guard row.agent == .codex, row.hosting == .terminal || row.hosting == .exec, !row.isSubagent,
              gaps[id] == nil, let old = watched[id], old.lostAt == nil,
              let turn = old.reader.state?.turn, turn.id == row.turnId, turn.startedAt == row.startedAt else { return false }
        var probe = self
        probe.watched = [id: old]
        probe.suspended = [:]
        guard let state = try? probe.selectRollouts(open: [id: open], now: now, includingSubagents: false, subagentOnly: [])[id],
              let current = probe.watched[id], current.url == old.url, probe.gaps[id] == nil,
              state.turn?.id == turn.id, state.turn?.startedAt == turn.startedAt else { return false }
        return current.reader.confirmsTurn(of: old.reader, at: current.url)
    }

    private mutating func selectRollouts(open: [String: [URL]], now: Date, includingSubagents: Bool,
                                         subagentOnly: Set<String>) throws -> [String: ThreadState] {
        let root = home.appendingPathComponent("sessions")
        _ = try FileManager.default.contentsOfDirectory(atPath: root.path)
        var pending = [String: LastVerified]()
        var next = [String: Watched]()
        var hidden = [String: Watched]()
        var gaps = [String: Gap]()

        // A process that only has the file open cannot renew a main thread's lock.
        let candidates = open.filter { id, _ in
            guard subagentOnly.contains(id), let old = watched[id] ?? suspended[id] else { return true }
            return !old.reader.tracksMainThread || old.reader.state?.turn == nil
        }
        func suspend(_ id: String, paths: [URL], failedReplay: Bool = false) {
            guard var old = watched[id] ?? suspended[id], old.reader.tracksMainThread,
                  old.reader.state?.turn != nil, !old.drained,
                  !subagentOnly.contains(id) else { return }
            let uncertain = paths.filter { access($0.path, F_OK) == 0 || errno != ENOENT }
            guard !uncertain.isEmpty else { return }
            // Another unresolved segment could contain the end. Do not settle the
            // thread from our old cursor until a real lock verifies a segment again.
            old.canDrain = old.canDrain && !failedReplay && uncertain.allSatisfy { $0 == old.url }
                && old.reader.canResume(at: old.url)
            old.lostAt = nil
            hidden[id] = old
            gaps[id] = .pending
        }

        // Only an empty list or proven ID mismatches permit a directory fallback.
        func select(_ id: String, from urls: [URL], direct: Bool) -> Bool {
            func inspect(_ url: URL) -> Candidate {
                read(id, from: url, includingSubagents: includingSubagents, onlySubagents: subagentOnly.contains(id))
            }

            // An old segment can have the newest mtime. Check the unresolved path
            // and its last verified replacement once, including a newly idle turn.
            var checked = [URL: Candidate]()
            var reference: LastVerified?
            for path in [unresolved[id], watched[id].map(LastVerified.init)].compactMap({ $0 })
                where urls.contains(path.url) && checked[path.url] == nil {
                let result = inspect(path.url)
                checked[path.url] = result
                switch result {
                case .differentID: continue
                case .unavailable:
                    pending[id] = path
                    reference = path
                case let .match(found): reference = LastVerified(found)
                }
            }
            var unavailable = [URL]()
            var failedReplay = false
            for url in urls {
                switch checked[url] ?? inspect(url) {
                case .differentID: continue
                case let .unavailable(reset):
                    unavailable.append(url)
                    failedReplay = failedReplay || reset
                case let .match(found):
                    // A verified idle segment is conclusive. Only an active replacement
                    // needs evidence that it can take over from an unreadable path.
                    if pending[id] != nil || !unavailable.isEmpty, reference?.url != url,
                       let turn = found.reader.state?.turn {
                        guard direct, reference?.accepts(turn) == true else { continue }
                    }
                    // Protect the failed path only while it remains listed and unreadable.
                    pending[id]?.turn = LastVerified(found).turn
                    next[id] = found
                    return true
                }
            }
            guard !unavailable.isEmpty else { return false }
            suspend(id, paths: unavailable, failedReplay: failedReplay)
            return true
        }

        var missing = Set<String>()
        for (id, urls) in candidates {
            if !select(id, from: RolloutCatalog.newestFirst(urls), direct: true) { missing.insert(id) }
        }
        if !missing.isEmpty {
            try catalog.refresh(root: root, now: now, ids: missing)
            for id in missing {
                let paths = catalog.candidates(for: id)
                if !select(id, from: paths, direct: false), paths.isEmpty, open[id]?.isEmpty == true,
                   let old = watched[id] ?? suspended[id] {
                    suspend(id, paths: [old.url])
                }
            }
        }
        unresolved = pending
        // Release time belongs to the first missing lock, not the first successful read.
        // A drain that cannot be verified is never evidence of an interruption or completion.
        func release(_ id: String, _ previous: Watched) {
            guard previous.reader.tracksMainThread else { return }
            var old = previous
            let time = now.timeIntervalSince1970
            let start = old.lostAt ?? time
            guard time - start < TaskSummary.interruptionLifetime,
                  access(old.url.path, F_OK) == 0 || errno != ENOENT else {
                if !old.canDrain || (old.lostAt != nil && !old.drained) { gaps[id] = .discard }
                return
            }
            old.lostAt = start
            if !old.drained {
                let afterGap = previous.lostAt != nil || suspended[id] != nil
                old.drained = old.canDrain && old.reader.drain(old.url, expectedID: id, afterGap: afterGap)
                // Poll once even for a previously idle file: it may have gained a turn.
                // If none is known there is no outstanding turn to retry or interrupt.
                guard old.drained || old.reader.state?.turn != nil else { return }
                if !old.drained { gaps[id] = .pending }
            }
            next[id] = old
        }
        for (id, item) in watched where candidates[id] == nil { release(id, item) }
        for (id, item) in suspended where candidates[id] == nil { release(id, item) }
        watched = next
        suspended = hidden
        self.gaps = gaps
        return watched.compactMapValues { includingSubagents || $0.reader.state?.meta.isSubagent != true ? $0.reader.state : nil }
    }

    /// Keep lock owners, unresolved drains and interruptions that are still on screen.
    public mutating func retain(_ ids: Set<String>) {
        watched = watched.filter { ids.contains($0.key) }
        unresolved = unresolved.filter { ids.contains($0.key) }
        suspended = suspended.filter { ids.contains($0.key) }
    }

    private func read(_ id: String, from url: URL, includingSubagents: Bool, onlySubagents: Bool) -> Candidate {
        var reader = RolloutReader()
        // A new owner must verify the header, even if the same inode grew while unlocked.
        if let previous = watched[id], previous.lostAt == nil, previous.url == url { reader = previous.reader }
        do {
            try reader.update(from: url, expectedID: id, includingSubagents: includingSubagents, onlySubagents: onlySubagents)
            guard let state = reader.state else { return .unavailable(failedReplay: true) }
            guard state.meta.id == id else { return .differentID }
            return .match(Watched(url: url, reader: reader))
        } catch { return .unavailable(failedReplay: reader.failedReplay) }
    }
}

/// Claude side: `sessions/<pid>.json` presence records and transcript readers, keyed by session.
/// A record that disappears drops its transcript reader in the same poll.
public struct ClaudeSessions {
    private struct Cached {
        let stamp: FileStamp
        let record: ClaudeSessionRecord
    }
    private struct Tail {
        let url: URL
        var reader = ClaudeTranscriptReader()
    }
    private let home: URL
    private let contextDirectory: URL?
    private var records = [String: Cached]()
    /// Keep only the previous session ID while a presence file's identity cannot be verified.
    private var unverified = [String: String]()
    package var unverifiedIDs: Set<String> { Set(unverified.values) }
    private var tails = [String: Tail]()
    private var children = [String: ClaudeSubagentCatalog]()
    package private(set) var subagentRows: [TaskRow] = []

    public init(home: URL, contextDirectory: URL? = nil) {
        self.home = home
        self.contextDirectory = contextDirectory
    }

    /// Presence records cached by file name.
    public var recordCount: Int { records.count }
    /// Session ids with a cached transcript reader.
    public var transcriptIDs: Set<String> { Set(tails.keys) }
    package func transcriptURL(for id: String) -> URL? { tails[id]?.url }
    public var transcriptCount: Int { tails.count }
    /// Bytes read by the cached transcript readers, cumulative per reader.
    public var bytesRead: UInt64 { tails.values.reduce(0) { $0 + $1.reader.bytesRead } }

    /// One poll. `birth` returns the kernel start time of a live PID, nil when it does not exist.
    /// Throws when the sessions directory exists but cannot be listed.
    public mutating func poll(now: TimeInterval = Date().timeIntervalSince1970,
                              includingSubagents: Bool = false, birth: (Int32) -> TimeInterval?) throws -> [ClaudeSession] {
        let root = home.appendingPathComponent("sessions")
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: root.path)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            names = []   // Claude Code not installed or never run: nothing to count.
        }
        var live = [String: Cached]()
        var uncertain = [String: String]()
        for name in names where name.hasSuffix(".json") && Int32(name.dropLast(5)) != nil {
            let path = root.appendingPathComponent(name).path
            if let current = Self.presence(at: path, cached: records[name]) {
                live[name] = current
            } else {
                // Keep only the notification identity until this file recovers or disappears.
                uncertain[name] = records[name]?.record.sessionId ?? unverified[name]
            }
        }
        records = live
        var sessions = [ClaudeSession]()
        var hosts: [String: (record: ClaudeSessionRecord, birth: TimeInterval, reading: ClaudeContextReading?)] = [:]
        for cached in live.values {
            let record = cached.record
            let started = birth(record.pid)
            let alive = started.map(record.isSameProcess) ?? false
            var transcript: ClaudeTranscript?
            let probe = ClaudeSession(record: record, alive: alive, transcript: nil)
            let tracksChildren = includingSubagents && record.isTask
            let reading = alive && (probe.needsTranscript || tracksChildren) ? contextDirectory.flatMap {
                ClaudeContextReading.read(directory: $0, session: record, now: now)
            } : nil
            if tracksChildren, alive, let started, started >= (hosts[record.sessionId]?.birth ?? 0) {
                hosts[record.sessionId] = (record, started, reading)
            }
            if probe.needsTranscript {
                transcript = readTranscript(record)
            }
            var session = ClaudeSession(record: record, alive: alive, transcript: transcript)
            if probe.needsTranscript { session.contextReading = reading }
            sessions.append(session)
        }
        // Keep readers of idle sessions (cheap): the next turn then only reads bytes written since.
        let present = Set(live.values.map(\.record.sessionId))
        unverified = uncertain.filter { !present.contains($0.value) }
        tails = tails.filter { present.contains($0.key) }
        children = children.filter { hosts[$0.key] != nil }
        subagentRows = hosts.flatMap { id, host -> [TaskRow] in
            let path = tails[id]?.url ?? directTranscript(host.record)
            let title = ClaudeSummary.title(host.record, tails[id]?.reader.transcript)
            return children[id, default: ClaudeSubagentCatalog()].rows(parent: path, record: host.record,
                                                                      parentTitle: title, birth: host.birth,
                                                                      reading: host.reading, now: now)
        }
        return sessions
    }

    private mutating func readTranscript(_ record: ClaudeSessionRecord) -> ClaudeTranscript? {
        let id = record.sessionId
        if tails[id] == nil {
            guard let url = locate(record) else { return nil }
            tails[id] = Tail(url: url)
        }
        guard var tail = tails[id] else { return nil }
        do {
            try tail.reader.update(from: tail.url)
            tails[id] = tail
            return tail.reader.transcript
        } catch {
            tails[id] = nil
            return nil
        }
    }

    private func directTranscript(_ record: ClaudeSessionRecord) -> URL {
        home.appendingPathComponent("projects").appendingPathComponent(ClaudeSessionRecord.projectDirectoryName(record.cwd))
            .appendingPathComponent(record.sessionId + ".jsonl")
    }

    private func locate(_ record: ClaudeSessionRecord) -> URL? {
        let projects = home.appendingPathComponent("projects")
        let file = record.sessionId + ".jsonl"
        let direct = directTranscript(record)
        if FileManager.default.fileExists(atPath: direct.path) { return direct }
        // Long paths are hashed and the cwd may have changed since launch: search by session id.
        let dirs = (try? FileManager.default.contentsOfDirectory(atPath: projects.path)) ?? []
        return dirs.lazy.map { projects.appendingPathComponent($0).appendingPathComponent(file) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// A torn or unreadable presence file proves neither activity nor process loss.
    /// Retry once if the writer changed the revision during this read.
    private static func presence(at path: String, cached: Cached?) -> Cached? {
        for _ in 0..<2 {
            var info = stat()
            guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
            let stamp = FileStamp(info)
            if stamp.matchesVersion(cached?.stamp) { return cached }

            let fd = open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW)
            guard fd >= 0 else { return nil }
            let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? file.close() }
            guard let opened = try? FileStamp(file) else { return nil }
            guard stamp.matchesVersion(opened) else { continue }
            let data = try? file.readToEnd()
            guard lstat(path, &info) == 0 else { return nil }
            guard stamp.matchesVersion(FileStamp(info)) else { continue }
            guard let data, data.count == info.st_size, let record = ClaudeSessionRecord.parse(data) else { return nil }
            if let start = record.procStart {
                guard ClaudeSessionRecord.parseProcStart(start) != nil else { return nil }
            } else if !SessionTime.milliseconds.contains(record.startedAt) {
                return nil
            }
            return Cached(stamp: stamp, record: record)
        }
        return nil
    }
}
