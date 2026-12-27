import Foundation

enum SessionStatus: String, Codable {
    case thinking, waiting, done

    var label: String {
        switch self {
        case .thinking: return "Working"
        case .waiting: return "Needs you"
        case .done: return "Done"
        }
    }

    /// Sort order: what needs you first, then what's running, then finished.
    var rank: Int {
        switch self {
        case .waiting: return 0
        case .thinking: return 1
        case .done: return 2
        }
    }
}

/// Where a session lives. The list is grouped by this plus the account.
enum SessionKind: Int {
    case code, desktop, web

    var label: String {
        switch self {
        case .code: return "CLI"
        case .desktop: return "Desktop app"
        case .web: return "Web"
        }
    }
}

/// How good the title we hold is. A better source replaces a worse one, never the other way round.
enum TitleSource: Int, Codable {
    case placeholder, prompt, claude
}

struct Session: Identifiable, Equatable, Codable {
    let id: String
    var title: String
    var titleSource: TitleSource = .placeholder
    /// What it is about now, as Juggle last named it (see `TitleRefresher`). Shown in place of `title`, which stays
    /// what Claude's own windows and tabs say, since rows are matched to them by it.
    var focusTitle: String?
    /// The user's latest message when its name was last looked at.
    var namedAt: String?
    /// The user named it (/rename): Juggle leaves the name alone. (Optional, for lists saved before this existed.)
    var renamed: Bool?
    var cwd: String
    var appBundle: String
    var termProgram: String
    /// How Claude Code was started, e.g. "claude-vscode" for the Cursor/VS Code chat panel, "cli" for a terminal.
    var entrypoint: String = ""
    /// For chats: the address that opens it again (https://claude.ai/chat/… or claude://…).
    var url: String = ""
    /// "Chrome" or "Claude app" for sessions that don't come from Claude Code hooks.
    var sourceOverride: String = ""
    var status: SessionStatus
    var since: Date
    var lastUpdate: Date
    /// The account the session belongs to (an email address when known).
    var account: String = ""
    /// Claude Code config folder that holds the session's transcript (there can be one per account).
    var configDir: String = ""
    /// Data folder of the Claude desktop app copy the session belongs to (one per account).
    var dataDir: String = ""
    /// The id under which the desktop watcher saw this session in a window, when it differs from `id`.
    var desktopKey: String = ""
    /// It finished or asked for the user, and the user hasn't gone to it since.
    var unseen: Bool = false
    /// Marked as changed-and-not-looked-at. A session that needs you already says so more loudly.
    var marked: Bool { unseen && status != .waiting }
    /// Claude Code hooks report this session's status (so nothing else should guess it).
    var hooked: Bool = false
    /// Set when the user pinned the session. (Optional, so lists saved before pinning existed still load.)
    var pinnedFlag: Bool?

    /// Set when its last turn ended on an error. (Optional, for lists saved before this existed.)
    var failedFlag: Bool?
    /// What went wrong, when it is not an error Claude Code reported ("Interrupted"). Cleared with `failed`.
    var failNote: String?
    /// What it asks you or is doing right now ("Allow Bash: npm test?", "Editing RateLimiter.swift"), when
    /// its hooks said so. In memory only: never saved, searched or logged (see `LiveText`).
    @MemoryOnly var live: LiveText?

    /// The live text that fits the state it is in: an ask only while it needs you, an activity only while it
    /// works. Anything else shows the plain status word.
    var liveLine: LiveText? {
        guard let live else { return nil }
        switch status {
        case .waiting: return live.isAsk ? live : nil
        case .thinking: return live.isAsk ? nil : live
        case .done: return nil
        }
    }

    /// The session stopped on an error (and has not run since): finished, but not well.
    var failed: Bool {
        get { failedFlag ?? false }
        set {
            failedFlag = newValue ? true : nil
            if !newValue { failNote = nil }
        }
    }

    /// The word for a session that ended badly: why, when known, else "Hit an error".
    var failedWord: String { failNote ?? Session.failedLabel }

    /// Pinned sessions are listed first, above any group. A pinned session that closes leaves like any other;
    /// its pin waits (up to 30 days) and comes back with it when it opens again.
    var pinned: Bool {
        get { pinnedFlag ?? false }
        set { pinnedFlag = newValue ? true : nil }
    }

    /// Pinned sessions come first, with no header of their own: this only names them as one run of rows.
    static let pinnedSection = "\u{1}pinned"
    /// The whole list as one run of rows, when it is not shown in groups.
    static let flatSection = "\u{1}all"

