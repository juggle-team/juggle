import Foundation

/// The "Set Up Juggle" window's three rows and what they say (spec §7.2–7.3), worked out from plain facts so
/// the wording and the rules can be tested without a Mac's real state. `SetupChecklist` gathers the facts;
/// `SetupView` draws the result.
enum SetupStep: String, CaseIterable {
    case hooks, desktop, chrome
}

/// One row, as the window shows it.
struct SetupRow: Equatable, Identifiable {
    enum State: Equatable { case todo, working, done, notApplicable }

    let step: SetupStep
    var id: String { step.rawValue }
    var state: State
    var symbol: String
    var title: String
    var optional = false
    var detail: String
    /// A second line that asks something of you (violet). Text between backticks is set in monospace.
    var ask: String?
    /// The row's action, if it has one now.
    var button: String?
    /// The button's work is under way: a spinner inside it, at the same width.
    var busy = false
    /// Waiting on something outside Juggle: a spinner where the button would be.
    var spinner = false
    /// The "Show Steps" link beside the spinner (Chrome).
    var showSteps = false
}

/// What the rows are worked out from.
struct SetupFacts {
    struct Hooks {
        /// Claude Code is on this Mac: a config folder, or the `claude` command.
        var claudeCodeFound = true
        /// Each config folder (as `HookInstaller.configFolders` lists them) and how it stands.
        var folders: [(folder: String, state: HookInstaller.FolderState)] = []
        var installing = false
        /// The Codex hook is written but Codex has not been told to trust it yet.
        var codexAwaitingApproval = false
        /// Codex is installed and Juggle's hook isn't in its hooks file.
        var codexMissing = false
    }

    struct Desktop {
        var appInstalled = true
        /// Juggle's Accessibility switch is on.
        var trusted = false
        /// "Watch Claude Chats" is on.
        var watching = false
        /// Open Settings was clicked and the switch is not on yet.
        var waitingForSwitch = false
    }

    struct Chrome {
        var installed = true
        /// When the extension last said anything, if ever (kept across launches).
        var lastHeard: Date?
        /// When Set Up… was clicked, if it was.
        var waitingSince: Date?
    }

    var home: String
    var now = Date()
    var hooks = Hooks()
    var desktop = Desktop()
    var chrome = Chrome()
}

enum SetupWording {
    static let title = "Set Up Juggle"
    static let intro = "Three things let Juggle see every session.\nEach one ticks itself when it's done."
    static let allSet = "All set. Juggle is watching."
    static let reopenNote = "Open this again from the menu bar: Set Up Juggle…"
    static let installedNote = "Sessions already open pick them up from their next prompt."
    static let codexAsk = "Codex: type `/hooks` once to approve it"
    static let codexMissingAsk = "Codex's hook isn't added yet"

    /// The extension says something at least every 30 seconds while Chrome runs: heard within this long, it is
    /// connected.
    static let connectedWithin: TimeInterval = 120
    /// How long "Waiting for Chrome…" lasts after Set Up… before the row offers it again.
    static let chromeWait: TimeInterval = 90

    static func rows(_ facts: SetupFacts) -> [SetupRow] {
        [hooksRow(facts), desktopRow(facts), chromeRow(facts)]
    }

    // MARK: - Claude Code hooks

    static func hooksRow(_ facts: SetupFacts) -> SetupRow {
        let hooks = facts.hooks
        var row = SetupRow(step: .hooks, state: .todo, symbol: "terminal", title: "Claude Code hooks", detail: "Not added yet",
                           button: "Install")
        guard hooks.claudeCodeFound else {
            row.state = .notApplicable
            row.detail = "Claude Code not found on this Mac"
            row.button = nil
            return row
        }
        let all = hooks.folders.map { display($0.folder, home: facts.home) }
        let added = hooks.folders.filter { $0.state == .added }.map { display($0.folder, home: facts.home) }
        let unreadable = hooks.folders.filter { $0.state == .unreadable }.map { display($0.folder, home: facts.home) }
        let missing = hooks.folders.filter { $0.state == .missing }.map { display($0.folder, home: facts.home) }
        let outdated = hooks.folders.filter { $0.state == .outdated }.map { display($0.folder, home: facts.home) }

        if hooks.installing {
            row.state = .working
            row.busy = true
            row.detail = "Adding to \(list(all.isEmpty ? ["~/.claude"] : all))…"
            return row
        }
        if !all.isEmpty && added.count == all.count {
            row.state = .done
            row.button = nil
            if hooks.codexMissing {
                // The tick is Claude Code's alone (spec §4.3): Codex came after the hooks were added, or an older
                // Juggle added them, and the row offers to add its hook too.
                row.detail = added.count == 1 ? "Added to \(added[0])" : "Added to \(added.count) folders"
                row.ask = codexMissingAsk
                row.button = "Update"
            } else if hooks.codexAwaitingApproval {
                row.detail = added.count == 1 ? "Added to \(added[0])" : "Added to \(added.count) folders"
                row.ask = codexAsk
            } else {
                row.detail = "In \(list(added))"
            }
            return row
        }
        if !unreadable.isEmpty {
            row.detail = added.isEmpty ? "Not added in \(list(unreadable))" : "Added to \(list(added)), not \(list(unreadable))"
            row.ask = unreadable.count == 1 ? "Its settings.json can't be read" : "Their settings.json files can't be read"
            row.button = "Try Again"
            return row
        }
        if missing.isEmpty && !outdated.isEmpty {
            // Claude Code knows events the hook isn't added for yet (it was updated since).
            row.detail = "Not up to date in \(list(outdated))"
            row.button = "Update"
            return row
        }
        if !added.isEmpty || !outdated.isEmpty {
            row.detail = "Not added in \(list(missing))"
        }
        return row
    }

