import AppKit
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
    static let secondary = ink.opacity(0.70)
    static let tertiary = ink.opacity(0.50)
    static let faint = ink.opacity(0.32)

    static let hairline = Color.white.opacity(0.075)
    static let hairlineStrong = Color.white.opacity(0.14)
    static let surface = Color.white.opacity(0.026)
    static let surfaceHover = Color.white.opacity(0.068)
    static let surfaceBorder = Color.white.opacity(0.055)
    static let surfaceBorderHover = Color.white.opacity(0.13)
    static let wash = Color.white.opacity(0.055)
    static let washStrong = Color.white.opacity(0.09)
    static let track = Color.white.opacity(0.11)
    static let well = Color.black.opacity(0.34)
    /// Keyboard focus on a row: neutral, so it never reads as a task state.
    static let focusRing = ink.opacity(0.48)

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

    /// Subtle monogram tints per agent.
    static let codexTint = Color(red: 0.84, green: 0.92, blue: 1.0)
    static let claudeTint = Color(red: 1.0, green: 0.91, blue: 0.80)
    static let agyTint = Color(red: 0.82, green: 0.95, blue: 0.92)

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
    var tint: Color = Theme.tertiary
    var body: some View {
        Text(verbatim: text)
            .font(.system(size: 9.5, weight: .semibold))
            .tracking(1.4)
            .foregroundStyle(tint)
    }
}

/// Text button for the bars above details and the read-only terminal: a hover wash and
/// the key that does the same thing, so pointer and keyboard paths are learned together.
struct BarButton: View {
    let title: String
    let symbol: String
    var key: String?
    var tint: Color = Theme.secondary
    /// Filled with a tint wash: the one forward action on the bar.
    var prominent = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 10, weight: .semibold))
                Text(verbatim: title).font(.system(size: 12, weight: prominent ? .semibold : .medium))
                    .lineLimit(1).fixedSize()
                if let key { KeyCap(text: key, tint: tint.opacity(0.75)) }
            }
            .foregroundStyle(hovering && !prominent ? Theme.ink : tint)
            .padding(.leading, 8).padding(.trailing, key == nil ? 8 : 5)
            .frame(height: 26)
            .background(shape.fill(prominent ? tint.opacity(hovering ? 0.22 : 0.12)
                                             : Color.white.opacity(hovering ? 0.09 : 0)))
            .overlay(shape.strokeBorder(prominent ? tint.opacity(hovering ? 0.42 : 0.24)
                                                  : Color.white.opacity(hovering ? 0.09 : 0), lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(TactileButtonStyle())
        .onHover { hovering = $0 }
        .pointingHand()
        .accessibilityLabel(Text(verbatim: title))
    }
}

/// Subtle tactile press feedback for borderless controls across the obsidian panel.
struct TactileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.84 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

/// Sets the macOS pointing-hand cursor while hovering an interactive element.
private struct PointingHandModifier: ViewModifier {
    @State private var pushed = false
    func body(content: Content) -> some View {
        content
            .onHover { inside in
                if inside, !pushed {
                    NSCursor.pointingHand.push()
                    pushed = true
                } else if !inside, pushed {
                    NSCursor.pop()
                    pushed = false
                }
            }
            .onDisappear {
                if pushed {
                    NSCursor.pop()
                    pushed = false
                }
            }
    }
}

extension View {
    func pointingHand() -> some View { modifier(PointingHandModifier()) }
}

struct KeyCap: View {
    let text: String
    var tint: Color = Theme.tertiary
    var body: some View {
        Text(verbatim: text)
            .font(.system(size: 10, weight: .medium, design: .rounded))
            .foregroundStyle(tint)
            .padding(.horizontal, 5).padding(.vertical, 1.5)
            .background(RoundedRectangle(cornerRadius: 4.5, style: .continuous).fill(Color.white.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: 4.5, style: .continuous).strokeBorder(Theme.hairline))
            .accessibilityHidden(true)
    }
}

struct Hairline: View {
    var body: some View { Rectangle().fill(Theme.hairline).frame(height: 1) }
}
