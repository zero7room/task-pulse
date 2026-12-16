import AppKit
import Darwin
import Dispatch
import SwiftUI
import TaskPulseCore

/// The scope of this subscription is the visible console. Bursts coalesce to one pending wake-up.
final class ConsoleFileEvents {
    let changes: AsyncStream<Void>
    private let source: DispatchSourceFileSystemObject
    private let continuation: AsyncStream<Void>.Continuation

    init?(_ url: URL) {
        let fd = open(url.path, O_EVTONLY | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { close(fd); return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd,
            eventMask: [.write, .extend, .attrib, .delete, .rename, .revoke], queue: .global(qos: .utility))
        let (stream, signal) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        self.source = source
        changes = stream
        continuation = signal
        source.setCancelHandler { close(fd) }
        source.setEventHandler {
            if !source.data.intersection([.delete, .rename, .revoke]).isEmpty { signal.finish() }
            else { signal.yield(()) }
        }
        source.resume()
        signal.yield(())
    }

    // Coalesce an unstable read with any new writes under the same throttle.
    func retry() { continuation.yield(()) }

    func stop() {
        source.cancel()
        continuation.finish()
    }
    deinit { stop() }
}

/// Scrolling up to read history pauses "跟随最新"; scrolling back to the end resumes it.
/// Output that only grows the content never changes the setting. macOS 14 keeps the manual toggle.
private struct FollowTail: ViewModifier {
    @Binding var following: Bool

    private struct Position: Equatable {
        let offset: CGFloat
        let fromBottom: CGFloat
    }

    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.onScrollGeometryChange(for: Position.self, of: { geometry in
                Position(offset: geometry.contentOffset.y,
                         fromBottom: geometry.contentSize.height - geometry.contentOffset.y - geometry.containerSize.height)
            }, action: { old, new in
                if following, new.offset < old.offset - 1, new.fromBottom > 24 {
                    following = false
                } else if !following, new.offset > old.offset, new.fromBottom <= 2 {
                    following = true
                }
            })
        } else {
            content
        }
    }
}

private actor ConsoleReader {
    var tail = SessionConsoleTail()
    func update(_ url: URL, agent: AgentKind) throws -> [ConsoleLine] {
        try tail.update(url, agent: agent)
        return tail.lines
    }
}

enum ConsoleStatus: Equatable {
    case readingLog, listening, reconnecting, noLog
    case readingScreen, screen(String), stopped(String)

    var live: Bool {
        switch self {
        case .listening, .screen: return true
        default: return false
        }
    }

    func badge(picker: Bool, history: Bool) -> String {
        switch self {
        case .reconnecting: return history ? "只读 · 历史记录 · 重连中" : "只读 · 重连中"
        case .stopped: return "只读 · 已停止"
        case .noLog: return "只读 · 暂无记录"
        default: return picker ? "只读" : "会话记录 · 只读"
        }
    }

    var screenText: String? {
        guard case .screen(let text) = self, !text.allSatisfy(\.isWhitespace) else { return nil }
        return text
    }

    var message: String {
        switch self {
        case .readingLog: return "正在读取会话记录…"
        case .listening: return "等待新的输入或输出…"
        case .reconnecting: return "会话记录暂时不可读，正在重连…"
        case .noLog: return "暂时没有可读取的会话输出。当前活动如下。"
        case .readingScreen: return "正在读取所选终端的可见画面…"
        case .screen: return screenText ?? "终端画面为空"
        case .stopped(let reason): return reason
        }
    }

    mutating func receive(_ frame: TerminalScreenTarget.Frame) {
        if let note = frame.message, !note.allSatisfy(\.isWhitespace) { self = .stopped(note) }
        else if let text = frame.text { self = .screen(text) }
    }

    mutating func finishScreen() {
        if case .stopped = self { return }
        self = .stopped("原终端已停止更新，可切换回会话记录。")
    }
}

struct SessionConsoleView: View {
    let row: TaskRow
    let exclusiveHost: Bool
    let back: () -> Void
    @State private var lines: [ConsoleLine] = []
    @State private var status = ConsoleStatus.readingLog
    @State private var following = true
    @State private var target: TerminalScreenTarget?
    @State private var original = false
    @State private var copied = false
    @State private var filter = ConsoleFilter()
    private struct Source: Hashable { let url: URL?; let original: Bool; let exclusive: Bool; let birth: TimeInterval? }
    @Environment(\.panelLive) private var live

