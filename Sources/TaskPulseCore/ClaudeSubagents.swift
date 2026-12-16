import Darwin
import Foundation

/// Cached metadata for the active subagents of one live Claude session.
struct ClaudeSubagentCatalog {
    private struct Metadata: Decodable {
        let requestShape, description, agentType: String?
        let finished: Bool?
    }
    private struct Entry {
        let stamp: SubagentFileInfo
        let metadata: Metadata
    }
    private var entries: [URL: Entry] = [:]
    private var transcripts: [URL: ClaudeSubagentTranscript] = [:]

    mutating func rows(parent: URL, record: ClaudeSessionRecord, parentTitle: String, birth: TimeInterval,
                       reading: ClaudeContextReading?, now: TimeInterval) -> [TaskRow] {
        let directory = parent.deletingPathExtension().appendingPathComponent("subagents", isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        var current: [URL: Entry] = [:]
        var activeLogs = Set<URL>()
        var rows: [TaskRow] = []
        for name in names where name.hasPrefix("agent-") && name.hasSuffix(".meta.json") {
            let stem = String(name.dropLast(".meta.json".count))
            guard stem.count > "agent-".count else { continue }
            let url = directory.appendingPathComponent(name)
            guard let stamp = SubagentFileInfo(url), (1...65536).contains(stamp.size) else { continue }
            let entry: Entry
            if let cached = entries[url], cached.stamp == stamp {
                entry = cached
            } else {
                guard let handle = try? FileHandle(forReadingFrom: url) else { continue }
                defer { try? handle.close() }
                guard let data = try? handle.read(upToCount: 65537), data.count <= 65536,
                      let meta = try? JSONDecoder().decode(Metadata.self, from: data) else { continue }
                entry = Entry(stamp: stamp, metadata: meta)
            }
            current[url] = entry
            let meta = entry.metadata
            guard meta.finished != true, meta.requestShape == "background" || meta.requestShape == "foreground" else { continue }
            let log = directory.appendingPathComponent(stem + ".jsonl")
            let logInfo = SubagentFileInfo(log)
            // A restarted CLI can resume a child using the original id and transcript.
            let last = max(stamp.modified, logInfo?.modified ?? 0)
            guard last >= birth else { continue }
            var usage: ContextUsage?
            if logInfo != nil {
                activeLogs.insert(log)
                do {
                    usage = try transcripts[log, default: ClaudeSubagentTranscript()].read(log, hostReading: reading)
                    if transcripts[log]?.interrupted == true { continue }
                } catch {
                    transcripts[log] = nil
                }
            }
            let title = meta.description?.singleLineActivity.shortened(to: 160).nonempty
                ?? [meta.agentType ?? "Claude", String(stem.dropFirst(6).prefix(8))].joined(separator: " · ")
            let start = max(birth, logInfo?.created ?? stamp.created)
            var row = TaskRow(threadId: "claude/\(record.sessionId)/\(stem)", turnId: stem, title: title,
                              hosting: record.surface.hosting, source: "子代理", approvalReadable: false,
                              lastEventAt: last, cwd: record.cwd,
                              activity: now - last >= TaskManagement.quietLimit ? "状态未知" : "进行中", waiting: false,
                              startedAt: start, elapsedSeconds: max(0, Int(now - start)))
            row.agent = .claude
            row.isSubagent = true
            row.parentThreadID = record.sessionId
            row.parentTitle = parentTitle
            row.transcriptURL = log
            row.contextUsage = usage
            rows.append(row)
        }
        entries = current
        transcripts = transcripts.filter { activeLogs.contains($0.key) }
        return rows
    }
}

private struct ClaudeSubagentTranscript {
    private struct Record: Decodable {
        struct Message: Decodable {
            let model: String?
            let usage: ClaudeLine.Message.Usage?
        }
        let type: String
        let subtype: String?
        let message: Message?
        let isSidechain: Bool?
    }

    private static let interruption = Data("[Request interrupted by user".utf8)
    private static let assistant = Data(#""assistant""#.utf8)
    private static let markers = [Data(#""usage""#.utf8), Data(#""compact_boundary""#.utf8), interruption]
    private static let terminalText = ["[Request interrupted by user]", "[Request interrupted by user for tool use]"]
    private var stamp: FileStamp?
    private var cursor = LineCursor()
    private var lastInput: (tokens: Int, model: String?)?
    private(set) var interrupted = false

    mutating func read(_ url: URL, hostReading: ClaudeContextReading?) throws -> ContextUsage? {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let current = try FileStamp(file)
        let end = current.length
        if current.needsReplay(after: stamp, consumed: cursor.offset) {
            self = Self()
        }
        var next = cursor
        let decoder = JSONDecoder()
        try next.read(file, through: end) { line in
            guard Self.markers.contains(where: { line.range(of: $0) != nil })
                || (interrupted && line.range(of: Self.assistant) != nil),
                  let record = try? decoder.decode(Record.self, from: line) else { return }
            if record.type == "system", record.subtype == "compact_boundary" {
                lastInput = nil
            } else if record.type == "assistant", record.message != nil {
                // Claude can resume a delegated agent in the same transcript.
                interrupted = false
                if let input = record.message?.usage?.contextTokens {
                    lastInput = (input, record.message?.model)
                }
            } else if record.type == "user", record.isSidechain == true, line.range(of: Self.interruption) != nil,
                      let event = try? decoder.decode(ClaudeLine.self, from: line), !event.isMeta, let blocks = event.message?.blocks,
                      blocks.count == 1, blocks[0].type == "text", let text = blocks[0].text,
                      Self.terminalText.contains(text) {
                interrupted = true
            }
        }
        cursor = next
        stamp = current
        guard let lastInput else { return nil }
        let reportedWindow = lastInput.model != nil && lastInput.model == hostReading?.modelID ? hostReading?.window : nil
        return ContextUsage(tokens: lastInput.tokens, window: reportedWindow ?? Self.defaultWindow(for: lastInput.model))
    }

    /// Documented Claude Code defaults. Opus 4.6 and Sonnet 4.6 can use either window.
    private static func defaultWindow(for model: String?) -> Int? {
        switch model {
        case "claude-fable-5", "claude-fable-5-1", "claude-fable-5-2",
             "claude-opus-4-7", "claude-opus-4-8", "claude-opus-5", "claude-opus-5-5",
             "claude-sonnet-5", "claude-sonnet-5-5", "claude-haiku-5-5":
            return 1_000_000
        case "claude-haiku-4-5", "claude-haiku-4-5-20251001",
             "claude-opus-4-5", "claude-opus-4-5-20251101":
            return 200_000
        default:
            return nil
        }
    }
}

/// Cheap file identity, birth and change times; no conversation content or open file descriptor.
struct SubagentFileInfo: Equatable {
    private let version: FileStamp
    let size: off_t
    let created: TimeInterval
    var modified: TimeInterval { version.modifiedAt }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.created == rhs.created && lhs.version.matchesVersion(rhs.version)
    }

    init?(_ url: URL) {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        version = FileStamp(info)
        size = info.st_size
        created = Double(info.st_birthtimespec.tv_sec) + Double(info.st_birthtimespec.tv_nsec) / 1e9
    }
}