    // MARK: - The Claude desktop app

    static func desktopRow(_ facts: SetupFacts) -> SetupRow {
        let d = facts.desktop
        var row = SetupRow(step: .desktop, state: .todo, symbol: "accessibility", title: "Claude", optional: true,
                           detail: "Switch on Juggle under Accessibility", button: "Open Settings")
        if !d.appInstalled {
            row.state = .notApplicable
            row.detail = "Claude not installed"
            row.button = nil
        } else if d.trusted && d.watching {
            row.state = .done
            row.detail = "Watching Claude"
            row.button = nil
        } else if d.trusted {
            // The switch is on, but watching the app is off (the menu's "Watch Claude Chats").
            row.detail = "Not watching Claude yet"
            row.button = "Turn On"
        } else if d.waitingForSwitch {
            row.state = .working
            row.detail = "Waiting for the switch…"
            row.button = nil
            row.spinner = true
        }
        return row
    }

    // MARK: - claude.ai in Chrome

    static func chromeRow(_ facts: SetupFacts) -> SetupRow {
        let c = facts.chrome
        var row = SetupRow(step: .chrome, state: .todo, symbol: "globe", title: "claude.ai in Chrome", optional: true,
                           detail: "Add the Juggle extension to Chrome", button: "Set Up…")
        if !c.installed {
            row.state = .notApplicable
            row.detail = "Chrome not installed"
            row.button = nil
        } else if let heard = c.lastHeard, facts.now.timeIntervalSince(heard) < connectedWithin {
            row.state = .done
            row.detail = "Connected"
            row.button = nil
        } else if let since = c.waitingSince, facts.now.timeIntervalSince(since) < chromeWait {
            row.state = .working
            row.detail = "Waiting for Chrome…"
            row.button = nil
            row.spinner = true
            row.showSteps = true
        } else if c.lastHeard != nil {
            row.detail = "Not connected"
        }
        return row
    }

    // MARK: - The window around the rows

    /// "1 of 3 ready", counting only the rows that apply; and whether all of those are done.
    static func progress(_ rows: [SetupRow]) -> (text: String, ready: Bool) {
        let applicable = rows.filter { $0.state != .notApplicable }
        let done = applicable.filter { $0.state == .done }.count
        return ("\(done) of \(applicable.count) ready", done == applicable.count)
    }

    static func subtitle(_ rows: [SetupRow]) -> String { progress(rows).ready ? allSet : intro }

    /// Whether the window opens by itself at launch (spec §7.4): once, never in a throwaway home (`JUGGLE_HOME`:
    /// the end-to-end tests and CI), and only while something that applies is not set up. At launch the
    /// extension may not have spoken yet, so having been heard from at any time counts for Chrome.
    static func opensAtLaunch(seen: Bool, isolated: Bool, facts: SetupFacts) -> Bool {
        guard !seen, !isolated else { return false }
        var launch = facts
        if launch.chrome.lastHeard != nil { launch.chrome.lastHeard = launch.now }
        return !progress(rows(launch)).ready
    }

    // MARK: - Folder names

    /// A folder as people know it: "~/.claude" for one in the home folder.
    static func display(_ folder: String, home: String) -> String {
        let base = home.hasSuffix("/") ? String(home.dropLast()) : home
        if folder == base { return "~" }
        if folder.hasPrefix(base + "/") { return "~" + folder.dropFirst(base.count) }
        return folder
    }

    /// "a", "a and b", "a and 2 more folders".
    static func list(_ names: [String]) -> String {
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        case 2: return "\(names[0]) and \(names[1])"
        default: return "\(names[0]) and \(names.count - 1) more folders"
        }
    }
}
