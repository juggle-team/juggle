import SwiftUI

/// "Show Sessions" in the menu bar icon's menu: how far back the list reaches, as four small cards from the
/// fewest sessions to the most (a bolt for "In Use", set a little apart; then a ruler of seven days, 1, 3 or 7
/// of them filled), and under them a line saying what the list holds. A click switches at once; the menu stays
/// open, so the line shows it.
struct MenuReachPicker: View {
    @ObservedObject var store: SessionStore

    var body: some View {
        MenuReach(chosen: store.reach) { store.reach = $0 }
    }
}

struct MenuReach: View {
    let chosen: SessionReach
    let choose: (SessionReach) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                ForEach(SessionReach.allCases) { reach in
                    ReachCard(reach: reach, chosen: reach == chosen) { choose(reach) }
                        // ("In Use" is a filter, the others time ranges: a wider gap after it.)
                        .padding(.trailing, reach == .inUse ? 6 : 0)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Show Sessions")
            Text(chosen.note)
                .font(.system(size: 10.5))
                .foregroundColor(.secondary)
                .lineLimit(1)
                .accessibilityHidden(true) // (each card says its own, as its hint)
        }
        .padding(.horizontal, MenuMetrics.inset)
        .frame(width: MenuMetrics.width, height: MenuMetrics.reach)
    }
}

private struct ReachCard: View {
    let reach: SessionReach
    let chosen: Bool
    let choose: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        Button(action: choose) {
            VStack(spacing: 6) {
                ReachGlyph(reach: reach, tint: chosen ? Theme.violet : Color.secondary)
                    .frame(height: 10)
                Text(reach.title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                    .fixedSize()
            }
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .background(shape.fill(chosen ? Theme.violet.opacity(0.14) : Color.primary.opacity(hovering ? 0.07 : 0.035)))
            .overlay(shape.strokeBorder(chosen ? Theme.violet : Color.primary.opacity(0.12), lineWidth: chosen ? 1.5 : 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(reach.title)
        .accessibilityHint(reach.note)
        .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
    }
}

/// A bolt for "In Use"; for the time ranges, a ruler of a week's seven days with the days covered filled.
private struct ReachGlyph: View {
    let reach: SessionReach
    let tint: Color

    var body: some View {
        if reach.days == 0 {
            Image(systemName: "bolt.fill").font(.system(size: 10, weight: .semibold)).foregroundColor(tint)
        } else {
            HStack(spacing: 2) {
                ForEach(0..<7, id: \.self) { day in
                    Circle().fill(day < reach.days ? tint : Color.primary.opacity(0.15)).frame(width: 4, height: 4)
                }
            }
            .accessibilityHidden(true)
        }
    }
}