    private var visibleLines: [ConsoleLine] { filter.apply(to: lines) }

    private var hasCopyableOutput: Bool {
        original ? status.screenText != nil : !visibleLines.isEmpty
    }

    var body: some View {
        let picker = target != nil && exclusiveHost
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                BarButton(title: "返回详情", symbol: "chevron.left", key: "esc", action: back)
                    .help("回到任务详情（esc）")
                    .layoutPriority(2)
                Divider().frame(height: 14)
                AgentEmblem(agent: row.agent, size: 18)
                Text(verbatim: row.title).fontWeight(.semibold).lineLimit(1).truncationMode(.tail)
                    .help(row.title)
                Spacer(minLength: 8)
                // Live indicator pill
                HStack(spacing: 5) {
                    Circle()
                        .fill(status.live && (original || following) ? Theme.jade : Theme.amber)
                        .frame(width: 5.5, height: 5.5)
                    Text(verbatim: status.badge(picker: picker, history: !lines.isEmpty))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Theme.secondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(Theme.surface))
                .overlay(Capsule().strokeBorder(Theme.surfaceBorder, lineWidth: 1))
                .fixedSize()
                if picker {
                    Picker("来源", selection: $original) {
                        Text("会话记录").tag(false)
                        Text("原终端").tag(true)
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 145).layoutPriority(1)
                }
                if !original {
                    Toggle("跟随最新", isOn: $following).toggleStyle(.checkbox).fixedSize()
                        .help("新输出到来时滚到末尾")
                }
                if hasCopyableOutput {
                    ConsoleCopyButton(copied: copied) {
                        copyOutput()
                    }
                }
            }
            .font(.system(size: 12))
            .padding(.leading, 12).padding(.trailing, 16)
            .frame(height: 44)
            .background(Theme.rail)
            Hairline()
            if !original {
                filterBar
                Hairline()
            }
            ScrollViewReader { proxy in
                ZStack(alignment: .bottomTrailing) {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 6) {
                            if original {
                                Text(verbatim: status.message).textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .lineSpacing(3)
                            } else if lines.isEmpty {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack(spacing: 8) {
                                        if live && row.transcriptURL != nil {
                                            ProgressView().controlSize(.mini).scaleEffect(0.8)
                                        }
                                        Text(verbatim: status.message).foregroundStyle(Theme.secondary)
                                    }
                                    if row.transcriptURL == nil {
                                        Text(verbatim: row.activity).foregroundStyle(Theme.ink)
                                    }
                                }
                                .padding(.vertical, 8)
                            } else if visibleLines.isEmpty {
                                emptyMatchView
                            } else {
                                ForEach(visibleLines) { line in
                                    consoleRow(line).id(line.id)
                                }
                            }
                            Color.clear.frame(height: 1).id("bottom")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                    }
                    .font(.system(size: 12, design: .monospaced))
                    .background(Theme.ground)
                    .modifier(FollowTail(following: $following))
                    .onChange(of: visibleLines.last?.id) { _, _ in if following { proxy.scrollTo("bottom", anchor: .bottom) } }
                    .onChange(of: following) { _, value in
                        if value {
                            withAnimation(.easeOut(duration: 0.18)) { proxy.scrollTo("bottom", anchor: .bottom) }
                        }
                    }

