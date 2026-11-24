import SwiftUI

/// One small footer line: the code the iPhone and Apple Watch apps ask for, and a reset button.
/// Renders nothing when no LANService is in the environment (previews) or the service is off.
struct PairingFooter: View {
    @Environment(LANService.self) private var lan: LANService?

    var body: some View {
        if let lan, lan.enabled {
            HStack(spacing: 6) {
                Image(systemName: "iphone.gen3").font(.system(size: 10, weight: .semibold))
                switch lan.state {
                case .failed:
                    Text(verbatim: "手机/手表连接未启动：端口不可用")
                default:
                    Text(verbatim: "手机/手表配对码")
                    Text(verbatim: grouped(lan.code))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Theme.secondary)
                        .textSelection(.enabled)
                    Button { lan.reset() } label: {
                        Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 9.5, weight: .semibold))
                    }
                    .buttonStyle(.plain)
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
