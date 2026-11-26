import SwiftUI

/// 006: footer switches for the "等你确认" and "可能被遗忘" notifications. Renders nothing
/// without a WaitingNotifier in the environment (previews) or without an app bundle to deliver from.
struct NotificationFooter: View {
    @Environment(WaitingNotifier.self) private var notifier: WaitingNotifier?

    var body: some View {
        if let notifier, notifier.available {
            @Bindable var notifier = notifier
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "bell.badge").font(.system(size: 10, weight: .semibold))
                    Text(verbatim: notifier.denied ? "系统设置里已关闭 TaskPulse 的通知" : "任务等你确认时发通知")
                    Spacer(minLength: 0)
                    Toggle(isOn: $notifier.enabled) { EmptyView() }
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .labelsHidden()
                        .accessibilityLabel(Text(verbatim: "任务等你确认时发系统通知"))
                }
                // When denied in System Settings the line above already says so; no second switch.
                if !notifier.denied {
                    HStack(spacing: 6) {
                        Image(systemName: "moon.zzz").font(.system(size: 10, weight: .semibold))
                        Text(verbatim: "可能被遗忘时通知")
                        Spacer(minLength: 0)
                        Toggle(isOn: $notifier.orphanEnabled) { EmptyView() }
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                            .labelsHidden()
                            .accessibilityLabel(Text(verbatim: "任务可能被遗忘时发系统通知"))
                    }
                }
            }
            .font(.system(size: 10.5))
            .foregroundStyle(Theme.tertiary)
            .lineLimit(1)
        }
    }
}
