import SwiftUI

/// A project's icon while nothing in it works: a violet folder, square where a session's icon is round, with
/// a small check. (While it works it shows Claude's spark, as a session does.)
struct ProjectTile: View {
    var size: CGFloat = Metrics.symbol
    var unseen = false
    var failed = false
    var lifted = false

    var body: some View {
        let scale = size / 32
        let shape = RoundedRectangle(cornerRadius: 10 * scale, style: .continuous)
        let badge = 13 * scale
        let light = (unseen ? 0.12 : 0) + (lifted ? 0.07 : 0)
        ZStack {
            shape.fill(LinearGradient(colors: [Theme.violetText.opacity(0.24 + light), Theme.violetText.opacity(0.10 + light)],
                                      startPoint: .top, endPoint: .bottom))
            shape.strokeBorder(Theme.violetText.opacity(unseen ? 0.65 : 0.42), lineWidth: 1)
            Image(systemName: "folder")
                .font(.system(size: 13 * scale, weight: .semibold))
                .foregroundColor(Theme.violetText.opacity(unseen ? 1 : 0.85))
        }
        .mask { Cut(badge: badge).fill(style: FillStyle(eoFill: true)) }
        .overlay(alignment: .bottomTrailing) {
            ZStack {
                Circle().fill(Color.white.opacity(unseen ? 0.4 : 0.26))
                Image(systemName: failed ? "exclamationmark" : "checkmark")
                    .font(.system(size: 7 * scale, weight: .heavy))
                    .foregroundColor(.white)
            }
            .frame(width: badge, height: badge)
            .offset(x: 3, y: 3)
        }
        .frame(width: size, height: size)
    }

    /// The tile less a gap round the badge, so it stands clear on any surface.
    private struct Cut: Shape {
        let badge: CGFloat
        func path(in rect: CGRect) -> Path {
            var path = Path(rect)
            path.addEllipse(in: CGRect(x: rect.maxX + 3 - badge - 2, y: rect.maxY + 3 - badge - 2, width: badge + 4, height: badge + 4))
            return path
        }
    }
}

/// The arrow at the end of a project's row: shows its threads, or puts them away again.
struct ProjectArrow: View {
    static let width: CGFloat = 24
    let open: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(hovering ? .white : Ink.quiet.colour)
                .rotationEffect(.degrees(open ? 90 : 0))
                .frame(width: Self.width, height: Self.width)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(hovering ? 0.14 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(open ? "Hide threads" : "Show threads")
        .accessibilityLabel(open ? "Hide threads" : "Show threads")
    }
}

/// What holds a project's rows together: one quiet plate behind them all, and a line down beside the threads.
struct ProjectFrame: ViewModifier {
    let part: RowPart
    /// Closed to a strip: only the icons show.
    let compact: Bool

    func body(content: Content) -> some View {
        let first = part.kind == .project
        let last = part.last || (first && !part.open)
        let gap = last ? 0 : -Metrics.rowSpacing
        content
            .background {
                if part.kind != .session {
                    // (Each row draws its own piece: the corners it doesn't have are drawn out of sight.)
                    RoundedRectangle(cornerRadius: Metrics.plate, style: .continuous)
                        .fill(Theme.raised)
                        .padding(.top, first ? 0 : -24)
                        .padding(.bottom, last ? 0 : -24)
                        .clipped()
                        .padding(.bottom, gap)
                        .opacity(compact ? 0 : 0.6)
                }
            }
            .overlay(alignment: .leading) {
                if part.kind == .thread {
                    Rectangle()
                        .fill(Theme.violetText.opacity(0.35))
                        .frame(width: 2)
                        .padding(.bottom, last ? 8 : gap)
                        .padding(.leading, Metrics.inner + Metrics.symbol / 2 - 1)
                        .opacity(compact ? 0 : 1)
                        .allowsHitTesting(false)
                }
            }
    }
}
