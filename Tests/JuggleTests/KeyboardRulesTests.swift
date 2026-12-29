import XCTest
@testable import Juggle

/// The keyboard's rules on plain made-up sessions: where the selection starts, how it moves and follows
/// the list, and the order ⌃⌥N goes through the sessions that need you.
final class KeyboardRulesTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func session(_ id: String, _ status: SessionStatus, waitedMinutes: Double = 0, account: String = "you@work.com") -> Session {
        let since = now.addingTimeInterval(-waitedMinutes * 60)
        var s = Session(id: id, title: "Session \(id)", cwd: "~/code/\(id)", appBundle: "", termProgram: "",
                        status: status, since: since, lastUpdate: since)
        s.account = account
        return s
    }

    // MARK: - Rows and the starting selection

    func testRowsSkipFoldedGroups() {
        let groups = [
            SessionGroup(label: Session.pinnedSection, sessions: [session("p", .done)]),
            SessionGroup(label: "CLI · you@work.com", sessions: [session("a", .thinking), session("b", .done)]),
            SessionGroup(label: "Web · you@home.com", sessions: [session("c", .waiting)]),
        ]
        let rows = KeyRules.rows(in: groups) { $0 == "CLI · you@work.com" }
        XCTAssertEqual(rows.map(\.id), ["p", "c"])
        XCTAssertEqual(KeyRules.rows(in: groups) { _ in false }.map(\.id), ["p", "a", "b", "c"])
    }

    /// The Claude desktop app's group was headed "Desktop app": one folded back then is still folded.
    func testAGroupFoldedUnderItsEarlierHeadingStaysFolded() {
        var s = session("d", .done, account: "you@home.com")
        s.sourceOverride = "Claude app"
        XCTAssertEqual(s.groupLabel, "Claude · you@home.com")
        XCTAssertEqual(SessionStore.renamedGroups(["Desktop app · you@home.com", "Desktop app", "CLI · you@work.com"]),
                       ["Claude · you@home.com", "Claude", "CLI · you@work.com"])
    }

    func testStartsOnTheFirstRowThatNeedsYou() {
        let rows = [session("p", .done), session("a", .thinking), session("b", .waiting), session("c", .waiting)]
        XCTAssertEqual(KeyRules.start(rows), "b")
    }

    func testStartsOnTheFirstRowWhenNothingNeedsYou() {
        XCTAssertEqual(KeyRules.start([session("p", .done), session("a", .thinking)]), "p")
        XCTAssertNil(KeyRules.start([]))
    }

    // MARK: - Moving

    func testMovesOneRowAndStopsAtTheEnds() {
        let rows = ["a", "b", "c"]
        XCTAssertEqual(KeyRules.move("a", .down, in: rows), "b")
        XCTAssertEqual(KeyRules.move("b", .up, in: rows), "a")
        XCTAssertEqual(KeyRules.move("a", .up, in: rows), "a", "no wrapping at the top")
        XCTAssertEqual(KeyRules.move("c", .down, in: rows), "c", "no wrapping at the bottom")
    }

    func testOptionArrowsGoToTheFirstAndLastRow() {
        let rows = ["a", "b", "c", "d"]
        XCTAssertEqual(KeyRules.move("b", .first, in: rows), "a")
        XCTAssertEqual(KeyRules.move("b", .last, in: rows), "d")
    }

    func testNothingListedMeansNothingMoves() {
        XCTAssertNil(KeyRules.move("a", .down, in: []))
        XCTAssertNil(KeyRules.move(nil, .up, in: []))
    }

    func testWithoutASelectionAnyKeyStartsAtTheTop() {
        XCTAssertEqual(KeyRules.move(nil, .down, in: ["a", "b"]), "a")
        XCTAssertEqual(KeyRules.move("gone", .up, in: ["a", "b"]), "a")
    }

    func testScrollsToTheRowPastTheSelectionSoItPeeksOut() {
        let rows = ["a", "b", "c"]
        XCTAssertEqual(KeyRules.peek("b", after: .down, in: rows), "c")
        XCTAssertEqual(KeyRules.peek("b", after: .up, in: rows), "a")
        XCTAssertEqual(KeyRules.peek("c", after: .down, in: rows), "c", "at the end, the row itself")
        XCTAssertEqual(KeyRules.peek("a", after: .up, in: rows), "a")
        XCTAssertEqual(KeyRules.peek("c", after: .last, in: rows), "c")
    }

    // MARK: - Following the list

    func testSelectionFollowsItsSessionWhenRowsMove() {
        XCTAssertEqual(KeyRules.follow("b", from: ["a", "b", "c"], to: ["b", "a", "c"]), "b")
    }

    func testWhenTheSelectedSessionLeavesTheRowInItsPlaceTakesIt() {
        XCTAssertEqual(KeyRules.follow("b", from: ["a", "b", "c"], to: ["a", "c"]), "c")
        XCTAssertEqual(KeyRules.follow("c", from: ["a", "b", "c"], to: ["a", "b"]), "b", "clamped to the last row")
        XCTAssertNil(KeyRules.follow("a", from: ["a"], to: []))
        XCTAssertNil(KeyRules.follow(nil, from: ["a"], to: ["a"]))
    }

    // MARK: - The list's keyboard state

    func testSelectionShowsOnlyWhileTheListHasTheKeyboard() {
        let keys = ListKeyboard()
        let rows = [session("a", .done), session("b", .waiting)]
        keys.update(rows: rows, query: "")
        XCTAssertFalse(keys.active)
        XCTAssertNil(keys.selected)
        keys.begin(rows: rows, query: "")
        XCTAssertTrue(keys.active)
        XCTAssertEqual(keys.selected, "b")
        XCTAssertEqual(keys.reveal?.id, "b")
        keys.end()
        XCTAssertFalse(keys.active)
        XCTAssertNil(keys.selected)
    }

    func testTypingPutsTheSelectionOnTheFirstResult() {
        let keys = ListKeyboard()
        keys.begin(rows: [session("a", .done), session("b", .waiting), session("c", .done)], query: "")
        keys.update(rows: [session("c", .done), session("b", .waiting)], query: "bi")
        XCTAssertEqual(keys.selected, "c")
        keys.move(.down)
        XCTAssertEqual(keys.selected, "b")
        // Esc clears the search: back to the first row.
        keys.update(rows: [session("a", .done), session("b", .waiting), session("c", .done)], query: "")
        XCTAssertEqual(keys.selected, "a")
    }

    func testSelectionStaysWithItsSessionAsTheListChanges() {
        let keys = ListKeyboard()
        keys.begin(rows: [session("a", .waiting), session("b", .done), session("c", .done)], query: "")
        keys.move(.down)
        XCTAssertEqual(keys.selected, "b")
        keys.update(rows: [session("b", .waiting), session("a", .done), session("c", .done)], query: "")
        XCTAssertEqual(keys.selected, "b")
        keys.update(rows: [session("a", .done), session("c", .done)], query: "")
        XCTAssertEqual(keys.selected, "a", "b was first: the row now first takes the selection")
        keys.update(rows: [], query: "")
        XCTAssertNil(keys.selected)
        keys.move(.down)
        XCTAssertNil(keys.selected, "no results: the keys do nothing")
    }

    // MARK: - ⌃⌥N

    func testLongestWaitingComesFirst() {
        let sessions = [session("c", .waiting, waitedMinutes: 1), session("x", .thinking, waitedMinutes: 30),
                        session("a", .waiting, waitedMinutes: 9), session("b", .waiting, waitedMinutes: 4)]
        XCTAssertEqual(NeedsYouOrder.order(sessions).map(\.id), ["a", "b", "c"])
    }

    func testSessionsThatStartedWaitingTogetherGoByID() {
        let sessions = [session("z", .waiting, waitedMinutes: 2), session("m", .waiting, waitedMinutes: 2)]
        XCTAssertEqual(NeedsYouOrder.order(sessions).map(\.id), ["m", "z"])
    }

    /// The spec's example: A, B and C wait. → A, → B; B is answered; → C, → A.
    func testEachPressGoesOnFromTheLastAndRoundAgain() {
        var sessions = [session("A", .waiting, waitedMinutes: 9), session("B", .waiting, waitedMinutes: 5),
                        session("C", .waiting, waitedMinutes: 1)]
        var mark: NeedsYouOrder.Mark?
        func press() -> String? {
            let next = NeedsYouOrder.next(after: mark, in: sessions)
            mark = next.map(NeedsYouOrder.Mark.init)
            return next?.id
        }
        XCTAssertEqual(press(), "A")
        XCTAssertEqual(press(), "B")
        sessions[1].status = .thinking // B answered
        XCTAssertEqual(press(), "C")
        XCTAssertEqual(press(), "A")
    }

    func testOneWaitingSessionIsGoneToEachTime() {
        let sessions = [session("A", .waiting, waitedMinutes: 3), session("D", .done)]
        let first = NeedsYouOrder.next(after: nil, in: sessions)
        XCTAssertEqual(first?.id, "A")
        XCTAssertEqual(NeedsYouOrder.next(after: first.map(NeedsYouOrder.Mark.init), in: sessions)?.id, "A")
    }

    func testNothingWaitingGivesNothing() {
        XCTAssertNil(NeedsYouOrder.next(after: nil, in: [session("a", .thinking), session("b", .done)]))
    }

    func testCountsSessionsInEveryGroupWhateverTheSearch() {
        // (The order reads all sessions, not the list as shown: folded and filtered rows count.)
        let sessions = [session("w", .waiting, waitedMinutes: 2, account: "you@home.com"),
                        session("v", .waiting, waitedMinutes: 7, account: "you@work.com")]
        XCTAssertEqual(NeedsYouOrder.order(sessions).map(\.id), ["v", "w"])
    }
}
