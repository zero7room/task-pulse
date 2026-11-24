import SwiftUI
import TaskPulseKit

@main
struct TaskPulseWatchApp: App {
    @State private var model = WatchModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environment(model)
        }
        .onChange(of: phase) { _, next in
            if next == .active { model.becameActive() } else { model.resignedActive() }
        }
    }
}

struct WatchRootView: View {
    @Environment(WatchModel.self) private var model

    var body: some View {
        NavigationStack {
            Group {
                if model.paired == nil && model.snapshot == nil {
                    message("iphone", "请先在 iPhone 上的 TaskPulse 里配对 Mac")
                } else if model.unauthorized && model.route != .phone {
                    message("key.slash", "配对已失效，请在 iPhone 上重新配对")
                } else if let snapshot = model.snapshot {
                    list(snapshot)
                } else {
                    message("antenna.radiowaves.left.and.right", "正在连接 \(model.paired?.name ?? "Mac")")
                }
            }
            .containerBackground(Midnight.canvas, for: .navigation)
        }
        .foregroundStyle(Midnight.ink)
    }

    private func list(_ snapshot: WireSnapshot) -> some View {
        let clock = model.clock
        let frozen = model.stale ? model.updatedAt : nil
        return List {
            Section {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(verbatim: snapshot.count.map(String.init) ?? "?")
                            .font(.system(size: 40, weight: .light, design: .rounded)).monospacedDigit()
                        Text(verbatim: snapshot.tasks.isEmpty ? "没有任务" : "项进行中")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    if snapshot.waitingCount > 0 {
                        Label("\(snapshot.waitingCount) 项等你确认", systemImage: "hand.raised.fill")
                            .font(.system(size: 13, weight: .semibold)).foregroundStyle(Midnight.champagne)
                    }
                }
                .listRowBackground(Color.clear)
            }
            ForEach(snapshot.orderedTasks) { task in
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: task.title).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                    HStack(alignment: .firstTextBaseline) {
                        if let frozen {
                            Text(verbatim: ElapsedFormat.text(startedAt: task.startedAt, now: clock.macNow(local: frozen.timeIntervalSince1970)))
                                .font(.system(size: 20, weight: .light, design: .rounded)).monospacedDigit()
                        } else {
                            TickingElapsed(startedAt: task.startedAt, clock: clock, size: 20)
                        }
                        Spacer()
                        Text(verbatim: task.waiting ? "等你确认" : task.agentName)
                            .font(.system(size: 12, weight: task.waiting ? .semibold : .regular))
                            .foregroundStyle(task.waiting ? Midnight.champagne : Midnight.tertiary)
                    }
                    .foregroundStyle(task.waiting ? Midnight.champagne : Midnight.ink)
                    if !task.orphanReasons.isEmpty {
                        Label("可能被遗忘", systemImage: "questionmark.circle").font(.system(size: 11)).foregroundStyle(Midnight.secondary)
                    }
                }
                .padding(.vertical, 4)
                .listRowBackground(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(task.waiting ? Midnight.champagne.opacity(0.16) : Midnight.surfaceTop))
            }
            Section {
                footer
                    .listRowBackground(Color.clear)
            }
        }
        .opacity(model.stale ? 0.6 : 1)
    }

    private var footer: some View {
        TimelineView(.periodic(from: .now, by: 5)) { context in
            let age = model.updatedAt.map { ElapsedFormat.ago(context.date.timeIntervalSince($0)) } ?? "无"
            let route = model.route == .direct ? "直连 Mac" : "经由 iPhone"
            Text(verbatim: model.stale ? "Mac 暂时连不上 · 最后更新 \(age)" : "\(route) · \(age)")
                .font(.system(size: 11)).foregroundStyle(Midnight.tertiary)
        }
    }

    private func message(_ symbol: String, _ text: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 26, weight: .light)).foregroundStyle(Midnight.tertiary)
            Text(verbatim: text).font(.system(size: 14)).foregroundStyle(Midnight.secondary).multilineTextAlignment(.center)
        }
        .padding()
    }
}
