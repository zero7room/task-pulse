import Darwin
import Foundation
import TaskPulseCore

// Synthetic kernel inventory for the actual LockScanner. No external processes are launched.
enum Inventory {
    static var present = true
    static var seconds: UInt64 = 100
    static var microseconds: UInt64 = 80
    static var command = "shell"
    static var processPath = "/bin/shell"
    static var lookups = 0
}
func proc_listallpids(_ buffer: UnsafeMutableRawPointer?, _ size: Int32) -> Int32 {
    guard Inventory.present else { return 0 }
    buffer?.storeBytes(of: pid_t(212345), as: pid_t.self)
    return 1
}
func proc_pidinfo(_ pid: Int32, _ flavor: Int32, _ arg: UInt64, _ buffer: UnsafeMutableRawPointer?, _ size: Int32) -> Int32 {
    guard flavor == PROC_PIDTBSDINFO, let buffer else { return 0 }
    var bsd = proc_bsdinfo()
    bsd.pbi_start_tvsec = Inventory.seconds
    bsd.pbi_start_tvusec = Inventory.microseconds
    withUnsafeMutableBytes(of: &bsd.pbi_comm) { $0.copyBytes(from: Inventory.command.utf8) }
    buffer.storeBytes(of: bsd, as: proc_bsdinfo.self)
    return size
}
func proc_pidpath(_ pid: Int32, _ buffer: UnsafeMutableRawPointer, _ size: UInt32) -> Int32 {
    Inventory.lookups += 1
    let path = Array(Inventory.processPath.utf8CString)
    path.withUnsafeBytes { buffer.copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
    return Int32(path.count)
}

@main enum Probe {
    static func main() {
        var scanner = LockScanner(home: URL(fileURLWithPath: "/unused"), agySessions: [])
        _ = scanner.owners()
        _ = scanner.owners()
        precondition(Inventory.lookups == 1)
        print("PASS 非 codex 同进程第二轮跳过 proc_pidpath")
        Inventory.microseconds += 1
        _ = scanner.owners()
        precondition(Inventory.lookups == 2)
        print("PASS PID 相同且仅启动微秒不同也重新识别")
        Inventory.seconds += 1
        _ = scanner.owners()
        precondition(Inventory.lookups == 3)
        print("PASS PID 相同且启动秒不同重新识别")
        Inventory.present = false
        _ = scanner.owners()
        Inventory.present = true
        _ = scanner.owners()
        precondition(Inventory.lookups == 4)
        print("PASS 进程消失后负缓存已清除")
        Inventory.command = "codex"
        Inventory.processPath = "/bin/codex"
        _ = scanner.owners()
        _ = scanner.owners()
        precondition(Inventory.lookups == 6)
        print("PASS 同 PID 同启动时间的 shell exec 成 codex 后可被识别并继续扫描")
    }
}
