import AppKit
import SwiftUI
import XCTest
@testable import Juggle

/// Pictures of the keyboard's looks, drawn off screen from Juggle's own views (the selected row, the
/// search box's plate and prompt, the "Nothing needs you" pill) with made-up sessions, to compare with
/// the design's mockups. `JUGGLE_SHOTS=1 swift test --filter KeyboardShots`; they go to
/// `JUGGLE_SHOTS_OUT` (else a folder in the temporary directory). An ordinary `swift test` skips them.
///
/// The off-screen renderer can't draw Liquid Glass or an AppKit text field: the glass is drawn as
/// `ReadmeShots` draws it, and the search box's caret is drawn here.
final class KeyboardShots: XCTestCase {
    private static var out: URL {
        let env = ProcessInfo.processInfo.environment["JUGGLE_SHOTS_OUT"] ?? ""
        return env.isEmpty ? FileManager.default.temporaryDirectory.appendingPathComponent("juggle-keyboard-shots")
            : URL(fileURLWithPath: env)
    }

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["JUGGLE_SHOTS"] == "1", "set JUGGLE_SHOTS=1 to draw the pictures")
    }

    // MARK: - Made-up sessions

    private static let work = "you@work.com"
    private static let home = "you@home.com"
    private static let iterm = "com.googlecode.iterm2"

    private static func session(_ id: String, _ title: String, _ status: SessionStatus, minutes: Double, cwd: String = "",
                                app: String = "", source: String = "", account: String = "", unseen: Bool = false,
                                failed: Bool = false, pinned: Bool = false, live: LiveText? = nil) -> Session {
        let when = Date().addingTimeInterval(-minutes * 60)
        var s = Session(id: id, title: title, cwd: cwd, appBundle: app, termProgram: "", status: status, since: when, lastUpdate: when)
        s.titleSource = .claude
        s.sourceOverride = source
        s.account = account
        s.unseen = unseen
        s.failed = failed
        s.pinned = pinned
        s.live = live
        return s
    }

    private static let mixed: [SessionGroup] = [
        SessionGroup(label: "CLI · \(work)", sessions: [
            session("a", "Migrate billing to Stripe webhooks", .waiting, minutes: 2, cwd: "~/code/billing", app: iterm, account: work,
                    live: .allow("Bash", "npm test")),
            session("b", "Add rate limiting to the public API", .thinking, minutes: 6, cwd: "~/code/api", app: iterm, account: work,
                    live: .doing("Editing", "RateLimiter.swift", file: true)),
            session("c", "Deploy the preview build", .done, minutes: 9, cwd: "~/code/storefront", app: iterm, account: work,
                    unseen: true, failed: true),
        ]),
        SessionGroup(label: "Claude · \(home)", sessions: [
            session("d", "Plan a week in Lisbon", .done, minutes: 4, source: "Claude app", account: home, unseen: true),
        ]),
        SessionGroup(label: "Web · \(home)", sessions: [
            session("f", "Explain this stack trace", .thinking, minutes: 1, source: "Chrome", account: home),
        ]),
        SessionGroup(label: "Codex", sessions: [
            session("chatgpt-g", "Port the CSV parser to Rust", .waiting, minutes: 3, app: ChatGPTWatcher.bundleID, source: "Codex",
                    live: .allow("command", "cargo test")),
            session("chatgpt-h", "Speed up the date parser", .thinking, minutes: 12, app: ChatGPTWatcher.bundleID, source: "Codex",
                    live: .doing("Running", "cargo bench")),
        ]),
    ]

    private static let filtered: [SessionGroup] = [
        SessionGroup(label: "CLI · \(work)", sessions: [
            session("bill-1", "Migrate billing to Stripe webhooks", .waiting, minutes: 2, cwd: "~/code/billing", app: iterm, account: work,
                    live: .allow("Bash", "npm test")),
            session("bill-2", "Billing emails: retry soft bounces", .thinking, minutes: 5, cwd: "~/code/mailer", app: iterm, account: work,
                    live: .doing("Reading", "Mailer.swift", file: true)),
        ]),
        SessionGroup(label: "Claude · \(work)", sessions: [
            session("bill-3", "Refund flow for billing v2", .done, minutes: 31, source: "Claude app", account: work),
        ]),
    ]

    private static let pinned: [SessionGroup] = [
        SessionGroup(label: Session.pinnedSection, sessions: [
            session("p", "Write the release notes", .done, minutes: 20, cwd: "~/code/storefront", app: iterm, account: work, pinned: true),
        ]),
        SessionGroup(label: "CLI · \(work)", sessions: [
            session("q", "Add rate limiting to the public API", .thinking, minutes: 6, cwd: "~/code/api", app: iterm, account: work,
                    live: .doing("Editing", "RateLimiter.swift", file: true)),
        ]),
    ]

    // MARK: - The pictures

    @MainActor func testKeyboardSelection() throws {
        for light in [false, true] {
            // Just after ⌃⌥J: the selection on the first row that needs you.
            let start = KeyRules.start(KeyRules.rows(in: Self.mixed) { _ in false })
            try write(Scene(light: light, list: KeyList(groups: Self.mixed, selected: start)),
                      "list-keyboard-selection-\(light ? "light" : "dark")-backdrop.png")
            // "bill" typed: the first result, then one ↓.
            let rows = KeyRules.rows(in: Self.filtered) { _ in false }.map(\.id)
            let moved = KeyRules.move(rows.first, .down, in: rows)
            try write(Scene(light: light, list: KeyList(groups: Self.filtered, selected: moved, query: "bill")),
                      "list-keyboard-filter-\(light ? "light" : "dark")-backdrop.png")
        }
        // The keyboard's selection under the mouse: the plate and rim stay, × and the pin take ↩'s place.
        try write(Scene(light: false, list: KeyList(groups: Self.mixed, selected: "b", pointer: "b")), "list-keyboard-mouse.png")
        // Not keyboard mode: exactly today's list.
        try write(Scene(light: false, list: KeyList(groups: Self.mixed, selected: nil, keyboard: false)), "list-mouse-only.png")
        // The same list with the mouse alone, as the live-line mockups show it, over both backdrops.
        for light in [false, true] {
            try write(Scene(light: light, list: KeyList(groups: Self.mixed, selected: nil, keyboard: false)),
                      "list-mixed-\(light ? "light" : "dark")-backdrop.png")
        }
        // A long ask, cut, on the selected row: the text fades under ↩, the time still in sight.
        let long = [SessionGroup(label: "CLI · \(Self.work)", sessions: [
            Self.session("long", "Clean up old build artifacts in every package", .waiting, minutes: 2, cwd: "~/code/storefront",
                         app: Self.iterm, account: Self.work, live: .allow("Bash", "find . -name *.o -mtime +30 -exec", cut: true)),
            Self.session("b2", "Add rate limiting to the public API", .thinking, minutes: 6, cwd: "~/code/api", app: Self.iterm,
                         account: Self.work, live: .doing("Editing", "RateLimiter.swift", file: true)),
        ])]
        try write(Scene(light: false, list: KeyList(groups: long, selected: "long")), "list-keyboard-long-ask.png")
        // A pinned row selected: ↩ takes the pin's place.
        try write(Scene(light: false, list: KeyList(groups: Self.pinned, selected: "p")), "list-keyboard-pinned.png")
    }

    /// The strip closed at the right edge with two sessions that need you (Claude Code and Codex): their violet
    /// tiles, and their two-line notices beside them (title, then the ask), as `Callout` draws them.
    @MainActor func testStripNeedsYou() throws {
        for light in [false, true] {
            try write(StripScene(light: light, groups: Self.mixed), "strip-collapsed-needs-you-\(light ? "light" : "dark")-backdrop.png")
        }
    }

    @MainActor private static var calmFace: WidgetMotion {
        let motion = WidgetMotion()
        motion.update([BallSession(id: "w1", status: .thinking, since: 0), BallSession(id: "w2", status: .thinking, since: 0)],
                      now: 0, reduceMotion: false)
        return motion
    }

    /// "Nothing needs you" where ⌃⌥N says it: beside the strip, level with its mark; beside the round button; and,
    /// with the widget hidden, where it would be (dashed: not drawn).
    @MainActor func testNothingNeedsYou() throws {
        let calm = Self.mixed.compactMap { group -> SessionGroup? in
            let rest = group.sessions.filter { $0.status != .waiting }
            return rest.isEmpty ? nil : SessionGroup(label: group.label, sessions: rest)
        }
        let size = CGSize(width: 520, height: 200)
        let button = CGRect(x: size.width - 40 - Metrics.circle, y: size.height - 40 - Metrics.circle, width: Metrics.circle, height: Metrics.circle)
        func beside(hidden: Bool) -> some View {
            ZStack(alignment: .topLeading) {
                Backdrop(size: size, light: false)
                if hidden {
                    Circle().strokeBorder(Color.white.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .frame(width: button.width, height: button.height).offset(x: button.minX, y: button.minY)
                } else {
                    // The round button as it stands with two working and nothing waiting, from one frame of its real face.
                    ZStack {
                        Circle().fill(Theme.glassDim)
                        Circle().fill(Theme.glassSheen)
                        WidgetFace.face(Self.calmFace.frame(at: 0, markTime: 2.0), markTime: 2.0)
                    }
                    .frame(width: button.width, height: button.height).offset(x: button.minX, y: button.minY)
                }
                QuietOnGlass(text: "Nothing needs you")
                    .alignmentGuide(.leading) { $0[.trailing] - (button.minX - Metrics.gap) }
                    .alignmentGuide(.top) { $0[VerticalAlignment.center] - button.midY }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
        try write(beside(hidden: false), "notice-nothing-needs-you.png")
        try write(StripScene(light: false, groups: calm, quiet: "Nothing needs you"), "notice-nothing-needs-you-strip.png")
        try write(beside(hidden: true), "notice-nothing-needs-you-hidden.png")
    }

    // MARK: - Writing

    @MainActor private func write(_ view: some View, _ name: String) throws {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, .dark))
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.cgImage)
        let data = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try FileManager.default.createDirectory(at: Self.out, withIntermediateDirectories: true)
        try data.write(to: Self.out.appendingPathComponent(name))
    }
}

