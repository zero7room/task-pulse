import AppKit
import Darwin

/// A terminal screen can only be attributed while the chosen process owns the foreground process group.
struct TerminalScreenTarget: Equatable {
    let pid: Int32
    let birth: TimeInterval
    let tty: String
    let device: UInt32
    let bundle: String

    static func identify(_ pid: Int32) -> Self? {
        guard let process = info(pid), process.pbi_uid == getuid(), process.pbi_pgid > 0,
              process.pbi_flags & UInt32(PROC_FLAG_CONTROLT) != 0, process.e_tpgid == process.pbi_pgid else { return nil }
        var name = [CChar](repeating: 0, count: 128)
        guard devname_r(dev_t(bitPattern: process.e_tdev), S_IFCHR, &name, Int32(name.count)) != nil else { return nil }
        let device = String(cString: name)
        guard device.hasPrefix("ttys"), device.utf8.dropFirst(4).allSatisfy({ (48...57).contains($0) }) else { return nil }
        var ancestor = process.pbi_ppid
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        for _ in 0..<32 where ancestor > 1 {
            let parent = Int32(bitPattern: ancestor)

            if proc_pidpath(parent, &path, UInt32(path.count)) > 0 {
                let path = String(cString: path)
                let bundle: String?
                if path.hasSuffix("/Terminal.app/Contents/MacOS/Terminal") { bundle = "com.apple.Terminal" }
                else if path.hasSuffix("/iTerm.app/Contents/MacOS/iTerm2") || path.hasSuffix("/iTerm2.app/Contents/MacOS/iTerm2") {
                    bundle = "com.googlecode.iterm2"
                } else { bundle = nil }
                if let bundle {
                    let birth = Double(process.pbi_start_tvsec) + Double(process.pbi_start_tvusec) / 1_000_000
                    return Self(pid: pid, birth: birth, tty: "/dev/" + device, device: process.e_tdev, bundle: bundle)
                }
            }
            guard let next = parentPID(parent), next != ancestor else { break }
            ancestor = next
        }
        return nil
    }

