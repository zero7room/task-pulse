import SwiftUI

struct ResourceStrip: View {
    let live: Bool
    /// 4 on a normal panel, 2 on a narrow one.
    var columns: Int
    /// Short panel: one line per metric; the detail moves to the tooltip and VoiceOver.
    var compact = false
    @State private var reading = SystemResources()
    @State private var samples = 0

    var body: some View {
        let value = live ? reading : Self.preview
        let cpuFill = value.cpu.map { $0 / 100 }
        let gpuFill = value.gpu.map { $0 / 100 }
        let memory = fraction(value.memoryUsed, value.memoryTotal)
        let diskUsed = fraction(value.diskAvailable, value.diskTotal).map { 1 - $0 }
        let pressure = [1: "正常", 2: "偏高", 4: "高"][Int(value.pressure ?? 0)]
        let fallback = live && samples == 0 ? "采样中" : "暂不可用"

        let cpuHigh = (value.cpu ?? 0) >= 85
        let gpuHigh = (value.gpu ?? 0) >= 85
        let memHigh = value.pressure == 2 || value.pressure == 4 || (memory ?? 0) >= 0.88
        let diskHigh = (diskUsed ?? 0) >= 0.90

        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns), spacing: compact ? 6 : 8) {
            MetricTile(
                symbol: "cpu",
                title: "CPU",
                value: value.cpu.map(percent) ?? (live && samples < 2 ? "采样中" : fallback),
                detail: "\(ProcessInfo.processInfo.activeProcessorCount) 个逻辑核心",
                fill: cpuFill,
                tint: cpuHigh ? Theme.amber : Theme.jade,
                elevatedValue: cpuHigh,
                compact: compact,
                live: live
            )
            MetricTile(
                symbol: "square.stack.3d.up",
                title: "GPU",
                value: value.gpu.map(percent) ?? fallback,
                detail: "设备利用率",
                fill: gpuFill,
                tint: gpuHigh ? Theme.amber : Theme.mist,
                elevatedValue: gpuHigh,
                compact: compact,
                live: live
            )
            MetricTile(
                symbol: "memorychip",
                title: "内存",
                value: memory.map { percent($0 * 100) } ?? fallback,
                detail: [capacityPair(value.memoryUsed, value.memoryTotal), pressure.map { "压力\($0)" }].compactMap { $0 }.joined(separator: " · "),
                fill: memory,
                tint: memHigh ? Theme.amber : Theme.jade,
                elevatedValue: memHigh,
                compact: compact,
                live: live
            )
            MetricTile(
                symbol: "internaldrive",
                title: "磁盘",
                value: value.diskAvailable.map { "\(storage(Double($0))) 可用" } ?? fallback,
                detail: diskActivity(value),
                fill: diskUsed,
                tint: diskHigh ? Theme.amber : Theme.mist,
                elevatedValue: diskHigh,
                compact: compact,
                live: live
            )
        }
        .padding(.horizontal, 20)
        .padding(.vertical, compact ? 6 : 10)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("本机性能")
        .task {
            guard live else { return }
            let sampler = SystemResourceSampler()
            while !Task.isCancelled {
                let next = await sampler.sample()
                guard !Task.isCancelled else { return }
                reading = next
                samples = min(2, samples + 1)
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
    }

    private func percent(_ value: Double) -> String { "\(Int(value.rounded()))%" }
    private func fraction<T: BinaryInteger>(_ part: T?, _ total: T?) -> Double? {
        guard let part, let total, total > 0 else { return nil }
        return min(1, max(0, Double(part) / Double(total)))
    }
    private func capacityPair(_ used: UInt64?, _ total: UInt64?) -> String? {
        guard let used, let total else { return nil }
        return String(format: "%.1f / %.0f GiB", Double(used) / 1_073_741_824, Double(total) / 1_073_741_824)
    }
    func storage(_ bytes: Double) -> String {
        if bytes > 0 && bytes < 1e9 {
            return bytes < 1e6 ? "<1 MB" : "\(Int(bytes / 1e6)) MB"
        }
        return bytes >= 1e12 ? String(format: "%.1f TB", bytes / 1e12) : String(format: "%.1f GB", bytes / 1e9)
    }
    func diskActivity(_ value: SystemResources) -> String {
        guard let read = value.readRate, let write = value.writeRate else { return samples >= 2 ? "读写速率暂不可用" : "正在采样读写速率" }
        func rate(_ bytes: Double) -> String {
            if bytes > 0 && bytes < 1e3 { return "<1 KB/s" }
            return bytes >= 1e6 ? String(format: "%.1f MB/s", bytes / 1e6) : String(format: "%.0f KB/s", bytes / 1e3)
        }
        return "读 \(rate(read)) · 写 \(rate(write))"
    }
    private static let preview = SystemResources(cpu: 38, gpu: 24, memoryUsed: 20_400_000_000, memoryTotal: 34_359_738_368,
        pressure: 1, diskAvailable: 218_000_000_000, diskTotal: 1_000_000_000_000, readRate: 2_340_000, writeRate: 860_000)
}

private struct MetricTile: View {
    let symbol: String
    let title: String
    let value: String
    let detail: String
    let fill: Double?
    let tint: Color
    let elevatedValue: Bool
    let compact: Bool
    let live: Bool
    @State private var hovering = false

    var body: some View {
        let shownDetail = detail.isEmpty ? "—" : detail
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        VStack(alignment: .leading, spacing: compact ? 4 : 5) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                HStack(spacing: 4) {
                    Image(systemName: symbol)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(elevatedValue ? Theme.amber.opacity(0.9) : Theme.tertiary)
                    Text(verbatim: title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.secondary)
                        .fixedSize()
                }
                Spacer(minLength: 4)
                Text(verbatim: value)
                    .font(.system(size: compact ? 13 : 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(elevatedValue ? Theme.amber : Theme.ink)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            GeometryReader { geo in
                let ratio = fill.map { min(1, max(0, $0)) } ?? 0
                let barWidth = fill != nil ? max(ratio > 0 ? 3 : 0, geo.size.width * ratio) : 0
                Capsule()
                    .fill(Theme.track)
                    .overlay(alignment: .leading) {
                        if fill != nil {
                            Capsule()
                                .fill(LinearGradient(colors: [tint.opacity(0.72), tint], startPoint: .leading, endPoint: .trailing))
                                .frame(width: barWidth)
                                .animation(live ? .easeOut(duration: 0.35) : nil, value: ratio)
                        }
                    }
            }
            .frame(height: 3.5)
            if !compact {
                Text(verbatim: shownDetail)
                    .font(.system(size: 10))
                    .foregroundStyle(hovering ? Theme.secondary : Theme.tertiary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, compact ? 6 : 8.5)
        .background(shape.fill(hovering ? Theme.surfaceHover : Theme.surface))
        .overlay(shape.strokeBorder(elevatedValue ? Theme.amber.opacity(0.28) : (hovering ? Theme.surfaceBorderHover : Theme.surfaceBorder), lineWidth: 1))
        .onHover { hovering = $0 }
        .animation(live ? .easeOut(duration: 0.14) : nil, value: hovering)
        .help("\(title)：\(value)（\(shownDetail)）")
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text(verbatim: compact ? shownDetail : ""))
    }
}
