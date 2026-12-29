import AppKit
import SwiftUI

/// The list's own window, larger than the list by the room the list's shadow needs. With the round
/// button, the list's views exist only around the time it is open. In side strip mode they always do:
/// the strip is the list with all but its icons covered.
struct ListWindowView: View {
    @ObservedObject var store: SessionStore
    @ObservedObject var controller: PanelController

    var body: some View {
        ZStack {
            if controller.listMounted { SessionList(store: store, controller: controller, keys: controller.keys) }
        }
        .padding(Metrics.shadowRoom)
        // The list keeps to the side of its window it hangs from, so that while the window is still
        // the size of a list that has just shrunk, the list shrinks towards that side.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: controller.listFromBottom ? .bottom : .top)
    }
}

/// Which row the pointer is on.
final class RowHover: ObservableObject {
    static let shared = RowHover()
    @Published var id: String?
}

/// A row or group coming or going opens or closes from its top, at the pace the rows under it move: the
/// row below is never over it, as it would be over a row that only faded where it was. (Animatable, so
/// its fade is worked out at every step of the way, not only at the two ends.)
private struct Collapse: ViewModifier, Animatable {
    var shown: CGFloat
    /// How much sooner than the height the opacity goes: `shown` to this power.
    let fade: CGFloat
    var animatableData: CGFloat {
        get { shown }
        set { shown = newValue }
    }

    func body(content: Content) -> some View {
        content
            .mask { Rectangle().scaleEffect(x: 1, y: shown, anchor: .top) }
            .opacity(pow(shown, fade))
    }
}

extension AnyTransition {
    static var collapse: AnyTransition {
        // (Going, it is out of sight well before its space has closed: what moves up never meets it.)
        .asymmetric(insertion: .modifier(active: Collapse(shown: 0, fade: 2), identity: Collapse(shown: 1, fade: 2)),
                    removal: .modifier(active: Collapse(shown: 0, fade: 4), identity: Collapse(shown: 1, fade: 4)))
    }
}

/// The open list: every session of the last 24 hours, as one list or grouped by where it lives and by account.
struct SessionList: View {
    @ObservedObject var store: SessionStore
    @ObservedObject var controller: PanelController
    /// The selection while the list has the keyboard.
    @ObservedObject var keys: ListKeyboard

