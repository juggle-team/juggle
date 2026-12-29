import AppKit
import SwiftUI

struct SessionRow: View, Equatable {
    let session: Session
    /// A session, a project or a thread under one.
    var part = RowPart()
    /// Only the icon will show (side strip, closed): no background, and the "unseen" dot on the icon.
    var compact = false
    /// Under no group header (pinned, or the list has no groups): the row says where the session lives.
    var loose = false
    /// Whether the pin and remove buttons may come up under the mouse (see `rowButtonsArmed`).
    var armed = true
    /// The list has the keyboard (see `ListKeyboard`): only the selected row answers the mouse.
    var keyboard = false
    /// The keyboard's selection is on this row.
    var selected = false
    /// The pointer is on this row whatever the mouse says: for a picture drawn off screen, where there is no mouse.
    var pointerShown = false
    let action: () -> Void
    let onPin: () -> Void
    let onClose: () -> Void
    /// Shows a project's threads, or puts them away.
    var onFold: () -> Void = {}
    /// Folded away in its group: it shows nothing, its tooltip included.
    @Environment(\.rowsFolded) private var folded
    /// The pointer is on this row, as far as this row knows; see `hovering`.
    @State private var pointerIn = false
    @ObservedObject private var hover = RowHover.shared
    /// Under the pointer. Only one row at a time: when rows move under a pointer that holds still, the
    /// row it has left may not hear so until the pointer moves, and would keep its buttons until then.
    /// While the list has the keyboard, a pointer that moves takes the selection with it, so only the
    /// selected row has a plate (one under a pointer that held still while the list scrolled has none).
    private var hovering: Bool { (pointerShown || (pointerIn && hover.id == session.id)) && (!keyboard || selected) }
    @State private var hoveringClose = false
    @State private var hoveringPin = false

    /// The remove and pin buttons, side by side with a little air between them (two small targets
    /// that do different things). Their glyphs sit in 24 pt of room each, so the two reach `overhang`
    /// past the row's text for the last glyph (the pin, there also at rest on a pinned row) to end on
    /// the list's right margin; `buttons` is what they cover of the text's width.
    private static let overhang: CGFloat = -7
    private static let buttonGap: CGFloat = 4
    private static let buttons: CGFloat = 48 + buttonGap + overhang
    /// What the return glyph covers of the text's width (it stands where the pin does).
    private static let returnGlyph: CGFloat = 24
    /// A pinned row's pin mark at rest, and the fade before whatever covers the text.
    private static let pinMark: CGFloat = 14
    private static let fade: CGFloat = 16

    /// The width a row's live line is fitted to: its text column, less what the keyboard's return glyph and its
    /// fade cover on the selected row, so the time at the line's end stays in sight (spec §1.3). (Not for the
    /// mouse's buttons: nothing reflows under the pointer.)
    static func textWidth(pinned: Bool, returnMark: Bool) -> CGFloat {
        let base = pinned ? Metrics.pinnedRowText : Metrics.rowText
        guard returnMark else { return base }
        return base - max(returnGlyph - (pinned ? pinMark : 0), 0) - fade
    }

    /// A row is drawn again only when what it shows changed (the list around it changes often: a
    /// working session reports many times a minute). The actions only ever act on `session`.
    static func == (a: SessionRow, b: SessionRow) -> Bool {
        a.session == b.session && a.part == b.part && a.compact == b.compact && a.loose == b.loose && a.armed == b.armed
            && a.keyboard == b.keyboard && a.selected == b.selected && a.pointerShown == b.pointerShown
    }

    /// How far a thread stands in from its project, and the size of its icon there.
    private static let threadInset: CGFloat = 32
    private static let threadSymbol: CGFloat = 24

    private var icon: some View {
        let thread = part.kind == .thread && !compact
        return StatusDot(status: session.status, size: thread ? Self.threadSymbol : Metrics.symbol, unseen: session.unseen,
                         failed: session.failed, lifted: (hovering || selected) && !compact, openAI: session.isOpenAI,
                         project: part.kind == .project)
            .padding(.leading, thread ? Self.threadInset : 0)
    }