    private static func info(_ pid: Int32) -> proc_bsdinfo? {
        var result = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: result))
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &result, size) == size ? result : nil
    }

    private static func parentPID(_ pid: Int32) -> UInt32? {
        if let parent = info(pid)?.pbi_ppid { return parent }
        // A user's shell may sit below root-owned login(1). Its public process entry still identifies the parent.
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var record = kinfo_proc()
        var size = MemoryLayout.size(ofValue: record)
        guard sysctl(&mib, 4, &record, &size, nil, 0) == 0, size == MemoryLayout.size(ofValue: record),
              record.kp_proc.p_pid == pid else { return nil }
        return UInt32(bitPattern: record.kp_eproc.e_ppid)
    }

    private var stillForeground: Bool {
        guard let process = Self.info(pid), process.e_tdev == device, process.e_tpgid == process.pbi_pgid else { return false }
        return Double(process.pbi_start_tvsec) + Double(process.pbi_start_tvusec) / 1_000_000 == birth
    }

    struct Frame: Codable { var text: String?; var message: String? }

    var screenScript: String {
        let read: String
        if bundle == "com.apple.Terminal" {
            read = "repeat with tabRef in tabs of win\nif tty of tabRef is wanted then return contents of tabRef\nend repeat"
        } else {
            read = "repeat with tabRef in tabs of win\nrepeat with pane in sessions of tabRef\nif tty of pane is wanted then return contents of pane\nend repeat\nend repeat"
        }
        // Both interpolated strings are derived from kernel-verified device digits and a fixed bundle allowlist.
        return """
        set wanted to "\(tty)"
        with timeout of 4 seconds
            tell application id "\(bundle)"
                repeat with win in windows
                    \(read)
                end repeat
            end tell
        end timeout
        return missing value
        """
    }

    /// Runs in a disposable child so a slow terminal or a permission dialog cannot block the menu bar.
    static func emit(pid: Int32, birth: TimeInterval) {
        func send(_ frame: Frame) {
            if var line = try? JSONEncoder().encode(frame) { line.append(10); try? FileHandle.standardOutput.write(contentsOf: line) }
        }
        guard let target = identify(pid), target.birth == birth else {
            send(Frame(message: "此进程已离开前台终端。")); return
        }
        guard let script = NSAppleScript(source: target.screenScript) else { return }
        let owner = getppid()
        var previous: String?
        while getppid() == owner, target.stillForeground {
            var error: NSDictionary?
            let result = script.executeAndReturnError(&error)
            guard error == nil else {
                let denied = error?[NSAppleScript.errorNumber] as? Int == -1743
                send(Frame(message: denied ? "终端自动化访问未获授权，可切换回会话记录。" : "暂时无法读取原终端，可切换回会话记录。"))
                return
            }
            guard let value = result.stringValue, target.stillForeground else { break }
            let text = String(value.suffix(24_000))
            if text != previous { send(Frame(text: text)); previous = text }
            Thread.sleep(forTimeInterval: 1)
        }
        send(Frame(message: "终端已关闭或前台进程已改变。"))
    }

    var appDisplayName: String {
        bundle == "com.googlecode.iterm2" ? "iTerm2" : "终端"
    }

    /// Sends a reply string directly to this verified foreground terminal tab/session.
    /// Must be called off the main thread. Never steals window focus.
    func sendReply(_ text: String) -> Result<String, TerminalReplyError> {
        guard stillForeground else {
            return .failure(.sessionChanged("原终端进程已离开前台或已退出"))
        }
        let cleaned = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let escaped = Self.escapeAppleScript(cleaned)
        let writeStatement: String
        if bundle == "com.apple.Terminal" {
            writeStatement = """
            repeat with tabRef in tabs of win
                if tty of tabRef is wanted then
                    do script "\(escaped)" in tabRef
                    return "ok"
                end if
            end repeat
            """
        } else {
            writeStatement = """
            repeat with tabRef in tabs of win
                repeat with pane in sessions of tabRef
                    if tty of pane is wanted then
                        tell pane to write text "\(escaped)"
                        return "ok"
                    end if
                end repeat
            end repeat
            """
        }
        let source = """
        set wanted to "\(tty)"
        with timeout of 4 seconds
            tell application id "\(bundle)"
                repeat with win in windows
                    \(writeStatement)
                end repeat
            end tell
        end timeout
        return "not_found"
        """
        guard let script = NSAppleScript(source: source) else {
            return .failure(.scriptFailed("无法构造终端发送脚本"))
        }
        var error: NSDictionary?
        let output = script.executeAndReturnError(&error)
        if let error {
            let code = error[NSAppleScript.errorNumber] as? Int
            if code == -1743 {
                return .failure(.permissionDenied("未获\(appDisplayName)自动化权限，请在「系统设置 › 隐私与安全性 › 自动化」中允许 TaskPulse"))
            }
            let detail = (error[NSAppleScript.errorMessage] as? String) ?? "发送失败"
            return .failure(.scriptFailed("向\(appDisplayName)发送答复失败：\(detail)"))
        }
        guard output.stringValue == "ok" else {
            return .failure(.sessionChanged("未在\(appDisplayName)中找到对应的会话标签页"))
        }
        return .success("已直接发送答复到\(appDisplayName)会话")
    }

    private static func escapeAppleScript(_ raw: String) -> String {
        var out = ""
        out.reserveCapacity(raw.count + 8)
        for ch in raw {
            switch ch {
            case "\\": out += "\\\\"
            case "\"": out += "\\\""
            case "\n": out += "\\n"
            case "\t": out += "\\t"
            default: out.append(ch)
            }
        }
        return out
    }
}

enum TerminalReplyError: Error {
    case sessionChanged(String)
    case permissionDenied(String)
    case scriptFailed(String)

    var message: String {
        switch self {
        case .sessionChanged(let m), .permissionDenied(let m), .scriptFailed(let m): return m
        }
    }
}

/// Exactly one read-only helper for an explicit screen view. Closing the view also interrupts a pending Apple event.
final class TerminalScreenFeed: @unchecked Sendable {
    private let process = Process()
    private let pipe = Pipe()
    private let lock = NSLock()
    private var stopped = false
    init(target: TerminalScreenTarget) throws {
        guard let binary = Bundle.main.executableURL else { throw POSIXError(.ENOENT) }
        process.executableURL = binary
        process.arguments = ["--terminal-screen", String(target.pid), String(target.birth)]
        process.standardOutput = pipe
        process.standardInput = FileHandle.nullDevice
        try process.run()
        try? pipe.fileHandleForWriting.close()
    }
    var output: FileHandle { pipe.fileHandleForReading }
    func stop() {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped else { return }
        stopped = true
        if process.isRunning { process.terminate() }
    }
    deinit { stop() }
}