/// The list as `SessionList` lays it out, with the keyboard on it: the search box's plate and prompt as
/// `SearchBox` draws them (and a caret), and the rows as they are.
private struct KeyList: View {
    let groups: [SessionGroup]
    let selected: String?
    var query = ""
    var keyboard = true
    /// The row the mouse pointer is on, if any.
    var pointer: String?

    var height: CGFloat {
        let rows = groups.reduce(0) { $0 + $1.sessions.count }
        let heads = groups.reduce(CGFloat(0)) { $0 + ($1.headed ? Metrics.groupLabel : Metrics.pinnedTop) }
        return Metrics.header + Metrics.search + heads + CGFloat(rows) * Metrics.row
            + CGFloat(rows - groups.count) * Metrics.rowSpacing + Metrics.bottom
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Metrics.symbolGap) {
                Tile().overlay(Canvas { context, size in
                    JuggleMark.draw(in: &context, size: size, working: 2, time: 1.4) { _ in 1 }
                }.frame(width: 30, height: 30))
                Text("Juggle").font(.system(size: 15, weight: .semibold)).foregroundColor(.white)
                Spacer(minLength: 0)
                let unseen = groups.flatMap(\.sessions).filter(\.marked).count
                if unseen > 0 {
                    Text("\(unseen) unseen")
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
            search
                .padding(.horizontal, Metrics.gutter)
                .frame(height: Metrics.search, alignment: .top)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(groups) { group in
                    if group.headed {
                        GroupHeader(group: group, folded: false) {}
                    } else {
                        Color.clear.frame(height: Metrics.pinnedTop)
                    }
                    VStack(spacing: Metrics.rowSpacing) {
                        ForEach(group.sessions) { s in
                            SessionRow(session: s, loose: !group.headed, keyboard: keyboard, selected: keyboard && s.id == selected,
                                       pointerShown: s.id == pointer, action: {}, onPin: {}, onClose: {})
                        }
                    }
                }
            }
            .padding(.horizontal, Metrics.gutter)
        }
        .padding(.bottom, Metrics.bottom)
        .frame(width: Metrics.listWidth, alignment: .leading)
    }

    private var search: some View {
        HStack(spacing: Metrics.symbolGap) {
            Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .medium)).ink(.quiet).frame(width: Metrics.symbol)
            HStack(spacing: 0) {
                if !query.isEmpty { Text(query).font(.system(size: 13)).foregroundColor(.white) }
                // (The text field's caret, which the renderer can't draw.)
                if keyboard { Rectangle().fill(Color.white).frame(width: 1, height: 16) }
            }
            .overlay(alignment: .leading) { if query.isEmpty { SearchPrompt(keyboard: keyboard).fixedSize() } }
            Spacer(minLength: 0)
            if !query.isEmpty {
                Image(systemName: "xmark.circle.fill").font(.system(size: 12)).ink(.quiet).frame(width: 12)
            }
        }
        .padding(.horizontal, Metrics.inner)
        .frame(height: Metrics.searchField)
        .background(SearchBox.plate(keyboard: keyboard))
    }
}

