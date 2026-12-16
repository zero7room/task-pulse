import AppKit
import SwiftUI

/// One small footer line, including the confirmation that revokes device access.
struct PairingFooter: View {
    let ui: PanelInteraction
    @Environment(LANService.self) private var lan: LANService?
    @State private var copyID: UUID?
    @State private var hoverCode = false
    @State private var hoverReset = false

    private var readyCode: String? {
        guard let lan, lan.enabled, case .ready = lan.state else { return nil }
        return lan.code
    }

    var body: some View {
        if let lan, lan.enabled {
            HStack(spacing: 6) {
                Image(systemName: "iphone.gen3").font(.system(size: 10, weight: .semibold))
                    .accessibilityHidden(true)
                if case .failed = lan.state {
                    Text(verbatim: "手机/手表连接未启动：端口不可用")
                } else if ui.confirmingPairingReset {
                    Text(verbatim: "重置后，所有手机和手表都需重新配对。")
                        .foregroundStyle(Theme.secondary)
                    choice("取消", action: ui.cancelPairingReset)
                    choice("确认重置", destructive: true) {
                        ui.confirmPairingReset(currentCode: readyCode, reset: lan.reset)
                    }
                    .accessibilityHint("所有手机和手表都需重新配对")
                } else {
                    Text(verbatim: "手机/手表配对码")
                    copyButton(lan.code)
                    resetButton
                }
                Spacer(minLength: 0)
            }
            .font(.system(size: 10.5))
            .foregroundStyle(Theme.tertiary)
            .lineLimit(1)
            .onChange(of: readyCode) { ui.cancelPairingReset() }
            .onDisappear { ui.cancelPairingReset() }
        }
    }

    private func copyButton(_ code: String) -> some View {
        let copied = copyID != nil
        let grouped = code.count == 6 ? "\(code.prefix(3)) \(code.suffix(3))" : code
        return Button {
            NSPasteboard.general.clearContents()
            copyID = NSPasteboard.general.setString(code, forType: .string) ? UUID() : nil
        } label: {
            HStack(spacing: 4) {
                Text(verbatim: grouped)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(copied ? Theme.jade : (hoverCode ? Theme.ink : Theme.secondary))
                // Reserve the checkmark's width so the adjacent reset target never moves.
                Image(systemName: "checkmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(Theme.jade)
                    .opacity(copied ? 1 : 0)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(hoverCode ? Theme.washStrong : Theme.wash))
        }
        .buttonStyle(TactileButtonStyle())
        .onHover { hoverCode = $0 }
        .pointingHand()
        .accessibilityLabel("复制配对码")
        .accessibilityValue(Text(verbatim: copied ? "\(grouped)，已复制" : grouped))
        .help(copied ? "已复制配对码" : "点击复制配对码")
        .onChange(of: code) { copyID = nil }
        .onDisappear { copyID = nil }
        .task(id: copyID) {
            guard let copyID else { return }
            try? await Task.sleep(for: .seconds(1.8))
            if !Task.isCancelled, self.copyID == copyID { self.copyID = nil }
        }
    }

    private var resetButton: some View {
        let disabled = ui.confirming != nil || readyCode == nil
        return Button {
            if let readyCode { ui.requestPairingReset(code: readyCode) }
        } label: {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(hoverReset ? Theme.ink : Theme.tertiary)
                .frame(width: 20, height: 20)
                .background(Circle().fill(hoverReset ? Theme.washStrong : .clear))
                .contentShape(Circle())
        }
        .buttonStyle(TactileButtonStyle())
        .onHover { hoverReset = $0 }
        .pointingHand()
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
        .accessibilityLabel("重置配对码")
        .help("换一个配对码，已配对的手机和手表需要重新配对")
    }

    private func choice(_ title: String, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(role: destructive ? .destructive : .cancel, action: action) {
            Text(verbatim: title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(destructive ? Theme.coral : Theme.ink)
                .padding(.horizontal, 8)
                .frame(height: 20)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(destructive ? Theme.coral.opacity(0.14) : Theme.washStrong))
        }
        .buttonStyle(TactileButtonStyle())
        .pointingHand()
    }
}
