import XCTest
@testable import Juggle

/// A session's name is looked at every few messages, and only a short line is taken as one. Made-up sessions only.
final class TitleRefresherTests: XCTestCase {
    private func session(namedAt: String? = nil) -> Session {
        var s = Session(id: "a", title: "Works?", cwd: "", appBundle: "", termProgram: "", status: .thinking,
                        since: Date(), lastUpdate: Date())
        s.namedAt = namedAt
        return s
    }

    private func talk(_ count: Int, reply: String = "Looking at the login page.") -> Talk {
        var talk = Talk()
        for n in 0..<count { talk.add(id: "m\(n)", at: "2026-01-01T00:00:0\(n)Z", "message \(n)") }
        talk.reply = reply
        return talk
    }

    func testANewSessionIsNamedOnceClaudeAnsweredEvenMidTurn() {
        XCTAssertFalse(TitleRefresher().isDue(session(), talk(1, reply: "")))
        XCTAssertTrue(TitleRefresher().isDue(session(), talk(1)))
    }

    func testThenEveryFewMessages() {
        XCTAssertFalse(TitleRefresher().isDue(session(namedAt: "m0"), talk(TitleRefresher.every)))
        XCTAssertTrue(TitleRefresher().isDue(session(namedAt: "m0"), talk(TitleRefresher.every + 1)))
    }

    func testANameTheUserGaveIsLeftAlone() {
        var s = session()
        s.renamed = true
        XCTAssertFalse(TitleRefresher().isDue(s, talk(5)))
    }

    func testMessagesAreKeptOnceInOrderOfTime() {
        var talk = Talk()
        for n in [3, 1, 2, 3, 0, 5, 4, 7, 6] { talk.add(id: "\(n)", at: "\(n)", String(repeating: "x", count: 1000)) }
        XCTAssertEqual(talk.messages.map(\.id), ["2", "3", "4", "5", "6", "7"])
        XCTAssertTrue(talk.messages.allSatisfy { $0.text.count == Talk.messageLength })
    }

    func testTheTalkIsReadFromTheTranscript() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        try """
            {"type":"user","uuid":"1","timestamp":"1","message":{"content":[{"type":"image"},{"type":"text","text":"Works?"}]}}
            {"type":"user","uuid":"2","timestamp":"2","isMeta":true,"message":{"content":"not typed"}}
            {"type":"assistant","message":{"content":[{"type":"text","text":"Checking the login."}]}}
            {"type":"assistant","isSidechain":true,"message":{"content":[{"type":"text","text":"A subagent."}]}}
            {"type":"user","uuid":"3","timestamp":"3","message":{"content":[{"type":"tool_result","content":"output"}]}}
            {"type":"user","uuid":"4","timestamp":"4","message":{"content":"<task-notification>done</task-notification>"}}
            """.write(to: url, atomically: true, encoding: .utf8)
        let info = TranscriptInfo.read(url)
        XCTAssertEqual(info.title, "Works?")
        XCTAssertEqual(info.talk.messages.map(\.text), ["Works?"])
        XCTAssertEqual(info.talk.reply, "Checking the login.")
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
