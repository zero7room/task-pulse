import AppKit
import Foundation
import Observation
import TaskPulseCore

/// How TaskPulse delivers a user's answer back to a live session.
enum QuestionDeliveryMode: Equatable {
    case terminalDirect(TerminalScreenTarget)
    case clientHandoff(appName: String, deepLink: URL?, bundleID: String?)

    var isDirect: Bool {
        if case .terminalDirect = self { return true }
        return false
    }

    var badgeText: String {
        switch self {
        case .terminalDirect(let target): return "直发 \(target.appDisplayName)"
        case .clientHandoff(let app, _, _): return "复制并切回 \(app)"
        }
    }

    var submitLabel: String {
        switch self {
        case .terminalDirect(let target): return "直接发送到 \(target.appDisplayName)"
        case .clientHandoff(let app, _, _): return "复制答复并切回 \(app)"
        }
    }

    static func resolve(for row: TaskRow) -> Self {
        if let pid = row.terminalPID ?? row.pid,
           row.hosting == .terminal || row.hosting == .daemon || row.hosting == .exec,
           let target = TerminalScreenTarget.identify(pid) {
            return .terminalDirect(target)
        }
        switch row.agent {
        case .codex:
            let link = row.hosting == .client ? URL(string: "codex://threads/\(row.threadId)") : nil
            return .clientHandoff(appName: row.hosting == .client ? "Codex" : "原终端", deepLink: link, bundleID: "com.openai.chat")
        case .claude:
            if row.source.contains("VS Code") {
                return .clientHandoff(appName: "VS Code", deepLink: nil, bundleID: "com.microsoft.VSCode")
            }
            if row.hosting == .client {
                return .clientHandoff(appName: "Claude", deepLink: nil, bundleID: "com.anthropic.claudefordesktop")
            }
            return .clientHandoff(appName: "原终端", deepLink: nil, bundleID: nil)
        case .agy:
            if row.hosting == .client {
                return .clientHandoff(appName: "Antigravity", deepLink: nil, bundleID: "com.google.antigravity")
            }
            return .clientHandoff(appName: "原终端", deepLink: nil, bundleID: nil)
        }
    }
}

struct QuestionReplyFeedback: Equatable, Identifiable {
    let id = UUID()
    let threadId: String
    let questionId: String
    let succeeded: Bool
    let direct: Bool
    let message: String
    let summary: String
    let at: Date
}

/// Composes, validates, and delivers answers to live session questions off the main thread.
@Observable final class QuestionResponder {
    static let shared = QuestionResponder()

    private(set) var submittingThreadID: String?
    private(set) var feedbackByThread: [String: QuestionReplyFeedback] = [:]
    @ObservationIgnored private let queue = DispatchQueue(label: "local.taskpulse.question-reply", qos: .userInitiated)

    func feedback(for threadId: String, questionId: String) -> QuestionReplyFeedback? {
        guard let item = feedbackByThread[threadId], item.questionId == questionId else { return nil }
        return item
    }

    func clearFeedback(for threadId: String) {
        feedbackByThread.removeValue(forKey: threadId)
    }

    func submit(
        row: TaskRow,
        questionId: String,
        terminalText: String,
        clipboardText: String,
        summary: String,
        mode: QuestionDeliveryMode
    ) {
        guard submittingThreadID != row.threadId else { return }
        submittingThreadID = row.threadId
        queue.async { [weak self] in
            guard let self else { return }
            let feedback = Self.deliver(
                row: row,
                questionId: questionId,
                terminalText: terminalText,
                clipboardText: clipboardText,
                summary: summary,
                mode: mode
            )
            Self.logDelivery(feedback, row: row)
            DispatchQueue.main.async {
                if self.submittingThreadID == row.threadId {
                    self.submittingThreadID = nil
                }
                self.feedbackByThread[row.threadId] = feedback
            }
        }
    }

    private static func deliver(
        row: TaskRow,
        questionId: String,
        terminalText: String,
        clipboardText: String,
        summary: String,
        mode: QuestionDeliveryMode
    ) -> QuestionReplyFeedback {
        switch mode {
        case .terminalDirect(let target):
            switch target.sendReply(terminalText) {
            case .success(let msg):
                return QuestionReplyFeedback(
                    threadId: row.threadId,
                    questionId: questionId,
                    succeeded: true,
                    direct: true,
                    message: msg,
                    summary: summary,
                    at: Date()
                )
            case .failure(let error):
                // Fallback: copy to clipboard so the user never loses what they wrote.
                DispatchQueue.main.sync {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(clipboardText, forType: .string)
                }
                return QuestionReplyFeedback(
                    threadId: row.threadId,
                    questionId: questionId,
                    succeeded: false,
                    direct: false,
                    message: "\(error.message)（已将答复复制到剪贴板）",
                    summary: summary,
                    at: Date()
                )
            }

        case .clientHandoff(let appName, let deepLink, let bundleID):
            var opened = false
            DispatchQueue.main.sync {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(clipboardText, forType: .string)
                if let deepLink {
                    opened = NSWorkspace.shared.open(deepLink)
                }
                if !opened, let bundleID,
                   let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
                    opened = app.activate(options: [])
                }
                if !opened {
                    if let app = NSWorkspace.shared.runningApplications.first(where: {
                        $0.localizedName?.localizedCaseInsensitiveContains(appName) == true
                    }) {
                        opened = app.activate(options: [])
                    }
                }
            }
            let message = opened
                ? "已复制答复并切回 \(appName)，按 ⌘V 粘贴提交即可"
                : "已将答复复制到剪贴板，请切回 \(appName) 粘贴提交"
            return QuestionReplyFeedback(
                threadId: row.threadId,
                questionId: questionId,
                succeeded: true,
                direct: false,
                message: message,
                summary: summary,
                at: Date()
            )
        }
    }

    private static func logDelivery(_ feedback: QuestionReplyFeedback, row: TaskRow) {
        let logURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/TaskPulse/actions.log")
        let time = ISO8601DateFormatter.string(from: feedback.at, timeZone: .current, formatOptions: [.withInternetDateTime])
        let target = "\(row.agent.rawValue)/\(row.hosting.rawValue) thread=\(row.threadId)"
        let status = feedback.succeeded ? (feedback.direct ? "reply-direct" : "reply-handoff") : "reply-failed"
        let line = [time, "answer", target, status, feedback.message]
            .joined(separator: "\t").replacingOccurrences(of: "\n", with: " ") + "\n"
        try? FileManager.default.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let file = try? FileHandle(forWritingTo: logURL) {
            defer { try? file.close() }
            _ = try? file.seekToEnd()
            try? file.write(contentsOf: Data(line.utf8))
        } else {
            try? Data(line.utf8).write(to: logURL)
        }
    }
}
