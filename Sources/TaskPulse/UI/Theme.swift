import SwiftUI

// MARK: - Theme "曜石 Obsidian"
// Neutral near-black with a warm white ink. Depth comes from light (ambient glow, a
// specular rim) and brightness steps, not from stacked grey cards. Colour carries
// meaning only: jade = running, amber = needs you. Mist marks tasks that may be
// forgotten and coral appears only on the destructive confirmation.

enum Theme {
    static let canvasTop = Color(red: 0.062, green: 0.066, blue: 0.078)     // #101114
    static let canvasBottom = Color(red: 0.027, green: 0.029, blue: 0.035)  // #070709

    static let ink = Color(red: 0.957, green: 0.953, blue: 0.937)           // #F4F3EF
    static let secondary = ink.opacity(0.68)
    static let tertiary = ink.opacity(0.50)
    static let faint = ink.opacity(0.30)

    static let hairline = Color.white.opacity(0.07)
    static let hairlineStrong = Color.white.opacity(0.13)
    static let wash = Color.white.opacity(0.055)
    static let washStrong = Color.white.opacity(0.085)
    static let well = Color.black.opacity(0.30)

    /// Running.
    static let jade = Color(red: 0.49, green: 0.90, blue: 0.81)             // #7DE5CF
    static let jadeDeep = Color(red: 0.11, green: 0.50, blue: 0.48)         // #1C807A
    /// Needs the user.
    static let amber = Color(red: 0.95, green: 0.76, blue: 0.48)            // #F2C27A
    static let amberDeep = Color(red: 0.80, green: 0.47, blue: 0.27)        // #CC7845
    /// May be forgotten: cooler and quieter than either accent.
    static let mist = Color(red: 0.74, green: 0.73, blue: 0.93)             // #BDBAED
    /// Destructive confirmation only.
    static let coral = Color(red: 0.95, green: 0.54, blue: 0.48)            // #F28A7A
    static let slate = Color(red: 0.42, green: 0.47, blue: 0.60)
    /// Second hue of the ambient light, never used for text.
    static let indigo = Color(red: 0.33, green: 0.36, blue: 0.82)

    /// Window corner radius; row highlights sit concentric inside it (20 − 8 inset = 12).
    static let windowRadius: CGFloat = 20
    static let rowRadius: CGFloat = 12
    static let rowInset: CGFloat = 8
}

enum PanelMood: Equatable {
    case waiting, running, idle

    var accent: Color {
        switch self {
        case .waiting: return Theme.amber
        case .running: return Theme.jade
        case .idle: return Theme.slate
        }
    }
    /// Two-hue ambient light: the key colour from the left, a deeper companion from the right.
    var light: (key: Color, fill: Color, strength: Double) {
        switch self {
        case .waiting: return (Theme.amber, Theme.indigo, 0.24)
        case .running: return (Theme.jadeDeep, Theme.indigo, 0.34)
        case .idle: return (Theme.slate, Theme.indigo, 0.20)
        }
    }
}

// MARK: - One clock for all motion
// Moving parts read one periodic clock instead of running their own animations. Measured on
// the open panel: any clock tick costs about 10–13 ms of CPU however little changes, because
// SwiftUI walks the panel's graph and AppKit runs a display cycle. So everything that moves
// shares one beat per second (elapsed times, status lights) and the pulse trace takes one
// extra half-beat: two passes per second in total. A closed panel renders nothing and has no clock.

enum PanelClock {
    /// Seconds between beats. Everything that moves uses this one interval.
    static let beat: TimeInterval = 1
    /// The pulse trace moves twice per beat, so every second tick lands on a beat. Each extra
    /// tick is one more full pass (≈10–13 ms); set this to `beat` if the CPU budget is tight.
    static let traceBeat: TimeInterval = 0.5
}

private struct PanelNowKey: EnvironmentKey { static let defaultValue: TimeInterval = 0 }
private struct PanelLiveKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// True in the real panel; false when rendering static previews.
    var panelLive: Bool {
        get { self[PanelLiveKey.self] }
        set { self[PanelLiveKey.self] = newValue }
    }
    /// Fixed clock for previews.
    var panelNow: TimeInterval {
        get { self[PanelNowKey.self] }
        set { self[PanelNowKey.self] = newValue }
    }
}

/// Re-renders only its content on a fixed clock while live; a fixed time in previews.
struct Ticking<Content: View>: View {
    let interval: TimeInterval
    @ViewBuilder let content: (TimeInterval) -> Content
    @Environment(\.panelLive) private var live
    @Environment(\.panelNow) private var fixedNow
    private static var epoch: Date { Date(timeIntervalSinceReferenceDate: 0) }

    var body: some View {
        if live {
            // A shared epoch puts every clock on the same beats, so all parts redraw in one pass.
            TimelineView(.periodic(from: Self.epoch, by: interval)) { content($0.date.timeIntervalSince1970) }
        } else {
            content(fixedNow)
        }
    }
}

// MARK: - Small shared pieces

struct SectionLabel: View {
    let text: String
    var body: some View {
        Text(verbatim: text)
            .font(.system(size: 9.5, weight: .semibold))
            .tracking(1.4)
            .foregroundStyle(Theme.tertiary)
    }
}

struct KeyCap: View {
    let text: String
    var tint: Color = Theme.tertiary
    var body: some View {
        Text(verbatim: text)
            .font(.system(size: 10, weight: .medium, design: .rounded))
            .foregroundStyle(tint)
            .padding(.horizontal, 5).padding(.vertical, 1.5)
            .background(RoundedRectangle(cornerRadius: 4.5, style: .continuous).fill(Color.white.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 4.5, style: .continuous).strokeBorder(Theme.hairline))
            .accessibilityHidden(true)
    }
}

struct Hairline: View {
    var body: some View { Rectangle().fill(Theme.hairline).frame(height: 1) }
}
