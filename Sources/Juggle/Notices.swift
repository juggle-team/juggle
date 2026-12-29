import AppKit
import SwiftUI

/// The pop-ups' window: beside the side strip one stands next to each session's icon; next to the
/// round button they stack.
struct ToastWindowView: View {
    @ObservedObject var model: ToastModel

    var body: some View {
        Group {
            if model.beside { ToastCallouts(model: model) } else { ToastStack(model: model) }
        }
    }
}

/// Side strip: a session that just stopped says so in a short line right beside its own icon, so the
/// eye is already on the right session.
struct ToastCallouts: View {
    @ObservedObject var model: ToastModel

    var body: some View {
        ZStack(alignment: model.onRight ? .topLeading : .topTrailing) {
            ForEach(model.items) { item in
                Callout(item: item, model: model)
                    .offset(y: (model.slots[item.id] ?? Metrics.markSlot) - Metrics.callout / 2)
                    // It comes out of the strip and goes back into it.
                    .transition(PanelController.reduceMotion ? .opacity : .offset(x: model.onRight ? -14 : 14).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: model.onRight ? .topLeading : .topTrailing)
        .padding(Metrics.toastRoom)
    }
}

/// Two lines beside the strip, as the round widget's card has them: the session's whole name (up to the
/// pill's width), then what happened, or what it asks, cut at its end keeping its "?". A click goes to the session.
struct Callout: View {
    let item: ToastItem
    @ObservedObject var model: ToastModel
    @State private var hovering = false
    /// No wider than this: it lies over what you are working on.
    private static let widest = Metrics.calloutWidest

    var body: some View {
        let waiting = item.session.status == .waiting
        CalloutLines(session: item.session, text: item.text)
        // The dismiss button comes up over the end of the line, which fades out under it: the pill
        // keeps its width, and nothing slides under the mouse.
        .mask(alignment: .trailing) {
            HStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: hovering ? 12 : 0)
                Color.clear.frame(width: hovering ? 16 : 0)
            }
        }
        .padding(.horizontal, Metrics.calloutPadding)
        .frame(height: Metrics.callout)
        .frame(maxWidth: Self.widest, alignment: .leading)
        .fixedSize(horizontal: true, vertical: false)
        .overlay(alignment: .trailing) {
            Button { model.onClose?(item) } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .ink(.quiet)
                    .frame(width: 24, height: 24)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, 4)
            .opacity(hovering ? 1 : 0)
            .allowsHitTesting(hovering)
            .help("Dismiss")
            .accessibilityLabel("Dismiss")
        }
        .background(waiting ? Capsule().fill(Self.needsYou) : nil)
        .modifier(Surface(shape: Capsule(), shadow: (0.32, 8, 3)))
        .contentShape(Capsule())
        .onHover {
            hovering = $0
            model.onItemHover?(item, $0)
        }
        .onTapGesture { model.onOpen?(item) }
        .pointer(.pointingHand)
        .help("Go to this session")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { model.onOpen?(item) }
    }

    /// The violet plate of a session that needs you, as its row has it in the list.
    static let needsYou = LinearGradient(colors: [Theme.violet.opacity(0.30), Theme.violet.opacity(0.10)],
                                         startPoint: .leading, endPoint: .trailing)
}

/// What a notice beside the strip says: the session's whole name (up to the pill's width), then what
/// happened, or what it asks, cut at its end keeping its "?".
struct CalloutLines: View {
    let session: Session
    /// What happened ("Needs you", "Done", "Hit an error"), for a notice with no ask.
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(session.shownTitle)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.white)
                .lineLimit(1)
                .truncationMode(.tail)
            Group {
                if let live = session.liveLine {
                    let room = Metrics.calloutWidest - 2 * Metrics.calloutPadding
                    if let object = LiveFit.object(live, fitting: room) {
                        LiveTextView(live: live, object: object)
                    } else {
                        LiveTextView(live: live, gistOnly: true)
                    }
                } else {
                    Text(text)
                        .fontWeight(.semibold)
                        .foregroundColor(session.status == .waiting ? Ink.ask.colour : Theme.chipText)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .font(.system(size: LiveFit.size))
        }
    }
}

