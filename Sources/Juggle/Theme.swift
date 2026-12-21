import AppKit
import SwiftUI

enum Theme {
    /// What Juggle's surfaces are made of where there is no Liquid Glass (see `glassAvailable`); also the
    /// dark of what is cut out of, or written on, a bright colour.
    static let panel = Color(hex: 0x17141F)
    /// The plate under a hovered row, the search box, a card, a chip. A veil of light and not a paint, so
    /// that it lifts off whatever is behind it: glass over any window, or the panel's own colour.
    static let raised = Color(hex: 0xB9A8FF).opacity(0.10)
    static let card = Color(hex: 0xB9A8FF).opacity(0.09)
    static let ring = Color(hex: 0x3A3350)
    static let violet = Color(hex: 0x7C5CFF)
    /// The violet under white text (a shade deeper, for the text's sake).
    static let violetFill = Color(hex: 0x7656FA)
    static let violetLight = Color(hex: 0x9D85FF)
    static let violetText = Color(hex: 0xB9A8FF)
    static let secondary = Color(hex: 0xA59FB8)
    static let chipText = Color(hex: 0xDCD7EE)
    /// Claude's orange: Claude's side of things (it is working; it has something new for you).
    /// Violet is your side: a session needs you.
    static let claude = Color(hex: 0xD97757)
    /// The orange for small text on a tint of itself.
    static let claudeText = Color(hex: 0xE8916F)
    /// A finished session's title once you have seen it: a step back from white.
    static let settled = Color(hex: 0xE6E1F2)
    /// What Liquid Glass is tinted with: the panel's night colour, a shade more violet. It gives the glass
    /// (its rim and the light in it) Juggle's colour, but it does not make it dark: Liquid Glass keeps a
    /// tint's hue and lets the brightness of what is behind it through, so over a white page tinted glass
    /// is pale. The dark comes from `glassDim`.
    static let glassTint = Color(hex: 0x130F22).opacity(0.65)
    /// A veil of the night colour over the glass, under Juggle's own drawing (Apple's dimming layer for
    /// clear glass over bright content). Glass takes its brightness from the windows behind Juggle, so a
    /// white page would turn it pale; this veil is thick enough that a white page leaves it nearly as dark
    /// as a dark editor does, and every `Ink` colour well above 4.5:1. A little of what is behind still
    /// shows through, blurred.
    static let glassDim = Color(hex: 0x130F22).opacity(0.85)
    /// Light on the glass: a faint white that fades out down the top of a surface, over the veil. It is
    /// what makes a dark surface read as glass, and it looks the same over anything behind.
    static let glassSheen = LinearGradient(
        stops: [.init(color: .white.opacity(0.09), location: 0), .init(color: .white.opacity(0), location: 0.45)],
        startPoint: .top, endPoint: .bottom)

    /// Juggle is drawn as Liquid Glass. That exists from macOS 26 on (and in a build made with tools
    /// that know it); before that, its surfaces are the solid `panel` colour.
    static let glassAvailable: Bool = {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) { return true }
        #endif
        return false
    }()
}

extension View {
    /// Liquid Glass in Juggle's tint behind this view, where there is such a thing (see `Theme.glassAvailable`),
    /// darkened by `Theme.glassDim` so it is dark over light windows too, with `Theme.glassSheen`'s light on
    /// it. Always in its dark appearance: glass otherwise follows the Mac's light or dark mode.
    @ViewBuilder func juggleGlass<S: Shape>(in shape: S) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            background(ZStack { shape.fill(Theme.glassDim); shape.fill(Theme.glassSheen) })
                .glassEffect(.clear.tint(Theme.glassTint), in: shape)
                .environment(\.colorScheme, .dark)
        } else {
            self
        }
        #else
        self
        #endif
    }
}

