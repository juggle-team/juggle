import Metal
import SwiftUI
import XCTest
@testable import Juggle

/// What the "Set Up Juggle" window says, and when it opens by itself (spec §7.2–7.4). Made-up folders only.
final class SetupChecklistTests: XCTestCase {
    private let home = "/Users/you"
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func facts(_ folders: [(String, HookInstaller.FolderState)] = []) -> SetupFacts {
        var f = SetupFacts(home: home, now: now)
        f.hooks.folders = folders.map { (home + "/" + $0.0, $0.1) }
        return f
    }

    // MARK: - Claude Code hooks

    /// Hooks added before Codex came, or before Claude Code knew newer events: the row offers an Update.
    func testHooksRowOffersAnUpdateForCodexAndNewerEvents() {
        var f = facts([(".claude", .added)])
        f.hooks.codexMissing = true
        var row = SetupWording.hooksRow(f)
        XCTAssertEqual(row.state, .done, "the tick is Claude Code's alone")
        XCTAssertEqual(row.detail, "Added to ~/.claude")
        XCTAssertEqual(row.ask, "Codex's hook isn't added yet")
        XCTAssertEqual(row.button, "Update")

        f = facts([(".claude", .added), (".claude-work", .outdated)])
        row = SetupWording.hooksRow(f)
        XCTAssertEqual(row.state, .todo)
        XCTAssertEqual(row.detail, "Not up to date in ~/.claude-work")
        XCTAssertEqual(row.button, "Update")

        // Missing somewhere too: Install, naming where it is missing.
        f = facts([(".claude", .outdated), (".claude-work", .missing)])
        row = SetupWording.hooksRow(f)
        XCTAssertEqual(row.detail, "Not added in ~/.claude-work")
        XCTAssertEqual(row.button, "Install")
    }

    func testHooksRowWordsEachState() {
        var f = facts([(".claude", .missing), (".claude-work", .missing)])
        var row = SetupWording.hooksRow(f)
        XCTAssertEqual(row.state, .todo)
        XCTAssertEqual(row.detail, "Not added yet")
        XCTAssertEqual(row.button, "Install")

        f = facts([(".claude", .added), (".claude-work", .missing)])
        row = SetupWording.hooksRow(f)
        XCTAssertEqual(row.detail, "Not added in ~/.claude-work")
        XCTAssertEqual(row.button, "Install")

        f.hooks.installing = true
        row = SetupWording.hooksRow(f)
        XCTAssertEqual(row.state, .working)
        XCTAssertTrue(row.busy)
        XCTAssertEqual(row.button, "Install", "the spinner sits inside the button, at its width")
        XCTAssertEqual(row.detail, "Adding to ~/.claude and ~/.claude-work…")

        f = facts([(".claude", .added), (".claude-work", .added)])
        row = SetupWording.hooksRow(f)
        XCTAssertEqual(row.state, .done)
        XCTAssertNil(row.button)
        XCTAssertNil(row.ask)
        XCTAssertEqual(row.detail, "In ~/.claude and ~/.claude-work")

        f.hooks.codexAwaitingApproval = true
        row = SetupWording.hooksRow(f)
        XCTAssertEqual(row.state, .done, "Codex's one-time approval does not untick the row")
        XCTAssertEqual(row.detail, "Added to 2 folders")
        XCTAssertEqual(row.ask, "Codex: type `/hooks` once to approve it")

        f = facts([(".claude", .added), (".claude-work", .unreadable)])
        row = SetupWording.hooksRow(f)
        XCTAssertEqual(row.state, .todo)
        XCTAssertEqual(row.detail, "Added to ~/.claude, not ~/.claude-work")
        XCTAssertEqual(row.ask, "Its settings.json can't be read")
        XCTAssertEqual(row.button, "Try Again")

        f = facts([(".claude", .unreadable), (".claude-work", .unreadable)])
        row = SetupWording.hooksRow(f)
        XCTAssertEqual(row.detail, "Not added in ~/.claude and ~/.claude-work")
        XCTAssertEqual(row.ask, "Their settings.json files can't be read")

        f = facts()
        f.hooks.claudeCodeFound = false
        row = SetupWording.hooksRow(f)
        XCTAssertEqual(row.state, .notApplicable)
        XCTAssertEqual(row.detail, "Claude Code not found on this Mac")
        XCTAssertNil(row.button)
    }