/// The pop-ups next to the closed widget, one per session that just stopped. They stack the way
/// toasts do on the web: the newest in front, up to two older ones peeking out behind it, smaller.
/// Putting the mouse on the stack spreads it out so each can be read, and holds them there.
struct ToastStack: View {
    @ObservedObject var model: ToastModel

    /// The curve the stack moves on: quick at first, then a long soft landing.
    static let motion = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.5)
    static let limit = 3
    static let peek: CGFloat = 12
    static let gap: CGFloat = 8

    /// Height of the stack as drawn: collapsed (front one plus what peeks out) or spread out.
    static func height(count: Int, expanded: Bool) -> CGFloat {
        let n = CGFloat(min(max(count, 1), limit))
        return expanded ? n * Metrics.toast + (n - 1) * gap : Metrics.toast + (n - 1) * peek
    }

    var body: some View {
        // Away from the button: up when the stack is above it.
        let away: CGFloat = model.above ? -1 : 1
        ZStack(alignment: model.above ? .bottom : .top) {
            ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                let depth = CGFloat(min(index, Self.limit))
                ToastCard(item: item, model: model, behind: index > 0 && !model.expanded)
                    .scaleEffect(model.expanded ? 1 : 1 - 0.1 * depth, anchor: model.above ? .top : .bottom)
                    .offset(y: away * depth * (model.expanded ? Metrics.toast + Self.gap : Self.peek))
                    .opacity(index < Self.limit ? 1 : 0)
                    .zIndex(Double(100 - index))
                    // It comes from the button's side and leaves the same way.
                    .transition(PanelController.reduceMotion ? .opacity : .offset(y: -away * Metrics.toast * 0.9).combined(with: .opacity))
            }
        }
        .frame(width: Metrics.toastWidth,
               height: Self.height(count: model.items.count, expanded: model.expanded),
               alignment: model.above ? .bottom : .top)
        .contentShape(Rectangle()) // the gaps count too, so moving between spread-out pop-ups keeps them open
        .onHover { model.onHover?($0) }
        .padding(Metrics.toastRoom)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: model.above ? .bottom : .top)
    }
}

/// One pop-up: the session's line. A click goes to the session; the × or a drag to the right dismisses it.
struct ToastCard: View {
    let item: ToastItem
    @ObservedObject var model: ToastModel
    /// Behind the front one: only its shape shows.
    let behind: Bool
    @State private var hovering = false
    @State private var drag: CGFloat = 0

    var body: some View {
        let session = item.session
        HStack(spacing: Metrics.symbolGap) {
            SessionIcon(session: session, lifted: true)
                .id(session.status)
            SessionText(session: session, extra: item.text, origin: session.originLabel, width: Metrics.toastText)
                .frame(maxWidth: .infinity, alignment: .leading)
                // The text has the card's whole width; under the mouse it fades out under the button.
                .mask(alignment: .trailing) {
                    HStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: hovering ? 14 : 0)
                        Color.clear.frame(width: hovering ? 18 : 0)
                    }
                }
        }
        .opacity(behind ? 0 : 1)
        .animation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.25), value: behind)
        .padding(.horizontal, Metrics.margin)
        .frame(width: Metrics.toastWidth, height: Metrics.toast)
        .overlay(alignment: .trailing) {
            Button { model.onClose?(item) } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .ink(.quiet)
                    .frame(width: 24, height: 24)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, Metrics.margin - 7) // (its glyph ends on the card's margin)
            .opacity(hovering && !behind ? 1 : 0)
            .allowsHitTesting(hovering && !behind)
            .help("Dismiss")
            .accessibilityLabel("Dismiss")
        }
        .background(session.status == .waiting ? RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Callout.needsYou) : nil)
        .modifier(Surface(shape: RoundedRectangle(cornerRadius: 22, style: .continuous)))
        .offset(x: drag)
        .opacity(1 - Double(min(drag / 160, 0.6)))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { model.onOpen?(item) }
        .pointer(.pointingHand)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { model.onOpen?(item) }
        .gesture(
            DragGesture(minimumDistance: 8)
                .onChanged {
                    drag = max(0, $0.translation.width)
                    Pointer.hold($0.translation.width > 70 ? .disappearingItem : .closedHand)
                }
                .onEnded { value in
                    Pointer.letGo()
                    if value.translation.width > 70 {
                        model.onClose?(item)
                    } else {
                        withAnimation(ToastStack.motion) { drag = 0 }
                    }
                }
        )
        .help("Go to this session")
    }
}

