import Darwin
import Foundation

/// Only the dedicated usage subcommand is safe to automate. Older versions may treat
/// an unknown subcommand as a prompt, so verify the CLI before asking for quota.
package enum AGYQuotaClient {
    package enum Failure: String, Error {
        case missing = "未找到 agy，请安装 Antigravity CLI。"
        case upgrade = "请更新 agy 到 1.5.22 或以上版本。"
        case unavailable = "请检查网络和 agy 登录状态后刷新。"
        case timedOut = "agy 查询超时，请稍后刷新。"
        case invalid = "agy 未返回可用的额度。"
    }

    package static func installed() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates = [home.appendingPathComponent(".local/bin/agy"),
                          URL(fileURLWithPath: "/opt/homebrew/bin/agy"), URL(fileURLWithPath: "/usr/local/bin/agy")]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    package static func fetch(executable: URL?, timeout: Duration = .seconds(12)) async throws -> ProviderQuota {
        guard let executable else { throw Failure.missing }
        let deadline = ContinuousClock.now + timeout
        let output = try await run(executable, ["--version"], until: deadline)
        let version = String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ Int($0).map { $0 >= 0 } == true }),
              !parts.compactMap({ Int($0) }).lexicographicallyPrecedes([1, 5, 22]) else { throw Failure.upgrade }
        let data = try await run(executable, ["usage", "--json"], until: deadline)
        guard let quota = QuotaParser.antigravity(data, now: Date().timeIntervalSince1970) else { throw Failure.invalid }
        return quota
    }

    private static func run(_ url: URL, _ args: [String], until deadline: ContinuousClock.Instant) async throws -> Data {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = url
        process.arguments = args
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        var environment = ProcessInfo.processInfo.environment
        environment["AGY_CLI_DISABLE_AUTO_UPDATE"] = "true"
        process.environment = environment
        let output = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardOutput = output
        let fd = output.fileHandleForReading.fileDescriptor
        guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw Failure.unavailable }
        try process.run()
        defer {
            if process.isRunning { process.terminate() }
            try? output.fileHandleForReading.close()
        }
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while true {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else { throw Failure.timedOut }
            let size = Darwin.read(fd, &buffer, buffer.count)
            if size > 0 {
                guard result.count + size <= 1_048_576 else { throw Failure.invalid }
                result.append(contentsOf: buffer.prefix(size))
                continue
            }
            if size == 0, !process.isRunning { break }
            if size < 0, errno != EAGAIN, errno != EINTR { throw Failure.unavailable }
            try await Task.sleep(for: .milliseconds(40))
        }
        guard process.terminationStatus == 0 else { throw Failure.unavailable }
        return result
    }
}
