import SwiftUI
import TaskPulseKit

/// First run: find a Mac running TaskPulse on the same Wi-Fi, then enter its pairing code.
struct ConnectView: View {
    @Environment(AppModel.self) private var model
    @State private var target: PairTarget?
    @State private var manualHost = ""
    @State private var manualPort = "\(PulseProtocol.defaultPort)"
    @State private var showManual = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("TASKPULSE").font(.system(size: 11, weight: .semibold)).tracking(1.6).foregroundStyle(Midnight.tertiary)
                    Text("连接你的 Mac").font(.system(size: 30, weight: .light, design: .rounded))
                    Text("Mac 上运行 TaskPulse，并和这台 iPhone 在同一个 Wi-Fi 下。配对码在 Mac 面板底部。")
                        .font(.system(size: 14)).foregroundStyle(Midnight.secondary)
                }
                .padding(.top, 24)

                if let problem = model.browser.problem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .font(.system(size: 13)).foregroundStyle(Midnight.champagne)
                }

                if model.browser.macs.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView().tint(Midnight.mint)
                        Text("正在局域网里寻找 Mac…").font(.system(size: 14)).foregroundStyle(Midnight.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .card()
                } else {
                    ForEach(model.browser.macs) { mac in
                        Button { target = .discovered(mac) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "laptopcomputer").font(.system(size: 20, weight: .light))
                                    .frame(width: 40, height: 40)
                                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Midnight.surfaceTop))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: mac.name).font(.system(size: 16, weight: .semibold))
                                    Text("同一局域网 · TaskPulse").font(.system(size: 12)).foregroundStyle(Midnight.tertiary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(Midnight.tertiary)
                            }
                            .card()
                        }
                        .buttonStyle(.plain)
                    }
                }

                DisclosureGroup(isExpanded: $showManual) {
                    VStack(spacing: 10) {
                        TextField("Mac 的 IP，例如 192.168.1.20", text: $manualHost)
                            .keyboardType(.numbersAndPunctuation).textInputAutocapitalization(.never).autocorrectionDisabled()
                        TextField("端口", text: $manualPort).keyboardType(.numberPad)
                        Button("下一步") {
                            target = .manual(host: manualHost, port: Int(manualPort) ?? Int(PulseProtocol.defaultPort))
                        }
                        .disabled(manualHost.isEmpty)
                    }
                    .textFieldStyle(.roundedBorder)
                    .padding(.top, 8)
                } label: {
                    Text("找不到？手动输入地址").font(.system(size: 13)).foregroundStyle(Midnight.secondary)
                }
                .card()
            }
            .padding(.horizontal, 18)
        }
        .sheet(item: $target) { PairSheet(target: $0) }
    }
}

enum PairTarget: Identifiable {
    case discovered(DiscoveredMac)
    case manual(host: String, port: Int)

    var id: String {
        switch self {
        case .discovered(let mac): return mac.id
        case .manual(let host, let port): return "\(host):\(port)"
        }
    }

    var name: String {
        switch self {
        case .discovered(let mac): return mac.name
        case .manual(let host, _): return host
        }
    }
}

/// Six-digit code entry. Submits by itself when the sixth digit arrives.
struct PairSheet: View {
    let target: PairTarget
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 22) {
            VStack(spacing: 6) {
                Text(verbatim: target.name).font(.system(size: 20, weight: .semibold))
                Text("输入 Mac 面板底部的 6 位配对码").font(.system(size: 14)).foregroundStyle(Midnight.secondary)
            }
            ZStack {
                HStack(spacing: 10) {
                    ForEach(0..<6, id: \.self) { i in
                        let digit = i < code.count ? String(Array(code)[i]) : ""
                        Text(verbatim: digit)
                            .font(.system(size: 28, weight: .light, design: .rounded))
                            .frame(width: 42, height: 54)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Midnight.surfaceTop))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(i == code.count ? Midnight.mint.opacity(0.8) : Midnight.hairline))
                    }
                }
                TextField("", text: $code)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .focused($focused)
                    .opacity(0.02)
                    .onChange(of: code) { _, next in
                        let digits = String(next.filter(\.isNumber).prefix(6))
                        if digits != next { code = digits }
                        if digits.count == 6 { submit() }
                    }
            }
            .onTapGesture { focused = true }

            if let error = model.pairingError {
                Text(verbatim: error).font(.system(size: 13)).foregroundStyle(Midnight.champagne).multilineTextAlignment(.center)
            }
            if model.isPairing { ProgressView().tint(Midnight.mint) }
            Spacer()
        }
        .padding(24)
        .padding(.top, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Midnight.canvas.ignoresSafeArea())
        .foregroundStyle(Midnight.ink)
        .presentationDetents([.medium])
        .onAppear {
            model.pairingError = nil
            focused = true
        }
    }

    private func submit() {
        guard !model.isPairing else { return }
        let entered = code
        Task {
            switch target {
            case .discovered(let mac): await model.pair(with: mac, code: entered)
            case .manual(let host, let port): await model.pair(host: host, port: port, code: entered)
            }
            if model.paired != nil { dismiss() } else { code = "" }
        }
    }
}

extension View {
    /// The Mac panel's card: faint surface, hairline, continuous corners.
    func card(waiting: Bool = false) -> some View {
        padding(.horizontal, 14)
            .padding(.vertical, 13)
            .background {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(LinearGradient(colors: waiting
                                         ? [Midnight.champagne.opacity(0.13), Midnight.champagneDeep.opacity(0.05)]
                                         : [Midnight.surfaceTop, Midnight.surface],
                                         startPoint: .top, endPoint: .bottom))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(LinearGradient(colors: waiting
                                                 ? [Midnight.champagne.opacity(0.75), Midnight.champagneDeep.opacity(0.25)]
                                                 : [Color.white.opacity(0.11), Color.white.opacity(0.03)],
                                                 startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
    }
}
