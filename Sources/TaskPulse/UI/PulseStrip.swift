import SwiftUI
import TaskPulseCore

/// Smooth 60-second ECG activity trace. Uses an isolated high-refresh Canvas so motion stays
/// fluid without redrawing the rest of the panel, and coalesces dense bursts via `PulseWaveform`
/// so consecutive spikes never overlap.
struct PulseStrip: View {
    let pulses: [TimeInterval]
    let color: Color
    let active: Bool
    /// Wall-clock arrival time of the newest beat (used for the expanding head ripple).
    @State private var arrivedAt: TimeInterval = 0
    @Environment(\.panelLive) private var live
    @Environment(\.panelNow) private var fixedNow

    static let window: TimeInterval = 60

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        VStack(spacing: 4) {
            Group {
                if !live {
                    PulseTrace(pulses: pulses, color: color, active: active, arrivedAt: arrivedAt, now: fixedNow)
                } else if pulses.isEmpty && !active {
                    PulseTrace(pulses: [], color: color, active: false, arrivedAt: 0, now: 0)
                } else {
                    // Isolated 30fps canvas refresh: silky smooth horizontal sweep, tiny repaint area.
                    TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                        PulseTrace(
                            pulses: pulses,
                            color: color,
                            active: active,
                            arrivedAt: arrivedAt,
                            now: timeline.date.timeIntervalSince1970
                        )
                    }
                }
            }
            .frame(height: 30)
            .onChange(of: pulses.last) { _, newValue in
                if newValue != nil {
                    arrivedAt = Date().timeIntervalSince1970
                }
            }

            HStack(spacing: 6) {
                Text(verbatim: "60 秒前")
                Spacer()
                HStack(spacing: 4) {
                    if active {
                        Circle()
                            .fill(color)
                            .frame(width: 4.5, height: 4.5)
                    }
                    Text(verbatim: active ? "实时脉搏 · 此刻" : "此刻")
                }
            }
            .font(.system(size: 9.5, weight: .medium))
            .foregroundStyle(Theme.faint)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(shape.fill(Theme.ground.opacity(0.88)))
        .overlay(shape.strokeBorder(Theme.hairline, lineWidth: 1))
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
            guard size.width > 12, size.height > 8 else { return }
            let mid = size.height * 0.58
            let headInset: CGFloat = 7
            let headX = size.width - headInset

            // Subtle baseline guide and 15-second cadence ticks.
            var baseline = Path()
            baseline.move(to: CGPoint(x: 0, y: mid))
            baseline.addLine(to: CGPoint(x: headX, y: mid))
            context.stroke(baseline, with: .color(Theme.hairline.opacity(0.65)), lineWidth: 0.75)

            for step in 1..<4 {
                let tx = headX * CGFloat(step) / 4
                context.fill(
                    Path(CGRect(x: tx, y: mid - 2.5, width: 1, height: 5)),
                    with: .color(Theme.hairlineStrong.opacity(0.6))
                )
            }

            let beats = PulseWaveform.layout(
                pulses: pulses,
                now: now,
                window: PulseStrip.window,
                width: Double(size.width),
                headInset: Double(headInset)
            )

            // Build one strictly monotonic, smooth P-Q-R-S-T path (zero overlaps or backtracking).
            var path = Path()
            path.move(to: CGPoint(x: 0, y: mid))

            for beat in beats {
                let cx = CGFloat(beat.x)
                let left = CGFloat(beat.left)
                let right = CGFloat(beat.right)
                let hw = (right - left) / 2
                let maxUp = mid - 2.5
                let maxDown = size.height - mid - 2.5
                let ampUp = maxUp * CGFloat(beat.intensity)
                let ampDown = min(maxDown, ampUp * 0.46)

                // Flat entry to P-wave start
                path.addLine(to: CGPoint(x: left, y: mid))
                // Gentle P wave
                path.addQuadCurve(
                    to: CGPoint(x: cx - hw * 0.52, y: mid),
                    control: CGPoint(x: cx - hw * 0.76, y: mid - ampUp * 0.16)
                )
                // Small Q dip -> crisp R peak -> S dip -> baseline recovery
                path.addLine(to: CGPoint(x: cx - hw * 0.36, y: mid + ampDown * 0.22))
                path.addLine(to: CGPoint(x: cx - hw * 0.12, y: mid - ampUp))
                path.addLine(to: CGPoint(x: cx + hw * 0.16, y: mid + ampDown))
                path.addLine(to: CGPoint(x: cx + hw * 0.38, y: mid))
                // Smooth T wave
                path.addQuadCurve(
                    to: CGPoint(x: right, y: mid),
                    control: CGPoint(x: cx + hw * 0.68, y: mid - ampUp * 0.24)
                )
            }
            path.addLine(to: CGPoint(x: headX, y: mid))

            // Horizontal phosphor fade from left (oldest) to right (now).
            let peak = active ? 1.0 : 0.48
            let shading = GraphicsContext.Shading.linearGradient(
                Gradient(stops: [
                    .init(color: color.opacity(0.02), location: 0),
                    .init(color: color.opacity(0.32 * peak), location: 0.35),
                    .init(color: color.opacity(0.75 * peak), location: 0.78),
                    .init(color: color.opacity(peak), location: 1)
                ]),
                startPoint: .zero,
                endPoint: CGPoint(x: headX, y: 0)
            )

            // Soft layered phosphor glow + crisp core trace.
            var glow = context
            glow.opacity = 0.11
            glow.stroke(path, with: shading, style: StrokeStyle(lineWidth: 7.5, lineCap: .round, lineJoin: .round))
            glow.opacity = 0.22
            glow.stroke(path, with: shading, style: StrokeStyle(lineWidth: 3.4, lineCap: .round, lineJoin: .round))
            context.stroke(path, with: shading, style: StrokeStyle(lineWidth: 1.45, lineCap: .round, lineJoin: .round))

            // Live "now" head with smooth breathing halo and eased ripple ring on beat arrival.
            let center = CGPoint(x: headX, y: mid)
            func disc(_ radius: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            }

            if active {
                // Smooth expanding ripple over 1.3s when a new record arrives.
                let since = now - arrivedAt
                if since >= 0, since < 1.35 {
                    let progress = CGFloat(since / 1.35)
                    let eased = 1 - pow(1 - progress, 3)
                    let radius = 3.2 + eased * 8.0
                    let alpha = Double(1 - eased) * 0.65
                    context.stroke(disc(radius), with: .color(color.opacity(alpha)), lineWidth: 1.1)
                }
                // Gentle continuous ambient breath while active.
                let breath = 0.5 + 0.5 * sin(now * 2.6)
                context.fill(disc(CGFloat(5.2 + breath * 1.6)), with: .color(color.opacity(0.14 + breath * 0.08)))
                context.fill(disc(2.8), with: .color(color))
                context.fill(disc(1.2), with: .color(Color.white.opacity(0.82)))
            } else {
                context.stroke(disc(2.5), with: .color(color.opacity(0.65)), lineWidth: 1.1)
            }
        }
    }
}