    var body: some View {
        // The arrow has the end of a project's row to itself: the pin and the buttons stand before it.
        let arrow: CGFloat = part.foldable ? ProjectArrow.width - Metrics.inner / 2 : 0
        let showButtons = hovering && armed
        let restMark: CGFloat = session.pinned ? Self.pinMark : 0
        // The return glyph of the selected row: in the pin's place, until the mouse brings the buttons.
        let returnMark = selected && !showButtons
        let cover: CGFloat = showButtons ? Self.buttons - restMark : returnMark ? max(Self.returnGlyph - restMark, 0) : 0
        Button(action: action) {
            HStack(spacing: Metrics.symbolGap) {
                icon
                    .id(session.status) // restart the animation when the status changes
                    // A new state comes in over the old one instead of replacing it in one frame.
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
                    // The "unseen" dot rides on the icon, closed and open alike: there are as many dots
                    // as the count of unseen sessions says. (A session that needs you says so already.)
                    .modifier(UnseenMark(shown: session.marked))
                // Under no group header, the row's own line says where the session lives.
                SessionText(session: session, part: part, origin: loose ? session.originLabel : nil,
                            width: Self.textWidth(pinned: session.pinned, returnMark: returnMark))
                    .help(loose ? session.groupLabel : "")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .besideIcons()
                    // The text has the row's whole width; while the buttons (or the return glyph) are up, it
                    // fades out under them.
                    .mask(alignment: .trailing) {
                        HStack(spacing: 0) {
                            Color.black
                            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                                .frame(width: cover > 0 ? Self.fade : 0)
                            Color.clear.frame(width: cover)
                        }
                    }
            }
            .padding(.trailing, restMark + arrow)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // (Closed to a strip its words are out of sight, not out of reach: the row still says them.)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(selected ? .isSelected : [])
        // One place at the end of the row. At rest: the pin of a pinned session. While the mouse is on
        // the row: the remove button and, in that same place, the pin button. All end on the list's
        // right margin.
        .overlay(alignment: .trailing) {
            ZStack(alignment: .trailing) {
                // (In the very place, and at the size, of the pin button that replaces it under the mouse.)
                Image(systemName: "pin.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .ink(.quiet)
                    .frame(width: 24, height: 24)
                    .padding(.trailing, Self.overhang)
                    .opacity(session.pinned && !showButtons && !returnMark ? 1 : 0)
                // Return goes to this session.
                Image(systemName: "return")
                    .font(.system(size: 10, weight: .semibold))
                    .ink(.quiet)
                    .frame(width: 24, height: 24)
                    .padding(.trailing, Self.overhang)
                    .opacity(returnMark ? 1 : 0)
                    .accessibilityHidden(true)
                HStack(spacing: Self.buttonGap) {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(hoveringClose ? .white : Ink.quiet.colour)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Color.white.opacity(hoveringClose ? 0.14 : 0)))
                            .contentShape(Circle().inset(by: 2))
                    }
                    .buttonStyle(.plain)
                    .onHover { hoveringClose = $0 }
                    .help("Remove from list")
                    .accessibilityLabel("Remove from list")
                    Button(action: onPin) {
                        Image(systemName: session.pinned ? "pin.slash" : "pin")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(hoveringPin ? .white : Ink.quiet.colour)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Color.white.opacity(hoveringPin ? 0.14 : 0)))
                            .contentShape(Circle().inset(by: 2))
                    }
                    .buttonStyle(.plain)
                    .onHover { hoveringPin = $0 }
                    .help(session.pinned ? "Unpin" : "Pin to top")
                    .accessibilityLabel(session.pinned ? "Unpin" : "Pin to top")
                }
                .padding(.trailing, Self.overhang)
                .opacity(showButtons ? 1 : 0) // only while the mouse is on the row
                .allowsHitTesting(showButtons) // (otherwise a click there goes to the session, like the rest of the row)
            }
            .padding(.trailing, arrow)
        }
        .overlay(alignment: .trailing) {
            if part.foldable {
                ProjectArrow(open: part.open, action: onFold).padding(.trailing, Self.overhang).besideIcons()
            }
        }
        .padding(.horizontal, Metrics.inner)
        .frame(height: Metrics.row)
        // A session that needs you has its plate in the closed strip too: a tile behind its icon, which
        // widens to the whole row as the list opens. It is how the strip says "this one needs you".
        .background(alignment: .leading) {
            plate
                .frame(maxWidth: compact ? Metrics.row : .infinity)
                .opacity(compact && session.status != .waiting ? 0 : 1)
        }
        .clipShape(RoundedRectangle(cornerRadius: Metrics.plate, style: .continuous))
        // The row that has the keyboard: a white rim inside its edge, lit from above.
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: Metrics.plate, style: .continuous)
                    .strokeBorder(Theme.selectionRim, lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
        }
        .modifier(ProjectFrame(part: part, compact: compact))
        // The plate and the buttons come at once under the mouse, and leave gently after it.
        .animation(hovering ? nil : .easeOut(duration: 0.15), value: hovering)
        .animation(.easeOut(duration: 0.2), value: session.status)
        .onHover { inside in
            pointerIn = inside
            if inside { hover.id = session.id } else if hover.id == session.id { hover.id = nil }
        }
        // While the list has the keyboard, a pointer moving on this row takes the selection here, also
        // when it was already on the row before the keyboard moved the selection away.
        .onContinuousHover { phase in
            if keyboard, !selected, case .active = phase { ListKeyboard.pointerMoved.send(session.id) }
        }
        .pointer(.pointingHand, menu: true)
        .help(folded ? "" : session.tooltip(origin: loose ? session.originLabel : nil))
    }

    private var spoken: String {
        let word = part.kind == .project ? "project, \(session.statusLabel)" : session.statusLabel
        return session.spoken(word: word) + (session.marked ? ", changed since you last looked" : "")
    }

    @ViewBuilder private var plate: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.plate, style: .continuous)
        if session.status == .waiting {
            let lit = hovering || compact || selected
            shape.fill(LinearGradient(
                colors: [Theme.violet.opacity(lit ? 0.30 : 0.20), Theme.violet.opacity(lit ? 0.14 : 0.07)],
                startPoint: .leading, endPoint: .trailing
            ))
        } else if selected {
            shape.fill(Theme.selected)
        } else {
            shape.fill(Theme.raised).opacity(hovering ? 1 : 0)
        }
    }
}

