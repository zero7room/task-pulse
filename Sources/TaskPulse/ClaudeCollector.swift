import Darwin
import Foundation
import TaskPulseCore

/// Collects Claude Code sessions (003). Reads `~/.claude/sessions/<pid>.json` presence records,
/// checks each PID against its recorded start time, and tails the transcript only while a session
/// reports busy or waiting. Never writes under ~/.claude and never talks to the session sockets.
/// The record and transcript caches live in `ClaudeSessions` (TaskPulseCore).
final class ClaudeCollector {
    struct Result {
        var tasks: [TaskRow] = []
        var interrupted: [InterruptedRow] = []
        var readable = true
    }
    private var sessions: ClaudeSessions
    private var summary = ClaudeSummary()

    init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        let configured = environment["TASKPULSE_CLAUDE_HOME"] ?? environment["CLAUDE_CONFIG_DIR"]
        let home = configured.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
        let contextDirectory = environment["TASKPULSE_CLAUDE_CONTEXT_DIR"].map {
            URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath)
        } ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("local.taskpulse/claude-context", isDirectory: true)
        sessions = ClaudeSessions(home: home, contextDirectory: contextDirectory)
    }

    func collect(now: TimeInterval, includingSubagents: Bool) -> Result {
        let current: [ClaudeSession]
        do {
            current = try sessions.poll(now: now, includingSubagents: includingSubagents, birth: Self.birth(of:))
        } catch {
            return Result(readable: false)
        }
        let list = summary.collect(current, now: now)
        let tasks = list.tasks.map { row in
            var row = row
            row.transcriptURL = sessions.transcriptURL(for: row.threadId)
            return row
        }
        return Result(tasks: tasks + sessions.subagentRows, interrupted: list.interrupted, readable: true)
    }

    /// Kernel start time of a live process, or nil when the PID does not exist.
    private static func birth(of pid: Int32) -> TimeInterval? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard pid > 0, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return TimeInterval(info.pbi_start_tvsec) + TimeInterval(info.pbi_start_tvusec) / 1_000_000
    }
}