private struct StripClosedKey: EnvironmentKey { static let defaultValue = false }
private struct RowsFoldedKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// The list is closed to a strip: only its icons show.
    var stripClosed: Bool {
        get { self[StripClosedKey.self] }
        set { self[StripClosedKey.self] = newValue }
    }
    /// The rows are folded away in their group: out of sight, so nothing in them moves.
    var rowsFolded: Bool {
        get { self[RowsFoldedKey.self] }
        set { self[RowsFoldedKey.self] = newValue }
    }
}

/// What a Juggle surface (the list, a pop-up) is made of: Liquid Glass in Juggle's tint with a lit rim
/// and a shadow round it; where there is no Liquid Glass, the solid panel colour with a hairline round it
/// and a shadow under it. A surface is never outlined in a colour: that reads as "this has the keyboard".
/// What needs you says so on the session itself.
struct Surface<S: InsettableShape>: ViewModifier {
    let shape: S
    var outline: Color = Theme.ring
    var shadow: (opacity: Double, radius: CGFloat, y: CGFloat) = (0.32, 9, 4)

    private static var rim: LinearGradient {
        LinearGradient(colors: [.white.opacity(0.36), .white.opacity(0.10)], startPoint: .top, endPoint: .bottom)
    }

    func body(content: Content) -> some View {
        if Theme.glassAvailable {
            content
                .clipShape(shape)
                .juggleGlass(in: shape)
                // The glass's edge: a rim that catches the light from above.
                .overlay(shape.strokeBorder(Self.rim, lineWidth: 1))
                // The shadows of the shape with the shape itself cut out, so nothing dark is behind the glass.
                .background(
                    ZStack {
                        shape.fill(Color.black)
                            .shadow(color: .black.opacity(shadow.opacity * 0.75), radius: shadow.radius, x: 0, y: shadow.y)
                        shape.fill(Color.black).blendMode(.destinationOut)
                    }
                    .compositingGroup()
                )
        } else {
            content
                .background(Theme.panel)
                .clipShape(shape)
                .overlay(shape.strokeBorder(outline, lineWidth: 1))
                // The shadows come from this plain shape, not from the content, so they are cheap to animate.
                .background(
                    shape.fill(Theme.panel)
                        .shadow(color: .black.opacity(shadow.opacity), radius: shadow.radius, x: 0, y: shadow.y)
                )
        }
    }
}

extension View {
    /// For what stands beside the list's icons: out of sight while the list is closed to a strip.
    func besideIcons() -> some View { modifier(BesideIcons()) }
    func ink(_ ink: Ink) -> some View { foregroundColor(ink.colour) }
}

/// The colours of small text that are lighter on Liquid Glass than on the solid panel: a bright page
/// behind the glass lifts it, and each of these stays above 4.5:1 on it even with a blank white page
/// there, on the glass itself and on the plates laid on it (a row under the mouse, a card).
enum Ink {
    /// Second lines and quiet symbols.
    case quiet
    /// "Working", and what else is said in Claude's orange.
    case working
    /// "Needs you": symbols (the "?" bead, the checklist's symbols).
    case needsYou
    /// The text of an ask, and the word "Needs you" on a session's own line (its row, a notice, the
    /// "needs you" card). More saturated than `needsYou`, which on glass is nearly the grey of `quiet`, so
    /// the whole ask reads apart from the grey context; still 5.4:1 on the lit violet plate over a white page.
    case ask

    var colour: Color {
        let onGlass = Theme.glassAvailable
        switch self {
        case .quiet: return onGlass ? Color(hex: 0xDCD7EE) : Theme.secondary
        case .working: return onGlass ? Color(hex: 0xFBCDBB) : Theme.claudeText
        case .needsYou: return onGlass ? Color(hex: 0xDCD3FF) : Theme.violetText
        case .ask: return onGlass ? Color(hex: 0xCDBFFF) : Theme.violetText
        }
    }
}

private struct BesideIcons: ViewModifier {
    @Environment(\.stripClosed) private var closed
    func body(content: Content) -> some View { content.opacity(closed ? 0 : 1).accessibilityHidden(closed) }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}