/// A session's title, and under it its status (or what it asks or does: its live line), how long ago, and
/// its project folder.
struct SessionText: View {
    let session: Session
    var part = RowPart()
    var extra: String?
    /// Where the session lives ("CLI · you@work.com"), for rows shown outside a group.
    var origin: String?
    /// The text column's width, which a live line is fitted to (see `LiveSecondLine`).
    var width: CGFloat = Metrics.rowText

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // A finished session you have seen steps back; anything live or new is in full white.
            let settled = session.status == .done && !session.unseen
            Text(session.shownTitle)
                .font(.system(size: 13, weight: settled ? .medium : .semibold))
                .foregroundColor(settled ? Theme.settled : .white)
                .lineLimit(1)
                .truncationMode(.tail)
            TimelineView(.periodic(from: .now, by: 30)) { ctx in
                if part.kind == .project {
                    projectLine(at: ctx.date)
                } else if let live = session.liveLine {
                    LiveSecondLine(session: session, live: live, origin: origin, width: width)
                } else {
                    // Where it lives comes before the project, which is left out when both do not fit.
                    ViewThatFits(in: .horizontal) {
                        line(at: ctx.date, project: true)
                        line(at: ctx.date, project: origin?.isEmpty ?? true)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(session.spoken(word: extra ?? session.statusLabel))\(session.marked ? ", changed since you last looked" : "")")
    }

    /// A project's second line: that it is one, and how its threads stand, or since when it is as it is.
    private func projectLine(at date: Date) -> some View {
        let grey = Ink.quiet.colour
        var text = Text("Project").foregroundColor(grey)
        func add(_ words: String, _ colour: Color, _ weight: Font.Weight = .regular) {
            text = text + Text(" · ").foregroundColor(grey) + Text(words).foregroundColor(colour).fontWeight(weight)
        }
        if session.status == .waiting {
            add(session.status.label, Ink.ask.colour, .semibold)
        } else if part.working > 0 {
            add("\(part.working) working", Ink.working.colour, .medium)
        } else if session.status == .thinking {
            add(session.status.label, Ink.working.colour, .medium)
        }
        if part.finished > 0 { add("\(part.finished) done", grey) }
        if part.working == 0 { add(session.elapsed(at: date), grey) }
        return text
            .font(.system(size: 11))
            .monospacedDigit()
            .lineLimit(1)
            .truncationMode(.tail)
    }

    /// The second line: what state it is in (in that state's colour; a finished session's icon says it
    /// already), since when, and where it lives.
    private func line(at date: Date, project: Bool) -> some View {
        var parts = [session.elapsed(at: date)]
        if let origin, !origin.isEmpty { parts.append(origin) }
        if project, !session.project.isEmpty { parts.append(session.project) }
        let grey = Ink.quiet.colour
        let rest = Text(parts.joined(separator: " · ")).foregroundColor(grey)
        let word: Text? = {
            // (A pop-up brings its own word: what just happened.)
            let finished = session.failed ? session.failedWord : nil
            guard let label = extra ?? (session.status == .done ? finished : session.status.label) else { return nil }
            switch session.status {
            case .thinking: return Text(label).foregroundColor(Ink.working.colour).fontWeight(.medium)
            case .waiting: return Text(label).foregroundColor(Ink.ask.colour).fontWeight(.semibold)
            case .done: return Text(label).foregroundColor(Theme.chipText).fontWeight(.medium)
            }
        }()
        return (word.map { $0 + Text(" · ").foregroundColor(grey) + rest } ?? rest)
            .font(.system(size: 11))
            .monospacedDigit()
            .lineLimit(1)
            .truncationMode(.tail)
    }
}
