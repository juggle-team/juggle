import AppKit
import SwiftUI
import XCTest
@testable import Juggle

/// Projects in the list: one row each, their threads under them once opened. Made-up names only.
final class ProjectListTests: XCTestCase {
    private static func row(_ key: String, _ title: String, _ status: SessionStatus, minutes: Double, unseen: Bool = false) -> Session {
        let when = Date().addingTimeInterval(-minutes * 60)
        var s = Session(id: "desktop-code-\(key)", title: title, cwd: "", appBundle: "", termProgram: "", status: status,
                        since: when, lastUpdate: when)
        s.sourceOverride = "Claude app"
        s.account = "you@work.com"
        s.unseen = unseen
        s.url = key.hasPrefix("cmsg_") ? ProjectRow.link(project: "chan_a", thread: key) : ProjectRow.link(project: key)
        return s
    }

    private static let project = row("chan_a", "Website relaunch", .done, minutes: 12)
    private static let busy = row("cmsg_1", "Fix the login screen", .thinking, minutes: 2)
    private static let done = row("cmsg_2", "Compress the images", .done, minutes: 15, unseen: true)
    private static let other = row("chan_b", "Customer onboarding", .done, minutes: 15)
    private static let chat = row("session_x", "Plan a week in Lisbon", .done, minutes: 1)

    func testThreadsStandUnderTheirProject() {
        let list = ProjectList.arranged([Self.chat, Self.busy, Self.other, Self.project, Self.done])
        XCTAssertEqual(list.map(\.title), ["Plan a week in Lisbon", "Customer onboarding", "Website relaunch",
                                           "Fix the login screen", "Compress the images"])
    }

    func testAProjectIsClosedUntilOpened() {
        let list = [Self.project, Self.busy, Self.done, Self.other]
        let closed = ProjectList.shown(list, open: [])
        XCTAssertEqual(closed.map(\.id), [Self.project.id, Self.other.id])
        // It works while a thread does, and says that something in it is unseen.
        XCTAssertEqual(closed[0].status, .thinking)
        XCTAssertTrue(closed[0].unseen)
        let open = ProjectList.shown(list, open: [Self.project.id])
        XCTAssertEqual(open.map(\.id), list.map(\.id))
        XCTAssertFalse(open[0].unseen)
    }

    /// The app's unread mark on a project shows on its row; one at work isn't marked (its end will be).
    func testAnUnreadProjectIsMarkedOnceFinished() {
        let now = Date()
        let marked = ProjectList.unseen(Self.other.id, in: [Self.busy, Self.other], since: now)
        XCTAssertEqual(marked.map(\.unseen), [false, true])
        XCTAssertEqual(marked[1].since, now)
        XCTAssertEqual(ProjectList.unseen(Self.other.id, in: [Self.other], since: nil)[0].since, Self.other.since)
        XCTAssertEqual(ProjectList.unseen(Self.busy.id, in: [Self.busy], since: now), [Self.busy])
    }

    func testWhatEachRowIs() {
        let list = [Self.project, Self.busy, Self.done, Self.other, Self.chat]
        let open: Set = [Self.project.id]
        XCTAssertEqual(ProjectList.part(of: Self.project, in: list, open: open),
                       RowPart(kind: .project, working: 1, finished: 1, foldable: true, open: true))
        XCTAssertEqual(ProjectList.part(of: Self.busy, in: list, open: open), RowPart(kind: .thread))
        XCTAssertEqual(ProjectList.part(of: Self.done, in: list, open: open), RowPart(kind: .thread, last: true))
        XCTAssertEqual(ProjectList.part(of: Self.other, in: list, open: open), RowPart(kind: .project))
        XCTAssertEqual(ProjectList.part(of: Self.chat, in: list, open: open), RowPart())
    }

    /// Pinned, or with its project gone from the list, a thread is a row of its own: it is never out of reach.
    func testAThreadCanStandAlone() {
        var pinned = Self.busy
        pinned.pinned = true
        XCTAssertEqual(ProjectList.shown([pinned, Self.project], open: []).count, 2)
        XCTAssertEqual(ProjectList.shown([Self.done], open: []).count, 1)
    }

    /// Closed and working, open, finished; to look at: `JUGGLE_SHOTS=1 swift test --filter ProjectListTests`.
    @MainActor func testPicture() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["JUGGLE_SHOTS"] == "1", "set JUGGLE_SHOTS=1 to draw the picture")
        var finished = Self.busy
        finished.status = .done
        let columns: [([Session], Set<String>)] = [
            ([Self.project, Self.busy, Self.done, Self.other, Self.chat], []),
            ([Self.project, Self.busy, Self.done, Self.other, Self.chat], [Self.project.id]),
            ([Self.project, finished, Self.other, Self.chat], []),
        ]
        let view = HStack(alignment: .top, spacing: 16) {
            ForEach(columns.indices, id: \.self) { i in
                VStack(spacing: Metrics.rowSpacing) {
                    ForEach(ProjectList.shown(columns[i].0, open: columns[i].1)) { s in
                        let part = ProjectList.part(of: s, in: columns[i].0, open: columns[i].1)
                        SessionRow(session: s, part: part, loose: part.kind != .thread, action: {}, onPin: {}, onClose: {})
                    }
                }
                .padding(Metrics.gutter)
                .frame(width: Metrics.listWidth)
                .background(Color(hex: 0x353241))
            }
        }
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, .dark))
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.cgImage)
        let data = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("juggle-projects.png")
        try data.write(to: out)
        print("Picture: \(out.path)")
    }
}
