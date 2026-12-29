import AppKit
import SwiftUI

/// The round button: drag it anywhere, hover it to open the list.
/// It juggles one ball per working session, rests a ball at the bottom for each session that needs you (at most 3),
/// and counts the sessions that changed unseen.
struct WidgetButton: View {
    @ObservedObject var store: SessionStore
    @ObservedObject var controller: PanelController
    @StateObject private var motion = WidgetMotion()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// What the button shows, in words.
    private var summary: String {
        WidgetSpeech.summary(sessions: store.sessions, working: store.thinkingCount, unseen: store.unseenCount)
    }

    var body: some View {
        // Nothing is drawn (and nothing moves) while the button is not on screen: hidden, or the
        // side strip is showing instead.
        if controller.style == .button && controller.widgetShown { button }
    }

    @ViewBuilder private var button: some View {
        ZStack {
            disc
            WidgetFace(motion: motion)
        }
        .frame(width: Metrics.circle, height: Metrics.circle)
        // On the rim, top right, and reaching past it: clear of the mark.
        .overlay(alignment: .topTrailing) {
            if store.unseenCount > 0 {
                CountBadge(count: store.unseenCount)
                    .offset(x: 6, y: -6)
                    .help("\(store.unseenCount) changed since you last looked")
            }
        }
        .contentShape(Circle())
        .pointer(.openHand, menu: true)
        .gesture(
            DragGesture(minimumDistance: 3, coordinateSpace: .global)
                .onChanged { _ in
                    Pointer.hold(.closedHand)
                    controller.dragChanged()
                }
                .onEnded { _ in
                    controller.dragEnded()
                    Pointer.letGo()
                }
                .exclusively(before: TapGesture().onEnded { controller.toggle() })
        )
        // Shown (at launch, or again): how things stand, without replaying it. Then each change moves the balls.
        .onAppear { motion.update(store.sessions, reduceMotion: reduceMotion) }
        .onDisappear { motion.reset() }
        .onChange(of: store.sessions) { motion.update($0, reduceMotion: reduceMotion) }
        .contextMenu { WidgetMenu(store: store, controller: controller) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Juggle")
        .accessibilityValue(summary)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { controller.toggle() }
        .padding(Metrics.badgeRoom)
    }

    @ViewBuilder private var disc: some View {
        if Theme.glassAvailable {
            Color.clear.juggleGlass(in: Circle())
        } else {
            // A touch lighter at the top, so it reads as a lit surface and not a flat hole.
            Circle().fill(Theme.panel)
            Circle().fill(LinearGradient(colors: [.white.opacity(0.07), .clear], startPoint: .top, endPoint: .center))
        }
    }
}

/// How many sessions changed without the user going to them.
struct CountBadge: View {
    let count: Int

    var body: some View {
        Text(count > 99 ? "99+" : "\(count)")
            .font(.system(size: 11, weight: .bold))
            .monospacedDigit()
            .foregroundColor(Theme.panel)
            .padding(.horizontal, 5)
            .frame(minWidth: 20, minHeight: 20)
            .background(Capsule().fill(Theme.claude))
            // A dark gap all round, so it reads as its own thing and not as part of what is behind it.
            .padding(2)
            .background(Capsule().fill(Theme.panel))
            .fixedSize()
    }
}

struct WidgetMenu: View {
    @ObservedObject var store: SessionStore
    @ObservedObject var controller: PanelController