struct WaitingCard: View {
    let session: Session
    let count: Int
    /// Only the icon will show (side strip, closed): no plate behind it.
    var bare = false
    let action: () -> Void

    var body: some View {
        HStack(spacing: Metrics.symbolGap) {
            // (A tile, not a disc: in the closed strip a disc would read as one more session. Violet
            // and solid, as the icon of a session that needs you is.)
            Tile(filled: true).overlay(
                Image(systemName: "bell.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                    .shadow(color: .black.opacity(0.2), radius: 0, x: 0, y: 1)
            )

            VStack(alignment: .leading, spacing: 4) {
                Text(count == 1 ? "1 session needs you" : "\(count) sessions need you")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                TimelineView(.periodic(from: .now, by: 30)) { ctx in
                    if let live = session.liveLine {
                        askLine(live)
                    } else {
                        Text("\(session.shownTitle) · \(session.elapsed(at: ctx.date))")
                            .font(.system(size: 11))
                            .ink(.quiet)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            }
            .besideIcons()
            Spacer(minLength: 0)
            Button(action: action) {
                Text("Jump")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 56, height: 28)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.violetFill))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointer(.pointingHand, menu: true)
            .help("Jump (\u{2303}\u{2325}N)")
        }
        .padding(.horizontal, Metrics.inner)
        .frame(height: Metrics.card)
        .background(RoundedRectangle(cornerRadius: Metrics.plate, style: .continuous).fill(Theme.card).opacity(bare ? 0 : 1))
        .clipShape(RoundedRectangle(cornerRadius: Metrics.plate, style: .continuous))
    }

    /// The least of the title that stays beside a whole ask.
    /// The session's title first, then what it asks: whole when the title keeps room enough
    /// (`LiveFit.keepsWholeAsk`), else only its gist ("Allow Bash?").
    private func askLine(_ live: LiveText) -> some View {
        let whole = LiveFit.keepsWholeAsk(title: session.shownTitle, live: live)
        return HStack(spacing: 0) {
            Text(session.shownTitle).foregroundColor(Ink.quiet.colour).lineLimit(1).truncationMode(.tail)
            Text(" · ").foregroundColor(Ink.quiet.colour).fixedSize()
            LiveTextView(live: live, gistOnly: !whole)
        }
        .font(.system(size: LiveFit.size))
        .frame(maxWidth: Metrics.cardText, alignment: .leading)
    }
}

/// Shown while "Watch Claude Chats" is on but macOS hasn't allowed Accessibility yet.
struct PermissionCard: View {
    /// Only the icon will show (side strip, closed): no plate behind it.
    var bare = false
    var symbol = "hand.raised"
    /// The symbol's colour: violet when it asks something of you.
    var tint: Ink = .needsYou
    var title = "Allow watching Claude"
    var detail = "Turn on Juggle in Accessibility"
    var button = "Open"
    let action: () -> Void

    var body: some View {
        HStack(spacing: Metrics.symbolGap) {
            Tile().overlay(
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(tint.colour)
            )

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 11))
                    .ink(.quiet)
                    .lineLimit(1)
            }
            .besideIcons()
            Spacer(minLength: 0)
            Button(action: action) {
                Text(button)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 56, height: 28)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.violetFill))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointer(.pointingHand, menu: true)
            .accessibilityLabel(Text(button.trimmingCharacters(in: CharacterSet(charactersIn: "\u{2026}"))))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(title))
        .padding(.horizontal, Metrics.inner)
        .frame(height: Metrics.card)
        .background(RoundedRectangle(cornerRadius: Metrics.plate, style: .continuous).fill(Theme.card).opacity(bare ? 0 : 1))
    }
}