    var project: String { (cwd as NSString).lastPathComponent }

    static let failedLabel = "Hit an error"
    /// Claude Code went idle while its hooks never said the turn ended: it stopped without an answer.
    static let interruptedLabel = "Interrupted"

    /// Its state in words ("Thinking", "Needs you", "Done"; "Stopped on an error").
    var statusLabel: String { failed && status == .done ? failedWord : status.label }

    /// The title as it is shown: without the backticks Claude puts round names in it.
    var shownTitle: String { (focusTitle ?? title).replacingOccurrences(of: "`", with: "") }

    var kind: SessionKind {
        if sourceOverride == "Chrome" { return .web }
        if sourceOverride == "Claude app" || entrypoint.lowercased().contains("desktop")
            || appBundle.lowercased().contains("anthropic") { return .desktop }
        return .code
    }

    /// A chat of the ChatGPT app, or a Codex session.
    var isOpenAI: Bool { id.hasPrefix(ChatGPTWatcher.idPrefix) }
    /// Apps other than Claude that are listed too.
    static let otherApps: Set<String> = ["ChatGPT", "Codex"]

    /// Where it runs, as the list names it: "CLI" for a terminal, else the name of the app it runs in.
    var groupName: String {
        guard kind == .code else { return kind.label }
        if Self.otherApps.contains(sourceOverride) { return sourceOverride }
        return isEditor ? sourceLabel : kind.label
    }

    /// Section the session is listed under, e.g. "Web · you@example.com".
    var groupLabel: String { account.isEmpty ? groupName : "\(groupName) · \(account)" }

    /// The group in few words, for a row shown outside it (pinned, or in a pop-up): where it runs and the
    /// last part of the account, which is what tells it from the others ("CLI · claude-work").
    var originLabel: String {
        let last = account.components(separatedBy: " · ").last ?? ""
        return last.isEmpty ? groupName : "\(groupName) · \(last)"
    }

    /// Where the session runs, from the app that launched the hook.
    var sourceLabel: String {
        if !sourceOverride.isEmpty { return sourceOverride }
        let b = appBundle.lowercased()
        if b.contains("todesktop") || b.contains("cursor") { return "Cursor" }
        if b.contains("vscode") { return "VS Code" }
        if b.contains("iterm") { return "iTerm" }
        if b.contains("warp") { return "Warp" }
        if b.contains("ghostty") { return "Ghostty" }
        if b.contains("com.apple.terminal") { return "Terminal" }
        if b.contains("anthropic") { return "Claude app" }
        if termProgram == "vscode" || entrypoint.lowercased().contains("vscode") { return "Cursor" }
        return "Claude Code"
    }

    var isEditor: Bool { ["Cursor", "VS Code"].contains(sourceLabel) }

    /// A session in the editor's Claude chat panel (not the CLI in its terminal): it has a tab we can open by id.
    var isEditorTab: Bool {
        guard isEditor else { return false }
        if entrypoint.lowercased().contains("vscode") { return true }
        return entrypoint.isEmpty && termProgram.isEmpty
    }

    /// Whether its tab can be in a window of this app. (Until its first hook event, the editor isn't known.)
    func runs(inEditor bundle: String) -> Bool {
        appBundle.isEmpty ? ["com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92"].contains(bundle) : appBundle == bundle
    }

    /// URL scheme the editor registers: cursor:// or vscode://
    var editorScheme: String { sourceLabel == "VS Code" ? "vscode" : "cursor" }

    func elapsed(at now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(since)))
        let text: String
        // (A session that has just finished says so: a bare "now" would read as still going.)
        switch s {
        case ..<60: return status == .done ? "just now" : "now"
        case ..<3600: text = "\(s / 60)m"
        case ..<(48 * 3600): text = "\(s / 3600)h"
        default: text = "\(s / 86400)d"
        }
        return status == .done ? text + " ago" : text
    }

    func matches(_ words: [String]) -> Bool {
        let haystack = [title, focusTitle ?? "", project, account, kind.label, sourceLabel, status.label]
            .joined(separator: " ")
        return words.allSatisfy {
            haystack.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }
}

struct SessionGroup: Identifiable {
    /// A group has a header with its name; the pinned rows and the one list have none.
    var headed: Bool { label != Session.pinnedSection && label != Session.flatSection }
    let label: String
    let sessions: [Session]
    var id: String { label }

    var waiting: Int { sessions.filter { $0.status == .waiting }.count }
    var thinking: Int { sessions.filter { $0.status == .thinking }.count }
    var unseen: Int { sessions.filter(\.marked).count }
}
