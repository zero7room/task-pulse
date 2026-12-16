import Darwin
import Foundation
import SQLite3
import TaskPulseCore

// 008: Antigravity (CLI & Desktop) session monitoring, interruption detection, bad input and cache cleanup.
private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

private struct AGYTestDB {
    let url: URL

    init(directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        url = directory.appendingPathComponent("conversation_summaries.db")
        try execute("""
            CREATE TABLE IF NOT EXISTS conversation_summaries (
                conversation_id TEXT PRIMARY KEY,
                title TEXT,
                preview TEXT,
                workspace_uris TEXT,
                status TEXT,
                parent_conversation_id TEXT,
                last_user_input_time TEXT,
                last_modified_time TEXT,
                killed INTEGER DEFAULT 0,
                not_fully_idle INTEGER DEFAULT 0
            )
            """)
    }

    private func withDB(_ body: (OpaquePointer?) throws -> Void) throws {
        var db: OpaquePointer?
        guard sqlite3_open(url.path, &db) == SQLITE_OK else {
            sqlite3_close(db)
            throw FixtureError.invalid("无法打开合成数据库")
        }
        defer { sqlite3_close(db) }
        try body(db)
    }

    func execute(_ sql: String) throws {
        try withDB { db in
            guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
                throw FixtureError.invalid("执行 SQL 失败")
            }
        }
    }

    func upsert(id: String, title: String = "", preview: String = "", cwd: URL? = nil,
                status: String = "CASCADE_RUN_STATUS_RUNNING", parent: String = "",
                startedAt: String = "", updatedAt: String = "",
                killed: Int32 = 0, notFullyIdle: Int32 = 0) throws {
        let uris: String
        if let cwd {
            let data = try JSONSerialization.data(withJSONObject: [cwd.absoluteString])
            uris = String(decoding: data, as: UTF8.self)
        } else {
            uris = "[]"
        }
        try withDB { db in
            let sql = """
                INSERT OR REPLACE INTO conversation_summaries
                (conversation_id, title, preview, workspace_uris, status, parent_conversation_id,
                 last_user_input_time, last_modified_time, killed, not_fully_idle)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw FixtureError.invalid("预编译插入语句失败")
            }
            let texts = [id, title, preview, uris, status, parent, startedAt, updatedAt]
            for (index, text) in texts.enumerated() {
                sqlite3_bind_text(stmt, Int32(index + 1), text, -1, sqliteTransient)
            }
            sqlite3_bind_int(stmt, 9, killed)
            sqlite3_bind_int(stmt, 10, notFullyIdle)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw FixtureError.invalid("写入合成会话行失败")
            }
        }
    }

    func update(id: String, status: String, killed: Int32 = 0, notFullyIdle: Int32 = 0) throws {
        try withDB { db in
            let sql = "UPDATE conversation_summaries SET status = ?, killed = ?, not_fully_idle = ? WHERE conversation_id = ?"
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw FixtureError.invalid("预编译更新语句失败")
            }
            sqlite3_bind_text(stmt, 1, status, -1, sqliteTransient)
            sqlite3_bind_int(stmt, 2, killed)
            sqlite3_bind_int(stmt, 3, notFullyIdle)
            sqlite3_bind_text(stmt, 4, id, -1, sqliteTransient)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw FixtureError.invalid("更新合成会话状态失败")
            }
        }
    }
}

private func agyISO(_ seconds: TimeInterval) -> String {
    Date.ISO8601FormatStyle().format(Date(timeIntervalSince1970: seconds))
}

private func agyJSONLine(_ object: [String: Any]) throws -> Data {
    var data = try JSONSerialization.data(withJSONObject: object)
    data.append(10)
    return data
}

private func writeAGYTranscript(base: URL, id: String, raw: Data) throws {
    let url = base.appendingPathComponent("brain/\(id)/.system_generated/logs/transcript.jsonl")
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try raw.write(to: url, options: .atomic)
}

private func writeAGYTranscript(base: URL, id: String, events: [[String: Any]]) throws {
    var data = Data()
    for event in events { data.append(try agyJSONLine(event)) }
    try writeAGYTranscript(base: base, id: id, raw: data)
}

func checkAGY(_ dir: URL) throws {
    let fm = FileManager.default
    let root = dir.appendingPathComponent("agy-\(UUID().uuidString)")
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }

    let cliDir = root.appendingPathComponent("cli")
    let desktopDir = root.appendingPathComponent("desktop")
    let workspace = root.appendingPathComponent("workspace")
    try fm.createDirectory(at: workspace, withIntermediateDirectories: true)

    let t0: TimeInterval = 1_764_547_200
    let db = try AGYTestDB(directory: cliDir)
    let mainID = UUID().uuidString.lowercased()
    let childID = UUID().uuidString.lowercased()
    let staleID = UUID().uuidString.lowercased()
    let secondID = UUID().uuidString.lowercased()
    let busyID = UUID().uuidString.lowercased()
    let notIdleID = UUID().uuidString.lowercased()

    try db.upsert(id: mainID, title: "库内标题", preview: "库内预览", cwd: workspace,
                  status: "CASCADE_RUN_STATUS_RUNNING", startedAt: agyISO(t0), updatedAt: agyISO(t0 + 5))
    try db.upsert(id: childID, title: "", preview: "子代理任务", cwd: workspace,
                  status: "CASCADE_RUN_STATUS_RUNNING", parent: mainID, startedAt: agyISO(t0 + 2), updatedAt: agyISO(t0 + 6))
    try db.upsert(id: staleID, title: "从未持锁的残留", preview: "", cwd: workspace,
                  status: "CASCADE_RUN_STATUS_RUNNING", startedAt: agyISO(t0), updatedAt: agyISO(t0))

    try writeAGYTranscript(base: cliDir, id: mainID, events: [
        [
            "type": "USER_INPUT",
            "status": "DONE",
            "created_at": agyISO(t0 + 1),
            "content": "<USER_REQUEST>\n检查 AGY 异常中断\n第二行详情\n</USER_REQUEST>\n<ADDITIONAL_METADATA>忽略</ADDITIONAL_METADATA>"
        ],
        [
            "type": "PLANNER_RESPONSE",
            "status": "DONE",
            "created_at": agyISO(t0 + 4),
            "model": "gemini-4-neon-high",
            "input_tokens": 2_000,
            "cache_read_tokens": 10_000,
            "tool_calls": [["name": "run_command", "args": ["CommandLine": "make check"]]]
        ]
    ])
    try writeAGYTranscript(base: cliDir, id: childID, events: [
        ["type": "USER_INPUT", "status": "DONE", "created_at": agyISO(t0 + 3), "content": "核对子代理输出"]
    ])

    var cli = AGYSessions(client: .cli, environment: ["TASKPULSE_AGY_DIR": cliDir.path])
    let cliHost = AGYHost(pid: 4101, startedAt: t0 - 10, cwd: workspace.path, hosting: .exec)

    // 1. Normal main session + subagent, and stale row excluded from tasks & interrupted.
    let initial = try cli.poll(hosts: [mainID: [cliHost]], now: t0 + 30, includingSubagents: true)
    let mainRow = initial.tasks.first { $0.threadId == "agy/\(mainID)" }
    let childRow = initial.tasks.first { $0.threadId == "agy/\(childID)" }
    check("AGY 正常轮询：识别主会话与子代理，提取标题、步骤与上下文用量",
          initial.count == 2 && initial.interrupted.isEmpty
          && mainRow?.agent == .agy && mainRow?.pid == 4101 && mainRow?.hostStartedAt == t0 - 10
          && mainRow?.hosting == .exec && mainRow?.source == "AGI CLI · 终端 · exec"
          && mainRow?.title == "检查 AGY 异常中断" && mainRow?.steps.last?.kind == .command
          && mainRow?.activity.contains("make check") == true
          && mainRow?.contextUsage?.usedTokens == 12_000 && mainRow?.contextUsage?.windowTokens == 524_288
          && childRow?.isSubagent == true && childRow?.parentThreadID == "agy/\(mainID)"
          && childRow?.source == "子代理" && childRow?.pid == nil && childRow?.title == "核对子代理输出")

    // 2. Never-locked stale DB row does not enter tasks or interrupted.
    check("AGY 从未持锁的数据库残留行不计入任务也不误入异常中断区",
          !initial.tasks.contains { $0.threadId == "agy/\(staleID)" }
          && !initial.interrupted.contains { $0.threadId == "agy/\(staleID)" })

    // 3. includingSubagents: false filters out child rows.
    let noSub = try cli.poll(hosts: [mainID: [cliHost]], now: t0 + 31, includingSubagents: false)
    check("AGY includingSubagents=false 时过滤子代理，仅保留主会话",
          noSub.tasks.map(\.threadId) == ["agy/\(mainID)"] && noSub.interrupted.isEmpty)

    // 4. Title fallback chain: summary.title -> preview(<USER_REQUEST>) -> label · short ID.
    let titleFromDB = UUID().uuidString.lowercased()
    let titleFromPreview = UUID().uuidString.lowercased()
    let titleFallback = UUID().uuidString.lowercased()
    try db.upsert(id: titleFromDB, title: "  ## 数据库标题  ", preview: "备用预览", cwd: workspace,
                  status: "CASCADE_RUN_STATUS_RUNNING", startedAt: agyISO(t0 + 10), updatedAt: agyISO(t0 + 10))
    try db.upsert(id: titleFromPreview, title: "", preview: "<USER_REQUEST>\n预览里的标题\n第二行\n</USER_REQUEST>",
                  cwd: workspace, status: "CASCADE_RUN_STATUS_RUNNING", startedAt: agyISO(t0 + 11), updatedAt: agyISO(t0 + 11))
    try db.upsert(id: titleFallback, title: "   ", preview: "   ", cwd: workspace,
                  status: "CASCADE_RUN_STATUS_RUNNING", startedAt: agyISO(t0 + 12), updatedAt: agyISO(t0 + 12))
    let titleHosts: [String: [AGYHost]] = [
        titleFromDB: [cliHost],
        titleFromPreview: [cliHost],
        titleFallback: [cliHost]
    ]
    var titleSessions = AGYSessions(client: .cli, environment: ["TASKPULSE_AGY_DIR": cliDir.path])
    let titleList = try titleSessions.poll(hosts: titleHosts, now: t0 + 40, includingSubagents: false)
    let titlesByID = Dictionary(uniqueKeysWithValues: titleList.tasks.map { ($0.threadId, $0.title) })
    check("AGY 标题回退链路：库内 title、preview 去标签、最终回退到「AGI CLI · 短 ID」",
          titlesByID["agy/\(titleFromDB)"] == "数据库标题"
          && titlesByID["agy/\(titleFromPreview)"] == "预览里的标题"
          && titlesByID["agy/\(titleFallback)"] == "AGI CLI · \(titleFallback.prefix(8))")
    try db.update(id: titleFromDB, status: "CASCADE_RUN_STATUS_IDLE")
    try db.update(id: titleFromPreview, status: "CASCADE_RUN_STATUS_IDLE")
    try db.update(id: titleFallback, status: "CASCADE_RUN_STATUS_IDLE")

    // 5. WAITING vs CANCELING, BUSY and not_fully_idle = 1.
    try db.upsert(id: secondID, title: "第二个会话", preview: "", cwd: workspace,
                  status: "CASCADE_RUN_STATUS_RUNNING", startedAt: agyISO(t0 + 2), updatedAt: agyISO(t0 + 8))
    try db.upsert(id: busyID, title: "繁忙会话", preview: "", cwd: workspace,
                  status: "CASCADE_RUN_STATUS_BUSY", startedAt: agyISO(t0 + 3), updatedAt: agyISO(t0 + 9))
    try db.upsert(id: notIdleID, title: "未完全空闲", preview: "", cwd: workspace,
                  status: "CASCADE_RUN_STATUS_IDLE", startedAt: agyISO(t0 + 4), updatedAt: agyISO(t0 + 10), notFullyIdle: 1)
    try writeAGYTranscript(base: cliDir, id: secondID, events: [
        ["type": "USER_INPUT", "status": "DONE", "created_at": agyISO(t0 + 2), "content": "等待确认的任务"],
        ["type": "GENERIC", "status": "WAITING", "created_at": agyISO(t0 + 9)]
    ])
    let stateHosts: [String: [AGYHost]] = [
        mainID: [cliHost],
        secondID: [cliHost],
        busyID: [cliHost],
        notIdleID: [cliHost]
    ]
    let waitingList = try cli.poll(hosts: stateHosts, now: t0 + 50, includingSubagents: false)
    check("AGY WAITING 状态置顶且标记等你确认，同时识别 BUSY 与 not_fully_idle=1",
          waitingList.count == 4
          && waitingList.tasks.first?.threadId == "agy/\(secondID)"
          && waitingList.tasks.first?.waiting == true
          && waitingList.tasks.first?.approvalReadable == true
          && waitingList.tasks.first?.activity == "等你确认"
          && waitingList.tasks.contains { $0.threadId == "agy/\(busyID)" }
          && waitingList.tasks.contains { $0.threadId == "agy/\(notIdleID)" })

    try db.update(id: secondID, status: "CASCADE_RUN_STATUS_CANCELING")
    let cancelingList = try cli.poll(hosts: stateHosts, now: t0 + 52, includingSubagents: false)
    let cancelingRow = cancelingList.tasks.first { $0.threadId == "agy/\(secondID)" }
    check("AGY CANCELING 状态显示「正在取消」并覆盖 WAITING 标志",
          cancelingRow?.activity == "正在取消" && cancelingRow?.waiting == false && cancelingRow?.approvalReadable == false)

    // 6. Multiple hosts holding the same conversation clear single-host PID metadata.
    let secondHost = AGYHost(pid: 4102, startedAt: t0 - 5, cwd: workspace.path, hosting: .terminal)
    let multiHostList = try cli.poll(hosts: [mainID: [cliHost, secondHost]], now: t0 + 55, includingSubagents: false)
    let multiRow = multiHostList.tasks.first { $0.threadId == "agy/\(mainID)" }
    check("AGY 多宿主同持一对话时仍计一项，并清空单宿主 PID",
          multiHostList.count == 1 && multiRow?.pid == nil && multiRow?.hostStartedAt == nil)

    // 7. Desktop client prefix & source separation for the same conversation UUID.
    let desktopDB = try AGYTestDB(directory: desktopDir)
    try desktopDB.upsert(id: mainID, title: "桌面端同 ID 会话", preview: "", cwd: workspace,
                         status: "CASCADE_RUN_STATUS_RUNNING", startedAt: agyISO(t0), updatedAt: agyISO(t0 + 5))
    var desktop = AGYSessions(client: .desktop, environment: ["TASKPULSE_AGY_DESKTOP_DIR": desktopDir.path])
    let desktopHost = AGYHost(pid: 5201, startedAt: t0 - 20, cwd: workspace.path, hosting: .client)
    let desktopRun = try desktop.poll(hosts: [mainID: [desktopHost]], now: t0 + 60, includingSubagents: true)
    let desktopLost = try desktop.poll(hosts: [:], now: t0 + 65, includingSubagents: true)
    check("AGY 桌面端使用 agy-desktop/ 前缀与客户端来源，失锁中断也保留前缀",
          desktopRun.tasks.first?.threadId == "agy-desktop/\(mainID)"
          && desktopRun.tasks.first?.source == "Antigravity · 客户端"
          && desktopRun.tasks.first?.agent == .agy
          && desktopLost.interrupted.first?.threadId == "agy-desktop/\(mainID)"
          && desktopLost.interrupted.first?.agent == .agy)

    // 8. Host exit -> interrupted row (agent == .agy), child losing host does NOT produce interrupted row.
    try db.update(id: secondID, status: "CASCADE_RUN_STATUS_IDLE")
    try db.update(id: busyID, status: "CASCADE_RUN_STATUS_IDLE")
    try db.update(id: notIdleID, status: "CASCADE_RUN_STATUS_IDLE", notFullyIdle: 0)
    var lifecycle = AGYSessions(client: .cli, environment: ["TASKPULSE_AGY_DIR": cliDir.path])
    let beforeExit = try lifecycle.poll(hosts: [mainID: [cliHost]], now: t0 + 100, includingSubagents: true)
    let expectedTurn = beforeExit.tasks.first { $0.threadId == "agy/\(mainID)" }?.turnId
    let lossAt = t0 + 200
    let onExit = try lifecycle.poll(hosts: [:], now: lossAt, includingSubagents: true)
    let lostRow = onExit.interrupted.first
    check("AGY 宿主退出且数据库仍活跃：主会话进入异常中断区，子代理失锁不入中断",
          beforeExit.count == 2 && onExit.tasks.isEmpty
          && onExit.interrupted.count == 1
          && lostRow?.threadId == "agy/\(mainID)"
          && lostRow?.turnId == expectedTurn
          && lostRow?.title == "检查 AGY 异常中断"
          && lostRow?.agent == .agy
          && lostRow?.reason == "进程已退出，未正常结束"
          && lostRow?.interruptedAt == lossAt)

    // 9. 10-minute (600s) retention: kept at 599s, removed at 600s, does not reappear at 601s.
    let at599 = try lifecycle.poll(hosts: [:], now: lossAt + 599, includingSubagents: true)
    let at600 = try lifecycle.poll(hosts: [:], now: lossAt + 600, includingSubagents: true)
    let at601 = try lifecycle.poll(hosts: [:], now: lossAt + 601, includingSubagents: true)
    check("AGY 异常中断 599 秒内保留，满 600 秒移出且残留数据库行不再复现",
          at599.interrupted.count == 1 && at599.interrupted.first?.interruptedAt == lossAt
          && at600.interrupted.isEmpty && at601.interrupted.isEmpty
          && lifecycle.lossCount == 0 && lifecycle.seenCount == 0)

    // 10. Regaining lock clears interrupted; exiting again starts a fresh interrupted timestamp.
    _ = try lifecycle.poll(hosts: [mainID: [cliHost]], now: lossAt + 700, includingSubagents: true)
    let lostAgain = try lifecycle.poll(hosts: [:], now: lossAt + 720, includingSubagents: true)
    let recovered = try lifecycle.poll(hosts: [mainID: [cliHost]], now: lossAt + 740, includingSubagents: true)
    let lossCountAfterRecover = lifecycle.lossCount
    let lostThird = try lifecycle.poll(hosts: [:], now: lossAt + 760, includingSubagents: true)
    check("AGY 宿主重新持锁后立即清除异常中断并恢复运行，再次失锁重新计时",
          lostAgain.interrupted.first?.interruptedAt == lossAt + 720
          && recovered.tasks.contains { $0.threadId == "agy/\(mainID)" }
          && recovered.interrupted.isEmpty && lossCountAfterRecover == 0
          && lostThird.interrupted.first?.interruptedAt == lossAt + 760)

    // 11. Transitioning to IDLE or killed = 1 clears interrupted immediately.
    try db.update(id: secondID, status: "CASCADE_RUN_STATUS_RUNNING")
    var clearCheck = AGYSessions(client: .cli, environment: ["TASKPULSE_AGY_DIR": cliDir.path])
    _ = try clearCheck.poll(hosts: [mainID: [cliHost], secondID: [cliHost]], now: t0 + 800, includingSubagents: false)
    let twoLost = try clearCheck.poll(hosts: [:], now: t0 + 810, includingSubagents: false)
    try db.update(id: mainID, status: "CASCADE_RUN_STATUS_IDLE")
    let afterIdle = try clearCheck.poll(hosts: [:], now: t0 + 820, includingSubagents: false)
    try db.update(id: secondID, status: "CASCADE_RUN_STATUS_RUNNING", killed: 1)
    let afterKilled = try clearCheck.poll(hosts: [:], now: t0 + 830, includingSubagents: false)
    check("AGY 会话回到 IDLE 或 killed=1 后立即清除异常中断",
          twoLost.interrupted.count == 2
          && afterIdle.interrupted.map(\.threadId) == ["agy/\(secondID)"]
          && afterKilled.interrupted.isEmpty && clearCheck.lossCount == 0 && clearCheck.seenCount == 0)

    // 12. Standalone subagent losing host (when parent is already IDLE) never produces interrupted.
    try db.update(id: mainID, status: "CASCADE_RUN_STATUS_IDLE")
    try db.update(id: childID, status: "CASCADE_RUN_STATUS_RUNNING")
    var subOnly = AGYSessions(client: .cli, environment: ["TASKPULSE_AGY_DIR": cliDir.path])
    let subRunning = try subOnly.poll(hosts: [childID: [cliHost]], now: t0 + 850, includingSubagents: true)
    let subLost = try subOnly.poll(hosts: [:], now: t0 + 860, includingSubagents: true)
    check("AGY 独立子代理失锁不产生主列表异常中断",
          subRunning.tasks.map(\.threadId) == ["agy/\(childID)"]
          && subLost.tasks.isEmpty && subLost.interrupted.isEmpty && subOnly.lossCount == 0)

    // 13. Bad input: invalid UUID skipped, corrupted/truncated transcript handled safely.
    let badDir = root.appendingPathComponent("bad")
    let badDB = try AGYTestDB(directory: badDir)
    let validID = UUID().uuidString.lowercased()
    try badDB.upsert(id: "not-a-valid-uuid", title: "非法 UUID", cwd: workspace,
                     status: "CASCADE_RUN_STATUS_RUNNING", startedAt: agyISO(t0), updatedAt: agyISO(t0 + 5))
    try badDB.upsert(id: validID, title: "正常回退标题", cwd: workspace,
                     status: "CASCADE_RUN_STATUS_RUNNING", startedAt: agyISO(t0), updatedAt: agyISO(t0 + 5))
    var dirtyTranscript = try agyJSONLine([
        "type": "USER_INPUT",
        "status": "DONE",
        "created_at": agyISO(t0 + 1),
        "content": "<USER_REQUEST>\n坏文件里的合法标题\n</USER_REQUEST>"
    ])
    dirtyTranscript.append(Data("not json at all\n".utf8))
    dirtyTranscript.append(Data([0xFF, 0xFE, 0xC3, 0x28, 0x80, 10]))
    dirtyTranscript.append(Data(#"{"type":"GENERIC","status":"WAITING","created_at":"#.utf8)) // torn last line, no LF
    try writeAGYTranscript(base: badDir, id: validID, raw: dirtyTranscript)
    var badSessions = AGYSessions(client: .cli, environment: ["TASKPULSE_AGY_DIR": badDir.path])
    let badResult = try badSessions.poll(hosts: [validID: [cliHost], "not-a-valid-uuid": [cliHost]],
                                         now: t0 + 900, includingSubagents: true)
    check("AGY 坏输入：忽略非法 UUID，损坏/非 UTF-8/截断转录不崩溃并保留合法事件",
          badResult.tasks.map(\.threadId) == ["agy/\(validID)"]
          && badResult.tasks.first?.title == "坏文件里的合法标题"
          && badResult.tasks.first?.waiting == false)

    // 14. Bad input: missing DB returns empty; non-regular DB and unreadable path throw.
    let emptyDir = root.appendingPathComponent("missing-db")
    var missingSessions = AGYSessions(client: .cli, environment: ["TASKPULSE_AGY_DIR": emptyDir.path])
    let missingList = try missingSessions.poll(hosts: [:], now: t0 + 910, includingSubagents: true)
    let fileAsDir = root.appendingPathComponent("regular-file")
    try Data().write(to: fileAsDir)
    var unlistable = AGYSessions(client: .cli, environment: ["TASKPULSE_AGY_DIR": fileAsDir.path])
    var unlistableThrew = false
    do { _ = try unlistable.poll(hosts: [:], now: t0 + 910, includingSubagents: true) } catch { unlistableThrew = true }

    let dirAsDBRoot = root.appendingPathComponent("dir-as-db")
    try fm.createDirectory(at: dirAsDBRoot.appendingPathComponent("conversation_summaries.db"), withIntermediateDirectories: true)
    var dirAsDB = AGYSessions(client: .cli, environment: ["TASKPULSE_AGY_DIR": dirAsDBRoot.path])
    var dirAsDBThrew = false
    do { _ = try dirAsDB.poll(hosts: [:], now: t0 + 910, includingSubagents: true) } catch { dirAsDBThrew = true }

    let lockedDir = root.appendingPathComponent("locked-dir")
    _ = try AGYTestDB(directory: lockedDir)
    chmod(lockedDir.path, 0o000)
    defer { chmod(lockedDir.path, 0o755) }
    var lockedSessions = AGYSessions(client: .cli, environment: ["TASKPULSE_AGY_DIR": lockedDir.path])
    var lockedThrew = false
    do { _ = try lockedSessions.poll(hosts: [:], now: t0 + 910, includingSubagents: true) } catch { lockedThrew = true }
    chmod(lockedDir.path, 0o755)
    check("AGY 缺失数据库返回空，不可读路径或非常规文件数据库抛错",
          missingList.tasks.isEmpty && missingList.interrupted.isEmpty
          && unlistableThrew && dirAsDBThrew && lockedThrew)

    // 15. Cache reclamation: transcripts, seen and losses stay bounded and clear when sessions end or expire.
    let cacheDir = root.appendingPathComponent("cache")
    let cacheDB = try AGYTestDB(directory: cacheDir)
    let batchIDs = (0..<10).map { _ in UUID().uuidString.lowercased() }
    for (offset, id) in batchIDs.enumerated() {
        try cacheDB.upsert(id: id, title: "批量任务 \(offset)", cwd: workspace,
                           status: "CASCADE_RUN_STATUS_RUNNING", startedAt: agyISO(t0), updatedAt: agyISO(t0 + 5))
        try writeAGYTranscript(base: cacheDir, id: id, events: [
            ["type": "USER_INPUT", "status": "DONE", "created_at": agyISO(t0 + 1), "content": "批量任务 \(offset)"]
        ])
    }
    var cached = AGYSessions(client: .cli, environment: ["TASKPULSE_AGY_DIR": cacheDir.path])
    let allHosts = Dictionary(uniqueKeysWithValues: batchIDs.map { ($0, [cliHost]) })
    let batchAll = try cached.poll(hosts: allHosts, now: t0 + 1000, includingSubagents: true)
    let countsAll = (cached.transcriptCount, cached.seenCount, cached.lossCount)
    let halfHosts = Dictionary(uniqueKeysWithValues: batchIDs.prefix(5).map { ($0, [cliHost]) })
    let batchHalf = try cached.poll(hosts: halfHosts, now: t0 + 1010, includingSubagents: true)
    let countsHalf = (cached.transcriptCount, cached.seenCount, cached.lossCount)
    for id in batchIDs.prefix(5) { try cacheDB.update(id: id, status: "CASCADE_RUN_STATUS_IDLE") }
    let batchExpired = try cached.poll(hosts: [:], now: t0 + 1610, includingSubagents: true)
    check("AGY 缓存回收：活跃、部分失锁与结束超时后 transcripts/seen/losses 严格有界并归零",
          batchAll.count == 10 && countsAll == (10, 10, 0)
          && batchHalf.count == 5 && batchHalf.interrupted.count == 5 && countsHalf == (5, 5, 5)
          && batchExpired.tasks.isEmpty && batchExpired.interrupted.isEmpty
          && cached.transcriptCount == 0 && cached.seenCount == 0 && cached.lossCount == 0)

    try checkAGYTranscriptCache(root.appendingPathComponent("revisions"), host: cliHost, start: t0)
}

private func checkAGYTranscriptCache(_ directory: URL, host: AGYHost, start: TimeInterval) throws {
    let db = try AGYTestDB(directory: directory)
    let id = UUID().uuidString.lowercased()
    let url = directory.appendingPathComponent("brain/\(id)/.system_generated/logs/transcript.jsonl")
    let env = ["TASKPULSE_AGY_DIR": directory.path]
    var sessions = AGYSessions(client: .cli, environment: env)
    var console = SessionConsoleTail()
    func sample(_ time: TimeInterval) throws -> TaskRow? {
        try console.update(url, agent: .agy)
        return try sessions.poll(hosts: [id: [host]], now: start + time, includingSubagents: true).tasks.first
    }
    func transcript(_ title: String, tokens: Int) throws -> Data {
        let input = try agyJSONLine(["type": "USER_INPUT", "created_at": agyISO(start), "content": title])
        let body = "Created At: \(agyISO(start))\r\nCompleted At: \(agyISO(start + 1))\n\n\(title)\r\n第二行\u{2028}第三行"
        return try input + agyJSONLine(["type": "GENERIC", "created_at": agyISO(start + 1), "status": "WAITING",
                                        "input_tokens": tokens, "content": body])
    }
    try db.upsert(id: id, title: "摘要", startedAt: agyISO(start))
    let original = try transcript("旧", tokens: 11)
    try writeAGYTranscript(base: directory, id: id, raw: original)
    let mtime = Date(timeIntervalSince1970: start)
    try FileManager.default.setAttributes([.modificationDate: mtime], ofItemAtPath: url.path)
    let first = try sample(10)
    let stable = try sample(11)
    check("AGY 复用未变转录时继续计时，保留步骤、用量，终端不重复读取",
          first?.waiting == true && first?.steps.last?.text == "旧 第二行 第三行"
          && stable == first && stable?.elapsedSeconds == 11 && stable?.contextUsage?.usedTokens == 11
          && console.bytesRead == original.count && console.lines.last?.text == "旧\n第二行\n第三行")

    try db.upsert(id: id, title: "摘要", startedAt: agyISO(start + 2))
    let next = try sample(12)
    try db.upsert(id: id, title: "摘要")
    let restored = try sample(13)
    check("AGY 仅数据库更新轮次时重算等待、标题和步骤，保留最近用量，清空起点可恢复",
          next?.waiting == false && next?.title == "摘要" && next?.steps.isEmpty == true
          && next?.contextUsage?.usedTokens == 11 && restored == first && console.bytesRead == original.count)

    let changed = try transcript("新", tokens: 22)
    let file = try FileHandle(forWritingTo: url)
    defer { try? file.close() }
    try file.write(contentsOf: changed)
    try FileManager.default.setAttributes([.modificationDate: mtime], ofItemAtPath: url.path)
    let rewritten = try sample(14)
    check("AGY 同文件等长覆盖并恢复修改时间时面板与只读终端同时刷新",
          original.count == changed.count && rewritten?.title == "新" && rewritten?.contextUsage?.usedTokens == 22
          && rewritten?.steps.last?.text == "新 第二行 第三行" && console.lines.map(\.text) == ["新", "新\n第二行\n第三行"])

    let result = try agyJSONLine(["type": "GENERIC", "created_at": agyISO(start + 3),
                                  "content": "Created At: 非时间\n\nCompleted At: \(agyISO(start))"])
    try file.write(contentsOf: result.dropLast())
    let partial = try sample(15)
    try file.write(contentsOf: Data([10]))
    let complete = try sample(16)
    check("AGY 半行补齐后更新步骤，保留无效时间头和正文空行",
          partial == rewritten && complete?.steps.count == 2 && complete?.steps.last?.text.hasPrefix("Created At: 非时间") == true
          && console.lines.last?.text == "Created At: 非时间\n\nCompleted At: \(agyISO(start))")

    try db.upsert(id: id, title: "摘要", startedAt: agyISO(start))
    try file.truncate(atOffset: 0)
    let empty = try sample(17)
    check("AGY 截断后不沿用旧标题、等待、用量或终端内容",
          empty?.title == "摘要" && empty?.waiting == false && empty?.contextUsage == nil && console.lines.isEmpty)
}
