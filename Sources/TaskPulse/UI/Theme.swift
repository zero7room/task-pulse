import AppKit
import SwiftUI

// MARK: - Theme "Thruster Dark"
// Layered slate-navy dark surfaces (#12161c -> #171c23 -> #1b2028 -> #202731 -> #232a34 -> #29313c)
// with crisp cool-white ink (#e8edf4 / #bdc7d5 / #acb9c9 / #68778b) and restrained semantic accents:
// run = blue (#90c2ff), ok/jade = emerald (#70d8b4), wait/amber = gold (#f4c37b),
// stop/coral = rose-red (#ff9a95), mist/resumed = lavender (#c0b3ff).

enum Theme {
    // Surface ladder
    static let ground = Color(red: 0.071, green: 0.086, blue: 0.110)          // #12161c
    static let rail = Color(red: 0.090, green: 0.110, blue: 0.137)            // #171c23
    static let canvasTop = rail                                                // #171c23
    static let canvasBottom = ground                                           // #12161c

    static let surface = Color(red: 0.106, green: 0.125, blue: 0.157)         // #1b2028
    static let surfacePure = Color(red: 0.125, green: 0.153, blue: 0.192)     // #202731
    static let surfaceSunken = Color(red: 0.137, green: 0.165, blue: 0.204)   // #232a34
    static let surfaceTray = Color(red: 0.161, green: 0.192, blue: 0.235)     // #29313c
    static let surface2 = Color(red: 0.200, green: 0.243, blue: 0.298)        // #333e4c
    static let surfaceHover = Color(red: 0.165, green: 0.200, blue: 0.251)    // #2a3340
    static let surfaceSelected = Color(red: 0.176, green: 0.243, blue: 0.329) // #2d3e54
    static let selectionInk = Color(red: 0.882, green: 0.925, blue: 1.000)    // #e1ecff
    static let selectionBorder = Color(red: 0.412, green: 0.545, blue: 0.702) // #698bb3

    // Ink ladder
    static let ink = Color(red: 0.910, green: 0.929, blue: 0.957)             // #e8edf4
    static let secondary = Color(red: 0.741, green: 0.780, blue: 0.835)       // #bdc7d5
    static let tertiary = Color(red: 0.675, green: 0.725, blue: 0.788)        // #acb9c9
    static let faint = Color(red: 0.408, green: 0.467, blue: 0.545)           // #68778b

    // Cool blue-tinted borders & washes (rgb(207 225 250 / ...))
    private static let lineTint = Color(red: 0.812, green: 0.882, blue: 0.980)
    static let hairline = lineTint.opacity(0.115)
    static let hairlineStrong = lineTint.opacity(0.24)
    static let surfaceBorder = lineTint.opacity(0.11)
    static let surfaceBorderHover = lineTint.opacity(0.24)
    static let wash = lineTint.opacity(0.065)
    static let washStrong = lineTint.opacity(0.12)
    static let track = lineTint.opacity(0.13)
    static let well = Color(red: 0.059, green: 0.075, blue: 0.098)            // #0f1319
    /// Keyboard focus ring: crisp focus blue.
    static let focusRing = run.opacity(0.75)

    // Semantic status colors
    /// Active execution / running info accent (--run)
    static let run = Color(red: 0.565, green: 0.761, blue: 1.000)             // #90c2ff
    static let runBg = Color(red: 0.118, green: 0.204, blue: 0.314)           // #1e3450
    /// Healthy / completed / live pulse (--ok)
    static let jade = Color(red: 0.439, green: 0.847, blue: 0.706)            // #70d8b4
    static let jadeDeep = Color(red: 0.086, green: 0.231, blue: 0.204)        // #163b34
    /// Needs the user / pending question (--wait)
    static let amber = Color(red: 0.957, green: 0.765, blue: 0.482)           // #f4c37b
    static let amberDeep = Color(red: 0.255, green: 0.196, blue: 0.125)       // #413220
    /// May be forgotten / resumed (--c-resumed)
    static let mist = Color(red: 0.753, green: 0.702, blue: 1.000)            // #c0b3ff
    static let mistDeep = Color(red: 0.204, green: 0.180, blue: 0.314)        // #342e50
    /// Error / destructive confirmation (--stop)
    static let coral = Color(red: 1.000, green: 0.604, blue: 0.584)           // #ff9a95
    static let coralDeep = Color(red: 0.275, green: 0.157, blue: 0.180)       // #46282e
    static let slate = Color(red: 0.478, green: 0.537, blue: 0.624)           // #7a899f
    /// Ambient companion hue, never used for body text.
    static let indigo = Color(red: 0.325, green: 0.431, blue: 0.565)          // #536e90