    var body: some View {
        // The same items, in the same words and order, as the menu bar icon's menu (a right-click menu
        // can hold only the system's own items: the modes are a picker here, not pictures).
        // (The widget is on screen: its own menu says "Hide Widget".)
        ForEach(MenuEntries.top(waiting: store.waitingCount, widgetShown: true), id: \.title) { item($0) }
        Divider()
        Picker("Show As", selection: $controller.style) {
            Label("Side Strip", systemImage: "sidebar.right").tag(WidgetStyle.strip)
            Label("Round Widget", systemImage: "circle.circle").tag(WidgetStyle.button)
        }
        .pickerStyle(.inline)
        Divider()
        Section("The List") {
            Picker("The List", selection: $controller.keepListOpen) {
                Label("Opens on Hover", systemImage: "cursorarrow.rays").tag(false)
                Label("Always Open", systemImage: "pin").tag(true)
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Toggle(isOn: $store.grouped) { Label("Group by Account", systemImage: "person.2") }
        }
        Divider()
        Section("Show Sessions") {
            Picker("Show Sessions", selection: $store.reach) {
                ForEach(SessionReach.allCases) { Label($0.longTitle, systemImage: $0.symbol).tag($0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
        Divider()
        Section("Sessions") {
            Button { store.clearDone() } label: { Label("Clear Finished Sessions", systemImage: "checkmark.circle") }
            Button { RemoveAllSessions.confirm(store) } label: { Label("Remove All Sessions…", systemImage: "trash") }
                .disabled(store.sessions.isEmpty)
            Toggle(isOn: $store.watchDesktop) { Label("Watch Claude Chats (Beta)", systemImage: "macwindow") }
            Toggle(isOn: $store.watchAgents) { Label("Watch Grok Bot & Muse (Beta)", systemImage: "macwindow.on.rectangle") }
            if store.agentAccessMissing {
                Button("Allow Accessibility for Grok Bot & Muse…") { AgentWindowWatcher.requestAccess() }
            }
            if store.watchDesktop {
                Button("Save Claude Debug Snapshot") { store.saveDesktopDebugSnapshot() }
            }
        }
        Divider()
        ForEach(MenuEntries.end(updates: Updates.shared != nil), id: \.title) { item($0) }
    }

    /// One of the items both menus share (`MenuEntries`).
    private func item(_ entry: MenuEntry) -> some View {
        Button {
            switch entry.action {
            // (Once the menu has closed: the list takes the keyboard after it.)
            case .openList: DispatchQueue.main.async { controller.toggleKeyboard() }
            case .nextNeedsYou: DispatchQueue.main.async { controller.nextNeedsYou() }
            case .toggleWidget: controller.toggleVisibility()
            case .setUp: SetupWindow.shared?.show()
            case .checkForUpdates: Updates.shared?.checkForUpdates()
            case .quit: NSApp.terminate(nil)
            }
        } label: {
            Label(entry.title, systemImage: entry.symbol)
        }
        .modifier(MenuShortcut(entry: entry))
        .disabled(!entry.enabled)
    }
}

/// A shared menu item's shortcut, shown beside it in the right-click menu.
private struct MenuShortcut: ViewModifier {
    let entry: MenuEntry

    func body(content: Content) -> some View {
        if let key = entry.key.first {
            switch entry.modifiers {
            case .none: content.keyboardShortcut(KeyEquivalent(key), modifiers: [])
            case .controlOption: content.keyboardShortcut(KeyEquivalent(key), modifiers: [.control, .option])
            case .command: content.keyboardShortcut(KeyEquivalent(key), modifiers: .command)
            }
        } else {
            content
        }
    }
}

/// The Juggle mark: balls on a three-loop knot (a trefoil), one loop up and two below.
/// While sessions are working, one ball per working session travels along it.
/// When nothing is working, there are no balls: only the path.
///
/// It is on screen all day, so the balls are kept calm: soft colours, slow movement, no hard edges.
struct JuggleMark: View {
    /// How many sessions are working right now.
    var working: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Thickness of the path when the mark is drawn this wide.
    static func lineWidth(for width: CGFloat) -> CGFloat { max(width * 0.05, 1.3) }

    /// Each ball has its own colour and size, so they read as different things in the air.
    /// It also has its own pace, so the balls keep changing places and never settle into one fixed figure.
    private static let balls: [(light: UInt32, base: UInt32, size: CGFloat, pace: Double)] = [
        (0xFFFFFF, 0xDCD3FF, 1.00, 1.00), // pearl
        (0xFFD2BF, 0xE8916F, 0.80, 0.87), // peach
        (0xCFC3FF, 0x8E75F5, 0.90, 1.13), // violet
        (0xBFEFE2, 0x6FC7AE, 0.70, 0.93), // mint
        (0xFFC9DE, 0xE07FA6, 0.84, 1.07), // rose
        (0xC6DBFF, 0x7C9FF2, 0.74, 0.81), // sky
        (0xFFE9B8, 0xE3B45C, 0.66, 1.19), // amber
        (0xE4E0F2, 0xA59FB8, 0.78, 0.97), // silver
    ]

    var body: some View {
        let active = working > 0
        // 30 frames a second: the balls move slowly, and each frame is a pass over the whole window.
        // With Reduce Motion they are drawn where they are and stay there.
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !active || reduceMotion)) { timeline in
            Canvas { context, size in
                Self.draw(in: &context, size: size, working: working,
                          time: timeline.date.timeIntervalSinceReferenceDate * 0.85, tails: !reduceMotion) { Self.pace($0) }
            }
        }
    }

    /// The mark at `time` (in the balls' own units: a pace of 1 goes round the knot once every 2π), with
    /// `working` balls, ball `i` going at `pace(i)`. A function of its own so a picture can be drawn at any moment.
    /// `tails`: each ball's short motion tail (none with Reduce Motion, where the balls stand still).
    static func draw(in context: inout GraphicsContext, size: CGSize, working: Int, time: Double, tails: Bool = true,
                     pace: (Int) -> Double) {
        draw(in: &context, size: size, balls: Array(0..<min(max(working, 0), balls.count)), time: time, tails: tails, pace: pace)
    }

    /// The mark with the balls of these palette colours (each keeps its colour, its starting place and its pace,
    /// so a ball that leaves takes nothing from the others), ball colour `i` going at `pace(i)`.
    static func draw(in context: inout GraphicsContext, size: CGSize, balls palette: [Int], time: Double,
                     tails: Bool = true, pace: (Int) -> Double) {
        let w = size.width, h = size.height
        var track = Path()
        for i in 0...240 {
            let p = point(Double(i) / 240 * 2 * .pi, in: size)
            if i == 0 { track.move(to: p) } else { track.addLine(to: p) }
        }
        track.closeSubpath()
        context.stroke(
            track,
            with: .linearGradient(Gradient(colors: [Theme.violet, Theme.claude]),
                                  startPoint: CGPoint(x: 0, y: h / 2), endPoint: CGPoint(x: w, y: h / 2)),
            style: StrokeStyle(lineWidth: lineWidth(for: w), lineCap: .round, lineJoin: .round)
        )

        // Up to 8 balls are drawn; past that they would be too small to count anyway.
        let shown = palette.prefix(balls.count).map { $0 % balls.count }
        func draw(_ index: Int, at u: Double, scale: CGFloat, opacity: Double) {
            let ball = balls[index]
            let r = radius(of: index, count: shown.count, at: u, width: w) * scale
            let p = point(u, in: size)
            let rect = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
            var layer = context
            layer.opacity = opacity
            layer.fill(Path(ellipseIn: rect), with: .radialGradient(
                Gradient(colors: [Color(hex: ball.light), Color(hex: ball.base)]),
                center: CGPoint(x: p.x - r * 0.35, y: p.y - r * 0.35), startRadius: 0, endRadius: r * 1.5
            ))
        }

        for i in shown {
            let pace = pace(i)
            // A short fading tail, so the movement reads as a glide and not as steps.
            for step in stride(from: 4, through: 1, by: -1) where tails {
                draw(i, at: position(of: i, at: time - Double(step) * 0.07, pace: pace),
                     scale: 1 - CGFloat(step) * 0.13, opacity: 0.16 - Double(step) * 0.03)
            }
            draw(i, at: position(of: i, at: time, pace: pace), scale: 1, opacity: 1)
        }
    }

    /// The point `u` of the knot (0 to 2π goes round it once) in a frame of this size. A trefoil knot, seen
    /// from the front: its loops reach 0.37 of the width from the knot's middle, and it is centred in the frame
    /// by its height (it reaches 3 up and 2.06 down, in its own units).
    static func point(_ u: Double, in size: CGSize) -> CGPoint {
        let k = Double(size.width * 0.37) / 3
        let x = sin(u) + 2 * sin(2 * u)
        let y = cos(u) - 2 * cos(2 * u) + 0.47
        return CGPoint(x: Double(size.width) / 2 + k * x, y: Double(size.height) / 2 + k * y)
    }

    /// Where on the knot ball colour `index` is at `time`, going at `pace`.
    static func position(of index: Int, at time: Double, pace: Double) -> Double {
        // Starting places are uneven on purpose (the golden angle): evenly spaced balls
        // mirror each other and all reach the middle at the same moment.
        let v = time * pace + Double(index) * 2.39996
        // Like a thrown ball: it hangs at the top of each loop and falls fast through the bottom.
        return v - 0.3 * cos(2 * v)
    }

    /// The radius of ball colour `index` at `u` when `count` balls juggle on a mark this wide.
    static func radius(of index: Int, count: Int, at u: Double, width: CGFloat) -> CGFloat {
        // Balls get smaller as they get more numerous, so they don't crowd the path.
        let unit = width * (count <= 3 ? 0.085 : max(0.055, 0.3 / CGFloat(count)))
        // Like a thrown ball, it is a touch bigger at the top of each loop (nearer to you).
        let lift = 1 + 0.12 * CGFloat(abs(sin(u)))
        return unit * balls[index % balls.count].size * lift
    }

    /// The pace of ball colour `index` in the app.
    static func pace(_ index: Int) -> Double { balls[index % balls.count].pace }

    /// How many ball colours there are (the most balls that juggle at once).
    static var colours: Int { balls.count }

    /// The two colours of ball colour `index`'s gradient, lit and base.
    static func colours(of index: Int) -> (light: UInt32, base: UInt32) {
        let ball = balls[index % balls.count]
        return (ball.light, ball.base)
    }
}
