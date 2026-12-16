import Darwin
import Foundation
import SQLite3

package struct AGYHost {
    package let pid: Int32
    package let startedAt: TimeInterval
    package let cwd: String
    package let hosting: Hosting

    package init(pid: Int32, startedAt: TimeInterval, cwd: String, hosting: Hosting) {
        self.pid = pid
        self.startedAt = startedAt
        self.cwd = cwd
        self.hosting = hosting
    }
}

/// Antigravity keeps a presence lock open for each conversation loaded by a host process.
/// The summary database distinguishes active conversations from idle ones that still hold a lock.
package struct AGYSessions {
    package enum Client: CaseIterable {
        case cli, desktop
    }

    private struct Seen {
        let turnId: String
        let title: String
    }

    package let client: Client
    package let directory: URL
    private var transcripts: [String: AGYTranscript] = [:]
    private var seen: [String: Seen] = [:]
    private var losses: [String: InterruptedRow] = [:]

    package var transcriptCount: Int { transcripts.count }
    package var seenCount: Int { seen.count }
    package var lossCount: Int { losses.count }

    package init(client: Client, environment: [String: String]) {
        self.client = client
        let (overrideKey, folder) = switch client {
        case .cli: ("TASKPULSE_AGY_DIR", ".gemini/antigravity-cli")
        case .desktop: ("TASKPULSE_AGY_DESKTOP_DIR", ".gemini/antigravity")
        }
        let home = environment[overrideKey].map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(folder)
        directory = home.resolvingSymlinksInPath().standardizedFileURL
    }

    package mutating func poll(hosts: [String: [AGYHost]], now: TimeInterval, includingSubagents: Bool) throws -> TaskList {
        let summaries = try readSummaries()
        let label = client == .desktop ? "Antigravity" : "AGI CLI"
        // An imported conversation can have the same UUID in both stores.
        let threadPrefix = client == .desktop ? "agy-desktop/" : "agy/"
        var rows: [TaskRow] = []
        var interrupted: [InterruptedRow] = []
        var active = Set<String>()
        var activeMain = Set<String>()
        var retainedLosses = Set<String>()
        for summary in summaries {
            let id = summary.id
            let isChild = summary.parent != nil
            guard includingSubagents || !isChild else { continue }
            let owners = hosts[id] ?? summary.parent.flatMap { hosts[$0] } ?? []
            guard let host = owners.first else {
                guard !isChild else { continue }
                if let existing = losses[id] {
                    if now - existing.interruptedAt < 600 {
                        retainedLosses.insert(id)
                        interrupted.append(existing)
                    }
                } else if let prior = seen.removeValue(forKey: id) {
                    var row = InterruptedRow(threadId: threadPrefix + id, turnId: prior.turnId, title: prior.title,
                                             interruptedAt: now)
                    row.agent = .agy
                    losses[id] = row
                    retainedLosses.insert(id)
                    interrupted.append(row)
                }
                continue
            }
            let url = directory.appendingPathComponent("brain/\(id)/.system_generated/logs/transcript.jsonl")
            let transcript = transcripts[id, default: AGYTranscript()].read(url, since: summary.startedAt)
            let current = transcript.turn
            let start = current.inputAt ?? summary.startedAt ?? summary.updatedAt ?? host.startedAt
            guard isChild || current.inputAt != nil || summary.startedAt != nil else { continue }
            active.insert(id)
            let updated = max(start, summary.updatedAt ?? start, current.updatedAt ?? start)
            let canceling = summary.status == "CASCADE_RUN_STATUS_CANCELING"
            let waiting = current.waiting && !canceling
            let activity: String
            if canceling { activity = "正在取消" }
            else if waiting { activity = "等你确认" }
            else { activity = current.steps.last?.text ?? "\(label) 正在处理" }
            let cwd = summary.cwd ?? host.cwd
            let title = current.title ?? summary.title.taskTitle.nonempty
                ?? AGYTranscriptEvent.userRequest(in: summary.preview).taskTitle.nonempty
                ?? "\(label) · \(id.prefix(8))"
            var row = TaskRow(threadId: threadPrefix + id, turnId: String(start), title: title,
                              hosting: host.hosting, source: isChild ? "子代理" : "\(label) · \(host.hosting.source)",
                              approvalReadable: waiting, lastEventAt: updated, cwd: cwd, activity: activity,
                              waiting: waiting, startedAt: start, elapsedSeconds: max(0, Int(now - start)))
            row.agent = .agy
            if !isChild {
                activeMain.insert(id)
                seen[id] = Seen(turnId: row.turnId, title: title)
                losses.removeValue(forKey: id)
                if owners.count == 1 {
                    row.pid = host.pid
                    row.hostStartedAt = host.startedAt
                }
            }
            row.isSubagent = isChild
            row.parentThreadID = summary.parent.map { threadPrefix + $0 }
            row.transcriptURL = url
            row.steps = current.steps
            row.contextUsage = transcript.usage
            row.pendingQuestion = current.pendingQuestion
            rows.append(row)
        }
        transcripts = transcripts.filter { active.contains($0.key) }
        seen = seen.filter { activeMain.contains($0.key) }
        losses = losses.filter { retainedLosses.contains($0.key) }
        rows.sort {
            if $0.waiting != $1.waiting { return $0.waiting }
            return ($0.startedAt, $0.threadId) < ($1.startedAt, $1.threadId)
        }
        interrupted.sort { ($0.interruptedAt, $0.threadId) > ($1.interruptedAt, $1.threadId) }
        return TaskList(tasks: rows, interrupted: interrupted)
    }

    private struct Summary {
        let id: String
        let title: String
        let preview: String
        let cwd: String?
        let status: String
        let parent: String?
        let startedAt: TimeInterval?
        let updatedAt: TimeInterval?
    }

    private func readSummaries() throws -> [Summary] {
        let url = directory.appendingPathComponent("conversation_summaries.db")
        var file = stat()
        guard stat(url.path, &file) == 0 else {
            if errno == ENOENT { return [] }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        guard file.st_mode & S_IFMT == S_IFREG else { throw POSIXError(.EINVAL) }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        // A checkpointed WAL database still declares WAL mode. Avoid creating sidecars just to read it.
        let wal = url.path + "-wal"
        let filename = stat(wal, &file) == 0 || errno != ENOENT ? url.absoluteString : url.absoluteString + "?immutable=1"
        guard sqlite3_open_v2(filename, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else {
            throw POSIXError(.EIO)
        }
        sqlite3_busy_timeout(db, 40)
        let sql = """
            SELECT conversation_id, title, preview, workspace_uris, status, parent_conversation_id,
                   strftime('%s', last_user_input_time), strftime('%s', last_modified_time)
            FROM conversation_summaries
            WHERE killed = 0 AND (
              status IN ('CASCADE_RUN_STATUS_RUNNING', 'CASCADE_RUN_STATUS_BUSY', 'CASCADE_RUN_STATUS_CANCELING')
              OR not_fully_idle = 1
            )
            """
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw POSIXError(.EIO) }
        func string(_ index: Int32) -> String {
            sqlite3_column_text(statement, index).map { String(cString: $0) } ?? ""
        }
        func time(_ index: Int32) -> TimeInterval? {
            let seconds = sqlite3_column_int64(statement, index)
            return seconds > 0 ? TimeInterval(seconds) : nil
        }
        var summaries: [Summary] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_DONE: return summaries
            case SQLITE_ROW:
                let id = string(0)
                guard UUID(uuidString: id) != nil else { continue }
                let uris = (try? JSONDecoder().decode([String].self, from: Data(string(3).utf8))) ?? []
                let cwd = uris.lazy.compactMap { URL(string: $0) }.first(where: \.isFileURL)?.path
                summaries.append(Summary(id: id, title: string(1), preview: string(2), cwd: cwd, status: string(4),
                                         parent: string(5).nonempty, startedAt: time(6), updatedAt: time(7)))
            default: throw POSIXError(.EIO)
            }
        }
    }
}

