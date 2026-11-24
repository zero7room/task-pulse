import Darwin
import Foundation
import TaskPulseCore

/// Collects Claude Code sessions (003). Reads `~/.claude/sessions/<pid>.json` presence records,
/// checks each PID against its recorded start time, and tails the transcript only while a session
/// reports busy or waiting. Never writes under ~/.claude and never talks to the session sockets.
final class ClaudeCollector {
    struct Result {
        var tasks: [TaskRow] = []
        var interrupted: [InterruptedRow] = []
        var readable = true
    }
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
    private var summary = ClaudeSummary()

    init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        let configured = environment["TASKPULSE_CLAUDE_HOME"] ?? environment["CLAUDE_CONFIG_DIR"]
        home = configured.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
    }

    func collect(now: TimeInterval) -> Result {
        let root = home.appendingPathComponent("sessions")
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: root.path)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            names = []   // Claude Code not installed or never run: nothing to count.
        } catch {
            return Result(readable: false)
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
            let alive = Self.birth(of: record.pid).map(record.isSameProcess) ?? false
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
        let list = summary.collect(sessions, now: now)
        return Result(tasks: list.tasks, interrupted: list.interrupted, readable: true)
    }

    private func readTranscript(_ record: ClaudeSessionRecord) -> ClaudeTranscript? {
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

    /// Kernel start time of a live process, or nil when the PID does not exist.
    private static func birth(of pid: Int32) -> TimeInterval? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard pid > 0, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return TimeInterval(info.pbi_start_tvsec) + TimeInterval(info.pbi_start_tvusec) / 1_000_000
    }
}
