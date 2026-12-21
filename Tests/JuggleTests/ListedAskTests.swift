import XCTest
@testable import Juggle

/// claude.ai's list of Code sessions says "blocked" for any turn that is over and waits for the user, a real ask
/// or a question in its text. Only a window or tab sees a real ask; the list must not undo one it saw, or the
/// ask would be announced again each time a window shows it. Made-up sessions only.
final class ListedAskTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func row(_ status: SessionStatus) -> Session {
        Session(id: "desktop-code-session_1", title: "Plan the migration", cwd: "", appBundle: "", termProgram: "",
                status: status, since: t0, lastUpdate: t0)
    }

    private func listed(_ status: SessionStatus, blocked: Bool, at activity: Date, _ current: Session) -> SessionStatus {
        SessionStore.listedStatus(status, blocked: blocked, activity: activity, current: current)
    }

    /// The turn that asked is stamped by claude.ai a moment before, or (its clock ahead) just after, a window saw it.
    func testAnAskAWindowSawIsKept() {
        XCTAssertEqual(listed(.done, blocked: true, at: t0.addingTimeInterval(-3), row(.waiting)), .waiting)
        XCTAssertEqual(listed(.done, blocked: true, at: t0.addingTimeInterval(5), row(.waiting)), .waiting)
    }

    /// Answered elsewhere between two looks at the list, and the next turn ended waiting again: a new turn.
    func testActivityAfterTheAskEndsIt() {
        XCTAssertEqual(listed(.done, blocked: true, at: t0.addingTimeInterval(45), row(.waiting)), .done)
    }

    func testBlockedIsOtherwiseAFinishedTurn() {
        XCTAssertEqual(listed(.done, blocked: true, at: t0, row(.thinking)), .done)
        XCTAssertEqual(listed(.done, blocked: true, at: t0, row(.done)), .done)
    }

    /// Once the session moves on, the list's word wins over the ask.
    func testWorkingOrFinishedEndsTheAsk() {
        XCTAssertEqual(listed(.thinking, blocked: false, at: t0, row(.waiting)), .thinking)
        XCTAssertEqual(listed(.done, blocked: false, at: t0, row(.waiting)), .done)
    }
}
