import Darwin
import Foundation

package struct AgentPaths: Sendable {
    package let codex: URL
    package let socket: String
    package let claudeContext: URL?
    let codexBar: URL?

    package init(_ environment: [String: String] = ProcessInfo.processInfo.environment) {
        func path(_ key: String) -> URL? {
            environment[key].map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
        }
        let files = FileManager.default
        codex = path("TASKPULSE_CODEX_HOME") ?? files.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
        socket = environment["TASKPULSE_DAEMON_SOCK"] ?? codex.appendingPathComponent("app-server-control/app-server-control.sock").path
        claudeContext = path("TASKPULSE_CLAUDE_CONTEXT_DIR") ?? files.urls(for: .cachesDirectory, in: .userDomainMask)
            .first?.appendingPathComponent("local.taskpulse/claude-context", isDirectory: true)
        codexBar = path("TASKPULSE_CODEXBAR_CACHE") ?? files.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?.appendingPathComponent("CodexBar/CLIUsageCache/usage.json")
    }
}

/// Only used while the Mac panel is visible. This never runs on the task polling queue.
package struct LocalQuotas {
    private let paths: AgentPaths
    private var catalog = RolloutCatalog()
    private var cache: [URL: (stamp: FileStamp, sample: ProviderQuota?)] = [:]
    private static let tailLimit = 256 * 1024
    private static let marker = Data(#""rate_limits""#.utf8)
    package private(set) var bytesRead: UInt64 = 0

    package init(paths: AgentPaths = AgentPaths()) { self.paths = paths }

    package mutating func read(now: Date, active: [URL] = []) -> [ProviderQuota] {
        var readings: [ProviderQuota] = []
        if let data = Self.snapshot(paths.claudeContext?.appendingPathComponent(".quota.json"), limit: 4096),
           let value = QuotaParser.claude(data) { readings.append(value) }
        if let data = Self.snapshot(paths.codexBar, limit: 1_048_576) {
            readings += QuotaParser.codexBar(data)
        }
        // Include resumed sessions even if their creation directory is outside the catalog.
        let sessions = paths.codex.appendingPathComponent("sessions")
        let files: [URL]
        do {
            try catalog.refresh(root: sessions, now: now, ids: [])
            files = catalog.files
        } catch { files = [] }
        let candidates = RolloutCatalog.newestFirst(Array(Set(active + files))).prefix(12)
        var next: [URL: (FileStamp, ProviderQuota?)] = [:]
        for url in candidates {
            guard let (file, stamp) = Self.openRegular(url) else { continue }
            defer { try? file.close() }
            if let entry = cache[url], stamp.matchesVersion(entry.stamp) {
                next[url] = entry
            } else {
                do {
                    let size = min(Int(stamp.length), Self.tailLimit)
                    let start = stamp.length - UInt64(size)
                    try file.seek(toOffset: start)
                    guard let data = try file.read(upToCount: size, counting: &bytesRead), data.count == size else { continue }
                    next[url] = (stamp, Self.lastEvent(data, clipped: start > 0, now: now.timeIntervalSince1970))
                } catch { continue }
            }
            if let sample = next[url]?.1 { readings.append(sample) }
        }
        cache = next
        return readings
    }

    private static func lastEvent(_ data: Data, clipped: Bool, now: TimeInterval) -> ProviderQuota? {
        // Only newline-committed events count. Never interpret a clipped head as a record.
        var end = data.lastIndex(of: 10)
        while let stop = end {
            end = data[..<stop].lastIndex(of: 10)
            if clipped && end == nil { break }
            let line = data[(end.map { $0 + 1 } ?? 0)..<stop]
            if line.range(of: marker) != nil, let sample = QuotaParser.codexEvent(line), sample.observedAt <= now {
                return sample
            }
        }
        return nil
    }

    private static func openRegular(_ url: URL, isPrivate: Bool = false) -> (FileHandle, FileStamp)? {
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid(),
              !isPrivate || info.st_mode & 0o077 == 0 else { return nil }
        return (handle, FileStamp(info))
    }

    private static func snapshot(_ url: URL?, limit: Int) -> Data? {
        guard let url, let (file, stamp) = openRegular(url, isPrivate: true) else { return nil }
        defer { try? file.close() }
        guard stamp.length <= limit, let data = try? file.read(upToCount: limit), data.count == stamp.length,
              stamp.matchesVersion(try? FileStamp(file)) else { return nil }
        return data
    }
}