private struct Scene: View {
    let light: Bool
    let list: KeyList

    var body: some View {
        let size = CGSize(width: 560, height: list.height + 64)
        let panel = CGRect(x: size.width - 24 - Metrics.listWidth, y: 32, width: Metrics.listWidth, height: list.height)
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        ZStack(alignment: .topLeading) {
            Backdrop(size: size, light: light)
            Backdrop(size: size, light: light)
                .blur(radius: 26)
                .mask(alignment: .topLeading) { shape.frame(width: panel.width, height: panel.height).offset(x: panel.minX, y: panel.minY) }
            ZStack {
                shape.fill(Theme.glassDim)
                shape.fill(Theme.glassSheen)
            }
            .frame(width: panel.width, height: panel.height)
            .offset(x: panel.minX, y: panel.minY)
            list.offset(x: panel.minX, y: panel.minY)
            shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.36), .white.opacity(0.10)], startPoint: .top, endPoint: .bottom),
                               lineWidth: 1)
                .frame(width: panel.width, height: panel.height)
                .offset(x: panel.minX, y: panel.minY)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipped()
    }
}

/// What is behind Juggle: a dark editor and wallpaper, or a white page.
private struct Backdrop: View {
    let size: CGSize
    let light: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            if light {
                Color.white
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(0..<14, id: \.self) { i in
                        Capsule().fill(Color.gray.opacity(0.35)).frame(width: CGFloat(120 + (i * 53) % 180), height: 8)
                    }
                }
                .offset(x: 40, y: 60)
            } else {
                LinearGradient(colors: [Color(hex: 0x1A1430), Color(hex: 0x0C0A16)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Circle().fill(Theme.violet.opacity(0.55)).frame(width: size.width * 0.8).blur(radius: 90)
                    .offset(x: size.width * 0.4, y: -size.height * 0.3)
                RoundedRectangle(cornerRadius: 12).fill(Color(hex: 0x282A33)).frame(width: 300, height: 420).offset(x: 16, y: 90)
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(0..<16, id: \.self) { i in
                        let colours = [0x9B6BC4, 0x6A9FD8, 0x7FA866, 0xC9A35E, 0xC0565F]
                        Capsule().fill(Color(hex: UInt32(colours[i % colours.count]))).frame(width: CGFloat(60 + (i * 47) % 200), height: 10)
                    }
                }
                .offset(x: 34, y: 140)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipped()
    }
}

