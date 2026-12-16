import AppKit
import Darwin
import Foundation
import Observation
import TaskPulseCore

/// Outcome of one control the user picked, for the panel to show (004).
struct ActionResult: Equatable, Identifiable {
    let id = UUID()
    let control: TaskControl
    let threadId: String
    let title: String
    let succeeded: Bool
    /// One line in Chinese, e.g. "已中断「修复导入」：codex exec 记录了中断并退出".
    let message: String
    let at: Date
}

/// Runs task controls off the main thread and publishes the results.
/// The UI reads `lastResult` and `pending` through `@Environment(TaskActions.self)`.
@Observable final class TaskActions {
    /// Most recent finished action, newest wins.
    private(set) var lastResult: ActionResult?
    /// Thread ids with an action in flight. The UI should disable that row's buttons.
    private(set) var pending = Set<String>()
    @ObservationIgnored private let controller: TaskController
    @ObservationIgnored private let queue = DispatchQueue(label: "local.taskpulse.control", qos: .userInitiated)

    init(collector: Collector) {
        controller = TaskController(collector: collector)
    }

    var panelActions: PanelActions { PanelActions { [weak self] control, row in self?.perform(control, row) } }

    func perform(_ control: TaskControl, _ row: TaskRow) {
        guard !pending.contains(row.threadId) else { return }
        pending.insert(row.threadId)
        queue.async { [weak self] in
            guard let self else { return }
            let result = controller.perform(control, row)
            DispatchQueue.main.async {
                self.pending.remove(row.threadId)
                self.lastResult = result
            }
        }
    }
}

/// Performs interrupt / terminate / reveal with the 004 safety rules:
/// never signal a shared host (desktop app-server, app-server daemon); signal only processes of the
/// current user whose executable is codex/claude, whose PID and start time match the last collection,
/// and (Codex) that still hold the thread's lock. Every attempt is logged to
/// ~/Library/Logs/TaskPulse/actions.log.
final class TaskController {
    private let collector: Collector
    private let daemon: DaemonClient
    private let locks: String
    private let log: URL

