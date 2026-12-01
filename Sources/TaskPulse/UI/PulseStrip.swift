import SwiftUI

/// A trace of the last 60 seconds. Each beat is a new record written by a running task;
/// a flat line means nothing new arrived. It reports what happened and never implies progress.
struct PulseStrip: View {
    let pulses: [TimeInterval]
    let color: Color
    let active: Bool
    /// When the newest beat reached the panel (records are collected every two seconds,
    /// so their own timestamps are already old). The head wears a ring for two seconds after.
    @State private var arrivedAt: TimeInterval = 0

    static let window: TimeInterval = 60

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        VStack(spacing: 3) {
            Group {
                // With no beats in memory the line is flat, so there is nothing to move.
                if pulses.isEmpty {
                    PulseTrace(pulses: [], color: color, active: active, arrivedAt: 0, now: 0)
                } else {
                    Ticking(interval: PanelClock.traceBeat) {
                        PulseTrace(pulses: pulses, color: color, active: active, arrivedAt: arrivedAt, now: $0)
                    }
                }
            }
            .frame(height: 28)
            .onChange(of: pulses.last) { arrivedAt = Date().timeIntervalSince1970 }
            HStack {
                Text(verbatim: "60 秒前")
                Spacer()
                Text(verbatim: active ? "新记录 · 此刻" : "此刻")
            }
            .font(.system(size: 9, weight: .medium))
            .foregroundStyle(Theme.faint)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(shape.fill(Theme.well.opacity(0.75)))
        .overlay(shape.strokeBorder(Theme.surfaceBorder, lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: pulses.isEmpty ? "最近没有新记录" : "最近 60 秒有新记录"))
    }
}

private struct PulseTrace: View {
    let pulses: [TimeInterval]
    let color: Color
    let active: Bool
    let arrivedAt: TimeInterval
    let now: TimeInterval

    var body: some View {
        Canvas { context, size in
            let window = PulseStrip.window
            let mid = size.height * 0.56
            let beats = pulses.sorted().filter { now - $0 < window && $0 <= now }
            func x(_ t: TimeInterval) -> CGFloat { size.width * CGFloat(1 - (now - t) / window) }

            // Quarter-minute ticks give the line a sense of time without an axis.
            for step in 1..<4 {
                let tx = size.width * CGFloat(step) / 4
                context.fill(Path(CGRect(x: tx, y: mid - 2, width: 1, height: 4)), with: .color(Color.white.opacity(0.10)))
            }

            var path = Path()
            path.move(to: CGPoint(x: 0, y: mid))
            for t in beats {
                let cx = x(t)
                let age = (now - t) / window
                let amp = size.height * 0.50 * CGFloat(1 - age * 0.5)
                path.addLine(to: CGPoint(x: cx - 9, y: mid))
                path.addQuadCurve(to: CGPoint(x: cx - 5, y: mid), control: CGPoint(x: cx - 7, y: mid - amp * 0.16))
                path.addLine(to: CGPoint(x: cx - 2.4, y: mid - amp))
                path.addLine(to: CGPoint(x: cx + 1.2, y: mid + amp * 0.52))
                path.addLine(to: CGPoint(x: cx + 3.6, y: mid))
                path.addQuadCurve(to: CGPoint(x: cx + 9, y: mid), control: CGPoint(x: cx + 6.4, y: mid - amp * 0.22))
            }
            path.addLine(to: CGPoint(x: size.width - 3, y: mid))

            let peak = active ? 1.0 : 0.45
            let shading = GraphicsContext.Shading.linearGradient(
                Gradient(stops: [.init(color: color.opacity(0), location: 0),
                                 .init(color: color.opacity(0.42 * peak), location: 0.45),
                                 .init(color: color.opacity(peak), location: 1)]),
                startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0))
            // Halo without a blur filter: two wide translucent strokes under the line.
            var halo = context
            halo.opacity = 0.10
            halo.stroke(path, with: shading, style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))
            halo.opacity = 0.20
            halo.stroke(path, with: shading, style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round))
            context.stroke(path, with: shading, style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round))

            // The "now" head. It wears a ring while a beat is fresh.
            let center = CGPoint(x: size.width - 3, y: mid)
            func disc(_ radius: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            }
            if active {
                let since = now - arrivedAt
                if since >= 0, since < 2 { context.stroke(disc(8.5), with: .color(color.opacity(0.5)), lineWidth: 1) }
                context.fill(disc(6), with: .color(color.opacity(0.16)))
                context.fill(disc(2.6), with: .color(color))
            } else {
                context.stroke(disc(2.4), with: .color(color.opacity(0.7)), lineWidth: 1)
            }
        }
    }
}