/// The strip closed at the right edge of the screen, as `SessionList` lays it out closed (`stripClosed`), with a
/// notice beside each row that needs you. Glass is drawn as the other pictures draw it.
private struct StripScene: View {
    let light: Bool
    let groups: [SessionGroup]
    /// "Nothing needs you" beside the strip, level with its mark (as `sayNothingNeedsYou` places it).
    var quiet: String?

    private var height: CGFloat {
        let rows = groups.reduce(0) { $0 + $1.sessions.count }
        return Metrics.header + Metrics.search + CGFloat(groups.count) * Metrics.groupLabel + CGFloat(rows) * Metrics.row
            + CGFloat(rows - groups.count) * Metrics.rowSpacing + Metrics.bottom
    }

    /// Where each row's middle is, from the top of the strip.
    private var rowMiddles: [(Session, CGFloat)] {
        var y = Metrics.header + Metrics.search
        var result: [(Session, CGFloat)] = []
        for group in groups {
            y += Metrics.groupLabel
            for (i, s) in group.sessions.enumerated() {
                if i > 0 { y += Metrics.rowSpacing }
                result.append((s, y + Metrics.row / 2))
                y += Metrics.row
            }
        }
        return result
    }

    var body: some View {
        let size = CGSize(width: 620, height: height + 48)
        let panel = CGRect(x: size.width - Metrics.edge - Metrics.strip, y: 24, width: Metrics.strip, height: height)
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        ZStack(alignment: .topLeading) {
            Backdrop(size: size, light: light)
            Backdrop(size: size, light: light)
                .blur(radius: 26)
                .mask(alignment: .topLeading) { shape.frame(width: panel.width, height: panel.height).offset(x: panel.minX, y: panel.minY) }
            ZStack {
                shape.fill(Theme.glassDim)
                shape.fill(Theme.glassSheen)
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.36), .white.opacity(0.10)], startPoint: .top, endPoint: .bottom),
                                   lineWidth: 1)
            }
            .frame(width: panel.width, height: panel.height)
            .offset(x: panel.minX, y: panel.minY)
            closedList
                .frame(width: Metrics.strip, alignment: .leading).clipped()
                .offset(x: panel.minX, y: panel.minY)
            ForEach(rowMiddles.filter { $0.0.status == .waiting }, id: \.0.id) { session, middle in
                CalloutLines(session: session, text: session.statusLabel)
                    .padding(.horizontal, Metrics.calloutPadding)
                    .frame(height: Metrics.callout)
                    .frame(maxWidth: Metrics.calloutWidest, alignment: .leading)
                    .fixedSize(horizontal: true, vertical: false)
                    .background(Capsule().fill(Callout.needsYou))
                    .background(Capsule().fill(Theme.glassSheen))
                    .background(Capsule().fill(Theme.glassDim))
                    .overlay(Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.36), .white.opacity(0.10)],
                                                                   startPoint: .top, endPoint: .bottom), lineWidth: 1))
                    .shadow(color: .black.opacity(0.3), radius: 8, x: 0, y: 3)
                    .alignmentGuide(.leading) { $0[.trailing] - (panel.minX - Metrics.gap) }
                    .alignmentGuide(.top) { $0[VerticalAlignment.center] - (panel.minY + middle) }
            }
            if let quiet {
                QuietOnGlass(text: quiet)
                    .alignmentGuide(.leading) { $0[.trailing] - (panel.minX - Metrics.gap) }
                    .alignmentGuide(.top) { $0[VerticalAlignment.center] - (panel.minY + Metrics.markSlot) }
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipped()
    }

    /// The list closed: the mark, the search symbol, the groups' rules and the rows' icons.
    private var closedList: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Metrics.symbolGap) {
                Tile().overlay(Canvas { context, size in
                    JuggleMark.draw(in: &context, size: size, working: 3, time: 1.4) { _ in 1 }
                }.frame(width: 30, height: 30))
            }
            .padding(.horizontal, Metrics.margin)
            .padding(.top, Metrics.margin)
            .frame(height: Metrics.header, alignment: .top)
            HStack(spacing: Metrics.symbolGap) {
                Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .medium)).ink(.quiet).opacity(0.75)
                    .frame(width: Metrics.symbol)
            }
            .padding(.horizontal, Metrics.inner)
            .frame(height: Metrics.searchField)
            .padding(.horizontal, Metrics.gutter)
            .frame(height: Metrics.search, alignment: .top)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(groups) { group in
                    GroupHeader(group: group, folded: false, bare: true) {}
                    VStack(spacing: Metrics.rowSpacing) {
                        ForEach(group.sessions) { s in
                            SessionRow(session: s, compact: true, action: {}, onPin: {}, onClose: {})
                        }
                    }
                }
            }
            .padding(.horizontal, Metrics.gutter)
        }
        .padding(.bottom, Metrics.bottom)
        .frame(width: Metrics.listWidth, alignment: .leading)
        .environment(\.stripClosed, true)
    }
}

/// `QuietPill` on glass as `Surface` draws it (the renderer can't draw real glass).
private struct QuietOnGlass: View {
    let text: String

    var body: some View {
        QuietPill.label(text)
            .background(Capsule().fill(Theme.glassSheen))
            .background(Capsule().fill(Theme.glassDim))
            .overlay(Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.36), .white.opacity(0.10)],
                                                           startPoint: .top, endPoint: .bottom), lineWidth: 1))
            .shadow(color: .black.opacity(0.3), radius: 8, x: 0, y: 3)
    }
}