    var body: some View {
        let groups = store.groups
        // Side strip, closed: the same list, cut down to its left end, where the icons are, with the
        // margins they have in the open list. On the screen's right edge the list is pushed over to put
        // that end at the edge, and slides out from there as it opens: the icons travel sideways, each
        // in its own row.
        let compact = controller.compact
        let tuck = compact && controller.alignRight ? Metrics.listWidth - Metrics.strip : 0
        let shape = ListShape(lead: tuck, width: compact ? Metrics.strip : Metrics.listWidth, radius: 22)
        VStack(alignment: .leading, spacing: 0) {
            header
            // (↑, ↓ and Return are the list's: see PanelController+Keyboard.swift.) Esc on an empty box gives
            // the keyboard back.
            SearchBox(query: $store.query, bare: compact, keyboard: keys.active, onLeave: { controller.leaveSearch() })
                .padding(.horizontal, Metrics.gutter)
                .frame(height: Metrics.search, alignment: .top)

            FadingScroll(height: controller.scrollHeight, iconColumn: Metrics.margin + Metrics.symbol + 5, reveal: keys.reveal) {
                VStack(alignment: .leading, spacing: 0) {
                    if groups.isEmpty {
                        // The list keeps its height while you search, so an empty result shows in place.
                        VStack(spacing: 6) {
                            if !store.query.isEmpty {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 18, weight: .medium))
                            }
                            Text(store.query.isEmpty ? "No open Claude sessions" : "No results found")
                                .font(.system(size: 12))
                        }
                        .ink(.quiet)
                        .frame(maxWidth: .infinity, minHeight: controller.scrollHeight, maxHeight: controller.scrollHeight)
                    }
                    ForEach(groups) { group in
                        let folded = store.isFolded(group.label)
                        // A group comes and goes as one piece, its header with its rows.
                        VStack(alignment: .leading, spacing: 0) {
                            if !group.headed {
                                // Pinned rows are simply first, and so is a list without groups: no header,
                                // only a little air above.
                                Color.clear.frame(height: Metrics.pinnedTop)
                            } else {
                                GroupHeader(group: group, folded: folded, bare: compact) { store.toggleFold(group.label) }
                            }
                            VStack(spacing: Metrics.rowSpacing) {
                                ForEach(group.sessions) { session in
                                    let part = store.part(of: session)
                                    SessionRow(session: session, part: part, compact: compact,
                                               loose: !group.headed && part.kind != .thread,
                                               armed: controller.rowButtonsArmed, keyboard: keys.active,
                                               selected: keys.active && keys.selected == session.id,
                                               action: { go(to: session) },
                                               onPin: { store.togglePin(session.id) },
                                               onClose: { store.remove(session.id) },
                                               onFold: { store.toggleProject(session.id) })
                                    .equatable()
                                    .id(session.id) // (what the keyboard scrolls to)
                                    .transition(.collapse)
                                    .contextMenu {
                                        if part.foldable {
                                            Button(part.open ? "Hide Threads" : "Show Threads") { store.toggleProject(session.id) }
                                        }
                                        Button(session.pinned ? "Unpin" : "Pin to Top") { store.togglePin(session.id) }
                                        Button("Remove from List") { store.remove(session.id) }
                                        Divider()
                                        WidgetMenu(store: store, controller: controller)
                                    }
                                }
                            }
                            // Folding closes the rows like a drawer: they stay, and their height goes, so what is
                            // under them moves up with their edge and never over them. They fade out ahead of the
                            // edge (and in behind it), and nothing in them moves while they are folded.
                            .environment(\.rowsFolded, folded)
                            .opacity(folded ? 0 : 1)
                            .animation(PanelController.reduceMotion ? nil : folded ? .easeOut(duration: 0.12) : .easeIn(duration: 0.2),
                                       value: folded)
                            .frame(height: folded ? 0 : nil, alignment: .top)
                            .clipped()
                            .allowsHitTesting(!folded)
                            .accessibilityHidden(folded)
                        }
                        .transition(.collapse)
                    }
                }
                // One motion for the whole list, as its height has: a row or group that comes, goes or
                // changes place, or a group that folds, moves everything under it at the same pace, so
                // nothing jumps ahead and slides over a row still on its way. A search filters at once: as you
                // type, the list is the answer, not a motion to wait for.
                .animation(nil, value: store.query)
                .animation(PanelController.reduceMotion ? nil : PanelController.stripMotion,
                           value: groups.map { [$0.label] + (store.isFolded($0.label) ? [] : $0.sessions.map(\.id)) })
                .padding(.horizontal, Metrics.gutter)
            }

            if let id = controller.waitingCard, let waiting = store.sessions.first(where: { $0.id == id }) {
                WaitingCard(session: waiting, count: store.waitingCount, bare: compact) { go(to: waiting) }
                .padding(.horizontal, Metrics.gutter)
                .padding(.top, Metrics.cardTop)
            }

            if store.desktopNeedsPermission {
                PermissionCard(bare: compact) { store.requestDesktopPermission() }
                    .padding(.horizontal, Metrics.gutter)
                    .padding(.top, Metrics.cardTop)
            }

