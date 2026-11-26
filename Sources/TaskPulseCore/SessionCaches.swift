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
    public var readerCount: Int { watched.count }
    public var titles: [String: String] { names.titles }
    /// Bytes read by the cached readers and the names index, cumulative per reader.
    public var bytesRead: UInt64 { watched.values.reduce(names.bytesRead) { $0 + $1.reader.bytesRead } }

    /// One poll. `open` maps every thread id whose lock is held to the rollouts its owner has open.
    /// Throws when the sessions directory cannot be listed.
    public mutating func poll(open: [String: [URL]], now: Date) throws -> [String: ThreadState] {
        let root = home.appendingPathComponent("sessions")
        _ = try FileManager.default.contentsOfDirectory(atPath: root.path)
        var missing = Set<String>()
        for (id, urls) in open {
            if let found = read(id, candidates: RolloutCatalog.newestFirst(urls)) {
                watched[id] = found
            } else {
                missing.insert(id)
            }
        }
        if !missing.isEmpty {
            try catalog.refresh(root: root, now: now, ids: missing)
            for id in missing {
                watched[id] = read(id, candidates: catalog.candidates(for: id))
            }
        }
        try? names.update(from: home.appendingPathComponent("session_index.jsonl"))
        // Drain the last bytes once on lock loss. A normal completion and process
        // exit often both happen between two polls.
        for (id, var previous) in watched where open[id] == nil && !previous.lost {
            try? previous.reader.update(from: previous.url, expectedID: id, allowColdStart: false)
            previous.lost = true
            watched[id] = previous
        }
        // A rollout deleted after its lock was released takes its cached state with it.
        watched = watched.filter { open[$0.key] != nil || access($0.value.url.path, F_OK) == 0 || errno != ENOENT }
        return watched.compactMapValues { $0.reader.state }
    }

    /// Keeps only the readers of `ids` (lock owners plus interrupted rows still on screen).
    public mutating func retain(_ ids: Set<String>) {
        watched = watched.filter { ids.contains($0.key) }
    }

    private func read(_ id: String, candidates: [URL]) -> Watched? {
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
    private var records = [String: Cached]()
    private var tails = [String: Tail]()

    public init(home: URL) {
        self.home = home
    }

    /// Presence records cached by file name.
    public var recordCount: Int { records.count }
    /// Session ids with a cached transcript reader.
    public var transcriptIDs: Set<String> { Set(tails.keys) }
    public var transcriptCount: Int { tails.count }
    /// Bytes read by the cached transcript readers, cumulative per reader.
    public var bytesRead: UInt64 { tails.values.reduce(0) { $0 + $1.reader.bytesRead } }

    /// One poll. `birth` returns the kernel start time of a live PID, nil when it does not exist.
    /// Throws when the sessions directory exists but cannot be listed.
    public mutating func poll(birth: (Int32) -> TimeInterval?) throws -> [ClaudeSession] {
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
        for cached in live.values {
            let record = cached.record
            let alive = birth(record.pid).map(record.isSameProcess) ?? false
            var transcript: ClaudeTranscript?
            let probe = ClaudeSession(record: record, alive: alive, transcript: nil)
            if probe.needsTranscript {
                transcript = readTranscript(record)
            }
            sessions.append(ClaudeSession(record: record, alive: alive, transcript: transcript))
        }
        // Keep readers of idle sessions (cheap): the next turn then only reads bytes written since.
        let present = Set(live.values.map(\.record.sessionId))
        tails = tails.filter { present.contains($0.key) }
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

    private func locate(_ record: ClaudeSessionRecord) -> URL? {
        let projects = home.appendingPathComponent("projects")
        let file = record.sessionId + ".jsonl"
        let direct = projects.appendingPathComponent(ClaudeSessionRecord.projectDirectoryName(record.cwd))
            .appendingPathComponent(file)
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