                    if !original && !following && !visibleLines.isEmpty {
                        JumpToBottomButton {
                            following = true
                            withAnimation(.easeOut(duration: 0.18)) { proxy.scrollTo("bottom", anchor: .bottom) }
                        }
                        .padding(16)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                }
                .animation(.easeOut(duration: 0.16), value: following)
            }
            .frame(maxHeight: .infinity)
        }
        .onChange(of: row.id) { _, _ in filter.clear() }
        .task(id: Source(url: row.transcriptURL, original: original, exclusive: exclusiveHost, birth: row.hostStartedAt)) {
            guard live else { return }
            lines = []
            if exclusiveHost, row.hosting == .terminal || row.hosting == .exec, let pid = row.pid {
                let found = TerminalScreenTarget.identify(pid)
                target = found?.birth == row.hostStartedAt ? found : nil
            } else { target = nil }
            if original, let target {
                await followScreen(target)
                return
            }
            if original { original = false; return }
            if let url = row.transcriptURL {
                status = .readingLog
                await Self.followLog(url, agent: row.agent) { next, state in
                    if let next, next != lines { lines = next }
                    status = state
                }
            } else { status = .noLog }
        }
    }

    private func consoleRow(_ line: ConsoleLine) -> some View {
        let color = tint(line.kind)
        let emphasized = line.kind == .input || line.kind == .command
        return HStack(alignment: .top, spacing: 10) {
            Text(verbatim: label(line.kind))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 36, alignment: .center)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 4.5, style: .continuous).fill(color.opacity(0.13)))
                .padding(.top, 1)
            Text(verbatim: line.text)
                .foregroundStyle(line.kind == .output ? Theme.secondary : Theme.ink.opacity(0.92))
                .lineSpacing(3)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, emphasized ? 9 : 4)
        .padding(.vertical, emphasized ? 7 : 3)
        .background {
            if emphasized {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(color.opacity(0.055))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(color.opacity(0.16), lineWidth: 1))
            }
        }
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                ConsoleFilterPill(title: "全部", tint: Theme.ink, selected: filter.kinds.isEmpty,
                                  accessibility: "全部类型", helpText: "显示全部类型的记录") {
                    filter.kinds.removeAll()
                }
                ForEach(ConsoleLine.Kind.allCases, id: \.self) { kind in
                    let name = label(kind)
                    ConsoleFilterPill(title: name, tint: tint(kind), selected: filter.kinds.contains(kind),
                                      accessibility: "筛选\(name)类型", helpText: "按「\(name)」类型筛选") {
                        filter.toggle(kind)
                    }
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(filter.trimmedQuery.isEmpty ? Theme.tertiary : Theme.ink)
                TextField("搜索当前记录…", text: $filter.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.ink)
                    .accessibilityLabel(Text(verbatim: "搜索当前记录"))
                if !filter.query.isEmpty {
                    Button {
                        filter.query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.tertiary)
                    }
                    .buttonStyle(.plain)
                    .pointingHand()
                    .help("清空搜索关键词")
                    .accessibilityLabel(Text(verbatim: "清空搜索关键词"))
                }
            }
            .padding(.horizontal, 8)
            .frame(minWidth: 160, maxWidth: 220, minHeight: 22, maxHeight: 22)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.well))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(filter.trimmedQuery.isEmpty ? Theme.hairline : Theme.hairlineStrong, lineWidth: 1))

            if filter.isActive {
                Text(verbatim: "\(visibleLines.count)/\(lines.count)")
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(visibleLines.isEmpty ? Theme.amber : Theme.secondary)
                    .fixedSize()
                    .accessibilityLabel(Text(verbatim: "命中 \(visibleLines.count) 条，共 \(lines.count) 条"))
                ConsoleFilterClearButton {
                    filter.clear()
                }
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 16)
        .frame(height: 32)
        .background(Theme.surface)
    }

    private var emptyMatchView: some View {
        VStack(spacing: 10) {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .font(.system(size: 18, weight: .light))
                .foregroundStyle(Theme.tertiary)
            Text(verbatim: "没有匹配的记录")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Theme.secondary)
            ConsoleResetFilterButton {
                filter.clear()
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
    }

    private func copyOutput() {
        let text: String
        if original {
            guard let screen = status.screenText else { return }
            text = screen
        } else {
            text = visibleLines.map { "[\(label($0.kind))] \($0.text)" }.joined(separator: "\n")
        }
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { copied = false }
    }

    private func followScreen(_ target: TerminalScreenTarget) async {
        status = .readingScreen
        do {
            let feed = try TerminalScreenFeed(target: target)
            defer { feed.stop() }
            try await withTaskCancellationHandler {
                for try await line in feed.output.bytes.lines {
                    guard !Task.isCancelled else { return }
                    let frame = try JSONDecoder().decode(TerminalScreenTarget.Frame.self, from: Data(line.utf8))
                    status.receive(frame)
                }
                if !Task.isCancelled { status.finishScreen() }
            } onCancel: { feed.stop() }
        } catch {
            if !Task.isCancelled { status = .stopped("原终端暂时不可读，可切换回会话记录。") }
        }
    }

    private func label(_ kind: ConsoleLine.Kind) -> String {
        switch kind { case .input: return "输入"; case .reply: return "回复"; case .command: return "工具"; case .output: return "输出"; case .notice: return "状态" }
    }
    private func tint(_ kind: ConsoleLine.Kind) -> Color {
        switch kind { case .input: return Theme.jade; case .command: return Theme.amber; case .reply: return Theme.mist; default: return Theme.secondary }
    }

    // A nil update preserves history. An empty array means a successful read of an empty log.
    static func followLog(_ url: URL, agent: AgentKind, update: ([ConsoleLine]?, ConsoleStatus) -> Void) async {
        let reader = ConsoleReader()
        while !Task.isCancelled {
            if let events = ConsoleFileEvents(url) {
                defer { events.stop() }
                for await _ in events.changes {
                    guard !Task.isCancelled else { return }
                    do {
                        let next = try await reader.update(url, agent: agent)
                        guard !Task.isCancelled else { return }
                        update(next, .listening)
                    } catch let error as POSIXError where agent == .agy && error.code == .EAGAIN {
                        events.retry()
                    } catch {
                        guard !Task.isCancelled else { return }
                        update(nil, .reconnecting)
                        break
                    }
                    do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                }
            } else { update(nil, .reconnecting) }
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
        }
    }
}