    init(collector: Collector, environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.collector = collector
        let paths = AgentPaths(environment)
        let home = paths.codex
        daemon = DaemonClient(path: paths.socket)
        locks = home.appendingPathComponent("thread-writer-locks").resolvingSymlinksInPath().standardizedFileURL.path + "/"
        log = environment["TASKPULSE_ACTION_LOG"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/TaskPulse/actions.log")
    }

    func perform(_ control: TaskControl, _ row: TaskRow) -> ActionResult {
        let outcome: Result<String, Refusal>
        if !row.controls.contains(control) {
            outcome = .failure(Refusal("这项任务不支持此操作"))
        } else if control == .dismiss {
            outcome = collector.dismissSubagent(row)
                ? .success("从 TaskPulse 面板移除，有新记录时自动恢复显示")
                : .failure(Refusal("这项子代理的状态已更新"))
        } else if control == .reveal {
            outcome = reveal(row)
        } else if collector.currentTarget(control, on: row) == nil {
            outcome = .failure(Refusal("任务信息已过期，请等面板刷新后再试"))
        } else if row.agent == .codex && row.hosting == .daemon {
            let clean = control == .terminate
            outcome = daemon.stop(threadId: row.threadId, turnId: row.turnId, cleanBackground: clean).map { .failure(Refusal($0)) }
                ?? .success(clean ? "已结束本轮，并清理了这条对话留在后台的命令；对话保留" :
                                    "已中断本轮，对话保留；本轮启动的后台命令可能仍在运行，需要时点「结束」清理")
        } else {
            outcome = signal(control, row)
        }
        let verb = ["interrupt": "中断", "terminate": "结束", "reveal": "打开", "dismiss": "移除"][control.rawValue] ?? control.rawValue
        let result: ActionResult
        switch outcome {
        case .success(let detail):
            result = ActionResult(control: control, threadId: row.threadId, title: row.title, succeeded: true,
                                  message: "已\(verb)「\(row.title)」：\(detail)", at: Date())
        case .failure(let refusal):
            result = ActionResult(control: control, threadId: row.threadId, title: row.title, succeeded: false,
                                  message: "未能\(verb)「\(row.title)」：\(refusal.reason)", at: Date())
        }
        write(result, row)
        return result
    }

    struct Refusal: Error { let reason: String; init(_ reason: String) { self.reason = reason } }

    // MARK: reveal

    private func reveal(_ row: TaskRow) -> Result<String, Refusal> {
        guard row.agent == .codex, row.hosting == .client,
              let url = URL(string: "codex://threads/\(row.threadId)") else { return .failure(Refusal("没有可打开的窗口")) }
        return NSWorkspace.shared.open(url) ? .success("已在 Codex 客户端打开这条对话") : .failure(Refusal("系统未能打开 Codex 客户端"))
    }

    // MARK: signals

    private func signal(_ control: TaskControl, _ row: TaskRow) -> Result<String, Refusal> {
        let target: LiveProcess
        switch verify(control, row) {
        case .success(let process): target = process
        case .failure(let refusal): return .failure(refusal)
        }
        // Commands the task started; they would outlive a killed host (verified for exec and TUI).
        let family = LiveProcess.descendants(of: target)
        // Enumerating the process tree can span a refresh. Do not act on a replacement.
        guard collector.confirmsTarget(control, on: row), target.isAlive else {
            return .failure(Refusal("任务信息已过期，请等面板刷新后再试"))
        }
        var detail: String
        var exited = true
        // codex exec handles SIGINT: records turn_aborted, stops its commands and exits.
        let graceful = row.agent == .codex && row.hosting == .exec
        if control == .interrupt {
            guard graceful else { return .failure(Refusal("这项任务不支持中断")) }
            target.send(SIGINT)
            guard target.waitForExit(seconds: 10) else {
                return .failure(Refusal("已发送中断，10 秒内进程仍在运行，可改用「结束」"))
            }
            detail = "codex exec 记录了中断并退出"
        } else {
            if graceful {
                target.send(SIGINT)
                if target.waitForExit(seconds: 10) { detail = "codex exec 记录了中断并退出" }
                else { (exited, detail) = forceEnd(target) }
            } else {
                (exited, detail) = forceEnd(target)
            }
        }
        let leftovers = Self.clean(family)
        if leftovers.cleaned > 0 { detail += "；另结束了 \(leftovers.cleaned) 个遗留的子进程" }
        if leftovers.surviving > 0 { detail += "；仍有 \(leftovers.surviving) 个子进程未能结束" }
        return exited ? .success(detail) : .failure(Refusal(detail))
    }

    private func forceEnd(_ target: LiveProcess) -> (exited: Bool, detail: String) {
        target.send(SIGTERM)
        if target.waitForExit(seconds: 5) { return (true, "进程已退出") }
        target.send(SIGKILL)
        return target.waitForExit(seconds: 2) ? (true, "进程 5 秒内未响应结束请求，已强制结束") : (false, "进程未能结束")
    }

    /// SIGTERM, then SIGKILL, descendants that are still the same processes.
    private static func clean(_ family: [LiveProcess]) -> (cleaned: Int, surviving: Int) {
        let alive = family.filter(\.isAlive)
        alive.forEach { $0.send(SIGTERM) }
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline, alive.contains(where: \.isAlive) { usleep(100_000) }
        alive.filter(\.isAlive).forEach { $0.send(SIGKILL) }
        usleep(200_000)
        let surviving = alive.filter(\.isAlive).count
        return (alive.count - surviving, surviving)
    }

    /// The safety rules (TaskManagement.signalRefusal). Any failure refuses the action.
    private func verify(_ control: TaskControl, _ row: TaskRow) -> Result<LiveProcess, Refusal> {
        let live = row.pid.flatMap { LiveProcess(pid: $0) }
        let check = live.map { ProcessCheck(pid: $0.pid, startedAt: $0.startedAt, uid: $0.uid, executable: $0.executable,
                                            arguments: $0.arguments,
                                            holdsThreadLock: row.agent == .codex && $0.holdsLock(locks + row.threadId + ".lock")) }
        let recorded = collector.currentTarget(control, on: row)?.host
        if let reason = TaskManagement.signalRefusal(row, recorded: recorded, live: check, uid: getuid(), ownPID: getpid()) {
            return .failure(Refusal(reason))
        }
        return live.map { .success($0) } ?? .failure(Refusal("进程已经退出"))
    }

    // MARK: log

    private func write(_ result: ActionResult, _ row: TaskRow) {
        let time = ISO8601DateFormatter.string(from: result.at, timeZone: .current, formatOptions: [.withInternetDateTime])
        let target = "\(row.agent.rawValue)/\(row.hosting.rawValue) thread=\(row.threadId) pid=\(row.pid.map(String.init) ?? "-")"
        let line = [time, result.control.rawValue, target, result.succeeded ? "ok" : "refused", result.message]
            .joined(separator: "\t").replacingOccurrences(of: "\n", with: " ") + "\n"
        try? FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let file = try? FileHandle(forWritingTo: log) {
            defer { try? file.close() }
            _ = try? file.seekToEnd()
            try? file.write(contentsOf: Data(line.utf8))
        } else {
            try? Data(line.utf8).write(to: log)
        }
    }
}

/// A process identified by PID plus start time, so a reused PID is never mistaken for it.
struct LiveProcess {
    let pid: pid_t
    let startedAt: TimeInterval
    let uid: uid_t
    let parent: pid_t

