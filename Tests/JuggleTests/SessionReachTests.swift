import XCTest
@testable import Juggle

/// "Show Sessions": how far back the list reaches. 24 hours unless the user chose otherwise.
final class SessionReachTests: XCTestCase {
    func testTwentyFourHoursIsTheDefault() {
        XCTAssertEqual(SessionReach.standard, .day)
        XCTAssertEqual(SessionReach.saved(nil), .day)
        XCTAssertEqual(SessionReach.saved("a choice from a later version"), .day)
    }

    func testASavedChoiceIsKept() {
        for reach in SessionReach.allCases { XCTAssertEqual(SessionReach.saved(reach.rawValue), reach) }
    }

    func testEachChoiceReachesFurtherThanTheOneBefore() {
        XCTAssertEqual(SessionReach.day.age, 24 * 3600)
        XCTAssertEqual(SessionReach.threeDays.age, 3 * 24 * 3600)
        XCTAssertEqual(SessionReach.week.age, 7 * 24 * 3600)
        // "At Work" lists the sessions at work of the last day.
        XCTAssertEqual(SessionReach.atWork.age, SessionReach.day.age)
    }

    /// A removed session must stay removed whatever the list is later made to reach.
    func testRemovalsAreKeptForTheLongestReach() {
        XCTAssertEqual(SessionReach.longest, SessionReach.allCases.map(\.age).max())
    }

    /// The cards' order runs from the fewest sessions to the most: At Work, then a day, 3 days, a week.
    func testTheChoicesRunFromFewestToMost() {
        XCTAssertEqual(SessionReach.allCases, [.atWork, .day, .threeDays, .week])
        XCTAssertEqual(SessionReach.allCases.map(\.days), [0, 1, 3, 7])
    }
}