private struct ConsoleCopyButton: View {
    let copied: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 10, weight: .semibold))
                Text(verbatim: copied ? "已复制" : "复制")
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(copied ? Theme.jade : (hovering ? Theme.ink : Theme.secondary))
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering ? Theme.washStrong : Theme.wash))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
        }
        .buttonStyle(TactileButtonStyle())
        .onHover { hovering = $0 }
        .pointingHand()
        .help("复制当前可见输出")
        .accessibilityLabel(Text(verbatim: copied ? "已复制当前可见输出" : "复制当前可见输出"))
    }
}

private struct ConsoleFilterPill: View {
    let title: String
    let tint: Color
    let selected: Bool
    let accessibility: String
    let helpText: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(verbatim: title)
                .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? tint : (hovering ? Theme.ink : Theme.secondary))
                .padding(.horizontal, 7.5)
                .frame(height: 20)
                .background(Capsule().fill(selected ? tint.opacity(hovering ? 0.24 : 0.16)
                                                    : (hovering ? Theme.washStrong : Color.clear)))
                .overlay(Capsule().strokeBorder(selected ? tint.opacity(hovering ? 0.55 : 0.40)
                                                         : (hovering ? Theme.hairlineStrong : Theme.hairline), lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(TactileButtonStyle())
        .onHover { hovering = $0 }
        .pointingHand()
        .help(helpText)
        .accessibilityLabel(Text(verbatim: accessibility))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct ConsoleFilterClearButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(verbatim: "清除")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(hovering ? Theme.ink : Theme.secondary)
                .padding(.horizontal, 7)
                .frame(height: 20)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(hovering ? Theme.washStrong : Theme.wash))
                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
        }
        .buttonStyle(TactileButtonStyle())
        .onHover { hovering = $0 }
        .pointingHand()
        .help("清除所有筛选条件")
        .accessibilityLabel(Text(verbatim: "清除筛选条件"))
    }
}

private struct ConsoleResetFilterButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(verbatim: "重置筛选")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(hovering ? Theme.ink : Theme.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Capsule().fill(hovering ? Theme.washStrong : Theme.wash))
                .overlay(Capsule().strokeBorder(hovering ? Theme.hairlineStrong : Theme.hairline, lineWidth: 1))
        }
        .buttonStyle(TactileButtonStyle())
        .onHover { hovering = $0 }
        .pointingHand()
        .help("重置类型筛选与关键字搜索")
        .accessibilityLabel(Text(verbatim: "重置筛选"))
    }
}

private struct JumpToBottomButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "arrow.down.to.line")
                    .font(.system(size: 10, weight: .bold))
                Text(verbatim: "回到底部")
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(Theme.selectionInk)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(Capsule().fill(Theme.surfaceSelected.opacity(hovering ? 1 : 0.94)))
            .overlay(Capsule().strokeBorder(Theme.selectionBorder.opacity(hovering ? 0.9 : 0.65), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.45), radius: 8, y: 3)
        }
        .buttonStyle(TactileButtonStyle())
        .onHover { hovering = $0 }
        .pointingHand()
        .help("恢复跟随最新输出")
        .accessibilityLabel(Text(verbatim: "回到底部"))
    }
}
