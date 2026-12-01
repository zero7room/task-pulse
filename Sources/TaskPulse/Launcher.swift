import AppKit
import TaskPulseCore

@main
enum Launcher {
    @MainActor static func main() throws {
        let args = CommandLine.arguments
        if args.count == 4, args[1] == "--terminal-screen", let pid = Int32(args[2]), let birth = Double(args[3]) {
            TerminalScreenTarget.emit(pid: pid, birth: birth)
            return
        }
        if CommandLine.arguments.dropFirst().contains("--snapshot") {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            var bytes = try encoder.encode(Collector().collect())
            bytes.append(10)
            try FileHandle.standardOutput.write(contentsOf: bytes)
            return
        }
        if let index = CommandLine.arguments.firstIndex(of: "--render-preview") {
            let dir = CommandLine.arguments.dropFirst(index + 1).first ?? "build/preview"
            try PanelPreview.render(to: URL(fileURLWithPath: dir))
            return
        }
        // One copy only: a second launch asks the running copy to show its panel and exits.
        let me = ProcessInfo.processInfo.processIdentifier
        let bundleID = Bundle.main.bundleIdentifier ?? "local.taskpulse"
        if NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .contains(where: { $0.processIdentifier != me }) {
            DistributedNotificationCenter.default().postNotificationName(
                AppDelegate.showNotification, object: nil, userInfo: nil, deliverImmediately: true)
            return
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
