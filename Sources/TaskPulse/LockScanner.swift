import Darwin
import Foundation
import TaskPulseCore

struct LockScanner {
    private let locksPrefix: String
    private let sessionsPrefix: String
    private var nonCodex = [ProcessIdentity: String]()
    /// Interactive Codex terminals that hold no lock (daemon clients), from the last `owners()`.
    private(set) var clients: [TerminalClient] = []

    init(home: URL) {
        locksPrefix = home.appendingPathComponent("thread-writer-locks").resolvingSymlinksInPath().standardizedFileURL.path + "/"
        sessionsPrefix = home.appendingPathComponent("sessions").resolvingSymlinksInPath().standardizedFileURL.path + "/"
    }

    mutating func owners() -> [String: LockOwner] {
        var result = [String: LockOwner]()
        var liveNonCodex = [ProcessIdentity: String]()
        liveNonCodex.reserveCapacity(nonCodex.count)
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        var terminals = [TerminalClient]()
        for pid in Self.processes() where pid > 0 {
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout.size(ofValue: info))
            let identified = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size
            if !identified && proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0) <= 0 { continue }
            let identity = ProcessIdentity(pid: pid, seconds: info.pbi_start_tvsec, microseconds: info.pbi_start_tvusec)
            // exec() can replace a shell with codex without changing PID or birth time.
            let command = withUnsafeBytes(of: &info.pbi_comm) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
            if identified, nonCodex[identity] == command {
                liveNonCodex[identity] = command
                continue
            }
            guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { continue }
            let executable = String(cString: path)
            guard executable.split(separator: "/").last?.lowercased().contains("codex") == true else {
                if identified { liveNonCodex[identity] = command }
                continue
            }
            var files = OpenThreadFiles(locksPrefix: locksPrefix, sessionsPrefix: sessionsPrefix)
            for fd in Self.descriptors(pid) where fd.proc_fdtype == PROX_FDTYPE_VNODE {
                var info = vnode_fdinfowithpath()
                let size = Int32(MemoryLayout.size(ofValue: info))
                guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, size) == size else { continue }
                let path = withUnsafeBytes(of: &info.pvip.vip_path) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
                files.insert(path)
            }
            let facts = identified ? Self.facts(info) : HostFacts()
            guard !files.ids.isEmpty else {
                // A daemon client: the interactive TUI has a controlling terminal and no subcommand.
                if facts.hasTerminal == true, Hosting.fromExecutable(executable) == nil,
                   executable.split(separator: "/").last == "codex", let cwd = Self.directory(pid) {
                    let argv = Self.arguments(pid)
                    if !argv.contains(where: { ["app-server", "exec", "mcp-server"].contains($0) }) {
                        terminals.append(TerminalClient(pid: pid, cwd: cwd, arguments: argv))
                    }
                }
                continue
            }
            let argv = Hosting.fromExecutable(executable) == nil ? Self.arguments(pid) : []
            for id in files.ids {
                var owner = LockOwner(pid: pid, executable: executable, arguments: argv, openRollouts: files.rollouts(for: id))
                owner.facts = facts
                result[id] = owner
            }
        }
        nonCodex = liveNonCodex
        clients = terminals
        return result
    }

    /// Start time, parent and controlling terminal of any process (e.g. a Claude task's PID).
    static func facts(pid: pid_t) -> HostFacts? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard pid > 0, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return facts(info)
    }

    private static func facts(_ info: proc_bsdinfo) -> HostFacts {
        HostFacts(startedAt: TimeInterval(info.pbi_start_tvsec) + TimeInterval(info.pbi_start_tvusec) / 1_000_000,
                  parentPID: Int32(bitPattern: info.pbi_ppid),
                  hasTerminal: info.pbi_flags & UInt32(PROC_FLAG_CONTROLT) != 0)
    }

    private static func directory(_ pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: &info.pvi_cdir.vip_path) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
        return path.isEmpty ? nil : path
    }

    private struct ProcessIdentity: Hashable {
        let pid: pid_t
        let seconds: UInt64
        let microseconds: UInt64
    }

    private static func processes() -> [pid_t] {
        var capacity = max(64, Int(proc_listallpids(nil, 0)) + 32)
        while true {
            var pids = [pid_t](repeating: 0, count: capacity)
            let count = Int(proc_listallpids(&pids, Int32(capacity * MemoryLayout<pid_t>.stride)))
            guard count > 0 else { return [] }
            if count < capacity { return Array(pids.prefix(count)) }
            capacity *= 2
        }
    }

    private static func descriptors(_ pid: pid_t) -> [proc_fdinfo] {
        let stride = MemoryLayout<proc_fdinfo>.stride
        let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard bytes > 0 else { return [] }
        var capacity = Int(bytes) / stride + 16
        while true {
            var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: capacity)
            let count = Int(proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(capacity * stride))) / stride
            if count < capacity { return Array(fds.prefix(max(0, count))) }
            capacity *= 2
        }
    }

    // KERN_PROCARGS2: argc, executable and padding, argc nul-terminated arguments, then environment.
    private static func arguments(_ pid: pid_t) -> [String] {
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
}
