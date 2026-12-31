import AppKit
import Foundation

final class SessionStore: ObservableObject {
    /// How long a chat whose tab closed is remembered (see `closedChats`). How long open sessions of the apps
    /// are listed is the user's choice: `reach`.
    static let window: TimeInterval = 24 * 3600
    /// The desktop app's link that opens one of its own Code sessions: …?session=local_<id>.
    static let desktopSessionLink = "claude://code/continue?session="
    /// Terminal apps that run a script handed to them, so a closed session can be continued there.
    static let scriptTerminals: Set<String> = ["com.googlecode.iterm2", "com.apple.Terminal"]

    /// Set only by the store itself: its extensions in SessionStore+*.swift write it too, so the setter
    /// can no longer be private to this file.
    @Published var sessions: [Session] = [] {
        didSet {
            // The list as "In Use" admits it, assigned below: this didSet runs again for it, and has nothing to do.
            if admitting { return }
            if onlyWorking, let admitted = Self.admitted(sessions, before: oldValue, restorable: restorable) {
                admitting = true
                sessions = admitted
                admitting = false
            }
            if !restorable.isEmpty {
                // A kept row that left again (its tab closed) is not kept any more.
                let now = Set(sessions.map(\.id))
                restorable.subtract(oldValue.map(\.id).filter { !now.contains($0) })
            }
            onChange?()
            // (A live line alone is never saved: see `setLive`.)
            if !liveOnly { scheduleSave() }
        }
    }
    /// How far back the list reaches ("Show Sessions"): open sessions active in the last 24 hours (the default),
    /// 3 days or 7 days, or only sessions in use. A change applies at once; choosing "In Use" leaves the rows
    /// already listed (of the last 24 hours).
    @Published var reach: SessionReach = Config.isolated ? Config.reachWhenIsolated
        : SessionReach.saved(UserDefaults.standard.string(forKey: "sessionReach")) {
        didSet {
            guard reach != oldValue else { return }
            if !Config.isolated { UserDefaults.standard.set(reach.rawValue, forKey: "sessionReach") }
            reachChanged(from: oldValue)
        }
    }
    /// "In Use": a session joins the list only once it works or needs you, not when a chat or tab is merely opened.
    var onlyWorking: Bool { reach == .inUse }
    /// `sessions` is being set to the list "In Use" admits (see its didSet).
    private var admitting = false
    /// Rows that were listed when Juggle last quit: they come back as they were when their tab or window
    /// says so again, working or not, for a short while after launch (see `load`).
    var restorable = Set<String>()

    /// With `onlyWorking`, the list with the rows taken out that are new and quiet: a session that was only
    /// opened. A row already listed stays as it is (finished, it stays until it is removed or closed), and
    /// so do pinned rows, rows kept from the last launch, and a desktop window's row taking its session's
    /// id. Nil when nothing is taken out.
    static func admitted(_ list: [Session], before: [Session], restorable: Set<String>) -> [Session]? {
        let listed = Set(before.map(\.id))
        func keeps(_ s: Session) -> Bool {
            listed.contains(s.id) || s.status != .done || s.pinned || restorable.contains(s.id)
                || (!s.desktopKey.isEmpty && (listed.contains(s.desktopKey) || restorable.contains(s.desktopKey)))
        }
        guard !list.allSatisfy(keeps) else { return nil }
        return list.filter(keeps)
    }

