import Foundation
import TaskPulseCore

// Substitute only the OS lock inventory. Exercise Collector, its real reader,
// 14-day catalog and the real DaemonClient against a private home.
struct LockScanner {
    var agyHosts: [AGYSessions.Client: [String: [AGYHost]]] { [:] }
    static var held: [String: LockOwner] = [:]
    static var terminals: [TerminalClient] = []
    static var hostFacts: [pid_t: HostFacts] = [:]
    private let home: URL
    init(home: URL, agySessions: [AGYSessions]) { self.home = home }
    func threadFiles(_ pid: pid_t) -> OpenThreadFiles {
        let locks = home.appendingPathComponent("thread-writer-locks").path + "/"
        var files = OpenThreadFiles(locksPrefix: locks, sessionsPrefix: home.appendingPathComponent("sessions").path + "/")
        for (id, owner) in Self.held where owner.pid == pid {
            files.insert(locks + id + ".lock")
            for url in owner.openRollouts { files.insert(url.path) }
        }
        return files
    }
    var clients: [TerminalClient] { Self.terminals }
    static var openOnly: [String: LockOwner] = [:]
    var rolloutOwners: [String: LockOwner] { Self.openOnly }
    func owners(includingSubagents: Bool = false) -> [String: LockOwner] { Self.held }
    static func facts(pid: pid_t) -> HostFacts? { hostFacts[pid] }
}

@main enum Check {
    static func main() throws {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: fm.currentDirectoryPath)
        let home = root.appendingPathComponent(".build/collector-check-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: home) }
        let today = Date()
        let date = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: today)
        let day = String(format: "%04d/%02d/%02d", date.year!, date.month!, date.day!)
        let sessions = home.appendingPathComponent("sessions")
        for folder in ["2001/03/04", day] {
            try fm.createDirectory(at: sessions.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        let active = try String(contentsOf: root.appendingPathComponent("Fixtures/exec.jsonl"), encoding: .utf8)
        let id = "bbbbbbbb-0000-4000-8000-000000000002"
        let open = sessions.appendingPathComponent("2001/03/04/rollout-\(id)_part.jsonl")
        let wrong = sessions.appendingPathComponent("2001/03/04/rollout-other_\(id).jsonl")
        let recent = sessions.appendingPathComponent("\(day)/rollout-\(id).jsonl")
        try active.write(to: open, atomically: true, encoding: .utf8)
        try active.replacingOccurrences(of: id, with: "other").write(to: wrong, atomically: true, encoding: .utf8)
        try active.replacingOccurrences(of: "summer", with: "fallback").write(to: recent, atomically: true, encoding: .utf8)
        let collector = Collector(environment: ["TASKPULSE_CODEX_HOME": home.path, "TASKPULSE_CLAUDE_HOME": home.path,
                                                "TASKPULSE_AGY_DIR": home.appendingPathComponent("agy").path,
                                                "TASKPULSE_AGY_DESKTOP_DIR": home.appendingPathComponent("agy-desktop").path,
                                                "TASKPULSE_DAEMON_SOCK": home.appendingPathComponent("missing.sock").path])
        let temp = LockOwner(pid: 7, executable: "/bin/codex", arguments: ["-c", "a=b"])
        func collect(_ urls: [URL], _ args: [String] = ["exec"]) -> Snapshot {
            LockScanner.held = [id: LockOwner(pid: 8, executable: "/bin/codex", arguments: args, openRollouts: urls), "temp": temp]
            return collector.collect()
        }
        var s = collect([wrong, open])
        precondition(s.count == 1 && s.tasks.first?.turnId == "summer" && s.daemon == "未使用")
        print("PASS 持锁进程打开的旧分段优先于最近目录的同 id 更新文件，首行 id 错配不计")
        LockScanner.held[id]?.facts.startedAt = 100
        let selected = collector.collect().tasks[0]
        precondition(collector.confirmsTarget(.terminate, on: selected))
        LockScanner.held[id] = LockOwner(pid: 8, executable: "/bin/codex", arguments: ["exec"], openRollouts: [recent])
        precondition(collector.currentTarget(.terminate, on: selected) != nil)
        precondition(!collector.confirmsTarget(.terminate, on: selected))
        print("PASS 两次采集之间持锁者已换分段，执行前的只读核对拒绝旧确认")
        s = collect([wrong])
        precondition(s.tasks.first?.turnId == "fallback")
        print("PASS 打开的候选首行不匹配时回退到目录候选")
        s = collect([])
        precondition(s.count == 1 && s.tasks.first?.turnId == "fallback")
        print("PASS 仅有锁的临时线程不计；有记录的线程仍能通过目录回退")
        try active.replacingOccurrences(of: #""source":"exec""#, with: #""source":"cli""#)
            .write(to: open, atomically: true, encoding: .utf8)
        s = collect([open], ["app-server"])
        precondition(s.daemon == "不可读" && s.approvalNotes == ["终端审批状态不可读"] && s.count == 1)
        print("PASS 存在守护进程持锁且连接失败仍计数并提示")
        let childID = UUID().uuidString.lowercased()
        let childFile = sessions.appendingPathComponent("\(day)/rollout-\(childID).jsonl")
        let child = """
        {"type":"session_meta","payload":{"id":"\(childID)","cwd":"/fixture","thread_source":"subagent","agent_path":"/root/verify"}}
        {"type":"event_msg","payload":{"type":"task_started","turn_id":"child-turn","started_at":100}}
        """
        try (child + "\n").write(to: childFile, atomically: true, encoding: .utf8)
        LockScanner.openOnly = [childID: LockOwner(pid: 7, executable: "/bin/codex", arguments: [], openRollouts: [childFile])]
        s = collect([open], ["app-server"])
        let sub = s.tasks.first(where: { $0.id == childID })
        precondition(sub?.isSubagent == true && sub?.transcriptURL == childFile && sub?.controls.isEmpty == true)
        precondition(s.mainSessions.count == 1 && s.count == 2)
        LockScanner.openOnly = [:]
        s = collect([open], ["app-server"])
        precondition(!s.tasks.contains(where: { $0.id == childID }) && !s.interrupted.contains(where: { $0.id == childID }))
        print("PASS Codex 共享宿主持有子任务记录时可独立平铺，关闭该记录后下线")
    }
}