    func testNamesFoldersShortly() {
        XCTAssertEqual(SetupWording.display("/Users/you/.claude", home: "/Users/you"), "~/.claude")
        XCTAssertEqual(SetupWording.display("/Users/you/.claude", home: "/Users/you/"), "~/.claude")
        XCTAssertEqual(SetupWording.display("/Users/youth/.claude", home: "/Users/you"), "/Users/youth/.claude")
        XCTAssertEqual(SetupWording.display("/Volumes/work/cfg", home: "/Users/you"), "/Volumes/work/cfg")
        XCTAssertEqual(SetupWording.list(["a"]), "a")
        XCTAssertEqual(SetupWording.list(["a", "b"]), "a and b")
        XCTAssertEqual(SetupWording.list(["a", "b", "c"]), "a and 2 more folders")
        let f = facts([(".claude", .added), (".claude-a", .added), (".claude-b", .added)])
        XCTAssertEqual(SetupWording.hooksRow(f).detail, "In ~/.claude and 2 more folders")
    }

    // MARK: - The Claude desktop app

    func testDesktopRowWordsEachState() {
        var f = facts()
        XCTAssertEqual(SetupWording.desktopRow(f).detail, "Switch on Juggle under Accessibility")
        XCTAssertEqual(SetupWording.desktopRow(f).button, "Open Settings")
        XCTAssertEqual(SetupWording.desktopRow(f).symbol, "accessibility")
        XCTAssertTrue(SetupWording.desktopRow(f).optional)

        f.desktop.waitingForSwitch = true
        XCTAssertEqual(SetupWording.desktopRow(f).state, .working)
        XCTAssertEqual(SetupWording.desktopRow(f).detail, "Waiting for the switch…")
        XCTAssertTrue(SetupWording.desktopRow(f).spinner)
        XCTAssertNil(SetupWording.desktopRow(f).button)

        f.desktop.trusted = true
        XCTAssertEqual(SetupWording.desktopRow(f).button, "Turn On")
        f.desktop.watching = true
        XCTAssertEqual(SetupWording.desktopRow(f).state, .done)
        XCTAssertEqual(SetupWording.desktopRow(f).title, "Claude")
        XCTAssertEqual(SetupWording.desktopRow(f).detail, "Watching Claude")

        f.desktop.appInstalled = false
        XCTAssertEqual(SetupWording.desktopRow(f).state, .notApplicable)
        XCTAssertEqual(SetupWording.desktopRow(f).detail, "Claude not installed")
    }

    // MARK: - claude.ai in Chrome

    func testChromeRowWordsEachState() {
        var f = facts()
        XCTAssertEqual(SetupWording.chromeRow(f).detail, "Add the Juggle extension to Chrome")
        XCTAssertEqual(SetupWording.chromeRow(f).button, "Set Up…")

        f.chrome.waitingSince = now.addingTimeInterval(-30)
        var row = SetupWording.chromeRow(f)
        XCTAssertEqual(row.state, .working)
        XCTAssertEqual(row.detail, "Waiting for Chrome…")
        XCTAssertTrue(row.spinner && row.showSteps)
        XCTAssertNil(row.button)

        f.chrome.waitingSince = now.addingTimeInterval(-91)
        XCTAssertEqual(SetupWording.chromeRow(f).button, "Set Up…", "after 90 s it is offered again")

        f.chrome.lastHeard = now.addingTimeInterval(-40)
        row = SetupWording.chromeRow(f)
        XCTAssertEqual(row.state, .done)
        XCTAssertEqual(row.detail, "Connected")

        f.chrome.lastHeard = now.addingTimeInterval(-3600)
        XCTAssertEqual(SetupWording.chromeRow(f).detail, "Not connected")

        f.chrome.installed = false
        XCTAssertEqual(SetupWording.chromeRow(f).state, .notApplicable)
        XCTAssertEqual(SetupWording.chromeRow(f).detail, "Chrome not installed")
    }

