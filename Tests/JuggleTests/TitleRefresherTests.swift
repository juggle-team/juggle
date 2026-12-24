import XCTest
@testable import Juggle

/// A session's name is looked at every few messages, and only a short line is taken as one. Made-up sessions only.
final class TitleRefresherTests: XCTestCase {
    func testItIsDueEveryFewMessagesAndThenCountsAgain() {
        let titles = TitleRefresher()
        for n in 1..<TitleRefresher.every { titles.heard("message \(n)", in: "a") }
        XCTAssertNil(titles.due("a"))
        titles.heard("<task-notification>done</task-notification>", in: "a") // not the user's
        XCTAssertNil(titles.due("a"))
        titles.heard("the last one", in: "a")
        XCTAssertEqual(titles.due("a")?.last, "the last one")
        XCTAssertNil(titles.due("a"))
    }

    func testOnlyTheLatestMessagesOfListedSessionsAreKept() {
        let titles = TitleRefresher()
        for n in 1...20 { titles.heard("\(n) " + String(repeating: "x", count: 1000), in: "a") }
        titles.keep(only: ["a"])
        let messages = titles.due("a") ?? []
        XCTAssertEqual(messages.count, TitleRefresher.kept)
        XCTAssertTrue(messages.allSatisfy { $0.count == TitleRefresher.messageLength })
        for _ in 1...TitleRefresher.every { titles.heard("more", in: "a") }
        titles.keep(only: [])
        XCTAssertNil(titles.due("a"))
    }

    func testOnlyAShortLineIsAName() {
        XCTAssertEqual(TitleRefresher.clean("\"Fix Safari login\"\n"), "Fix Safari login")
        XCTAssertEqual(TitleRefresher.clean("תיקון התחברות ב-Safari"), "תיקון התחברות ב-Safari")
        XCTAssertNil(TitleRefresher.clean(" \n"))
        XCTAssertNil(TitleRefresher.clean("Fix login\nbecause the user said so"))
        XCTAssertNil(TitleRefresher.clean(String(repeating: "long ", count: 30)))
    }

    func testAnotherAccountsSessionIsNotSent() {
        XCTAssertTrue(TitleRefresher.sameAccount("you@work.com (Acme)", "You@work.com · claude-work"))
        XCTAssertTrue(TitleRefresher.sameAccount("", ""))
        XCTAssertFalse(TitleRefresher.sameAccount("you@work.com", "you@home.com"))
        XCTAssertFalse(TitleRefresher.sameAccount("you@work.com", ""))
    }

    func testTheNewNameIsShownAndClaudesOwnIsKept() {
        var s = Session(id: "a", title: "Set up", cwd: "", appBundle: "", termProgram: "", status: .done,
                        since: Date(), lastUpdate: Date())
        s.focusTitle = "Fix `login`"
        XCTAssertEqual(s.shownTitle, "Fix login")
        XCTAssertEqual(s.title, "Set up")
        XCTAssertTrue(s.matches(["login"]) && s.matches(["set"]))
    }
}
