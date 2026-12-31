import AppKit
import SwiftUI
import XCTest
@testable import Juggle

/// The live line on every surface, drawn off screen from Juggle's own views with made-up sessions, to
/// compare with the design's mockups. `JUGGLE_SHOTS=1 swift test --filter LiveShots`; the pictures go to
/// `JUGGLE_SHOTS_DIR` (default: a folder in the temporary directory). An ordinary `swift test` skips this.
final class LiveShots: XCTestCase {
    private static var out: URL {
        if let dir = ProcessInfo.processInfo.environment["JUGGLE_SHOTS_DIR"], !dir.isEmpty { return URL(fileURLWithPath: dir) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("juggle-live-shots")
    }

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["JUGGLE_SHOTS"] == "1", "set JUGGLE_SHOTS=1 to draw the pictures")
    }

    // MARK: - Made-up sessions

    private static let work = "you@work.com"
    private static let home = "you@home.com"
    private static let iterm = "com.googlecode.iterm2"

    static func session(_ id: String, _ title: String, _ status: SessionStatus, minutes: Double, cwd: String = "",
                        app: String = "", source: String = "", account: String = "", unseen: Bool = false,
                        failed: Bool = false, live: LiveText? = nil) -> Session {
        let when = Date().addingTimeInterval(-minutes * 60 - 5)
        var s = Session(id: id, title: title, cwd: cwd, appBundle: app, termProgram: "", status: status, since: when, lastUpdate: when)
        s.titleSource = .claude
        s.sourceOverride = source
        s.account = account
        s.unseen = unseen
        s.failed = failed
        s.live = live
        return s
    }

    static let mixed: [SessionGroup] = [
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
                    live: CodexWording.ask(tool: "Bash", input: input(#"{"command": "cargo test"}"#))),
            session("chatgpt-h", "Speed up the date parser", .thinking, minutes: 12, app: ChatGPTWatcher.bundleID, source: "Codex",
                    live: CommandPhrase.activity("cargo bench")),
        ]),
    ]

    static func input(_ json: String) -> ToolInput {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return (try? decoder.decode(ToolInput.self, from: Data(json.utf8))) ?? ToolInput()
    }

    /// One list without groups (each row says where it lives), with text too long for its line. The live
    /// texts come from the store's own wording, from made-up tool calls.
    static let long: [Session] = [
        session("l1", "Clean up old build artifacts in every package", .waiting, minutes: 2, cwd: "~/code/monorepo-infrastructure",
                app: iterm, account: work,
                live: LiveWording.ask(tool: "Bash", input: input(#"{"command": "find . -name *.o -mtime +30 -exec rm {} \\;"}"#))),
        session("l2", "Choose an auth provider", .waiting, minutes: 4, cwd: "~/code/admin", app: iterm, account: work,
                live: LiveWording.ask(tool: "AskUserQuestion", input: input(
                    #"{"questions": [{"question": "Which auth provider should we use for the admin dashboard?"}]}"#))),
        session("l3", "Split PanelController into smaller files", .thinking, minutes: 6, cwd: "~/code/juggle", app: iterm, account: home,
                live: LiveWording.activity(tool: "Edit", input: input(#"{"file_path": "/tmp/x/PanelControllerKeyboardNavigationTests.swift"}"#))),
        session("l4", "Move the whole billing module over to event sourcing, one aggregate at a time", .thinking, minutes: 14,
                cwd: "~/code/billing", app: iterm, account: work,
                live: LiveWording.activity(tool: "Agent", input: input(#"{"description": "Audit billing events against the new ledger"}"#))),
        session("chatgpt-l5", "Bump every crate in the workspace", .waiting, minutes: 1, app: ChatGPTWatcher.bundleID, source: "Codex",
                live: .allow("edits", "14 files")),
        session("l6", "Fix the flaky checkout test", .thinking, minutes: 3, cwd: "~/code/storefront", app: iterm, account: work,
                live: CommandPhrase.activity("jest --runInBand")),
    ]

    // MARK: - The pictures

    @MainActor func testList() throws {
        let rows = Self.mixed.reduce(0) { $0 + $1.sessions.count }
        let height = CGFloat(Self.mixed.count) * Metrics.groupLabel + CGFloat(rows) * (Metrics.row + Metrics.rowSpacing) + 16
        let view = Backdrop(width: Metrics.listWidth, height: height) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Self.mixed) { group in
                    GroupHeader(group: group, folded: false, bare: false) {}
                    VStack(spacing: Metrics.rowSpacing) {
                        ForEach(group.sessions) { SessionRow(session: $0, action: {}, onPin: {}, onClose: {}) }
                    }
                }
            }
            .padding(.horizontal, Metrics.gutter)
        }
        try write(view, "list-mixed.png")
    }

    @MainActor func testLongText() throws {
        let height = CGFloat(Self.long.count) * (Metrics.row + Metrics.rowSpacing) + Metrics.cardTop + Metrics.card + 16
        let list = Backdrop(width: Metrics.listWidth, height: height) {
            VStack(spacing: Metrics.rowSpacing) {
                ForEach(Self.long) { SessionRow(session: $0, loose: true, action: {}, onPin: {}, onClose: {}) }
                WaitingCard(session: Self.long[0], count: 3) {}.padding(.top, Metrics.cardTop)
            }
            .padding(.horizontal, Metrics.gutter)
        }
        try write(list, "list-long-text.png")

        let callouts = [Self.long[0], Self.long[1], Self.mixed[0].sessions[0], Self.mixed[1].sessions[0]]
        let notices = Backdrop(width: 360, height: CGFloat(callouts.count) * 60 + 80, clear: true) {
            VStack(alignment: .trailing, spacing: 16) {
                ForEach(callouts) { s in
                    // (`Callout` itself is drawn on Liquid Glass, which the off-screen renderer can't draw.)
                    CalloutLines(session: s, text: s.statusLabel)
                        .padding(.horizontal, Metrics.calloutPadding)
                        .frame(height: Metrics.callout)
                        .frame(maxWidth: Metrics.calloutWidest, alignment: .leading)
                        .fixedSize(horizontal: true, vertical: false)
                        .background(s.status == .waiting ? Capsule().fill(Callout.needsYou) : nil)
                        .modifier(FakeGlass(shape: Capsule()))
                }
                WaitingCard(session: Self.mixed[0].sessions[0], count: 2) {}
                    .frame(width: Metrics.listWidth - 2 * Metrics.gutter)
            }
            .padding(12)
        }
        try write(notices, "notices-long-text.png")
    }

    @MainActor func testWidgetNoticeCards() throws {
        let cards = [Self.mixed[3].sessions[0], Self.mixed[0].sessions[0]]
        // The round button under them, as it stands with these two waiting and one working: two balls resting on
        // its violet ring (the resting-ball work), drawn from one frame of the real face.
        let motion = WidgetMotion()
        motion.update([BallSession(id: "w", status: .thinking, since: 0)] + cards.enumerated().map {
            BallSession(id: $0.element.id, status: .waiting, since: Double($0.offset))
        }, now: 0, reduceMotion: false)
        let disc = ZStack {
            Circle().fill(Theme.glassDim)
            Circle().fill(Theme.glassSheen)
            WidgetFace.face(motion.frame(at: 0, markTime: 2.0), markTime: 2.0)
        }
        .frame(width: Metrics.circle, height: Metrics.circle)
        .shadow(color: .black.opacity(0.35), radius: 8, x: 0, y: 4)
        let view = Backdrop(width: Metrics.toastWidth + 40, height: 2 * Metrics.toast + 50 + Metrics.circle + 12, clear: true) {
            VStack(alignment: .trailing, spacing: ToastStack.gap) {
                ForEach(cards) { s in
                    // `ToastCard`'s content, on the glass the renderer can't draw.
                    let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
                    HStack(spacing: Metrics.symbolGap) {
                        StatusDot(status: s.status, size: Metrics.symbol, unseen: true, failed: s.failed, openAI: s.isOpenAI)
                        SessionText(session: s, extra: s.statusLabel, origin: s.originLabel, width: Metrics.toastText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, Metrics.margin)
                    .frame(width: Metrics.toastWidth, height: Metrics.toast)
                    .background(s.status == .waiting ? shape.fill(Callout.needsYou) : nil)
                    .modifier(FakeGlass(shape: shape))
                }
                disc.padding(.top, 4)
            }
            .padding(20)
        }
        try write(view, "widget-notice-ask.png")
    }

    // MARK: - Drawing

    @MainActor private func write(_ view: some View, _ name: String) throws {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, .dark))
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.cgImage)
        let data = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try FileManager.default.createDirectory(at: Self.out, withIntermediateDirectories: true)
        try data.write(to: Self.out.appendingPathComponent(name))
    }
}

/// A dark desktop with Juggle's glass on it (as ReadmeShots simulates it: the night veil and the sheen),
/// or, `clear`, the desktop alone for surfaces that bring their own glass.
private struct Backdrop<Content: View>: View {
    let width: CGFloat
    let height: CGFloat
    var clear = false
    @ViewBuilder let content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(hex: 0x2A1F55), Color(hex: 0x0C0A16)], startPoint: .topTrailing, endPoint: .bottomLeading)
            if !clear {
                ZStack { shape.fill(Theme.glassDim); shape.fill(Theme.glassSheen) }
                    .padding(4)
            }
            content.padding(.vertical, 8)
        }
        .frame(width: width + 8, height: height + 8, alignment: .topLeading)
    }
}

/// Juggle's glass as the off-screen renderer can draw it: the night veil, the sheen, the rim and a shadow.
private struct FakeGlass<S: InsettableShape>: ViewModifier {
    let shape: S

    func body(content: Content) -> some View {
        content
            .background(shape.fill(Theme.glassSheen))
            .background(shape.fill(Theme.glassDim))
            .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.36), .white.opacity(0.10)],
                                                       startPoint: .top, endPoint: .bottom), lineWidth: 1))
            .shadow(color: .black.opacity(0.3), radius: 8, x: 0, y: 3)
    }
}