            if let folder = store.sharedFolder {
                let name = (folder as NSString).lastPathComponent
                // (Information, not a session that needs you: drawn quiet, violet stays for that.)
                PermissionCard(bare: compact, symbol: "person.2", tint: .quiet, title: "Two Claude apps, one login",
                               detail: "In \u{201C}\(name)\u{201D}", button: "Fix\u{2026}") {
                    Self.explainSharedFolder(folder, then: store.acknowledgeSharedFolder)
                }
                .help("Both copies of Claude use \(folder)")
                .padding(.horizontal, Metrics.gutter)
                .padding(.top, Metrics.cardTop)
                .transition(PanelController.reduceMotion ? .opacity : .collapse)
            }
        }
        .padding(.bottom, Metrics.bottom)
        .frame(width: Metrics.listWidth)
        .environment(\.stripClosed, compact) // (what stands beside the icons goes out of sight)
        .offset(x: tuck)
        .allowsHitTesting(!compact) // the strip only shows; it opens before anything in it can be clicked
        // (The shadow stays within the room the window leaves around the list.)
        .modifier(Surface(shape: shape, outline: Theme.violetText.opacity(0.18),
                          shadow: compact ? (0.3, 9, 4) : (0.34, 12, 6)))
        .contextMenu { WidgetMenu(store: store, controller: controller) }
    }

    /// Goes to a session. A search has then done its work: it ends, so the list can close again.
    private func go(to session: Session) {
        store.jump(to: session)
        if !store.query.isEmpty { store.query = "" }
    }

    /// The mark and the name. It is also the handle the open list is moved by.
    private var header: some View {
        HStack(spacing: Metrics.symbolGap) {
            Tile().overlay(JuggleMark(working: store.thinkingCount).frame(width: 30, height: 30))
            Text("Juggle")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.white)
                .besideIcons()
            Spacer(minLength: 0)
            if store.unseenCount > 0 {
                Text("\(store.unseenCount) unseen")
                    .font(.system(size: 11, weight: .semibold))
                    .ink(.working)
                    .padding(.horizontal, 8)
                    .frame(height: 20)
                    .background(Capsule().fill(Theme.claude.opacity(0.16)))
            }
            Grip()
        }
        .padding(.horizontal, Metrics.margin)
        .padding(.top, Metrics.margin)
        .frame(height: Metrics.header, alignment: .top)
        // The whole header is the handle the open list is moved by; the grip says so.
        .overlay(DragHandle(onDrag: { controller.listDragChanged() }, onEnd: { controller.listDragEnded() })
            .pointer(.openHand, menu: true)
            .help("Drag to move Juggle"))
    }

    /// What sharing a folder means, and the way out: the command that starts a copy on a folder of its own.
    static func explainSharedFolder(_ folder: String, then dontShowAgain: () -> Void) {
        let alert = NSAlert()
        alert.messageText = "Two copies of Claude share one folder"
        alert.informativeText = "Both use \(folder), so they share one login: signing in to another account in "
            + "either one changes it for both the next time they start.\n\nTo keep an account apart, quit one copy "
            + "and start it on a folder of its own with the command below (Copy Command puts it on the clipboard)."
        let command = "open -n -a Claude --args --user-data-dir=\"$HOME/Library/Application Support/Claude-2\""
        let field = NSTextField(labelWithString: command)
        field.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        field.isSelectable = true
        alert.accessoryView = field
        alert.addButton(withTitle: "Copy Command")
        alert.addButton(withTitle: "Don\u{2019}t Show Again")
        alert.addButton(withTitle: "Cancel")
        if #available(macOS 14.0, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(command, forType: .string)
        case .alertSecondButtonReturn:
            dontShowAgain()
        default:
            break
        }
    }
}

/// Six dots: the sign for "drag me".
struct Grip: View {
    var body: some View {
        VStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { _ in
                HStack(spacing: 3) {
                    Circle().frame(width: 3, height: 3)
                    Circle().frame(width: 3, height: 3)
                }
            }
        }
        .ink(.quiet)
        .frame(width: 20, height: Metrics.symbol, alignment: .trailing) // (its dots end on the list's margin)
    }
}

/// An area that is dragged with the mouse: it reports every movement while the button is held, and the
/// release. A plain AppKit view, because it must keep getting the mouse while its window moves under it.
struct DragHandle: NSViewRepresentable {
    let onDrag: () -> Void
    let onEnd: () -> Void

    func makeNSView(context: Context) -> Area { Area() }

    func updateNSView(_ view: Area, context: Context) {
        view.onDrag = onDrag
        view.onEnd = onEnd
    }

