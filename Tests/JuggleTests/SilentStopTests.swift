import XCTest
@testable import Juggle

/// A row its hooks show as working, while Claude Code itself says the session went idle and no Stop or
/// Interrupt came: the turn ended without an answer, and the row says "Interrupted" with its "!".
/// Made-up sessions only.
final class SilentStopTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func working(at when: Date, hooked: Bool = true) -> Session {
        var s = Session(id: "s1", title: "Merge the approved PRs", cwd: "/tmp", appBundle: "", termProgram: "",
                        status: .thinking, since: when, lastUpdate: when)
        s.hooked = hooked
        return s
    }

    func testIdleAfterTheLastHookAndPastTheGraceIsASilentStop() {
        let s = working(at: t0)
        let idle = t0.addingTimeInterval(1)
        XCTAssertTrue(SessionStore.endedSilently(s, idleSince: idle, now: idle.addingTimeInterval(11)))
    }

    /// A normal Stop arrives within moments of Claude Code going idle: it is given time to.
    func testWithinTheGraceItIsNotCalledYet() {
        let s = working(at: t0)
        let idle = t0.addingTimeInterval(1)
        XCTAssertFalse(SessionStore.endedSilently(s, idleSince: idle, now: idle.addingTimeInterval(5)))
    }

    /// Idle from before the prompt that started this turn (the file not updated to busy yet) says nothing.
    func testIdleFromBeforeTheTurnSaysNothing() {
        let s = working(at: t0)
        XCTAssertFalse(SessionStore.endedSilently(s, idleSince: t0.addingTimeInterval(-30), now: t0.addingTimeInterval(60)))
    }

    func testOnlyWorkingHookedRowsAndOnlyWhenIdle() {
        let idle = t0.addingTimeInterval(1), now = t0.addingTimeInterval(60)
        XCTAssertFalse(SessionStore.endedSilently(working(at: t0), idleSince: nil, now: now)) // busy, or not running
        XCTAssertFalse(SessionStore.endedSilently(working(at: t0, hooked: false), idleSince: idle, now: now))
        var done = working(at: t0)
        done.status = .done
        XCTAssertFalse(SessionStore.endedSilently(done, idleSince: idle, now: now))
    }

    func testTheRowSaysInterruptedUntilItRunsAgain() {
        var s = working(at: t0)
        s.status = .done
        s.failed = true
        s.failNote = Session.interruptedLabel
        XCTAssertEqual(s.statusLabel, "Interrupted")
        // The next turn clears it, as it clears an error.
        s.failed = false
        s.status = .thinking
        XCTAssertNil(s.failNote)
        s.status = .done
        s.failed = true
        XCTAssertEqual(s.statusLabel, Session.failedLabel)
    }
}
