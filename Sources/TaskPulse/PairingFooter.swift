import AppKit
import SwiftUI

/// One small footer line: the code the iPhone and Apple Watch apps ask for, and a reset button.
/// Renders nothing when no LANService is in the environment (previews) or the service is off.
struct PairingFooter: View {
    @Environment(LANService.self) private var lan: LANService?
    @State private var copied = false
    @State private var hoverCode = false
    @State private var hoverReset = false

    var body: some View {
        if let lan, lan.enabled {
            HStack(spacing: 6) {
                Image(systemName: "iphone.gen3").font(.system(size: 10, weight: .semibold))
                switch lan.state {
                case .failed:
                    Text(verbatim: "手机/手表连接未启动：端口不可用")
                default:
                    Text(verbatim: "手机/手表配对码")
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(lan.code, forType: .string)
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { copied = false }
                    } label: {
                        HStack(spacing: 4) {
                            Text(verbatim: grouped(lan.code))
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(copied ? Theme.jade : (hoverCode ? Theme.ink : Theme.secondary))
                            if copied {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundStyle(Theme.jade)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(hoverCode ? Theme.washStrong : Theme.wash))
                    }
                    .buttonStyle(TactileButtonStyle())
                    .onHover { hoverCode = $0 }
                    .pointingHand()
                    .help(copied ? "已复制配对码" : "点击复制配对码")

                    Button { lan.reset() } label: {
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
                    .help("换一个配对码，已配对的手机和手表需要重新配对")
                }
                Spacer(minLength: 0)
            }
            .font(.system(size: 10.5))
            .foregroundStyle(Theme.tertiary)
            .lineLimit(1)
            .accessibilityElement(children: .combine)
        }
    }

    private func grouped(_ code: String) -> String {
        code.count == 6 ? "\(code.prefix(3)) \(code.suffix(3))" : code
    }
}
