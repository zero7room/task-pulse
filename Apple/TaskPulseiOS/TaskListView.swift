import SwiftUI
import TaskPulseKit

/// The Mac panel on the phone: big count, waiting tasks first in champagne, elapsed ticking every second.
struct TaskListView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmUnpair = false

    private var feed: PulseFeed { model.feed }
    private var stale: Bool { feed.link == .offline || feed.link == .unauthorized }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                header
                banner
                if let snapshot = feed.snapshot {
                    if !snapshot.sessionsReadable && snapshot.tasks.isEmpty {
                        EmptyCard(title: "Mac 读不到会话记录", subtitle: "在 Mac 上检查 ~/.codex/sessions 的读取权限", symbol: "folder.badge.questionmark")
                    } else if snapshot.tasks.isEmpty {
                        EmptyCard(title: "此刻很安静", subtitle: "在 Mac 上开始 Codex、Claude 或 Antigravity 任务后，会出现在这里", symbol: "waveform.path.ecg")
                    } else {
                        ForEach(snapshot.orderedTasks) { task in
                            TaskCard(task: task, clock: feed.clock, frozenAt: stale ? feed.receivedAt : nil)
                        }
                    }
                } else if feed.link != .unauthorized {
                    EmptyCard(title: "正在连接 \(model.paired?.name ?? "Mac")", subtitle: nil, symbol: "antenna.radiowaves.left.and.right")
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
            .opacity(stale ? 0.6 : 1)
            .animation(.easeInOut(duration: 0.3), value: stale)
        }
        .background(alignment: .top) { ambient }
        .refreshable { await model.refresh() }
        .confirmationDialog("取消与这台 Mac 的配对？", isPresented: $confirmUnpair, titleVisibility: .visible) {
            Button("取消配对", role: .destructive) { model.unpair() }
        }
    }

    private var waitingCount: Int { feed.snapshot?.waitingCount ?? 0 }
    private var taskCount: Int { feed.snapshot?.tasks.count ?? 0 }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            Text(verbatim: feed.snapshot.map { $0.count.map(String.init) ?? "?" } ?? "–")
                .font(.system(size: 56, weight: .light, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: taskCount == 0 ? "没有进行中的任务" : "项任务进行中").font(.system(size: 16, weight: .semibold))
                if waitingCount > 0 {
                    Label("\(waitingCount) 项等你确认", systemImage: "hand.raised.fill")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(Midnight.champagne)
                } else {
                    Text(verbatim: model.paired?.name ?? "").font(.system(size: 13)).foregroundStyle(Midnight.secondary)
                }
            }
            Spacer()
            Menu {
                if let mac = model.paired { Text(verbatim: "\(mac.name) · \(mac.host)") }
                Button("取消配对", systemImage: "link.badge.plus", role: .destructive) { confirmUnpair = true }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold))
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Midnight.surfaceTop))
                    .overlay(Circle().strokeBorder(Midnight.hairline))
            }
            .foregroundStyle(Midnight.secondary)
        }
        .padding(.top, 16)
        .padding(.bottom, 6)
    }

    @ViewBuilder private var banner: some View {
        switch feed.link {
        case .unauthorized:
            VStack(alignment: .leading, spacing: 8) {
                Label("配对已失效", systemImage: "key.slash").font(.system(size: 14, weight: .semibold))
                Text("Mac 上重置过配对码。请看 Mac 面板底部的新配对码重新配对。")
                    .font(.system(size: 13)).foregroundStyle(Midnight.secondary)
                Button("重新配对") { model.unpair() }.font(.system(size: 14, weight: .semibold))
            }
            .foregroundStyle(Midnight.champagne)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(waiting: true)
        case .offline:
            TimelineView(.periodic(from: .now, by: 5)) { context in
                Label {
                    Text(verbatim: "Mac 暂时连不上 · 最后更新 \(feed.receivedAt.map { ElapsedFormat.ago(context.date.timeIntervalSince($0)) } ?? "无")")
                } icon: {
                    Image(systemName: "wifi.exclamationmark")
                }
                .font(.system(size: 13)).foregroundStyle(Midnight.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()
            }
        default:
            EmptyView()
        }
    }

    private var ambient: some View {
        let tint = Midnight.glow(waiting: waitingCount > 0, active: taskCount > 0)
        return RadialGradient(colors: [tint.opacity(waitingCount > 0 ? 0.22 : 0.30), .clear],
                              center: UnitPoint(x: 0.2, y: -0.1), startRadius: 0, endRadius: 360)
            .frame(height: 320)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .animation(.easeInOut(duration: 0.8), value: waitingCount > 0)
    }
}

