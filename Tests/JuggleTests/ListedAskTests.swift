import XCTest
@testable import Juggle

/// claude.ai's list of Code sessions says "blocked" for any turn that is over and waits for the user, a real ask
/// or a question in its text. Only a window or tab sees a real ask; the list must not undo one it saw, or the
/// ask would be announced again each time a window shows it.
final class ListedAskTests: XCTestCase {
    func testAnAskAWindowSawIsKept() {
        XCTAssertEqual(SessionStore.listedStatus(.done, blocked: true, row: .waiting), .waiting)
    }

    func testBlockedIsOtherwiseAFinishedTurn() {
        XCTAssertEqual(SessionStore.listedStatus(.done, blocked: true, row: .thinking), .done)
        XCTAssertEqual(SessionStore.listedStatus(.done, blocked: true, row: .done), .done)
    }

    /// Once the session moves on, the list's word wins over the ask.
    func testWorkingOrFinishedEndsTheAsk() {
        XCTAssertEqual(SessionStore.listedStatus(.thinking, blocked: false, row: .waiting), .thinking)
        XCTAssertEqual(SessionStore.listedStatus(.done, blocked: false, row: .waiting), .done)
    }
}