    final class Area: NSView {
        var onDrag: (() -> Void)?
        var onEnd: (() -> Void)?
        private var moved = false

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func mouseDown(with event: NSEvent) {
            moved = false
            Pointer.hold(.closedHand) // (the hand closes as it takes hold, as in any Mac app)
        }
        override func mouseDragged(with event: NSEvent) {
            moved = true
            onDrag?()
        }
        override func mouseUp(with event: NSEvent) {
            if moved { onEnd?() }
            moved = false
            Pointer.letGo()
        }
        override func cursorUpdate(with event: NSEvent) { Pointer.refresh() }
    }
}

/// The part of the list that shows: all of it, or (side strip, closed) only the column of icons.
/// `lead` is how far in from the left edge it begins.
struct ListShape: InsettableShape {
    var lead: CGFloat
    var width: CGFloat
    var radius: CGFloat
    var inset: CGFloat = 0

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGFloat> {
        get { AnimatablePair(AnimatablePair(lead, width), radius) }
        set {
            lead = newValue.first.first
            width = newValue.first.second
            radius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let part = CGRect(x: rect.minX + lead, y: rect.minY, width: width, height: rect.height).insetBy(dx: inset, dy: inset)
        return RoundedRectangle(cornerRadius: max(radius - inset, 0), style: .continuous).path(in: part)
    }

    func inset(by amount: CGFloat) -> ListShape {
        var shape = self
        shape.inset += amount
        return shape
    }
}

/// A group's header: its name, and a click folds the group away or opens it again.
/// While folded, it says what is going on inside: how many need you, are working, changed unseen.
struct GroupHeader: View {
    let group: SessionGroup
    let folded: Bool
    /// Only the arrow will show (side strip, closed).
    var bare = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            // The arrow in the icons' column, the name in line with the sessions' titles.
            HStack(spacing: Metrics.symbolGap) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .rotationEffect(.degrees(folded ? 0 : 90)) // (turning with the list's motion)
                    .opacity(bare ? 0 : hovering ? 1 : 0.62)
                    .frame(width: Metrics.symbol)
                label
                    // The name first (the chips give way to it), but folded it leaves room for at least one.
                    .frame(maxWidth: folded ? 170 : .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                    .besideIcons()
                Spacer(minLength: 6)
                if folded {
                    // As many of the chips as fit beside the name, the most pressing first.
                    ViewThatFits(in: .horizontal) {
                        chips(upTo: 4)
                        chips(upTo: 3)
                        chips(upTo: 2)
                        chips(upTo: 1)
                    }
                    .besideIcons()
                    // (Gone as the rows come back, not hanging on beside them.)
                    .transition(.opacity.animation(.easeOut(duration: 0.1)))
                }
            }
            .foregroundColor(hovering ? .white : Theme.chipText)
            .padding(.horizontal, Metrics.inner)
            .padding(.bottom, 3)
            .frame(maxWidth: .infinity, minHeight: Metrics.groupLabel, maxHeight: Metrics.groupLabel, alignment: .bottomLeading)
            // Closed to a strip, an arrow would say "scroll". There a group is a short line between icons, and
            // a folded one three dots in the colour of what is going on inside: in the icons' column, centred
            // in the header, which is the middle of the air between the icons above and below it.
            .overlay(alignment: .leading) {
                stripSign.frame(width: Metrics.symbol).padding(.leading, Metrics.inner).opacity(bare ? 1 : 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .pointer(.pointingHand, menu: true)
        .help(folded ? "Show these sessions" : "Fold this group")
    }

    /// A section label, not a third kind of title: where the sessions run, in small tracked capitals, then
    /// the account in plain case, each a step quieter than a session's second line. So a title (white,
    /// mixed case), its second line and the label above them read apart at a glance. Short of room, the
    /// account gives way first and loses its end, as text does everywhere else in the list.
    private var label: some View {
        let parts = group.label.components(separatedBy: " · ")
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(parts[0].uppercased())
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.6)
                .foregroundColor(Theme.chipText.opacity(hovering ? 0.95 : 0.62))
                .layoutPriority(1)
            if parts.count > 1 {
                Text(parts.dropFirst().joined(separator: " · "))
                    .font(.system(size: 11, weight: .regular))
                    .foregroundColor(Theme.chipText.opacity(hovering ? 0.8 : 0.55))
            }
        }
        .lineLimit(1)
        .truncationMode(.tail)
    }

