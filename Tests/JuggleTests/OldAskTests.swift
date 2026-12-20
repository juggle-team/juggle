import XCTest
@testable import Juggle

/// A session that asks the same thing again (claude.ai and a window can disagree on it) is not news again.
final class OldAskTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    func testNewAskIsNews() {
        XCTAssertFalse(SessionStore.isOldAsk(activity: t0, lookedAt: nil, announced: nil))
    }

    func testAskTheUserLookedAtIsOld() {
        XCTAssertTrue(SessionStore.isOldAsk(activity: t0, lookedAt: t0.addingTimeInterval(30), announced: nil))
    }

    func testAskAlreadyAnnouncedIsOld() {
        XCTAssertTrue(SessionStore.isOldAsk(activity: t0, lookedAt: nil, announced: t0))
    }

    func testActivityAfterLookingIsNews() {
        let later = t0.addingTimeInterval(60)
        XCTAssertFalse(SessionStore.isOldAsk(activity: later, lookedAt: t0, announced: t0))
    }
}