    init?(pid: pid_t) {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_status != UInt32(SZOMB) else { return nil }
        self.pid = pid
        startedAt = TimeInterval(info.pbi_start_tvsec) + TimeInterval(info.pbi_start_tvusec) / 1_000_000
        uid = info.pbi_uid
        parent = pid_t(bitPattern: info.pbi_ppid)
    }

    /// Still running and still the same process.
    var isAlive: Bool { LiveProcess(pid: pid)?.startedAt == startedAt }

    func send(_ signal: Int32) {
        if isAlive { kill(pid, signal) }
    }

    func waitForExit(seconds: Double) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while isAlive {
            if Date() >= deadline { return false }
            usleep(100_000)
        }
        return true
    }

    var executable: String {
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return "" }
        return String(cString: path)
    }

    /// argv without argv[0] (KERN_PROCARGS2).
    var arguments: [String] {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &bytes, &size, nil, 0) == 0, size > 4 else { return [] }
        let argc = bytes.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        guard argc > 1, var index = bytes[4..<size].firstIndex(of: 0) else { return [] }
        while index < size && bytes[index] == 0 { index += 1 }
        var arguments: [String] = []
        for arg in 0..<argc {
            guard index < size, let end = bytes[index..<size].firstIndex(of: 0) else { break }
            if arg > 0 { arguments.append(String(decoding: bytes[index..<end], as: UTF8.self)) }
            index = end + 1
        }
        return arguments
    }

    func holdsLock(_ lock: String) -> Bool {
        let stride = MemoryLayout<proc_fdinfo>.stride
        let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard bytes > 0 else { return false }
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(bytes) / stride + 16)
        let count = Int(proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(fds.count * stride))) / stride
        for fd in fds.prefix(max(0, count)) where fd.proc_fdtype == PROX_FDTYPE_VNODE {
            var info = vnode_fdinfowithpath()
            let size = Int32(MemoryLayout.size(ofValue: info))
            guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, size) == size else { continue }
            let path = withUnsafeBytes(of: &info.pvip.vip_path) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
            if path == lock { return true }
        }
        return false
    }

    /// Every process below `root`, same user only, captured before the root is signalled.
    static func descendants(of root: LiveProcess) -> [LiveProcess] {
        var capacity = Int(proc_listallpids(nil, 0)) + 64
        var pids = [pid_t](repeating: 0, count: max(capacity, 64))
        capacity = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride)))
        var children = [pid_t: [LiveProcess]]()
        for pid in pids.prefix(max(0, capacity)) where pid > 1 {
            guard let process = LiveProcess(pid: pid), process.uid == root.uid else { continue }
            children[process.parent, default: []].append(process)
        }
        var result = [LiveProcess]()
        var queue = [root.pid]
        while let next = queue.popLast() {
            for child in children[next] ?? [] where child.startedAt >= root.startedAt {
                result.append(child)
                queue.append(child.pid)
            }
        }
        return result
    }
}
