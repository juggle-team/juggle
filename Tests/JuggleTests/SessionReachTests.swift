import XCTest
@testable import Juggle

/// "Show Sessions": how far back the list reaches. 24 hours unless the user chose otherwise. Made-up sessions only.
final class SessionReachTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let day: TimeInterval = 24 * 3600

    func testTwentyFourHoursIsTheDefault() {
        XCTAssertEqual(SessionReach.standard, .day)
        XCTAssertEqual(SessionReach.saved(nil), .day)
        XCTAssertEqual(SessionReach.saved("a choice from a later version"), .day)
    }

    func testASavedChoiceIsKept() {
        for reach in SessionReach.allCases { XCTAssertEqual(SessionReach.saved(reach.rawValue), reach) }
    }

    /// The cards run from the fewest sessions to the most, and each time range reaches further than the last.
    func testEachChoiceReachesFurtherThanTheOneBefore() {
        XCTAssertEqual(SessionReach.allCases, [.inUse, .day, .threeDays, .week])
        let ranges = SessionReach.allCases.dropFirst()
        XCTAssertEqual(ranges.map(\.age), [day, 3 * day, 7 * day])
        XCTAssertEqual(ranges.map(\.days), [1, 3, 7])
        // "In Use" lists the sessions that work or need you, of the last 24 hours.
        XCTAssertEqual(SessionReach.inUse.age, SessionReach.day.age)
    }

    /// A removed session must stay removed whatever the list is later made to reach.
    func testRemovalsAreKeptForTheLongestReach() {
        XCTAssertEqual(SessionReach.longest, SessionReach.allCases.map(\.age).max())
    }

    private func desktopSession(lastActive ago: TimeInterval, status: SessionStatus = .done) -> Session {
        var s = Session(id: "local_1", title: "Plan the offsite", cwd: "", appBundle: "", termProgram: "",
                        status: status, since: now.addingTimeInterval(-ago), lastUpdate: now.addingTimeInterval(-ago))
        s.sourceOverride = "Claude app"
        s.dataDir = "/tmp/claude-app-copy"
        return s
    }

    private func past(_ s: Session, _ reach: SessionReach, live: Set<String> = [], shown: Set<String> = []) -> Bool {
        SessionStore.pastReach(s, age: reach.age, now: now, live: live, shown: shown)
    }

    /// A desktop session last active two days ago is listed with 3 or 7 days, and leaves with 24 hours.
    func testADesktopSessionLeavesOncePastTheReach() {
        let twoDaysAgo = desktopSession(lastActive: 2 * day)
        XCTAssertTrue(past(twoDaysAgo, .day))
        XCTAssertTrue(past(twoDaysAgo, .inUse))
        XCTAssertFalse(past(twoDaysAgo, .threeDays))
        XCTAssertFalse(past(twoDaysAgo, .week))
        XCTAssertTrue(past(desktopSession(lastActive: 8 * day), .week))
    }

    /// Working, running, or shown in a window: it stays, however old.
    func testWhatIsOpenStaysHoweverOld() {
        XCTAssertFalse(past(desktopSession(lastActive: 8 * day, status: .thinking), .day))
        XCTAssertFalse(past(desktopSession(lastActive: 8 * day), .day, live: ["local_1"]))
        XCTAssertFalse(past(desktopSession(lastActive: 8 * day), .day, shown: ["local_1"]))
    }
}