struct AGYTranscriptEvent {
    let fields: [String: Any]
    var type: String { fields["type"] as? String ?? "" }
    var status: String { fields["status"] as? String ?? "" }
    var content: String {
        let raw = fields["content"] as? String ?? ""
        switch type {
        case "USER_INPUT": return Self.userRequest(in: raw)
        case "GENERIC": return Self.toolOutput(in: raw)
        default: return raw
        }
    }
    var error: String { fields["error"] as? String ?? content }
    var tools: [[String: Any]] { fields["tool_calls"] as? [[String: Any]] ?? [] }
    var at: TimeInterval? {
        guard let stamp = fields["created_at"] as? String else { return nil }
        return Self.timestamp(stamp)?.timeIntervalSince1970
    }

    private static func timestamp(_ value: String) -> Date? {
        (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value))
            ?? (try? Date.ISO8601FormatStyle().parse(value))
    }

    static func userRequest(in text: String) -> String {
        let marker = "<USER_REQUEST>"
        let value = text.drop(while: \.isWhitespace)
        guard value.hasPrefix(marker) else { return text }
        let request = value.dropFirst(marker.count)
        let end = request.range(of: "</USER_REQUEST>")?.lowerBound ?? request.endIndex
        return request[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let nonLF = CharacterSet.newlines.subtracting(CharacterSet(charactersIn: "\n"))

    private static func toolOutput(in text: String) -> String {
        guard text.hasPrefix("Created At: ") else { return text }
        let prefixes = ["Created At: ", "Completed At: "]
        var body = text[...]
        while !body.isEmpty {
            if body.first?.isNewline == true { body = body.dropFirst(); continue }
            guard let prefix = prefixes.first(where: { body.hasPrefix($0) }) else { break }
            let line = body.prefix { !$0.isNewline }
            guard timestamp(String(line.dropFirst(prefix.count))) != nil else { break }
            body = body[line.endIndex...]
        }
        // Most tool output already uses LF. Only split the body when line endings need conversion.
        guard body.rangeOfCharacter(from: nonLF) != nil else { return String(body) }
        return body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).joined(separator: "\n")
    }

    static func toolDetail(_ args: [String: Any]) -> String? {
        ["CommandLine", "AbsolutePath", "TargetFile", "FilePath", "Path", "Query"]
            .lazy.compactMap { args[$0] as? String }.first
    }

    var usage: ContextUsage? {
        guard let input = fields["input_tokens"] as? Int, input >= 0,
              let cache = (fields["cache_read_tokens"] ?? 0) as? Int, cache >= 0, cache <= Int.max - input else { return nil }
        let tokens = input + cache
        // The transcript reports per-request counts. Use the Antigravity product limit
        // (https://antigravity.google/docs/models), which can differ from the API limit.
        switch fields["model"] as? String {
        case "gemini-4-neon", "gemini-4-neon-low", "gemini-4-neon-medium", "gemini-4-neon-high", "gemini-4-neon-xhigh":
            let window = 512 * 1024
            if tokens <= window { return ContextUsage(tokens: tokens, window: window, estimated: true) }
        default:
            break
        }
        return ContextUsage(tokens: tokens)
    }
}