    /// The change under way touches only live lines (see `SessionStore+Live.swift`).
    var liveOnly = false
    /// What sessions ask and do right now, as their hooks and Codex's say (see `LiveBook`).
    let liveBook = LiveBook()
    /// Renames sessions as their work moves on (see `refreshTitles`).
    let titles = TitleRefresher()
    /// What's typed in the search box.
    @Published var query = "" {
        didSet { onChange?() }
    }
    /// Groups the user folded away (by their label). A folded group shows only its header.
    @Published var folded: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "foldedGroups") ?? []) {
        didSet {
            UserDefaults.standard.set(Array(folded).sorted(), forKey: "foldedGroups")
            onChange?()
        }
    }

    /// The projects whose threads the list shows. None until you open one, and none again when Juggle restarts.
    @Published var openProjects: Set<String> = [] {
        didSet { onChange?() }
    }

    /// Whether the list is split into groups, one per place and account. Off unless asked for: one list.
    @Published var grouped = UserDefaults.standard.bool(forKey: "groupSessions") {
        didSet {
            guard grouped != oldValue else { return }
            UserDefaults.standard.set(grouped, forKey: "groupSessions")
            sessions = sorted(sessions) // (which also lays the list out again)
        }
    }

    /// The run of rows the list shows a session in: its group, the pinned rows above the groups, or,
    /// with no groups, the one list.
    func section(of s: Session) -> String {
        guard grouped else { return Session.flatSection }
        return s.pinned ? Session.pinnedSection : s.groupLabel
    }

    func toggleFold(_ label: String) {
        if folded.contains(label) { folded.remove(label) } else { folded.insert(label) }
    }

    /// Searching looks inside folded groups too. Only a group can be folded: what was folded is
    /// remembered, and comes back with the groups.
    func isFolded(_ label: String) -> Bool {
        grouped && query.isEmpty && label != Session.pinnedSection && folded.contains(label)
    }

    /// How many rows stand under no group header: the pinned ones, or, with no groups, all of them.
    var looseCount: Int { allGroups.filter { !$0.headed }.reduce(0) { $0 + $1.sessions.count } }

    var onChange: (() -> Void)?
    /// Sessions a browser tab or the desktop app's window has reported on since Juggle started. Those two
    /// repeat where a session stands; a hook event says something happened. So their first report is only
    /// catching up (the session may have finished hours ago) and is not announced; a later change is.
    var heardFrom: Set<String> = []
    /// When the Chrome extension last listed each Claude Code session on the web. Their state comes from
    /// that list, not from the session's own activity, so a session can be quiet for hours and still be current.
    var webCodeHeard: [String: Date] = [:]
    /// The Chrome extension's version, as it last said (written to the system log when it changes).
    var extensionVersion = ""
    /// When the Chrome extension last said anything, kept across launches (see `noteExtension`).
    var extensionHeard = SessionStore.savedExtensionHeard
    /// Called when a session stops working: it finished, hit an error, or needs the user.
    var onNotice: ((Session, String) -> Void)?

    /// Rows the user removed, and when: they stay out until the session has newer activity.
    var dismissed: [String: Date] = [:]
    /// Sessions that just closed, until when they are not read back in (see `close`). Not a removal by
    /// the user: a closed chat opened again is listed again.
    private var closing: [String: Date] = [:]
    /// The data folders of the desktop app's running copies, until a copy starts or quits.
    private var copyFolders: Set<String>?
    /// Sessions that were working when Juggle last quit. The first look at the disk says if they still are.
    var wereThinking = Set<String>()
    /// Juggle lists only what is open. What Chrome's claude.ai tabs show ("web-<id>"), as the extension last
    /// said, and when; and what the desktop app's windows show (their keys, "desktop-<id>").
    var webOpen = Set<String>()
    /// What each copy of the Chrome extension last said its tabs show (one copy per Chrome profile), when
    /// that was heard, and when the copy read its tabs.
    private var webOpenBy: [String: (open: Set<String>, heard: Date, takenAt: Double)] = [:]
    /// Chat rows whose tab closed lately, as they were: a tab showing the chat again brings it back as it was.
    private var closedChats: [String: Session] = [:]
    var desktopShown = Set<String>()
    /// Sessions archived where they live, by `pinKey` (see `SessionStore+Archived.swift`): those the desktop app's
    /// records on disk say are, as of the last look, and the cloud ones a window of it said are, and when.
    var archivedOnDisk = Set<String>()
    var archivedInWindow: [String: Date] = [:]
    /// The Code sessions each running copy of the desktop app lists, by data folder (see `desktopLists`).
    private var desktopCodeLists: [String: [String]] = [:]
    /// Sessions pinned when Juggle last quit and not open again yet: one that opens comes back pinned.
    /// Pins of closed sessions, by `pinKey`, with when each closed: a pin waits for its session to open
    /// again, for up to `pinsWait`.
    var savedPins: [String: Date] = [:]
    static let pinsWait: TimeInterval = 30 * 24 * 3600

    /// One session can be listed under more than one id (a cloud session in a Chrome tab, or in the
    /// desktop app): its pin belongs to the session, not to the row.
    static func pinKey(_ id: String) -> String {
        for prefix in ["web-", "desktop-code-"] where id.hasPrefix(prefix) { return String(id.dropFirst(prefix.count)) }
        return id
    }

    /// Whether a session opening again was pinned when it closed (and its pin no longer waits).
    func takePin(_ id: String) -> Bool { savedPins.removeValue(forKey: Self.pinKey(id)) != nil }
    /// The extension's last list of Code sessions on the web (taken again when a tab opens one of them).
    var lastWebCode: HookPayload?
    private var scannedOnce = false
    private var housekeeping: Timer?
    private var exitWatch: Timer?
    /// Claude Code sessions whose process was running at the last look (see `watchExits`).
    var running = Set<String>()
    /// The system tells the moment each running Claude Code process exits (by pid).
    private var exitSources: [pid_t: DispatchSourceProcess] = [:]
    var saveWork: DispatchWorkItem?
    let history = HistoryScanner()
    /// The folders where Claude keeps a file per running session (CLI) and its record of each session (the
    /// desktop app): a change there is read within a moment.
    private let folderWatch = FolderWatch()
    var accounts = AccountBook()
    var desktopWatcher: DesktopWatcher?
    private var chatGPTWatcher: ChatGPTWatcher?
    private var editorWatcher: EditorWatcher?

    /// A data folder two running copies of the desktop app share (so they share one login), until the user
    /// has acknowledged it. The list shows a card for it.
    @Published private(set) var sharedFolder: String? {
        didSet { onChange?() }
    }

    /// Two copies on one folder: said once per folder.
    func acknowledgeSharedFolder() {
        guard let folder = sharedFolder else { return }
        var seen = UserDefaults.standard.stringArray(forKey: "sharedFolderHintsSeen") ?? []
        seen.append(folder)
        UserDefaults.standard.set(seen, forKey: "sharedFolderHintsSeen")
        checkSharedFolders()
    }

    private func checkSharedFolders() {
        let seen = Set(UserDefaults.standard.stringArray(forKey: "sharedFolderHintsSeen") ?? [])
        let shared = Profiles.sharedFolders(DesktopWatcher.runningCopyFolders()).first { !seen.contains($0) }
        if shared != sharedFolder { sharedFolder = shared }
    }

    /// True while desktop watching is on but Accessibility isn't allowed yet (the panel shows an "Allow" row).
    @Published private(set) var desktopNeedsPermission = false {
        didSet { onChange?() }
    }

    /// Experimental: follow regular chats in the Claude desktop app (needs Accessibility permission).
    @Published var watchDesktop: Bool = UserDefaults.standard.bool(forKey: "watchDesktop") {
        didSet {
            UserDefaults.standard.set(watchDesktop, forKey: "watchDesktop")
            desktopWatcher?.setEnabled(watchDesktop)
            editorWatcher?.setEnabled(watchDesktop)
        }
    }

    init() {
        load()
        housekeeping = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.tidy()
        }
        // (A safety net: a process's exit and a new session file are seen the moment they happen.)
        exitWatch = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            self?.watchExits()
        }
        exitWatch?.tolerance = 3
        // Sessions already on this Mac are listed right away, then the list is refreshed every minute.
        history.onResult = { [weak self] found, book, archived in
            guard let self else { return }
            self.accounts = book
            self.archivedOnDisk = archived
            self.dropArchived()
            self.watchProfileFolders()
            self.merge(found, atLaunch: !self.scannedOnce)
            self.scannedOnce = true
            self.refreshTitles(found)
            // (Every running session listed has its exit watched, however it came to be listed: a session
            // file read half-written by the folder watch can be read whole by this look.)
            self.watchExits()
        }
        folderWatch.onChange = { [weak self] paths in
            guard let self else { return }
            self.watchProfileFolders()
            // A running-session file changed: a process started or ended, or one went busy or idle (which
            // only matters if a session came or went). A desktop record changed: read it.
            let sessionFiles = paths.allSatisfy { $0.contains("/sessions/") }
            if self.watchExits() || !sessionFiles {
                self.history.rescanSoon(after: 0.3)
            } else if self.sessions.contains(where: { $0.hooked && $0.status == .thinking }) {
                // One went busy or idle while a row shows working: look again once a silent stop would count.
                self.history.rescanSoon(after: Self.silentStopGrace + 1)
            }
        }
        watchProfileFolders(lookAgain: false) // (before the first look, so nothing written meanwhile goes unseen)
        history.maxAge = reach.age
        history.start()

        let workspace = NSWorkspace.shared.notificationCenter
        // Asleep, the extension can't report: what it last said holds until it can again.
        workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            for key in self.webOpenBy.keys { self.webOpenBy[key]?.heard = Date() }
        }
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
                let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard app?.bundleIdentifier == DesktopWatcher.bundleID else { return }
                // (A copy that quits is still listed as running for a moment.)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self?.desktopCopiesChanged() }
            }
        }
        checkSharedFolders()
        desktopWatcher = DesktopWatcher(store: self)
        desktopWatcher?.onPermissionChange = { [weak self] needs in
            if self?.desktopNeedsPermission != needs { self?.desktopNeedsPermission = needs }
        }
        if watchDesktop { desktopWatcher?.setEnabled(true) }
        editorWatcher = EditorWatcher(store: self)
        editorWatcher?.setEnabled(watchDesktop)
        chatGPTWatcher = ChatGPTWatcher(maxAge: reach.age) { [weak self] in self?.applyChatGPT($0) }
        chatGPTWatcher?.start()
    }

    var waitingCount: Int { sessions.filter { $0.status == .waiting }.count }
    /// How many sessions are working right now.
    var thinkingCount: Int { counted.filter { $0.status == .thinking }.count }
    /// Sessions that changed while the user wasn't in them.
    var unseenCount: Int { counted.filter(\.marked).count }

    /// The list as shown: filtered by the search box and, if asked for, grouped by where each session
    /// lives and its account.
    var groups: [SessionGroup] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        if words.isEmpty { return allGroups }
        // (A search looks inside every project.)
        let all = ProjectList.shown(sessions, open: Set(sessions.lazy.filter(\.isProject).map(\.id)))
        return runs(of: all.filter { $0.matches(words) })
    }

    /// All the sessions in their groups, whatever is being searched for: what the list's height and its
    /// rows' places go by, so that they hold still while you type.
    var allGroups: [SessionGroup] { runs(of: ProjectList.shown(sessions, open: openProjects)) }

    private func runs(of shown: [Session]) -> [SessionGroup] {
        // (A thread is where its project is.)
        let parents = ProjectList.parents(in: sessions)
        var result: [SessionGroup] = []
        for s in shown {
            let lead = parents[s.id].flatMap { id in sessions.first { $0.id == id } } ?? s
            let label = section(of: lead)
            if let last = result.last, last.label == label {
                result[result.count - 1] = SessionGroup(label: label, sessions: last.sessions + [s])
            } else {
                result.append(SessionGroup(label: label, sessions: [s]))
            }
        }
        return result
    }

    /// How many rows each group has room for (none when folded), whatever the search leaves of it.
    /// The rows under no header are not a group: see `looseCount`.
    var groupSizes: [Int] {
        // (A search opens folded groups, and needs the room.)
        allGroups.filter(\.headed).map { isFolded($0.label) ? 0 : $0.sessions.count }
    }

    /// Pinned first. Then, if the list is in groups, those in a steady order (kind, then account).
    /// Inside a group, or in the one list: needs you, running, then newest first. A project's threads follow it.
    func sorted(_ list: [Session]) -> [Session] {
        let grouped = grouped
        let busy = ProjectList.busy(in: list)
        func rank(_ s: Session) -> Int {
            busy.contains(s.id) ? min(s.status.rank, SessionStatus.thinking.rank) : s.status.rank
        }
        return ProjectList.arranged(list.sorted { a, b in
            if a.pinned != b.pinned { return a.pinned }
            if grouped {
                if a.kind != b.kind { return a.kind.rawValue < b.kind.rawValue }
                let x = a.account.lowercased(), y = b.account.lowercased()
                if x != y { return x < y }
                if a.account != b.account { return a.account < b.account }
                if a.groupName != b.groupName { return a.groupName < b.groupName }
            }
            if rank(a) != rank(b) { return rank(a) < rank(b) }
            if a.since != b.since { return a.since > b.since }
            return a.id < b.id
        })
    }

    /// First line of the first prompt, trimmed to a short title (shown until Claude names the session).
    static func titleFrom(_ prompt: String) -> String {
        let line = prompt
            .split(whereSeparator: \.isNewline).first.map(String.init) ?? prompt
        let clean = line.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.count > 46 ? String(clean.prefix(45)) + "…" : clean
    }

    // MARK: - Sessions found on this Mac or listed by the extension

    /// Adds sessions that are open but not listed yet (as finished), and refreshes the title and account of
    /// those that are. What is not open is not added: see the test where new rows are made.
    /// At launch, a session Claude Code reports as working is listed as "Thinking" straight away;
    /// after that, its hooks are the ones that say when it starts and stops.
    func merge(_ found: [ScannedSession], atLaunch: Bool = false) {
        let now = Date()
        var list = sessions
        let live = Set(liveSessions(in: HistoryScanner.configDirs()).map(\.id))
        let copies = runningDesktopFolders()
        for f in found {
            if let until = closing[f.id], now < until { continue }
            if let at = dismissed[f.id] {
                if f.lastActivity <= at { continue }
                dismissed[f.id] = nil // active again since it was removed
            }
            if let at = archivedInWindow[Self.pinKey(f.id)] {
                if Self.staysArchived(at, activity: f.lastActivity) { continue }
                archivedInWindow[Self.pinKey(f.id)] = nil // unarchived elsewhere, and active again
            }
            if let i = list.firstIndex(where: { $0.id == f.id }) {
                var s = list[i]
                if f.renamed { s.focusTitle = nil }
                s.renamed = f.renamed ? true : nil
                if !f.title.isEmpty, f.titleSource.rawValue >= s.titleSource.rawValue {
                    // A new name from Claude or the user is newer than ours.
                    if s.titleSource == .claude, f.title != s.title { s.focusTitle = nil }
                    s.title = f.title
                    s.titleSource = f.titleSource
                }
                if !f.account.isEmpty { s.account = f.account }
                if s.cwd.isEmpty { s.cwd = f.cwd }
                if s.entrypoint.isEmpty { s.entrypoint = f.entrypoint }
                if s.url.isEmpty || f.url.hasPrefix(Self.desktopSessionLink) { s.url = f.url }
                if s.desktopKey.isEmpty { s.desktopKey = f.desktopKey }
                if !f.sourceOverride.isEmpty { s.sourceOverride = f.sourceOverride }
                if !f.configDir.isEmpty { s.configDir = f.configDir }
                if !f.dataDir.isEmpty { s.dataDir = f.dataDir }
                if s.status == .done, f.lastActivity > s.lastUpdate {
                    s.lastUpdate = f.lastActivity
                    s.since = f.lastActivity
                }
                if atLaunch, f.busy, s.status == .done, wereThinking.contains(s.id) {
                    s.status = .thinking
                    s.lastUpdate = now
                }
                if Self.endedSilently(s, idleSince: f.idleSince, now: now), let idle = f.idleSince {
                    // Claude Code stopped working and its hooks never said so (no Stop, no Interrupt): the turn
                    // ended without an answer. Say so, rather than show it working when it is not.
                    s.status = .done
                    s.failed = true
                    s.failNote = Session.interruptedLabel
                    s.since = idle
                    s.lastUpdate = now
                    s.live = nil
                    s.unseen = true
                }
                list[i] = s
            } else {
                // Only what is open is listed: a running process, a window or a tab showing it.
                // (The desktop app counts as open on all its sessions of the last 24 hours while it runs.)
                let inCopy = !f.dataDir.isEmpty && copies.contains(f.dataDir) && now.timeIntervalSince(f.lastActivity) < reach.age
                guard inCopy || live.contains(f.id) || webOpen.contains(f.id) || desktopShown.contains(f.id)
                        || (!f.desktopKey.isEmpty && desktopShown.contains(f.desktopKey)) else { continue }
                var s = Session(id: f.id, title: f.title, cwd: f.cwd, appBundle: "", termProgram: "",
                                status: f.status, since: f.lastActivity, lastUpdate: f.lastActivity)
                s.pinned = takePin(f.id)
                // A window of the app showing it was listed first, under the window's key: this row is it.
                if !f.desktopKey.isEmpty, let w = list.firstIndex(where: { $0.id == f.desktopKey }) {
                    let window = list.remove(at: w)
                    s.pinned = s.pinned || window.pinned
                    s.status = window.status
                    s.since = window.since
                    s.lastUpdate = window.lastUpdate
                    s.unseen = window.unseen
                }
                s.titleSource = f.titleSource
                s.renamed = f.renamed ? true : nil
                s.entrypoint = f.entrypoint
                s.url = f.url
                s.desktopKey = f.desktopKey
                s.sourceOverride = f.sourceOverride
                s.account = f.account
                s.configDir = f.configDir
                s.dataDir = f.dataDir
                if s.title.isEmpty { s.title = s.project.isEmpty ? "Claude session" : s.project }
                if atLaunch, f.busy {
                    s.status = .thinking
                    s.lastUpdate = now
                }
                list.append(s)
            }
        }
        if atLaunch { wereThinking = [] }
        Self.dropWindowTwins(&list)
        // Chats seen in a desktop app window learn their account once the accounts are known.
        // (A copy whose account is known from what it shows says better than its folder, which two copies
        // signed in to different accounts can share.)
        // (So do Claude Code sessions the app started: they run on the app's account, not the config folder's.)
        for i in list.indices where list[i].kind == .desktop && !list[i].dataDir.isEmpty {
            let key = list[i].desktopKey.isEmpty ? list[i].id : list[i].desktopKey
            if let label = desktopWatcher?.account(of: key) ?? accounts.byDataDir[list[i].dataDir],
               !label.isEmpty { list[i].account = label }
        }
        let result = sorted(list)
        if result != sessions { sessions = result }
    }

    /// How long Claude Code must have been idle, with no word from the session's hooks, before a row that shows
    /// working is taken to have stopped. (A normal Stop arrives well within it.)
    static let silentStopGrace: TimeInterval = 10

    /// A row its hooks show as working, whose Claude Code went idle after the last thing they said and has
    /// stayed idle for `silentStopGrace`: the turn ended and no hook told (an interruption the app made, a
    /// crash, a lost connection).
    static func endedSilently(_ s: Session, idleSince: Date?, now: Date) -> Bool {
        guard s.hooked, s.status == .thinking, let idle = idleSince else { return false }
        return idle > s.lastUpdate && now.timeIntervalSince(idle) >= silentStopGrace
    }

    // MARK: - Actions

    /// Removes a row. It comes back only if the session has new activity.
    /// (A project goes with the threads under it.)
    func remove(_ id: String) {
        let parents = ProjectList.parents(in: sessions)
        dismiss { $0.id == id || parents[$0.id] == id }
    }

    func togglePin(_ id: String) {
        guard let i = sessions.firstIndex(where: { $0.id == id }) else { return }
        var list = sessions
        list[i].pinned.toggle()
        savedPins[Self.pinKey(id)] = nil
        sessions = sorted(list)
    }

    /// Pinned sessions are kept: pinning says "I want this one around". So are those that finished
    /// without your having looked at them: clearing is for what you are done with.
    func clearDone() {
        dismiss { $0.status == .done && !$0.pinned && !$0.unseen }
    }

    /// Removes every row, pinned ones too. Each comes back only if its session has new activity.
    func clearAll() { dismiss { _ in true } }

    private func dismiss(where shouldRemove: (Session) -> Bool) {
        let now = Date()
        for s in sessions where shouldRemove(s) {
            dismissed[s.id] = now
            restorable.remove(s.id)
            // (A Codex approval you remove is let go: one whose Codex was killed would otherwise come back as
            // "Needs you" until the watcher gives the turn up, an hour later. It comes back as Working.)
            liveBook.codexRequests[s.id] = nil
        }
        sessions.removeAll(where: shouldRemove)
        // At once, not a second later: a removal should hold even if Juggle is stopped right after.
        saveNow()
    }

    /// A session that ended. Its process may run a moment past its SessionEnd hook, and a look at the
    /// disk then would list it again: for a few seconds it is not read back in.
    func close(_ id: String, at now: Date) {
        guard let s = sessions.first(where: { $0.id == id }) else { return }
        keepPins(of: [s])
        closing = closing.filter { $0.value > now }
        closing[id] = now.addingTimeInterval(10)
        sessions.removeAll { $0.id == id }
    }

    /// Every few seconds: a Claude Code session whose process was running and is gone has ended, even if
    /// its SessionEnd hook never came (closing its tab in an editor such as Cursor or VS Code stops the
    /// process without it). It is closed like an ended one. Only sessions seen running while Juggle is open.
    /// Returns whether the set of running sessions changed.
    @discardableResult
    func watchExits() -> Bool {
        let found = liveSessions(in: HistoryScanner.configDirs())
        let live = Set(found.map(\.id))
        let now = Date()
        for id in running.subtracting(live) { ended(id, at: now) }
        let changed = live != running
        let appeared = !live.subtracting(running).isEmpty // (one that began during a look is missing from it)
        running = live
        if appeared { history.rescanSoon(after: 0.3) }
        // Each running process gets an exit watch, so its row goes the moment it ends, not at the next look.
        for (_, pid) in found where exitSources[pid] == nil {
            let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
            source.setEventHandler { [weak self] in
                guard let self else { return }
                self.exitSources[pid]?.cancel()
                self.exitSources[pid] = nil
                // (Whichever session the process had by then: `/clear` starts a new one in the same process.)
                self.watchExits()
            }
            exitSources[pid] = source
            source.resume()
        }
        for (pid, source) in exitSources where !found.contains(where: { $0.pid == pid }) && kill(pid, 0) != 0 {
            source.cancel()
            exitSources[pid] = nil
        }
        return changed
    }

    /// A session whose tab or process is gone: it leaves the list (see `close`), pinned or not. One that a
    /// window of the desktop app still shows is open there: it stays, finished, until the window moves on.
    func ended(_ id: String, at now: Date) {
        guard let i = sessions.firstIndex(where: { $0.id == id }) else { return }
        let s = sessions[i]
        if isArchived(s) { return close(id, at: now) } // (archiving a session in the app ends its process)
        guard desktopShown.contains(s.id) || (!s.desktopKey.isEmpty && desktopShown.contains(s.desktopKey))
                || inRunningCopy(s, runningDesktopFolders()) else {
            return close(id, at: now)
        }
        guard s.status != .done else { return }
        var list = sessions
        list[i].status = .done
        list[i].since = now
        sessions = sorted(list)
        scheduleSave()
    }

    /// Watches every known profile's folder of running sessions and folders of session records.
    private func watchProfileFolders(lookAgain: Bool = true) {
        // Each profile's session folders, those that exist (the watch skips the others). One made later is
        // watched from the next look, within a minute; meanwhile hooks and the app's windows tell of its
        // sessions. (Watching the profile itself until then would mean every file the app writes, caches
        // and all.)
        let cli = HistoryScanner.configDirs().map { $0 + "/sessions" }
        let desktop = Profiles.shared.desktopFolders().flatMap {
            [$0 + "/claude-code-sessions", $0 + "/local-agent-mode-sessions"]
        }
        // Folders that started being watched may have changed before, and a change made while one watch
        // gave way to the next was seen by neither: look again.
        if folderWatch.watch(cli + desktop), lookAgain { history.rescanSoon(after: 0.3) }
    }

    /// The data folders (real paths) of the desktop app's copies running now.
    func runningDesktopFolders() -> Set<String> {
        if let copyFolders { return copyFolders }
        let folders = Set(DesktopWatcher.runningCopyFolders())
        copyFolders = folders
        return folders
    }

    /// A session of the desktop app is listed while the copy it belongs to runs: every session of that
    /// copy active in the last 24 hours, whichever its windows show.
    func inRunningCopy(_ s: Session, _ folders: Set<String>) -> Bool {
        s.kind == .desktop && !s.dataDir.isEmpty && folders.contains(s.dataDir)
    }

    /// A copy of the desktop app quit: its sessions leave the list (a Code session whose process still runs
    /// stays until that ends). A copy that started: its sessions are read now.
    private func desktopCopiesChanged() {
        copyFolders = nil // (read again below; a copy on a folder never seen before is learned there)
        checkSharedFolders()
        history.rescanSoon(after: 0.3)
        let folders = runningDesktopFolders()
        let live = Set(liveSessions(in: HistoryScanner.configDirs()).map(\.id))
        let gone = sessions.filter { $0.kind == .desktop && !$0.dataDir.isEmpty && !folders.contains($0.dataDir) && !live.contains($0.id) }
        guard !gone.isEmpty else { return }
        keepPins(of: gone)
        let ids = Set(gone.map(\.id))
        sessions.removeAll { ids.contains($0.id) }
    }

    /// Closed sessions that were pinned: the pin waits for the session to open again.
    func keepPins(of closed: [Session]) {
        for s in closed where s.pinned { savedPins[Self.pinKey(s.id)] = Date() }
    }

    /// The Chrome extension's list of what claude.ai tabs show. A chat or Code session no tab shows any more
    /// was closed; one a tab shows is open, and listed.
    func applyWebOpen(_ p: HookPayload) {
        if let v = p.extensionVersion, v != extensionVersion {
            extensionVersion = v
            UserDefaults.standard.set(v, forKey: "chromeExtensionVersion")
        }
        let instance = p.instance ?? ""
        let takenAt = p.takenAt ?? 0
        // (Reports can cross on the way: an older one than the last heard from this copy is old news.)
        if let before = webOpenBy[instance], takenAt < before.takenAt { return }
        let chats = (p.chats ?? []).filter { $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" } }
        let code = (p.code ?? []).filter { $0.hasPrefix("session_") && $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" } }
        webOpenBy[instance] = (Set(chats.map { "web-\($0)" } + code.map { "web-\($0)" }), Date(), takenAt)
        followWebOpen(newChats: chats)
    }

    /// What Chrome's tabs show, across every copy of the extension heard from lately (one per Chrome profile):
    /// web rows no tab shows leave, chats a tab shows are listed.
    private func followWebOpen(newChats chats: [String] = []) {
        let now = Date()
        // A copy not heard from for 90 seconds (its Chrome profile closed, Chrome quit) shows nothing.
        webOpenBy = webOpenBy.filter { now.timeIntervalSince($0.value.heard) < 90 }
        let open = webOpenBy.values.reduce(into: Set<String>()) { $0.formUnion($1.open) }
        let codeChanged = open.filter { $0.hasPrefix("web-session_") } != webOpen.filter { $0.hasPrefix("web-session_") }
        webOpen = open
        var list = sessions
        let closed = list.filter { $0.kind == .web && !open.contains($0.id) }
        keepPins(of: closed)
        for s in closed { closedChats[s.id] = s }
        if closedChats.count > 200 { closedChats = closedChats.filter { now.timeIntervalSince($0.value.lastUpdate) < Self.window } }
        list.removeAll { $0.kind == .web && !open.contains($0.id) }
        // A chat whose tab is open but quiet (Juggle just started, the Mac woke): listed now, as it was when
        // last seen if it was, else named by its page in a moment. (Open in the desktop app too, it has its row
        // there: one row per chat.)
        for chat in chats where open.contains("web-\(chat)")
            && !list.contains(where: { $0.id == "web-\(chat)" || $0.id == "desktop-\(chat)" })
            && dismissed["web-\(chat)"] == nil {
            var s = closedChats.removeValue(forKey: "web-\(chat)")
                ?? Session(id: "web-\(chat)", title: "New chat", cwd: "", appBundle: "", termProgram: "",
                           status: .done, since: now, lastUpdate: now)
            s.status = s.status == .thinking ? .done : s.status
            s.sourceOverride = "Chrome"
            s.url = "https://claude.ai/chat/\(chat)"
            s.pinned = takePin(s.id)
            list.append(s)
        }
        dropGoneFromApp(&list)
        let result = sorted(list)
        if result != sessions { sessions = result }
        if codeChanged, let last = lastWebCode { mergeWebCode(last) }
    }

    /// The Code sessions each running copy of the desktop app lists, by data folder (see `DesktopWatcher.goneFromApp`).
    func desktopLists(_ lists: [String: [String]]) {
        guard lists != desktopCodeLists else { return }
        desktopCodeLists = lists
        var list = sessions
        dropGoneFromApp(&list)
        if list != sessions { sessions = list }
    }

    /// Takes out the desktop app's Code sessions that the app itself no longer has (see `DesktopWatcher.goneFromApp`).
    /// A pin waits for the session, as when it closes.
    private func dropGoneFromApp(_ list: inout [Session]) {
        guard !desktopCodeLists.isEmpty else { return }
        let gone = list.filter { s in
            let shown = desktopShown.contains(s.id) || (!s.desktopKey.isEmpty && desktopShown.contains(s.desktopKey))
            return DesktopWatcher.goneFromApp(s, appList: desktopCodeLists[s.dataDir], shownNow: shown)
        }
        guard !gone.isEmpty else { return }
        keepPins(of: gone)
        let ids = Set(gone.map(\.id))
        list.removeAll { ids.contains($0.id) }
    }

    /// What the desktop app's windows show now (their keys). A session no window shows any more was closed
    /// there, unless its Claude Code process still runs (it is still working: it goes when that ends).
    func desktopShows(_ keys: Set<String>) {
        guard keys != desktopShown else { return }
        let left = desktopShown.subtracting(keys)
        let new = !keys.subtracting(desktopShown).isEmpty
        desktopShown = keys
        if new { history.rescanSoon() } // the app's own record of a session that just showed up
        guard !left.isEmpty else { return }
        let live = Set(liveSessions(in: HistoryScanner.configDirs()).map(\.id))
        let copies = runningDesktopFolders()
        let gone = sessions.filter { s in
            if inRunningCopy(s, copies) { return false } // listed while its copy runs, shown or not
            let shownBefore = left.contains(s.id) || (!s.desktopKey.isEmpty && left.contains(s.desktopKey))
            let shownNow = keys.contains(s.id) || (!s.desktopKey.isEmpty && keys.contains(s.desktopKey))
            // A Code session in the cloud that is still working or asking: claude.ai keeps saying how it
            // goes (see `mergeWebCode`), and it stays until it settles.
            let cloudBusy = Self.isCloudCode(s) && s.status != .done
            return shownBefore && !shownNow && !live.contains(s.id) && !cloudBusy
        }
        guard !gone.isEmpty else { return }
        keepPins(of: gone)
        sessions.removeAll { s in gone.contains { $0.id == s.id } }
        scheduleSave()
    }

    /// A Claude Code session running in the cloud, seen in a window of the desktop app.
    static func isCloudCode(_ s: Session) -> Bool {
        s.id.hasPrefix("desktop-code-session_") || s.desktopKey.hasPrefix("desktop-code-session_")
    }

    /// A report from a Chrome tab or a desktop app window about a row the user removed. Those report
    /// every chat they show, again each time Juggle starts, "done" included; only a chat that works or
    /// asks for something has new activity, and brings its row back.
    func staysRemoved(_ id: String, status: SessionStatus) -> Bool {
        dismissed[id] != nil && status == .done
    }

    func requestDesktopPermission() { desktopWatcher?.requestPermission() }

    func saveDesktopDebugSnapshot() { desktopWatcher?.saveDebugSnapshot() }

    func removeAll(where shouldRemove: (Session) -> Bool) {
        keepPins(of: sessions.filter(shouldRemove))
        sessions.removeAll(where: shouldRemove)
    }

    /// Status from a watcher inside this app (the Claude desktop app watcher).
    /// `seen`: that window is in front, so the user is looking at the session.
    func applyExternal(id: String, status: SessionStatus, title: String, url: String, source: String,
                       dataDir: String = "", account: String? = nil, seen: Bool = false) {
        archivedInWindow[Self.pinKey(id)] = nil // (a window that shows it as archived says so: `windowShowsArchived`)
        // A Code session in the desktop app is usually listed already, from its hooks or from the app's own
        // records on disk. Then the window only adds what it knows (how to bring it forward), not a second row.
        let prefix = "desktop-code-"
        if id.hasPrefix(prefix) {
            let raw = String(id.dropFirst(prefix.count))
            let match = sessions.firstIndex { $0.id == raw || raw.hasSuffix($0.id) || $0.desktopKey == id }
                ?? sessions.firstIndex { // (never a project or a thread: a session can have the same name)
                    !raw.hasPrefix("chan_") && !raw.hasPrefix("cmsg_")
                        && $0.kind == .desktop && !$0.id.hasPrefix("desktop-") && !title.isEmpty && $0.title == title
                        && ($0.dataDir.isEmpty || dataDir.isEmpty || $0.dataDir == dataDir)
                }
            if let i = match {
                var list = sessions
                var s = list[i]
                s.desktopKey = id
                if !s.url.hasPrefix(Self.desktopSessionLink) { s.url = url }
                // Hooks know the status better; without them (Cowork), the window is all we have.
                let before = s.status
                if !s.hooked, s.status != status {
                    s.status = status
                    s.since = Date()
                    s.lastUpdate = Date()
                }
                let stopped = Self.markStopped(&s, before: before)
                if seen { s.unseen = false }
                list[i] = s
                Self.dropWindowTwins(&list)
                let result = sorted(list)
                if result != sessions { sessions = result }
                if stopped, heardFrom.contains(s.id) { onNotice?(s, s.status.label) }
                heardFrom.insert(s.id)
                return
            }
        }
        // (A Code session's row may be listed, and removed, under its own id rather than the window's.)
        if staysRemoved(id, status: status)
            || id.hasPrefix(prefix) && staysRemoved(String(id.dropFirst(prefix.count)), status: status) { return }
        var p = HookPayload()
        p.sessionId = id
        upsert(id, payload: p, headers: [:], now: Date(), hooked: false, seen: seen) { s in
            s.status = status
            Self.setExternalTitle(&s, title)
            s.url = url
            s.sourceOverride = source
            if !dataDir.isEmpty {
                s.dataDir = dataDir
                s.account = account ?? self.accounts.byDataDir[dataDir] ?? s.account
            }
        }
        if seen { markSeen(id) } // (a project's threads with it)
        // The same chat or Code session listed from claude.ai in Chrome ("web-<id>") is this row now.
        let web = "web-" + (id.hasPrefix(prefix) ? id.dropFirst(prefix.count) : id.dropFirst("desktop-".count))
        if sessions.contains(where: { $0.id == web }) { sessions.removeAll { $0.id == web } }
    }

    /// A Code session's window in the Claude app, seen before the session itself was heard of, gets a row
    /// of its own ("desktop-code-…"). Once the session's row knows that window (its `desktopKey`), the
    /// window's row is a second row for the same session: it goes, and a pin on it moves to the session.
    private static func dropWindowTwins(_ list: inout [Session]) {
        let windows = Set(list.compactMap { $0.desktopKey.isEmpty || $0.desktopKey == $0.id ? nil : $0.desktopKey })
        guard list.contains(where: { windows.contains($0.id) }) else { return }
        for twin in list where windows.contains(twin.id) && twin.pinned {
            if let i = list.firstIndex(where: { $0.desktopKey == twin.id && $0.id != twin.id }) { list[i].pinned = true }
        }
        list.removeAll { windows.contains($0.id) }
    }

    /// An editor's window with this title is in front: the session whose tab it shows has been seen.
    func sawEditorWindow(title: String, bundle: String) {
        let here = sessions.filter { $0.isEditorTab && $0.runs(inEditor: bundle) }
        guard let shown = EditorWatcher.session(shownIn: title, among: here), shown.unseen,
              let i = sessions.firstIndex(where: { $0.id == shown.id }) else { return }
        sessions[i].unseen = false
    }

    /// Whether the session the desktop watcher knows by this id still carries its unseen mark.
    func isUnseen(desktopID id: String) -> Bool {
        let parents = ProjectList.parents(in: sessions)
        return sessions.contains { $0.unseen && ($0.id == id || $0.desktopKey == id || parents[$0.id] == id) }
    }

    /// The desktop app copy that showed these sessions quit: nothing in it is running any more.
    func markDone(ids: Set<String>) {
        let now = Date()
        var list = sessions
        for i in list.indices where list[i].status != .done
            && (ids.contains(list[i].id) || ids.contains(list[i].desktopKey)) && !list[i].hooked {
            list[i].status = .done
            list[i].since = now
        }
        let result = sorted(list)
        if result != sessions { sessions = result }
    }

    /// A desktop app session that has finished, is not running, no window shows, and had its last activity
    /// longer ago than the list reaches (`reach.age`): it leaves the list.
    static func pastReach(_ s: Session, age: TimeInterval, now: Date, live: Set<String>, shown: Set<String>) -> Bool {
        s.kind == .desktop && !s.dataDir.isEmpty && s.status == .done && !live.contains(s.id)
            && now.timeIntervalSince(s.lastUpdate) > age
            && !shown.contains(s.id) && (s.desktopKey.isEmpty || !shown.contains(s.desktopKey))
    }

    /// "Show Sessions" changed. What is now past the reach leaves, and the disk, ChatGPT's chats and claude.ai's
    /// last list are looked at again, so what it now takes in comes at once.
    private func reachChanged(from old: SessionReach) {
        history.maxAge = reach.age
        chatGPTWatcher?.maxAge = reach.age
        chatGPTWatcher?.lookAgain()
        tidy()
        if old == .inUse {
            // What "In Use" held back is open all the same: tabs and windows that show a quiet session say so
            // again, as when Juggle starts.
            followWebOpen(newChats: webOpen.filter { !$0.hasPrefix("web-session_") }.map { String($0.dropFirst("web-".count)) })
            desktopWatcher?.reportAgain()
        }
        // (Only the rows claude.ai's last list now lets in: its states are up to half a minute old, and tabs
        // and windows may have said newer things since.)
        if let last = lastWebCode { mergeWebCode(last, rowsOnly: true) }
        history.rescanSoon(after: 0)
    }

    /// Every 30 seconds: drop desktop sessions past `reach`, follow what Chrome's tabs show (a Chrome
    /// profile gone quiet shows nothing), settle sessions that stopped reporting, forget old removals and pins.
    private func tidy() {
        followWebOpen() // (a Chrome profile or Chrome itself may have gone quiet)
        let now = Date()
        // Open sessions stay, however old. Chrome says what its tabs show every half minute: when that stops
        // (Chrome quit, the extension gone), its tabs are closed as far as Juggle can tell.
        var list = sessions
        // Desktop app sessions are listed for a while after their last activity (`reach`, while their copy runs).
        let live = Set(liveSessions(in: HistoryScanner.configDirs()).map(\.id))
        let age = reach.age, shown = desktopShown
        let stale = Set(list.lazy.filter { Self.pastReach($0, age: age, now: now, live: live, shown: shown) }.map(\.id))
        keepPins(of: list.filter { stale.contains($0.id) })
        list.removeAll { stale.contains($0.id) }
        dropGoneFromApp(&list)

        // A claude.ai tab repeats its status while Claude works. If it goes quiet, the chat isn't working
        // any more as far as we can tell. (A Code session on the web is listed with its state every half
        // minute: it is current for as long as that list keeps coming.)
        for i in list.indices where list[i].kind == .web && list[i].status != .done
            && now.timeIntervalSince(list[i].lastUpdate) > 150
            && now.timeIntervalSince(webCodeHeard[list[i].id] ?? .distantPast) > 150 {
            list[i].status = .done
            list[i].since = list[i].lastUpdate
        }
        // A Claude Code session reports every step. Hours of silence mean it ended without saying so.
        for i in list.indices where list[i].kind != .web && list[i].status == .thinking
            && now.timeIntervalSince(list[i].lastUpdate) > 3 * 3600 {
            list[i].status = .done
            list[i].since = list[i].lastUpdate
        }
        let result = sorted(list)
        if result != sessions { sessions = result }
        savedPins = savedPins.filter { now.timeIntervalSince($0.value) < Self.pinsWait }
        let before = dismissed.count
        dismissed = dismissed.filter { now.timeIntervalSince($0.value) < SessionReach.longest }
        if dismissed.count != before { scheduleSave() }
    }
}
