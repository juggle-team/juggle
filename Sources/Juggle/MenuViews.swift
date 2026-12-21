import AppKit
import SwiftUI

/// The views at the top of the menu bar icon's menu, hosted in menu items (see `MenuBarItem`). They use the
/// menu's own colours (primary, secondary, separators), so they suit a light menu and a dark one alike, and
/// Juggle's colours only where they mean something: violet for "needs you", orange for "working".
enum MenuMetrics {
    /// The width of the hosted views; the menu is as wide as its widest item.
    static let width: CGFloat = 300
    /// The inset macOS gives a menu item's title, so hosted views line up with the items below them.
    static let inset: CGFloat = 14
    static let header: CGFloat = 56
    static let modes: CGFloat = 112
    static let reach: CGFloat = 80
}

/// Juggle, and how things stand: the mark (juggling while sessions work) and a coloured count of each state.
struct MenuHeader: View {
    @ObservedObject var store: SessionStore

    var body: some View {
        MenuHeaderContent(waiting: store.waitingCount, working: store.thinkingCount, unseen: store.unseenCount)
    }
}

struct MenuHeaderContent: View {
    let waiting: Int
    let working: Int
    let unseen: Int

    var body: some View {
        HStack(spacing: 10) {
            // The app's icon: its dark tile in a light menu too.
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: 0x2B2541), Color(hex: 0x17142A)], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
                .frame(width: 34, height: 34)
                .overlay(JuggleMark(working: working).frame(width: 28, height: 28))
            VStack(alignment: .leading, spacing: 3) {
                Text("Juggle").font(.system(size: 13, weight: .semibold))
                HStack(spacing: 9) {
                    if counts.isEmpty {
                        Text("All quiet").foregroundColor(.secondary)
                    } else {
                        ForEach(counts, id: \.label) { count in
                            HStack(spacing: 4) {
                                Circle().fill(count.colour).frame(width: 7, height: 7)
                                Text("\(count.number) \(count.label)").foregroundColor(.secondary)
                            }
                            .fixedSize()
                        }
                    }
                }
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, MenuMetrics.inset)
        .frame(width: MenuMetrics.width, height: MenuMetrics.header)
        .accessibilityElement(children: .combine)
    }

    private var counts: [(number: Int, label: String, colour: Color)] {
        var result: [(number: Int, label: String, colour: Color)] = []
        if waiting > 0 { result.append((waiting, "need\(waiting == 1 ? "s" : "") you", Theme.violet)) }
        if working > 0 { result.append((working, "working", Theme.claude)) }
        if unseen > 0 { result.append((unseen, "unseen", Theme.secondary)) }
        return result
    }
}

/// The two ways to keep Juggle on screen, as two cards with a small picture of each. A click switches at once
/// (the menu stays open, so the change shows).
struct MenuModePicker: View {
    @ObservedObject var controller: PanelController

    var body: some View {
        MenuModes(chosen: controller.style) { controller.style = $0 }
    }
}

struct MenuModes: View {
    let chosen: WidgetStyle
    let choose: (WidgetStyle) -> Void

    var body: some View {
        HStack(spacing: 10) {
            card(.strip, "Side Strip", "At the screen's edge")
            card(.button, "Round Widget", "Anywhere you like")
        }
        .padding(.horizontal, MenuMetrics.inset)
        .frame(width: MenuMetrics.width, height: MenuMetrics.modes)
    }

    private func card(_ style: WidgetStyle, _ title: String, _ note: String) -> some View {
        ModeCard(style: style, title: title, note: note, chosen: chosen == style) { choose(style) }
    }
}

private struct ModeCard: View {
    let style: WidgetStyle
    let title: String
    let note: String
    let chosen: Bool
    let choose: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Button(action: choose) {
            VStack(alignment: .leading, spacing: 6) {
                ModeSketch(style: style, chosen: chosen)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 12, weight: .semibold)).foregroundColor(.primary)
                    Text(note).font(.system(size: 10.5)).foregroundColor(.secondary)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(chosen ? Theme.violet.opacity(0.14) : Color.primary.opacity(hovering ? 0.07 : 0.035)))
            .overlay(shape.strokeBorder(chosen ? Theme.violet : Color.primary.opacity(0.12), lineWidth: chosen ? 1.5 : 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
        .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
    }
}

/// A small picture of a screen with Juggle on it, in one mode or the other.
private struct ModeSketch: View {
    let style: WidgetStyle
    let chosen: Bool

    var body: some View {
        let screen = RoundedRectangle(cornerRadius: 5, style: .continuous)
        let accent = chosen ? Theme.violet : Color.secondary
        ZStack(alignment: .topLeading) {
            screen.fill(Color.primary.opacity(0.06))
            screen.strokeBorder(Color.primary.opacity(0.18), lineWidth: 1)
            GeometryReader { geo in
                let w = geo.size.width, h = geo.size.height
                switch style {
                case .strip:
                    // A slim strip at the right edge, with a column of status dots.
                    let strip = CGRect(x: w - 17, y: 5, width: 11, height: h - 10)
                    Capsule().fill(accent.opacity(0.22))
                        .overlay(Capsule().strokeBorder(accent.opacity(0.7), lineWidth: 1))
                        .frame(width: strip.width, height: strip.height)
                        .offset(x: strip.minX, y: strip.minY)
                    VStack(spacing: 3.5) {
                        ForEach(Array([Theme.violet, Theme.claude, Theme.secondary, Theme.secondary].enumerated()), id: \.offset) {
                            Circle().fill($0.element.opacity(chosen ? 1 : 0.7)).frame(width: 5, height: 5)
                        }
                    }
                    .frame(width: strip.width)
                    .offset(x: strip.minX, y: strip.minY + 5)
                case .button:
                    // A round button in the lower right, with the knot's two colours on its ring.
                    let d: CGFloat = 18
                    Circle()
                        .strokeBorder(LinearGradient(colors: [Theme.claude, Theme.violet], startPoint: .topLeading,
                                                     endPoint: .bottomTrailing), lineWidth: 1.5)
                        .background(Circle().fill(accent.opacity(0.18)))
                        .opacity(chosen ? 1 : 0.7)
                        .frame(width: d, height: d)
                        .offset(x: w - d - 8, y: h - d - 6)
                }
            }
        }
    }
}

/// Puts a SwiftUI view in a menu item, at the size it is drawn.
enum HostedMenuItem {
    static func make(_ view: some View, height: CGFloat) -> NSMenuItem {
        let item = NSMenuItem()
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(x: 0, y: 0, width: MenuMetrics.width, height: height)
        item.view = host
        return item
    }
}
