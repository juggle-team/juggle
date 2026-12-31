import XCTest
@testable import Juggle

/// An archived session is not listed, and what it did last is not announced. Made-up sessions only.
final class ArchivedTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func row(_ id: String, key: String = "", _ status: SessionStatus = .done) -> Session {
        var s = Session(id: id, title: "Trim the bundle", cwd: "", appBundle: "", termProgram: "",
                        status: status, since: t0, lastUpdate: t0)
        s.desktopKey = key
        return s
    }

    /// The bar an archived Code session has in place of its message box, in the app's own words.
    func testTheAppsArchivedNoteIsKnown() {
        XCTAssertTrue(DesktopWatcher.isArchivedNote("This session is archived."))
        XCTAssertTrue(DesktopWatcher.isArchivedNote(" This session is archived.\n"))
        XCTAssertTrue(DesktopWatcher.isArchivedNote("This session is archived. You can keep working in the project that started it."))
        XCTAssertTrue(DesktopWatcher.isArchivedNote(
            "This session is archived, which can happen automatically after a long time without activity."))
    }

    func testOtherWordsAboutArchivingAreNot() {
        XCTAssertFalse(DesktopWatcher.isArchivedNote("This session is archived here once the cloud one is ready."))
        XCTAssertFalse(DesktopWatcher.isArchivedNote("Once you've checked it, I'll archive the session."))
        XCTAssertFalse(DesktopWatcher.isArchivedNote("The bar says: This session is archived."))
        XCTAssertFalse(DesktopWatcher.isArchivedNote(""))
    }

    /// The app's record of a session is known by Claude Code's id and by the app's own: a row can have either.
    func testAnArchivedRecordNamesTheSessionBothWays() {
        let record: [String: Any] = ["cliSessionId": "8c0bde80", "isArchived": true]
        XCTAssertEqual(HistoryScanner.archivedIDs(record: record, localID: "local_1"), ["8c0bde80", "local_1"])
        XCTAssertEqual(HistoryScanner.archivedIDs(record: ["isArchived": true], localID: "local_1"), ["local_1"])
        XCTAssertEqual(HistoryScanner.archivedIDs(record: ["cliSessionId": "8c0bde80", "isArchived": false], localID: "local_1"), [])
        XCTAssertEqual(HistoryScanner.archivedIDs(record: ["cliSessionId": "8c0bde80"], localID: "local_1"), [])
    }

    func testAnArchivedSessionsRowLeavesUnderWhicheverIdItHas() {
        let list = [
            row("desktop-code-session_1"), row("web-session_1"), // one in the cloud: its app row, its tab's
            row("8c0bde80", key: "desktop-code-local_2"), row("desktop-code-local_3"),
            row("desktop-code-session_9"), row("5f1e22aa", key: "desktop-code-local_9"),
        ]
        XCTAssertEqual(SessionStore.archivedRows(list, archived: ["session_1", "8c0bde80", "local_2", "local_3"], live: []),
                       ["desktop-code-session_1", "web-session_1", "8c0bde80", "desktop-code-local_3"])
        XCTAssertEqual(SessionStore.archivedRows(list, archived: [], live: []), [])
    }

    /// Working or asking, it leaves all the same: archived, it does neither any more.
    func testItsStateDoesNotKeepIt() {
        let list = [row("desktop-code-session_1", .thinking), row("desktop-code-session_2", .waiting)]
        XCTAssertEqual(SessionStore.archivedRows(list, archived: ["session_1", "session_2"], live: []),
                       ["desktop-code-session_1", "desktop-code-session_2"])
    }

    /// Archived in the app and continued in a terminal: it is open there.
    func testOneThatRunsInATerminalStays() {
        XCTAssertEqual(SessionStore.archivedRows([row("8c0bde80")], archived: ["8c0bde80"], live: ["8c0bde80"]), [])
    }

    /// claude.ai's list can be half a minute old, and stamp the turn's end just after the session was archived.
    func testOnlyLaterActivityBringsItBack() {
        XCTAssertTrue(SessionStore.staysArchived(t0, activity: t0.addingTimeInterval(-3600)))
        XCTAssertTrue(SessionStore.staysArchived(t0, activity: t0.addingTimeInterval(20)))
        XCTAssertFalse(SessionStore.staysArchived(t0, activity: t0.addingTimeInterval(300)))
    }

    /// A session that archives itself as its turn ends can be announced a moment before: the notice goes with it.
    func testANoticeOfAnArchivedSessionGoes() {
        let archived = ToastItem(session: row("desktop-code-session_1"), text: "Done")
        let other = ToastItem(session: row("desktop-code-session_2"), text: "Done")
        let closed = ToastItem(session: row("web-abc"), text: "Done")
        let isArchived = { (s: Session) in SessionStore.isArchived(s, among: ["session_1"]) }
        XCTAssertEqual(ToastItem.archived([archived, other, closed], in: [other.session], isArchived: isArchived), [archived.id])
        XCTAssertEqual(ToastItem.archived([archived], in: [archived.session], isArchived: isArchived), [],
                       "still listed: it runs in a terminal")
    }
}