    // MARK: - The window

    func testProgressCountsOnlyRowsThatApply() {
        var f = facts([(".claude", .missing)])
        XCTAssertEqual(SetupWording.progress(SetupWording.rows(f)).text, "0 of 3 ready")
        XCTAssertEqual(SetupWording.subtitle(SetupWording.rows(f)), SetupWording.intro)

        f = facts([(".claude", .added)])
        XCTAssertEqual(SetupWording.progress(SetupWording.rows(f)).text, "1 of 3 ready")

        f.desktop.trusted = true
        f.desktop.watching = true
        f.chrome.installed = false
        let rows = SetupWording.rows(f)
        XCTAssertEqual(SetupWording.progress(rows).text, "2 of 2 ready")
        XCTAssertTrue(SetupWording.progress(rows).ready)
        XCTAssertEqual(SetupWording.subtitle(rows), "All set. Juggle is watching.")
    }

    func testOpensByItselfOnlyOnceAndNeverInAThrowawayHome() {
        let todo = facts([(".claude", .missing)])
        XCTAssertTrue(SetupWording.opensAtLaunch(seen: false, isolated: false, facts: todo))
        XCTAssertFalse(SetupWording.opensAtLaunch(seen: true, isolated: false, facts: todo))
        XCTAssertFalse(SetupWording.opensAtLaunch(seen: false, isolated: true, facts: todo))

        // Everything set up: it never opens by itself, even though the extension has not spoken yet this launch.
        var ready = facts([(".claude", .added)])
        ready.desktop.trusted = true
        ready.desktop.watching = true
        ready.chrome.lastHeard = now.addingTimeInterval(-86_400 * 3)
        XCTAssertFalse(SetupWording.opensAtLaunch(seen: false, isolated: false, facts: ready))
        ready.chrome.lastHeard = nil
        XCTAssertTrue(SetupWording.opensAtLaunch(seen: false, isolated: false, facts: ready))
    }

    /// The window takes its content's size: 480 wide, as tall as the rows need (a row with a second line is
    /// 16 taller).
    func testWindowFitsItsContent() throws {
        // (CI's Intel Macs have no graphics device, and SwiftUI may need one to lay out.)
        try XCTSkipUnless(MTLCreateSystemDefaultDevice() != nil, "no graphics device here")
        let plain = SetupWording.rows(facts([(".claude", .missing)]))
        var codex = facts([(".claude", .added)])
        codex.hooks.codexAwaitingApproval = true
        let size = NSHostingController(rootView: SetupView(rows: plain).ignoresSafeArea()).view.fittingSize
        let taller = NSHostingController(rootView: SetupView(rows: SetupWording.rows(codex)).ignoresSafeArea()).view.fittingSize
        XCTAssertEqual(size.width, 480)
        XCTAssertGreaterThan(size.height, 380)
        XCTAssertEqual(taller.height - size.height, 16, accuracy: 0.5)
    }

    // MARK: - Updates

    func testUpdatesOnlyWithAFeedAndAKeyAndARealHome() {
        let both: [String: Any] = ["SUFeedURL": "https://example.com/appcast.xml", "SUPublicEDKey": "abc="]
        XCTAssertTrue(Updates.available(info: both, environment: [:]))
        XCTAssertFalse(Updates.available(info: both, environment: ["JUGGLE_HOME": "/tmp/x"]))
        XCTAssertFalse(Updates.available(info: ["SUFeedURL": "https://example.com/appcast.xml"], environment: [:]))
        XCTAssertFalse(Updates.available(info: ["SUFeedURL": "", "SUPublicEDKey": " "], environment: [:]))
        XCTAssertFalse(Updates.available(info: nil, environment: [:]))
        // A build from source has neither key: no updater, no connection.
        XCTAssertFalse(Updates.available(info: Bundle.main.infoDictionary, environment: [:]))
    }
}