    /// Execution glyph category palette.
    enum Exec {
        static let gold = Color(red: 0.965, green: 0.773, blue: 0.388)        // #f6c563
        static let violet = Color(red: 0.733, green: 0.616, blue: 1.000)      // #bb9dff
        static let sky = Color(red: 0.443, green: 0.788, blue: 0.984)         // #71c9fb
        static let pink = Color(red: 0.976, green: 0.569, blue: 0.827)        // #f991d3
        static let teal = Color(red: 0.333, green: 0.855, blue: 0.792)        // #55daca
        static let indigo = Color(red: 0.635, green: 0.675, blue: 1.000)      // #a2acff
        static let coral = Color(red: 1.000, green: 0.616, blue: 0.486)       // #ff9d7c
    }

    /// Subtle monogram tints per agent.
    static let codexTint = Color(red: 0.565, green: 0.761, blue: 1.000)       // #90c2ff
    static let claudeTint = Color(red: 0.965, green: 0.773, blue: 0.518)      // #f6c584
    static let agyTint = Color(red: 0.439, green: 0.847, blue: 0.706)         // #70d8b4

    /// Window corner radius; row highlights sit concentric inside it (18 − 8 inset = 10).
    static let windowRadius: CGFloat = 18
    static let rowRadius: CGFloat = 10
    static let rowInset: CGFloat = 8
}

enum PanelMood: Equatable {
    case waiting, running, idle

    var accent: Color {
        switch self {
        case .waiting: return Theme.amber
        case .running: return Theme.run
        case .idle: return Theme.slate
        }
    }
    /// Restrained top ambient sheen so dark slate surfaces stay crisp and readable.
    var light: (key: Color, fill: Color, strength: Double) {
        switch self {
        case .waiting: return (Theme.amber, Theme.indigo, 0.16)
        case .running: return (Theme.run, Theme.jade, 0.15)
        case .idle: return (Theme.slate, Theme.indigo, 0.12)
        }
    }
}

// MARK: - One clock for all motion
// Everything that moves slowly (elapsed times, status lights) shares one beat per second.
// The heartbeat ECG canvas manages its own isolated high-FPS TimelineView.

enum PanelClock {
    /// Seconds between beats for elapsed labels and status dots.
    static let beat: TimeInterval = 1
    /// Retained for compatibility; PulseStrip uses an isolated TimelineView(.animation).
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
            .font(.system(size: 10, weight: .semibold))
            .tracking(1.1)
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
                if let key { KeyCap(text: key, tint: tint.opacity(0.8)) }
            }
            .foregroundStyle(hovering && !prominent ? Theme.ink : tint)
            .padding(.leading, 8).padding(.trailing, key == nil ? 8 : 5)
            .frame(height: 26)
            .background(shape.fill(prominent ? tint.opacity(hovering ? 0.24 : 0.14)
                                             : (hovering ? Theme.surfaceHover : Color.clear)))
            .overlay(shape.strokeBorder(prominent ? tint.opacity(hovering ? 0.46 : 0.28)
                                                  : (hovering ? Theme.hairlineStrong : Color.clear), lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(TactileButtonStyle())
        .onHover { hovering = $0 }
        .pointingHand()
        .accessibilityLabel(Text(verbatim: title))
    }
}

/// Subtle tactile press feedback for borderless controls across the panel.
struct TactileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.86 : 1)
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
            .background(RoundedRectangle(cornerRadius: 4.5, style: .continuous).fill(Theme.surfaceTray))
            .overlay(RoundedRectangle(cornerRadius: 4.5, style: .continuous).strokeBorder(Theme.hairline))
            .accessibilityHidden(true)
    }
}

struct Hairline: View {
    var body: some View { Rectangle().fill(Theme.hairline).frame(height: 1) }
}
