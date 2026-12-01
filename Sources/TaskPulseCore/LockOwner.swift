import Foundation

public enum Hosting: String, Encodable {
    case client, daemon, exec, terminal

    package static func fromExecutable(_ path: String) -> Hosting? {
        if path.contains("/ChatGPT.app/") || path.contains("/Codex.app/") { return .client }
        if path.contains("/app-server-daemon/") { return .daemon }
        return nil
    }

    var source: String {
        switch self {
        case .client: return "客户端"
        case .exec: return "终端 · exec"
        case .terminal, .daemon: return "终端"
        }
    }
}

public struct LockOwner {
    public let pid: Int32
    public let executable: String
    public let isExec: Bool
    public let hosting: Hosting
    public let openRollouts: [URL]
    /// Parent, start time and terminal of the holding process (004). Unknown by default.
    public var facts = HostFacts()

    public init(pid: Int32, executable: String, arguments: [String], openRollouts: [URL] = []) {
        self.pid = pid
        self.executable = executable
        isExec = Self.hasExecSubcommand(arguments)
        self.openRollouts = openRollouts
        if let host = Hosting.fromExecutable(executable) {
            hosting = host
        } else if arguments.contains("app-server") {
            hosting = .daemon
        } else if isExec {
            hosting = .exec
        } else {
            hosting = .terminal
        }
    }

    public init(pid: Int32, executable: String, isExec: Bool) {
        self.init(pid: pid, executable: executable, arguments: isExec ? ["exec"] : [])
    }

    // Arguments exclude argv[0]. Option values and the interactive prompt are not subcommands.
    private static func hasExecSubcommand(_ arguments: [String]) -> Bool {
        let takesValue: Set<String> = ["-c", "--config", "-m", "--model", "-C", "--cd", "-p", "--profile",
                                       "-s", "--sandbox", "-a", "--ask-for-approval", "-i", "--image",
                                       "--add-dir", "--enable", "--disable", "--local-provider", "--remote",
                                       "--remote-auth-token-env", "--target", "--add-plugin-dir"]
        var args = arguments.makeIterator()
        while let arg = args.next() {
            if arg == "--" { return false }
            if takesValue.contains(arg) { _ = args.next() }
            else if !arg.hasPrefix("-") { return arg == "exec" }
        }
        return false
    }

    func hosting(meta: ThreadMetadata) -> Hosting {
        hosting == .terminal && meta.isExec ? .exec : hosting
    }
}

// The vnode list is unordered. Associate paths only after collecting all of one process's descriptors.
package struct OpenThreadFiles {
    private let locks: String
    private let sessions: String
    private(set) package var ids = Set<String>()
    private var rollouts = Set<URL>()

    package init(locksPrefix: String, sessionsPrefix: String) {
        locks = locksPrefix
        sessions = sessionsPrefix
    }

    package mutating func insert(_ path: String) {
        if path.hasPrefix(locks), path.hasSuffix(".lock") {
            let name = path.dropFirst(locks.count).dropLast(5)
            if !name.isEmpty && !name.contains("/") { ids.insert(String(name)) }
        } else if path.hasPrefix(sessions), path.hasSuffix(".jsonl") {
            rollouts.insert(URL(fileURLWithPath: path))
        }
    }

    /// A shared host can keep a delegated rollout open without a separate thread writer lock.
    package var otherRollouts: [String: [URL]] {
        var byID: [String: [URL]] = [:]
        for url in rollouts {
            let stem = url.deletingPathExtension().lastPathComponent
            guard stem.hasPrefix("rollout-") else { continue }
            let id = String(stem.split(separator: "_", maxSplits: 1).first?.suffix(36) ?? "")
            if UUID(uuidString: id) != nil, !ids.contains(id) { byID[id, default: []].append(url) }
        }
        return byID
    }

    package func rollouts(for id: String) -> [URL] {
        rollouts.filter { $0.lastPathComponent.contains(id) }
    }
}
