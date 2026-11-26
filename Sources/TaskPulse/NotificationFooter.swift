import SwiftUI

/// 006: footer switch for the "等你确认" notification. Renders nothing without a
/// WaitingNotifier in the environment (previews) or without an app bundle to deliver from.
struct NotificationFooter: View {
    @Environment(WaitingNotifier.self) private var notifier: WaitingNotifier?

    var body: some View {
        if let notifier, notifier.available {
            @Bindable var notifier = notifier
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
            .font(.system(size: 10.5))
            .foregroundStyle(Theme.tertiary)
            .lineLimit(1)
        }
    }
}
