import Darwin
import Foundation

// Per-poll caches of the two collectors, moved out of the TaskPulse target so their bounds and
// cleanup can be checked without live processes. Both only ever read under the agent homes.

/// Codex side: rollout readers keyed by thread id, the 14-day directory catalog and thread names.
public struct CodexSessions {
    private struct Watched {
        let url: URL
        var reader: RolloutReader
        var lost = false
    }
    private let home: URL
    public private(set) var catalog = RolloutCatalog()
    private var watched = [String: Watched]()
    public private(set) var names = ThreadNames()

    public init(home: URL) {
        self.home = home
    }

    /// Thread ids with a cached rollout reader.
    public var readerIDs: Set<String> { Set(watched.keys) }
    package func transcriptURL(for id: String) -> URL? { watched[id]?.url }
    public var readerCount: Int { watched.count }
    public var titles: [String: String] { names.titles }
    /// Bytes read by the cached readers and the names index, cumulative per reader.
    public var bytesRead: UInt64 { watched.values.reduce(names.bytesRead) { $0 + $1.reader.bytesRead } }

    /// One poll. `open` maps every thread id whose lock is held to the rollouts its owner has open.
    /// Throws when the sessions directory cannot be listed.
    public mutating func poll(open: [String: [URL]], now: Date, includingSubagents: Bool = true,
                              subagentOnly: Set<String> = []) throws -> [String: ThreadState] {
        let root = home.appendingPathComponent("sessions")
        _ = try FileManager.default.contentsOfDirectory(atPath: root.path)
        var missing = Set<String>()
        for (id, urls) in open {
            if let found = read(id, candidates: RolloutCatalog.newestFirst(urls), includingSubagents: includingSubagents, onlySubagents: subagentOnly.contains(id)) {
                watched[id] = found
            } else {
                missing.insert(id)
            }
        }
        if !missing.isEmpty {
            try catalog.refresh(root: root, now: now, ids: missing)
            for id in missing {
                watched[id] = read(id, candidates: catalog.candidates(for: id), includingSubagents: includingSubagents, onlySubagents: subagentOnly.contains(id))
            }
        }
        try? names.update(from: home.appendingPathComponent("session_index.jsonl"))
        // Drain the last bytes once on lock loss. A normal completion and process
        // exit often both happen between two polls.
        for (id, var previous) in watched where open[id] == nil && !previous.lost {
            try? previous.reader.update(from: previous.url, expectedID: id, allowColdStart: false, includingSubagents: includingSubagents)
            previous.lost = true
            watched[id] = previous
        }
        // A rollout deleted after its lock was released takes its cached state with it.
        watched = watched.filter { open[$0.key] != nil || access($0.value.url.path, F_OK) == 0 || errno != ENOENT }
        return watched.compactMapValues { includingSubagents || $0.reader.state?.meta.isSubagent != true ? $0.reader.state : nil }
    }

    /// Keeps only the readers of `ids` (lock owners plus interrupted rows still on screen).
    public mutating func retain(_ ids: Set<String>) {
        watched = watched.filter { ids.contains($0.key) }
    }

    private func read(_ id: String, candidates: [URL], includingSubagents: Bool, onlySubagents: Bool) -> Watched? {
        for url in candidates {
            var reader = watched[id]?.url == url ? watched[id]!.reader : RolloutReader()
            do {
                try reader.update(from: url, expectedID: id, includingSubagents: includingSubagents, onlySubagents: onlySubagents)
                if reader.state?.meta.id == id { return Watched(url: url, reader: reader) }
            } catch { continue }
        }
        return nil
    }
}

/// Claude side: `sessions/<pid>.json` presence records and transcript readers, keyed by session.
/// A record that disappears drops its transcript reader in the same poll.
public struct ClaudeSessions {
    private struct Cached {
        let stamp: [Int]
        let record: ClaudeSessionRecord
    }
    private struct Tail {
        let url: URL
        var reader = ClaudeTranscriptReader()
    }
    private let home: URL
    private let contextDirectory: URL?
    private var records = [String: Cached]()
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
        for name in names where name.hasSuffix(".json") && Int32(name.dropLast(5)) != nil {
            let url = root.appendingPathComponent(name)
            guard let stamp = Self.stamp(url.path) else { continue }
            if let cached = records[name], cached.stamp == stamp {
                live[name] = cached
            } else if let data = try? Data(contentsOf: url), let record = ClaudeSessionRecord.parse(data) {
                live[name] = Cached(stamp: stamp, record: record)
            } else if let cached = records[name] {
                live[name] = cached   // Torn write: keep the last complete record for one more poll.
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

    private static func stamp(_ path: String) -> [Int]? {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        return [Int(info.st_ino), Int(info.st_size), Int(info.st_mtimespec.tv_sec), Int(info.st_mtimespec.tv_nsec)]
    }
}