private struct TaskCard: View {
    let task: WireTask
    let clock: MacClock
    /// When the Mac is unreachable, stop the clock at the last update instead of pretending the task still runs.
    let frozenAt: Date?

    var body: some View {
        let activity = ActivitySummary(task.activity, waiting: task.waiting)
        let accent = task.waiting ? Midnight.champagne : Midnight.mint
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 11) {
                ZStack(alignment: .bottomTrailing) {
                    Image(systemName: task.sourceSymbol).font(.system(size: 15)).foregroundStyle(Midnight.secondary)
                        .frame(width: 36, height: 36)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Midnight.surfaceTop))
                    Circle().fill(accent).frame(width: 8, height: 8)
                        .overlay(Circle().strokeBorder(Color.black.opacity(0.45), lineWidth: 1.2))
                        .shadow(color: accent.opacity(0.8), radius: 3)
                        .offset(x: 3, y: 3)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: task.title).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                    Text(verbatim: "\(task.agentName) · \(task.cwd) · \(task.source)")
                        .font(.system(size: 12)).foregroundStyle(Midnight.tertiary).lineLimit(1)
                }
                Spacer(minLength: 6)
                Group {
                    if let frozenAt {
                        Text(verbatim: ElapsedFormat.text(startedAt: task.startedAt, now: clock.macNow(local: frozenAt.timeIntervalSince1970)))
                            .font(.system(size: 26, weight: .light, design: .rounded)).monospacedDigit()
                    } else {
                        TickingElapsed(startedAt: task.startedAt, clock: clock)
                    }
                }
                .foregroundStyle(task.waiting ? Midnight.champagne : Midnight.ink)
            }
            HStack(spacing: 7) {
                Image(systemName: activity.symbol).font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(task.waiting ? Midnight.champagne : Midnight.mint.opacity(0.85)).frame(width: 16)
                Text(verbatim: activity.verb).font(.system(size: 13, weight: task.waiting ? .semibold : .medium))
                    .foregroundStyle(task.waiting ? Midnight.champagne : Midnight.secondary).lineLimit(1)
                if let detail = activity.detail {
                    Text(verbatim: detail)
                        .font(.system(size: 12, design: activity.monospaced ? .monospaced : .default))
                        .lineLimit(1).truncationMode(.middle)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.black.opacity(0.28)))
                }
                Spacer(minLength: 0)
                if let stale = activity.stale {
                    Label(stale, systemImage: "moon.zzz").font(.system(size: 11)).foregroundStyle(Midnight.tertiary).lineLimit(1)
                }
            }
            if task.waiting {
                Label(task.returnHint, systemImage: "arrow.uturn.backward")
                    .font(.system(size: 12)).foregroundStyle(Midnight.champagne.opacity(0.8))
            }
            if !task.orphanReasons.isEmpty {
                Label("可能被遗忘：\(task.orphanReasons.joined(separator: "；"))", systemImage: "questionmark.circle")
                    .font(.system(size: 12)).foregroundStyle(Midnight.secondary)
            }
        }
        .card(waiting: task.waiting)
        .shadow(color: task.waiting ? Midnight.champagneDeep.opacity(0.30) : .clear, radius: 14, y: 2)
        .accessibilityElement(children: .combine)
    }
}

private struct EmptyCard: View {
    let title: String
    let subtitle: String?
    let symbol: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 26, weight: .light)).foregroundStyle(Midnight.tertiary).padding(.bottom, 4)
            Text(verbatim: title).font(.system(size: 15, weight: .medium)).foregroundStyle(Midnight.secondary)
            if let subtitle {
                Text(verbatim: subtitle).font(.system(size: 13)).foregroundStyle(Midnight.tertiary).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
    }
}