private struct AGYTranscript {
    private static let window: UInt64 = 192 * 1024
    private var stamp: FileStamp?
    private var cutoff: TimeInterval?
    private(set) var turn = Turn()
    private(set) var usage: ContextUsage?

    mutating func read(_ url: URL, since startedAt: TimeInterval?) -> Self {
        let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { self = Self(); return self }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            self = Self()
            return self
        }
        // A new database turn can precede its first transcript write.
        let current = FileStamp(info)
        if current.matchesVersion(stamp), cutoff == startedAt { return self }
        let end = UInt64(info.st_size)
        let start = end > Self.window ? end - Self.window : 0
        do {
            try file.seek(toOffset: start)
            let count = Int(end - start)
            let bytes = try file.read(upToCount: count) ?? Data()
            guard bytes.count == count, try FileStamp(file).matchesVersion(current) else {
                // Retry on the next poll without publishing a torn revision or a previous turn.
                if current != stamp || cutoff != startedAt { self = Self() }
                return self
            }
            let lines = bytes.split(separator: 10, omittingEmptySubsequences: false)
            let events = lines.dropFirst(start > 0 ? 1 : 0).dropLast().compactMap { line -> AGYTranscriptEvent? in
                guard let fields = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] else { return nil }
                return AGYTranscriptEvent(fields: fields)
            }
            turn = Self.currentTurn(events, since: startedAt)
            usage = events.reversed().lazy.compactMap(\.usage).first
            stamp = current
            cutoff = startedAt
        } catch { self = Self() }
        return self
    }

    struct Turn {
        var inputAt: TimeInterval?
        var updatedAt: TimeInterval?
        var title: String?
        var waiting = false
        var pendingQuestion: PendingQuestion?
        var recent = StepBuffer()
        var steps: [Step] { recent.items }
    }

    private static func currentTurn(_ events: [AGYTranscriptEvent], since startedAt: TimeInterval?) -> Turn {
        var turn = Turn()
        for event in events {
            guard let at = event.at, at >= (startedAt ?? 0) else { continue }
            if event.type == "USER_INPUT" {
                turn = Turn(inputAt: at, updatedAt: at, title: event.content.taskTitle.nonempty)
                continue
            }
            guard event.type != "SYSTEM_MESSAGE" else { continue }
            turn.updatedAt = max(at, turn.updatedAt ?? 0)
            if event.status == "WAITING" {
                turn.waiting = true
                if turn.pendingQuestion == nil {
                    let cmd = event.tools.compactMap { ($0["args"] as? [String: Any])?["CommandLine"] as? String }.last
                    if let cmd {
                        turn.pendingQuestion = PendingQuestion.approval(id: "agy-cmd-\(Int(at))", command: cmd, toolName: "run_command", askedAt: at)
                    } else if let text = event.content.nonempty {
                        turn.pendingQuestion = PendingQuestion.freeText(id: "agy-wait-\(Int(at))", prompt: text, askedAt: at)
                    } else {
                        turn.pendingQuestion = PendingQuestion.freeText(id: "agy-wait-\(Int(at))", prompt: "Antigravity 正在等待你的确认或回复", askedAt: at)
                    }
                }
            } else if event.type != "PLANNER_RESPONSE" {
                // Non-waiting tool output clears any earlier question from the same turn.
                turn.waiting = false
                turn.pendingQuestion = nil
            }
            for (idx, tool) in event.tools.enumerated() {
                guard let name = tool["name"] as? String else { continue }
                let args = tool["args"] as? [String: Any] ?? [:]
                if name == "ask_question",
                   let q = PendingQuestion.parseAGYAskQuestion(id: "agy-ask-\(Int(at))-\(idx)", args: args, askedAt: at) {
                    turn.pendingQuestion = q
                    turn.waiting = true
                }
                let kind: StepKind = name == "run_command" ? .command : .toolCall
                let detail = AGYTranscriptEvent.toolDetail(args).map { "\(name) · \($0)" } ?? name
                turn.recent.append(Step(kind: kind, at: at, text: detail))
            }
            if event.status == "ERROR" {
                turn.recent.append(Step(kind: .result, at: at, text: StepText.resultSummary(event.error)))
            } else if let content = event.content.nonempty {
                turn.recent.append(Step(kind: event.type == "PLANNER_RESPONSE" ? .commentary : .result, at: at, text: content))
            }
        }
        return turn
    }
}