    @ViewBuilder private var stripSign: some View {
        if folded {
            let colour = group.waiting > 0 ? Theme.violetLight : group.thinking > 0 || group.unseen > 0 ? Theme.claude : Ink.quiet.colour
            HStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { _ in Circle().fill(colour).frame(width: 3, height: 3) }
            }
        } else {
            Hairline()
        }
    }

    /// What is going on inside a folded group, most pressing first: needs you, working, unseen, how many.
    private func chips(upTo limit: Int) -> some View {
        var all: [(String, Color, Color)] = []
        if group.waiting > 0 { all.append(("\(group.waiting) need\(group.waiting == 1 ? "s" : "") you", .white, Theme.violetFill)) }
        if group.thinking > 0 { all.append(("\(group.thinking) working", Ink.working.colour, Theme.raised)) }
        if group.unseen > 0 { all.append(("\(group.unseen) unseen", Ink.working.colour, Theme.claude.opacity(0.16))) }
        all.append(("\(group.sessions.count)", Theme.chipText, Theme.raised))
        return HStack(spacing: 6) {
            ForEach(Array(all.prefix(limit).enumerated()), id: \.offset) { _, c in chip(c.0, text: c.1, fill: c.2) }
        }
    }

    private func chip(_ label: String, text: Color, fill: Color) -> some View {
        Text(label)
            .font(.system(size: 10, weight: .semibold))
            .foregroundColor(text)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6)
            .frame(height: 16)
            .background(Capsule().fill(fill))
    }
}

/// Filters the list as you type. Esc clears it.
struct SearchBox: View {
    @Binding var query: String
    /// Only the magnifier will show (side strip, closed): no plate behind it.
    var bare = false
    /// The list has the keyboard: the plate is a step brighter, and the prompt says what the keys do.
    var keyboard = false
    /// Esc was pressed with nothing typed.
    var onLeave: () -> Void = {}

    var body: some View {
        HStack(spacing: Metrics.symbolGap) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .ink(.quiet)
                .opacity(bare ? 0.75 : 1) // (closed, it is a sign, not a button: quieter than the sessions)
                .frame(width: Metrics.symbol)
            TextField("", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundColor(.white)
                .onExitCommand { if query.isEmpty { onLeave() } else { query = "" } }
                .accessibilityLabel("Search sessions")
                // (Its prompt is drawn here: the system's own is too faint to read on this ground.)
                .overlay(alignment: .leading) {
                    SearchPrompt(keyboard: keyboard)
                        .opacity(query.isEmpty ? 1 : 0)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                .besideIcons()
                .pointer(.iBeam, menu: true)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .ink(.quiet)
                }
                .buttonStyle(.plain)
                .frame(width: 12) // (ends on the list's margin, like the rows' buttons)
                .contentShape(Rectangle().inset(by: -8))
                .pointer(.pointingHand)
                .help("Clear search")
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, Metrics.inner)
        .frame(height: Metrics.searchField)
        .background(Self.plate(keyboard: keyboard).opacity(bare ? 0 : 1))
    }

    static func plate(keyboard: Bool) -> some View {
        RoundedRectangle(cornerRadius: Metrics.plate, style: .continuous).fill(keyboard ? Theme.selected : Theme.raised)
    }
}

/// The search box's prompt. While the list has the keyboard it says what the keys do (it is how one
/// learns them), a little after the caret.
struct SearchPrompt: View {
    var keyboard = false

    var body: some View {
        Text(keyboard ? "Search \u{00B7} \u{2191}\u{2193} to move \u{00B7} \u{21A9} to go" : "Search sessions")
            .font(.system(size: 13))
            .ink(.quiet)
            .lineLimit(1)
            .padding(.leading, keyboard ? 3 : 0)
    }
}

/// A short quiet line: what parts one run of icons from the next in the closed strip.
struct Hairline: View {
    static let width: CGFloat = 24
    var body: some View {
        Capsule().fill(Color.white.opacity(0.16)).frame(width: Self.width, height: 1)
    }
}
