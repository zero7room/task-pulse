import SwiftUI

/// 006 / 009: footer switches for the four system notification kinds ("等你确认", "可能被遗忘",
/// "本轮结束", "异常中断"). Renders nothing without a WaitingNotifier in the environment (previews)
/// or without an app bundle to deliver from.
struct NotificationFooter: View {
    @Environment(WaitingNotifier.self) private var notifier: WaitingNotifier?

    var body: some View {
        if let notifier, notifier.available {
            Group {
                if notifier.denied {
                    HStack(spacing: 6) {
                        Image(systemName: "bell.slash")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Theme.amber.opacity(0.85))
                            .frame(width: 12)
                        Text(verbatim: "系统设置里已关闭 TaskPulse 的通知")
                        Spacer(minLength: 8)
                    }
                } else {
                    @Bindable var notifier = notifier
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 12) {
                            item("bell.badge", "等你确认", isOn: $notifier.enabled,
                                 accessibility: "任务等你确认时发系统通知")
                            item("moon.zzz", "可能被遗忘", isOn: $notifier.orphanEnabled,
                                 accessibility: "任务出现新的可能被遗忘原因时发系统通知")
                        }
                        HStack(spacing: 12) {
                            item("checkmark.circle", "本轮结束", isOn: $notifier.completedEnabled,
                                 accessibility: "任务完成本轮时发系统通知")
                            item("exclamationmark.triangle", "异常中断", isOn: $notifier.interruptedEnabled,
                                 accessibility: "任务异常中断时发系统通知")
                        }
                    }
                }
            }
            .font(.system(size: 10.5))
            .foregroundStyle(Theme.tertiary)
            .lineLimit(1)
        }
    }

    private func item(_ icon: String, _ title: String, isOn: Binding<Bool>, accessibility: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Theme.tertiary)
                .frame(width: 12)
            Text(verbatim: title)
            Spacer(minLength: 4)
            Toggle(isOn: isOn) { EmptyView() }
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
                .accessibilityLabel(Text(verbatim: accessibility))
        }
        .frame(maxWidth: .infinity)
    }
}
