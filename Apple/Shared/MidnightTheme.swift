import SwiftUI
import TaskPulseKit

// "Midnight", the Mac panel's theme, for iPhone and Apple Watch: near-black blue graphite,
// depth by brightness steps and hairlines, two accents only. Mint = running, champagne = needs you.
// Colour values are copied from the Mac app's Theme and must stay in step with it.
enum Midnight {
    static let canvasTop = Color(red: 0.078, green: 0.090, blue: 0.122)     // #141720
    static let canvasBottom = Color(red: 0.039, green: 0.047, blue: 0.067)  // #0A0C11
    static let surface = Color.white.opacity(0.045)
    static let surfaceTop = Color.white.opacity(0.075)
    static let hairline = Color.white.opacity(0.08)
    static let ink = Color(red: 0.95, green: 0.96, blue: 0.98)
    static let secondary = Color(red: 0.78, green: 0.81, blue: 0.87).opacity(0.72)
    static let tertiary = Color(red: 0.70, green: 0.74, blue: 0.82).opacity(0.45)
    static let mint = Color(red: 0.42, green: 0.93, blue: 0.80)             // #6BEDCC
    static let mintDeep = Color(red: 0.16, green: 0.62, blue: 0.58)
    static let champagne = Color(red: 0.96, green: 0.80, blue: 0.52)        // #F5CC85
    static let champagneDeep = Color(red: 0.86, green: 0.56, blue: 0.33)    // #DB8F54
    static let idle = Color(red: 0.45, green: 0.52, blue: 0.68)

    static var canvas: LinearGradient {
        LinearGradient(colors: [canvasTop, canvasBottom], startPoint: .top, endPoint: .bottom)
    }

    static func glow(waiting: Bool, active: Bool) -> Color {
        waiting ? champagne : (active ? mintDeep : idle)
    }
}

/// Elapsed time that ticks once a second on the Mac clock.
struct TickingElapsed: View {
    let startedAt: TimeInterval
    let clock: MacClock
    var size: CGFloat = 26

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Text(verbatim: ElapsedFormat.text(startedAt: startedAt, now: clock.macNow(local: context.date.timeIntervalSince1970)))
                .font(.system(size: size, weight: .light, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
                .fixedSize()
        }
    }
}
