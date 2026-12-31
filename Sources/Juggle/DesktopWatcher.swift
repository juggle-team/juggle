import AppKit
import ApplicationServices

/// Experimental: follows chats and Code sessions (local or cloud) in the Claude desktop app through macOS Accessibility.
/// It reads the open chat's buttons (Stop = thinking, an approval button or a question = needs you) and its address
/// (claude.ai/chat/<id>), so a click can open that chat again. Only the chat that's open in the app is seen,
/// from the moment it is open (the app's Code and Cowork sessions are also listed from its records on disk).
/// It reacts to change events from the app; while a chat is thinking it also looks every 2 seconds,
/// so it notices when the answer ends.
final class DesktopWatcher {
    static let bundleID = "com.anthropic.claudefordesktop"
    /// The data folder a running copy of the Claude app uses, links followed (see `Profiles`). A second copy
    /// (another account) is started with --user-data-dir=<folder>; without it, the app uses its default folder.
    /// Nil when the copy's arguments can't be read (it is quitting): not taken for the default folder.
    static func dataDir(ofPID pid: pid_t) -> String? {
        guard let args = Profiles.arguments(of: pid)?.args else { return nil }
        return Profiles.shared.saw(.desktop, Profiles.dataFolder(arguments: args) ?? Profiles.defaultDesktopPath)
    }

    /// The data folders of the copies running now (one per copy that can be read).
    static func runningCopyFolders() -> [String] {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { !$0.isTerminated }
            .compactMap { dataDir(ofPID: $0.processIdentifier) }
    }

    private weak var store: SessionStore?
    /// One connection per running Claude app. There can be several: `open -n` starts separate copies
    /// (for example one per account), each its own process.
    private var attached: [pid_t: (observer: AXObserver, element: AXUIElement, dataDir: String)] = [:]
    /// Where each session was last seen, so a click can bring that exact window forward.
    private var lastSeen: [String: (pid: pid_t, window: AXUIElement)] = [:]
    private var scanWork: DispatchWorkItem?
    private var followUp: Timer?
    private var lastKeys: [String: String] = [:]
    /// Copies of the app that show their page to Accessibility. A copy is asked to when it is connected,
    /// but one asked while it is still starting up ignores it: those are asked again until they do.
    private var exposed: Set<pid_t> = []
    private var exposeTries: [pid_t: Int] = [:]
    /// The account each copy of the app is signed in to, as learned from the sessions it shows. Two copies
    /// can share one data folder and still be signed in to different accounts: the folder can't tell them apart.
    private var accountOfCopy: [pid_t: String] = [:]
    /// What each copy's windows showed at its last full reading (window keys, "desktop-<id>").
    private var shownBy: [pid_t: Set<String>] = [:]
    /// The app's own list of Code sessions (its sidebar entries), per copy, from the last full reading in
    /// which a window showed Code. Unknown (nil) while no window does: a chat's sidebar lists other things.
    private var codeListBy: [pid_t: [String]] = [:]
    /// The Claude app's windows are read here, off the main thread: a window is thousands of round
    /// trips to that app, and the list has to keep moving meanwhile.
    private let reader = DispatchQueue(label: "Juggle.DesktopWatcher", qos: .utility)
    private var reading = false
    /// Per copy: how many of its windows had no page at the reading before.
    private var weblessBefore: [pid_t: Int] = [:]
    private var readAgain = false
    /// Projects and threads each copy's windows told of (see `ProjectRow`), and those the last reading missed.
    private var projectsTold: [pid_t: Set<String>] = [:]
    private var projectsMissed: Set<String> = []
    /// The names of threads the Threads panel listed, by id: a thread's own page is named by them.
    private var threadTitles: [String: String] = [:]
    /// Counts the clicks that open something: a newer one ends the wait of the one before.
    private var opening = 0
    private var enabled = false
    private var permissionWait: Timer?

    /// Called with true while watching is on but the Accessibility switch isn't, false once it is.
    var onPermissionChange: ((Bool) -> Void)?

    // swiftlint:disable:next force_try
    private let approvalText = try! NSRegularExpression( // (a fixed pattern: it compiles or no build would work)
        pattern: "^(allow once|always allow|allow for this chat|allow|approve|deny)$",
        options: [.caseInsensitive]
    )

    init(store: SessionStore) {
        self.store = store
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] n in
            if Self.isClaude(n) { self?.attachIfPossible(prompt: false) }
        }
        ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            // Also the moment to pick up an Accessibility permission granted after enabling.
            guard let self, self.enabled, Self.isClaude(n) else { return }
            if let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                self.exposeTries[app.processIdentifier] = 0
            }
            self.attachIfPossible(prompt: false)
            self.scheduleScan()
        }
        ws.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard Self.isClaude(n),
                  let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.detach(pid: app.processIdentifier)
        }
    }

    private static func isClaude(_ n: Notification) -> Bool {
        (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == bundleID
    }

    /// Reports every window again at a look now, changed or not: the list takes in what it held back before
    /// ("Show Sessions" moved off "In Use"). Nothing while watching is off.
    func reportAgain() {
        guard enabled else { return }
        lastKeys = [:]
        scheduleScan(after: 0)
    }

    func setEnabled(_ on: Bool) {
        enabled = on
        if on {
            attachIfPossible(prompt: true)
        } else {
            detachAll()
            stopPermissionWait()
            onPermissionChange?(false)
            store?.removeAll { $0.id.hasPrefix("desktop-") }
        }
    }

    /// Opens System Settings right on the Accessibility list.
    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// While waiting for the switch: check every 2 seconds, for up to 3 minutes, then connect by itself.
    private func startPermissionWait() {
        guard permissionWait == nil else { return }
        var ticks = 0
        permissionWait = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            ticks += 1
            if AXIsProcessTrusted() {
                self.stopPermissionWait()
                self.onPermissionChange?(false)
                self.attachIfPossible(prompt: false)
            } else if ticks >= 90 {
                self.stopPermissionWait() // the panel's "Allow" row stays; clicking it starts waiting again
            }
        }
    }

    private func stopPermissionWait() {
        permissionWait?.invalidate()
        permissionWait = nil
    }

    /// From the panel's "Allow" row.
    func requestPermission() {
        Self.openAccessibilitySettings()
        startPermissionWait()
    }

    // MARK: - Connecting to the app

    private func attachIfPossible(prompt: Bool) {
        guard enabled else { return }
        // Asking once puts Juggle in the Accessibility list (switched off); then we open that list
        // so only the switch is left to turn on, and connect by ourselves as soon as it is.
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: false] as CFDictionary
        guard AXIsProcessTrustedWithOptions(options) else {
            onPermissionChange?(true)
            if prompt {
                let ask = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
                _ = AXIsProcessTrustedWithOptions(ask)
                Self.openAccessibilitySettings()
                startPermissionWait()
            }
            return
        }
        onPermissionChange?(false)
        // Connect to every running copy of the Claude app that isn't connected yet.
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID)
        where attached[app.processIdentifier] == nil {
            attach(pid: app.processIdentifier)
        }
        scheduleScan()
    }

    private func attach(pid: pid_t) {
        let element = AXUIElementCreateApplication(pid)
        // An app that is slow to answer is not waited on for the system's several seconds per question.
        AXUIElementSetMessagingTimeout(element, 1)
        // Electron apps expose their page to Accessibility only when asked.
        AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue)

        let callback: AXObserverCallback = { _, _, notification, refcon in
            guard let refcon else { return }
            // A window came forward, moved to another session or finished loading: read it again right away.
            // Text changing as Claude writes, and the page's parts coming and going, arrive many times a
            // second: a reading a moment later covers them.
            let name = notification as String
            let quick = name == (kAXFocusedWindowChangedNotification as String) || name == (kAXTitleChangedNotification as String)
                || name == "AXLoadComplete"
            Unmanaged<DesktopWatcher>.fromOpaque(refcon).takeUnretainedValue().scheduleScan(after: quick ? 0.3 : 1.5)
        }
        var obs: AXObserver?
        guard AXObserverCreate(pid, callback, &obs) == .success, let obs else { return }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let notifications = [
            kAXFocusedWindowChangedNotification, kAXTitleChangedNotification, kAXValueChangedNotification,
            kAXCreatedNotification, kAXUIElementDestroyedNotification, "AXLiveRegionChanged", "AXLoadComplete",
        ]
        for n in notifications { AXObserverAddNotification(obs, element, n as CFString, refcon) }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
        attached[pid] = (obs, element, Self.dataDir(ofPID: pid) ?? "")
    }

    private func detach(pid: pid_t) {
        guard let a = attached.removeValue(forKey: pid) else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(a.observer), .defaultMode)
        // That copy of the app is gone (or no longer watched): nothing seen in it is running as far as we know.
        let gone = Set(lastSeen.filter { $0.value.pid == pid }.keys)
        store?.markDone(ids: gone)
        for id in gone { lastKeys[String(id.dropFirst("desktop-".count))] = nil }
        lastSeen = lastSeen.filter { $0.value.pid != pid }
        exposed.remove(pid)
        exposeTries[pid] = nil
        accountOfCopy[pid] = nil
        // That copy quit: its windows show nothing any more.
        shownBy[pid] = nil
        codeListBy[pid] = nil
        projectsTold[pid] = nil
        reportShown()
    }

    /// Tells the list what all windows show together (see `SessionStore.desktopShows`).
    private func reportShown() {
        var lists: [String: [String]] = [:]
        for (pid, list) in codeListBy {
            guard let folder = attached[pid]?.dataDir, !folder.isEmpty else { continue }
            lists[folder, default: []] += list
        }
        store?.desktopShows(shownBy.values.reduce(into: Set<String>()) { $0.formUnion($1) })
        store?.desktopLists(lists)
    }

    /// A Code session of the desktop app that runs on this Mac was archived or deleted there when the app's
    /// own list of Code sessions (`appList`, see `codeList`) no longer has it. Judged only for a finished
    /// session with Claude's title that no window shows. (Cloud sessions leave by claude.ai's list.)
    static func goneFromApp(_ s: Session, appList: [String]?, shownNow: Bool) -> Bool {
        guard let appList, !appList.isEmpty, !shownNow, s.kind == .desktop, s.status == .done,
              s.titleSource == .claude, s.id.hasPrefix("desktop-code-local_") || s.desktopKey.hasPrefix("desktop-code-local_")
        else { return false }
        return !appList.contains { matches($0, title: s.title) }
    }

    /// The app's list of Code sessions in a window's links, when the window is in the Code view and the
    /// list is there to read: the links include the session the window shows. (A window's links are also
    /// those in the conversation; with the sidebar closed or still loading, only those.)
    static func codeList(url: String?, title: String, links: [String]) -> [String]? {
        guard let url, let path = URLComponents(string: url)?.path,
              path.hasPrefix("/epitaxy") || path.hasPrefix("/code"),
              ProjectRow.project(in: url) == nil else { return nil } // (a project's page can have the chats' sidebar)
        let shown = sessionTitle(title)
        guard !shown.isEmpty, links.contains(where: { matches($0, title: shown) }) else { return nil }
        return links
    }

    /// A window's title less the app's name after it.
    static func sessionTitle(_ windowTitle: String) -> String {
        windowTitle.replacingOccurrences(of: #"\s*[-–|]\s*Claude( Code)?\s*$"#, with: "", options: .regularExpression)
    }

    /// A sidebar entry is "<title> <status words>".
    static func matches(_ entry: String, title: String) -> Bool {
        let e = entry.trimmingCharacters(in: .whitespaces).lowercased()
        let t = title.trimmingCharacters(in: .whitespaces).lowercased()
        return !t.isEmpty && (e == t || e.hasPrefix(t + " "))
    }

    private func detachAll() {
        for pid in Array(attached.keys) { detach(pid: pid) }
        followUp?.invalidate()
        followUp = nil
        scanWork?.cancel()
        scanWork = nil
        readAgain = false
    }

    // MARK: - Jumping to a session

    /// The copy of the app that last showed this session, while it still runs.
    func copy(showing sessionID: String) -> pid_t? {
        guard let pid = lastSeen[sessionID]?.pid, attached[pid] != nil else { return nil }
        return pid
    }

    /// claude.ai lists this session under `account`: the copy that showed it is signed in to that account.
    func learnAccount(_ account: String, from sessionID: String) {
        guard !account.isEmpty, let pid = copy(showing: sessionID), accountOfCopy[pid] != account else { return }
        accountOfCopy[pid] = account
        // (The sessions it showed before are labelled again with the next reading.)
        lastKeys = lastKeys.filter { lastSeen["desktop-\($0.key)"]?.pid != pid }
        scheduleScan()
    }

    /// The accounts learned for the running copies on this data folder (usually one copy, one account).
    func accountsOfCopies(usingFolder folder: String) -> [String] {
        attached.filter { $0.value.dataDir == folder }.compactMap { accountOfCopy[$0.key] }
    }

    /// The account of the copy that showed this session, when it is known.
    func account(of sessionID: String) -> String? {
        copy(showing: sessionID).flatMap { accountOfCopy[$0] }
    }

    /// Brings forward the Claude window that shows this session. Returns false when that window has moved
    /// on to another session (or was never seen): the session's link then opens it again.
    func focus(sessionID: String) -> Bool {
        guard let seen = lastSeen[sessionID],
              let app = NSRunningApplication(processIdentifier: seen.pid) else { return false }
        let stillThere = findWebArea(seen.window).flatMap { sessionKey(from: url($0)) }.map { "desktop-\($0.id)" } == sessionID
        if !stillThere { return false } // the window moved on to another chat: the link reopens this one
        AXUIElementPerformAction(seen.window, kAXRaiseAction as CFString)
        app.activate(options: [])
        return true
    }

    /// Opens a thread in its project's page, as a click on it there does, once a window shows that page
    /// (it can take a few seconds to load). Gives up after about ten seconds: the project stays open.
    func openThread(_ thread: String, of project: String, title: String, copy: pid_t?) {
        opening += 1
        tryThread(WantedThread(id: thread, project: project, title: title, copy: copy, click: opening), tries: 0)
    }

    /// The thread a click asked for.
    private struct WantedThread {
        let id: String
        let project: String
        let title: String
        /// The copy of the app that showed it, when known.
        let copy: pid_t?
        let click: Int
    }

    private func tryThread(_ wanted: WantedThread, tries: Int) {
        guard enabled, wanted.click == opening else { return }
        guard tries < 20 else {
            NSLog("Juggle: the project opened, but its thread wasn't found in the page")
            return
        }
        let copy = wanted.copy.flatMap { attached[$0] }
        let apps = copy.map { [$0.element] } ?? attached.values.map(\.element)
        reader.async { [weak self] in
            guard let self else { return }
            let done = apps.contains { app in
                self.windows(of: app).contains { self.press(wanted, in: $0, tries: tries) }
            }
            guard !done else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                self.tryThread(wanted, tries: tries + 1)
            }
        }
    }

    /// True once this window shows the thread, or was told to.
    private func press(_ wanted: WantedThread, in window: AXUIElement, tries: Int) -> Bool {
        guard let web = findWebArea(window), let address = url(web), ProjectRow.project(in: address) == wanted.project else { return false }
        if ProjectRow.thread(in: address) == wanted.id { return true }
        var link: AXUIElement?
        var card: AXUIElement?
        var folded: [AXUIElement] = []
        var visited = 0
        func walk(_ el: AXUIElement, depth: Int, heading: Bool) {
            if link != nil || visited > 6000 || depth > 60 { return }
            visited += 1
            let role = string(el, kAXRoleAttribute)
            if role == "AXLink", let to = url(el), ProjectRow.thread(in: to) == wanted.id { link = el; return }
            if role == kAXButtonRole, let label = string(el, kAXTitleAttribute) {
                if heading, ProjectRow.isGroup(label), value(el, kAXExpandedAttribute) as? Bool == false { folded.append(el) }
                // In the project's chat, a thread's card begins with its title.
                if !wanted.title.isEmpty, label.hasPrefix(wanted.title + " ") { card = el }
            }
            for child in children(el) { walk(child, depth: depth + 1, heading: heading || role == "AXHeading") }
        }
        walk(web, depth: 0, heading: false)
        // The list may still be loading: its other places are tried only after a moment.
        if let target = link ?? (tries >= 4 ? card : nil) {
            return AXUIElementPerformAction(target, kAXPressAction as CFString) == .success
        }
        // The thread can be in a part of the list that is folded ("Resolved").
        if tries == 6 { for part in folded { AXUIElementPerformAction(part, kAXPressAction as CFString) } }
        return false
    }

    private func findWebArea(_ root: AXUIElement) -> AXUIElement? {
        var queue = [root]
        var visited = 0
        while !queue.isEmpty, visited < 400 {
            let el = queue.removeFirst()
            visited += 1
            if string(el, kAXRoleAttribute) == "AXWebArea" { return el }
            queue.append(contentsOf: children(el))
        }
        return nil
    }

    // MARK: - Reading the open chat

    /// Many change events arrive while text streams in: one reading pending at a time, and a second
    /// between the end of one and the start of the next (each walks every window of every copy).
    private var scanDue: Date?
    private var lastScanEnd = Date.distantPast

    private func scheduleScan(after requested: TimeInterval = 1.5) {
        let delay = max(requested, 1 - Date().timeIntervalSince(lastScanEnd))
        let due = Date().addingTimeInterval(delay)
        // One reading pending at a time, the sooner one winning.
        if scanWork != nil, let scanDue, scanDue <= due { return }
        scanWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.scanWork = nil
            self?.scanDue = nil
            self?.scan()
        }
        scanWork = work
        scanDue = due
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Every window of the Claude app (it can have several), not just the one in front.
    private func windows(of app: AXUIElement) -> [AXUIElement] {
        let all = (value(app, kAXWindowsAttribute) as? [AXUIElement]) ?? []
        if !all.isEmpty { return all }
        return [element(app, kAXFocusedWindowAttribute) ?? element(app, kAXMainWindowAttribute)].compactMap { $0 }
    }

    /// What one window of the Claude app showed, as read off the main thread.
    private struct Reading {
        let pid: pid_t
        let window: AXUIElement
        let url: String?
        let title: String
        let stop: Bool
        let approval: Bool
        /// It shows an archived Code session (see `isArchivedNote`).
        let archived: Bool
        let links: [String]
        /// Those to projects and their threads.
        let projects: [ProjectLink]
        /// The Threads panel of the project it shows counts threads at work, listed under that heading or folded.
        let threadsAtWork: Bool
        /// What a project's Threads panel shows when a thread is open in it: whether it works, and the panel's
        /// first words (the thread's name).
        let panelStop: Bool
        let panelTitle: String?
        /// How much of the page was looked at, and whether that was all of it.
        let visited: Int
        let whole: Bool
        /// It is its app's focused window.
        let focused: Bool
    }

    private func scan() {
        // One reading at a time; what changes meanwhile is read right after.
        guard !reading else { readAgain = true; return }
        let apps = attached.map { (pid: $0.key, element: $0.value.element) }
        guard !apps.isEmpty else { return }
        let ask = Set(apps.map(\.pid)).subtracting(exposed)
        reading = true
        reader.async { [weak self] in
            guard let self else { return }
            var readings: [Reading] = []
            // How many windows each copy has, when its list of windows could be read.
            var windowCounts: [pid_t: Int] = [:]
            // How many of them had no page to read.
            var webless: [pid_t: Int] = [:]
            for app in apps {
                if ask.contains(app.pid) {
                    AXUIElementSetAttributeValue(app.element, "AXManualAccessibility" as CFString, kCFBooleanTrue)
                }
                let focused = self.element(app.element, kAXFocusedWindowAttribute)
                if let all = self.value(app.element, kAXWindowsAttribute) as? [AXUIElement] { windowCounts[app.pid] = all.count }
                for window in self.windows(of: app.element) {
                    if let r = self.read(window, pid: app.pid, focused: focused.map { CFEqual($0, window) } ?? false) {
                        readings.append(r)
                    } else {
                        webless[app.pid, default: 0] += 1
                    }
                }
            }
            DispatchQueue.main.async { self.finishScan(readings, windowCounts: windowCounts, webless: webless) }
        }
    }

    private func finishScan(_ readings: [Reading], windowCounts: [pid_t: Int], webless: [pid_t: Int]) {
        reading = false
        lastScanEnd = Date()
        guard enabled else { return }
        // What each copy's windows show, from a copy read in full only: a window still loading shows
        // nothing yet, and must not count as closed.
        for (pid, count) in windowCounts where attached[pid] != nil {
            let mine = readings.filter { $0.pid == pid }
            // (A page whose address didn't come with the answer is not known to show nothing. A window with
            // no page at all is one still loading, or, if it stays so two readings running, one that has
            // none: an About window, say.)
            let pageless = webless[pid] ?? 0
            defer { weblessBefore[pid] = pageless }
            guard mine.count + pageless == count, pageless == 0 || weblessBefore[pid] == pageless,
                  mine.allSatisfy({ $0.url != nil }) else { continue }
            let now = Set(mine.compactMap { r in sessionKey(from: r.url).map { "desktop-\($0.id)" } })
            let lists = mine.compactMap { Self.codeList(url: $0.url, title: $0.title, links: $0.links) }
            codeListBy[pid] = lists.isEmpty ? nil : lists.flatMap { $0 }
            // A session that left the windows is told about afresh if one shows it again (its row went).
            for key in (shownBy[pid] ?? []).subtracting(now) { lastKeys[String(key.dropFirst("desktop-".count))] = nil }
            shownBy[pid] = now
        }
        var anyThinking = false
        var projectsFound: [pid_t: Set<String>] = [:]
        for r in readings where attached[r.pid] != nil {
            let (told, working) = applyProjects(r)
            projectsFound[r.pid, default: []].formUnion(told)
            if working { anyThinking = true }
        }
        if dropMissedProjects(found: projectsFound, windowCounts: windowCounts) { anyThinking = true }
        // (A copy of the app that went away while it was being read has nothing to say any more.)
        for r in readings where attached[r.pid] != nil {
            if apply(r) == .thinking { anyThinking = true }
        }
        // A copy that showed no page this time is asked again, and looked at again shortly: it may still
        // have been starting up (or has no window open, and then it stops being asked after a while).
        let shown = Set(readings.map(\.pid))
        exposed = shown
        var lookAgain = false
        for pid in attached.keys where !shown.contains(pid) {
            let tries = exposeTries[pid, default: 0] + 1
            exposeTries[pid] = tries
            if tries <= 20 { lookAgain = true }
        }
        for pid in shown { exposeTries[pid] = 0 }
        if lookAgain {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.scheduleScan() }
        }
        // While any window is thinking, look again every 2 seconds so the end of the answer is noticed. While
        // there is any window to read, every 5: the app doesn't always say that an answer or a project's thread began.
        keepLooking(every: anyThinking ? 2 : readings.isEmpty ? nil : 5)
        if readAgain {
            readAgain = false
            scheduleScan()
        }
        reportShown()
    }

    /// Reads the windows again every so often, or no more.
    private func keepLooking(every seconds: TimeInterval?) {
        guard followUp?.timeInterval != seconds else { return }
        followUp?.invalidate()
        followUp = seconds.map { seconds in
            let timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: true) { [weak self] _ in self?.scheduleScan() }
            timer.tolerance = seconds / 5
            return timer
        }
    }

    /// Walks one window. Runs on `reader`: it touches nothing of the watcher's own state.
    private func read(_ window: AXUIElement, pid: pid_t, focused: Bool) -> Reading? {
        var webArea: AXUIElement?
        var stop = false
        var approval = false
        var archivedNote = false, unarchive = false
        var visited = 0
        var links: [String] = []
        var projects: [ProjectLink] = []
        var group = ""
        var threadsAtWork = false
        var limit = 6000
        // In a project's page: whether what is looked at is in its Threads panel, and what that shows of an open thread.
        var onProject = false, inPanel = false, panelStop = false
        var panelTitle: String?
        func works() { if inPanel { panelStop = true } else { stop = true } }

        func look(at el: AXUIElement) {
            visited += 1
            let role = string(el, kAXRoleAttribute)
            if role == "AXWebArea", webArea == nil {
                webArea = el
                onProject = url(el).flatMap(ProjectRow.project(in:)) != nil
            }
            if inPanel, panelTitle == nil, role == "AXHeading" || role == kAXStaticTextRole {
                panelTitle = [kAXTitleAttribute, kAXValueAttribute].lazy
                    .compactMap { self.string(el, $0) }.compactMap(ProjectRow.threadName(inPanel:)).first
            }
            if role == kAXButtonRole {
                let label = [string(el, kAXDescriptionAttribute), string(el, kAXTitleAttribute)]
                    .compactMap { $0 }.joined(separator: " ").trimmingCharacters(in: .whitespaces)
                if label.range(of: #"\b(stop|interrupt)\b"#, options: [.regularExpression, .caseInsensitive]) != nil { works() }
                let range = NSRange(label.startIndex..., in: label)
                if approvalText.firstMatch(in: label, range: range) != nil { approval = true }
                if label == "Unarchive" { unarchive = true }
            }
            // In a Code session, the prompt box says "⌘↵ to queue" while Claude is working.
            if role == kAXTextAreaRole || role == kAXTextFieldRole,
               let placeholder = string(el, "AXPlaceholderValue"),
               placeholder.range(of: "to queue", options: .caseInsensitive) != nil {
                works()
            }
            // Claude asking you a multiple-choice question shows an "Asking a question" label.
            if role == kAXStaticTextRole || role == kAXButtonRole,
               let text = string(el, kAXValueAttribute) ?? string(el, kAXTitleAttribute) ?? string(el, kAXDescriptionAttribute) {
                if text.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare("Asking a question") == .orderedSame { approval = true }
                if Self.isArchivedNote(text) { archivedNote = true }
            }
            // Sidebar entries are links whose label is "<session title> <status words>", e.g. "Awaiting input".
            if role == "AXLink", let label = string(el, kAXDescriptionAttribute) ?? string(el, kAXTitleAttribute) {
                links.append(label)
                if let address = url(el), ProjectRow.project(in: address) != nil {
                    projects.append(ProjectLink(url: address, label: label, title: firstText(in: el) ?? "", group: group))
                }
            }
            // The Threads panel lists a project's threads under how they stand.
            if role == "AXHeading" {
                group = string(el, kAXTitleAttribute).flatMap { ProjectRow.isGroup($0) ? $0 : nil } ?? ""
                if ProjectRow.countsThreadsAtWork(group) { threadsAtWork = true }
            }
        }
        func walk(_ el: AXUIElement, depth: Int) {
            if visited >= limit || depth > 60 { return }
            let panel = onProject && !inPanel && isThreadsPanel(el)
            if panel { inPanel = true }
            look(at: el)
            for child in children(el) { walk(child, depth: depth + 1) }
            if panel { inPanel = false }
        }
        /// From the end of the page, except that the Threads panel is read in its order: its headings come first.
        func walkBack(_ el: AXUIElement, depth: Int) {
            if visited >= limit || depth > 60 { return }
            if isThreadsPanel(el) { return walk(el, depth: depth) }
            look(at: el)
            group = ""
            for child in children(el).reversed() { walkBack(child, depth: depth + 1) }
        }
        walk(window, depth: 0)
        // A long conversation takes up the whole look, and what tells how it stands comes after it in the page:
        // the prompt box, its Stop button and a project's Threads panel. So the page is looked at from its end too.
        let whole = visited < limit
        if !whole {
            group = ""
            limit += 3000
            walkBack(window, depth: 0)
        }

        guard let web = webArea else { return nil }
        let rawTitle = string(web, kAXTitleAttribute) ?? string(window, kAXTitleAttribute) ?? ""
        let address = url(web)
        // (With no thread open that is known, what works in the panel is the project.)
        let threadOpen = address.flatMap(ProjectRow.thread(in:)) != nil
        return Reading(pid: pid, window: window, url: address, title: rawTitle, stop: stop || panelStop && !threadOpen, approval: approval,
                       archived: archivedNote && unarchive, links: links, projects: projects, threadsAtWork: threadsAtWork,
                       panelStop: panelStop, panelTitle: panelTitle, visited: visited, whole: whole, focused: focused)
    }

    private func isThreadsPanel(_ el: AXUIElement) -> Bool {
        string(el, kAXSubroleAttribute) == "AXTabPanel"
            && (string(el, kAXDescriptionAttribute) ?? string(el, kAXTitleAttribute)) == "Threads"
    }

    /// The first words inside an element.
    private func firstText(in el: AXUIElement, depth: Int = 0) -> String? {
        if string(el, kAXRoleAttribute) == kAXStaticTextRole { return string(el, kAXValueAttribute) }
        guard depth < 6 else { return nil }
        return children(el).lazy.compactMap { self.firstText(in: $0, depth: depth + 1) }.first
    }

    /// Takes in the projects and threads a window tells of (the project it shows is `apply`'s). One is listed
    /// once it works or asks; from then on its row follows it. Returns all it tells of, and whether any is at work.
    private func applyProjects(_ r: Reading) -> (told: Set<String>, working: Bool) {
        let open = r.url.flatMap(ProjectRow.project(in:)).map { "code-\($0)" }
        let openThread = r.url.flatMap(ProjectRow.thread(in:)).map { "code-\($0)" }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier == r.pid && r.focused
        // (The project it shows is told of by its own buttons, even with the sidebar closed.)
        var told = Set([open].compactMap { $0 }.map { "desktop-\($0)" })
        var working = false
        var rows = ProjectRow.rows(from: r.projects)
        for row in rows where row.isThread { threadTitles[row.id] = row.title }
        if let shown = threadShown(in: r, listed: rows) {
            rows.append(shown)
            // An open thread takes the place of the list: how the project's others stand is not known again until
            // the list is back, and they stay as they were.
            told.formUnion(store?.sessions.filter { $0.projectID == open.map { "desktop-\($0)" } }.map(\.id) ?? [])
        }
        for row in rows {
            let id = "desktop-\(row.id)"
            told.insert(id)
            if row.status == .thinking { working = true }
            if row.id == open { continue }
            guard row.status != .done || store?.sessions.contains(where: { $0.id == id }) == true else {
                lastKeys[row.id] = nil // (at work again, it is news: its row may have been removed while it worked)
                continue
            }
            lastSeen[id] = (r.pid, r.window)
            let seen = front && row.id == openThread
            let key = "\(row.status)|\(row.title)|\(seen)"
            guard lastKeys[row.id] != key || (seen && store?.isUnseen(desktopID: id) == true) else { continue }
            lastKeys[row.id] = key
            store?.applyExternal(id: id, status: row.status, title: row.title, url: row.link, source: "Claude app",
                                 dataDir: attached[r.pid]?.dataDir ?? "", account: accountOfCopy[r.pid], seen: seen)
        }
        return (told, working)
    }

    /// The thread open in a project's Threads panel, where its list was.
    private func threadShown(in r: Reading, listed: [ProjectRow]) -> ProjectRow? {
        guard let url = r.url, let thread = ProjectRow.thread(in: url), !listed.contains(where: \.isThread),
              let title = threadTitles["code-\(thread)"] ?? r.panelTitle else { return nil }
        return ProjectRow.open(url, title: title, working: r.panelStop)
    }

    /// A project or thread that was at work and that two readings in a row say nothing of (its project's page was
    /// left, or the sidebar closed): there is no telling how it goes on, so its row leaves until it is seen again.
    /// True while one is waited for.
    private func dropMissedProjects(found: [pid_t: Set<String>], windowCounts: [pid_t: Int]) -> Bool {
        var missed = Set<String>()
        for pid in windowCounts.keys where attached[pid] != nil {
            let now = found[pid] ?? []
            // (A finished one's row stays, told of or not.)
            let gone = (projectsTold[pid] ?? []).subtracting(now).filter { id in
                store?.sessions.contains { $0.id == id && $0.status != .done } == true
            }
            missed.formUnion(gone)
            projectsTold[pid] = now.union(gone.subtracting(projectsMissed))
        }
        let leaving = missed.intersection(projectsMissed)
        projectsMissed = missed.subtracting(leaving)
        if !leaving.isEmpty {
            for id in leaving { lastKeys[String(id.dropFirst("desktop-".count))] = nil }
            store?.removeAll { leaving.contains($0.id) }
        }
        return !projectsMissed.isEmpty
    }

    /// In place of its message box, an archived Code session has a bar: "This session is archived." (or ", which
    /// can happen automatically after…"), maybe with more after it, and an Unarchive button. A window shows an
    /// archived session when it has both: a conversation can have the words, and a notice the button.
    static func isArchivedNote(_ text: String) -> Bool {
        let note = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return note == "This session is archived." || note.hasPrefix("This session is archived. ")
            || note.hasPrefix("This session is archived, ")
    }

    /// Takes one window's reading into the list. On the main thread.
    @discardableResult
    private func apply(_ r: Reading) -> SessionStatus? {
        guard let found = sessionKey(from: r.url) else { return nil }
        let chatID = found.id
        let pid = r.pid
        var stop = r.stop, approval = r.approval
        lastSeen["desktop-\(chatID)"] = (pid, r.window)
        if r.archived {
            // Not listed, and nothing it did last is news. (Unarchived, it is told about afresh.)
            lastKeys[chatID] = nil
            store?.windowShowsArchived("desktop-\(chatID)")
            return .done
        }
        let title = Self.sessionTitle(r.title)

        // The sidebar shows each Code session's state next to its name; use the open session's entry.
        if !title.isEmpty {
            for label in r.links where label == title || label.hasPrefix(title + " ") {
                let rest = String(label.dropFirst(title.count))
                if rest.range(of: "Awaiting input", options: .caseInsensitive) != nil { approval = true }
                if rest.range(of: #"\b(Running|Working|Thinking|In progress)\b"#, options: [.regularExpression, .caseInsensitive]) != nil { stop = true }
            }
        }

        // A project is at work, too, when the sidebar says so (a thread of it can be, with its chat at rest).
        let projectRows = ProjectRow.rows(from: r.projects)
        if let row = projectRows.first(where: { $0.id == chatID }) {
            if row.status == .waiting { approval = true }
            if row.status == .thinking { stop = true }
        }
        // Or when its Threads panel counts some at work that it doesn't list (that part of it is folded). Those
        // it lists have rows of their own, which the project's follows (see `ProjectList.shown`).
        if r.threadsAtWork, !projectRows.contains(where: { $0.isThread && $0.status == .thinking }) { stop = true }

        // A question or approval waiting for you wins over "thinking".
        let status: SessionStatus = approval ? .waiting : (stop ? .thinking : .done)
        // The user is looking at this session when its window is the front one of the front app.
        let seen = NSWorkspace.shared.frontmostApplication?.processIdentifier == pid && r.focused
        let key = "\(status)|\(title)|\(seen)"
        // (Nothing new in the window, but its session was marked unseen after the last look, by its hook: the
        // user is looking at it, so the mark has to go.)
        guard lastKeys[chatID] != key || (seen && store?.isUnseen(desktopID: "desktop-\(chatID)") == true) else { return status }
        lastKeys[chatID] = key
        store?.applyExternal(
            id: "desktop-\(chatID)",
            status: status,
            title: title.isEmpty ? "Claude chat" : title,
            url: found.link,
            source: "Claude app",
            dataDir: attached[pid]?.dataDir ?? "",
            account: accountOfCopy[pid],
            seen: seen
        )
        return status
    }

    /// Which chat or Code session is open, and the claude:// link that opens it again.
    /// Chats: claude.ai/chat/<id> (a documented link). Code sessions, local or cloud: the page's own
    /// address under /code, opened through claude:// the same way.
    private func sessionKey(from url: String?) -> (id: String, link: String)? {
        guard let url, let comps = URLComponents(string: url) else { return nil }
        let path = comps.path
        let isID: (Character) -> Bool = { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }

        if let range = path.range(of: "/chat/") {
            let id = path[range.upperBound...].prefix(while: isID)
            return id.isEmpty ? nil : (String(id), "claude://claude.ai/chat/\(id)")
        }
        // A Code session that runs on this Mac: the app has a link that opens exactly it.
        if path.hasPrefix("/epitaxy") || path.hasPrefix("/code"),
           let part = path.split(separator: "/").first(where: { $0.hasPrefix("local_") }), part.allSatisfy(isID) {
            return ("code-\(part)", SessionStore.desktopSessionLink + part)
        }
        // Code sessions (local or cloud) live at /epitaxy/session_<id> in the desktop app, /code/... on the web.
        if let part = path.split(separator: "/").first(where: { $0.hasPrefix("session_") }), part.allSatisfy(isID) {
            return ("code-\(part)", "claude://claude.ai\(path)")
        }
        // A project of Claude Code: its own chat.
        if let project = ProjectRow.project(in: url) { return ("code-\(project)", ProjectRow.link(project: project)) }
        if path.hasPrefix("/code") {
            guard let last = path.split(separator: "/").last, last != "code", last.allSatisfy(isID) else { return nil }
            return ("code-\(last)", "claude://claude.ai\(path)")
        }
        return nil
    }

    // MARK: - Debug snapshot

    /// Writes what this app can see in the Claude desktop app to ~/Desktop/juggle-debug.txt.
    func saveDebugSnapshot() {
        var out: [String] = []
        let trusted = AXIsProcessTrusted()
        out.append("Accessibility permission: \(trusted)")
        out.append("Watching enabled: \(enabled), connected copies: \(attached.count)")
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID)
        out.append("Claude app (\(Self.bundleID)) copies running: \(apps.count)")
        let others = NSWorkspace.shared.runningApplications
            .compactMap { $0.bundleIdentifier }
            .filter { $0.lowercased().contains("claude") || $0.lowercased().contains("anthropic") }
        out.append("Apps with claude/anthropic in their id: \(others)")

        if trusted { for app in apps {
            out.append("##### Claude app copy, pid \(app.processIdentifier) #####")
            let element = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            let allWindows = windows(of: element)
            out.append("Windows found: \(allWindows.count)")
            for (n, window) in allWindows.enumerated() {
                out.append("=== Window \(n + 1) ===")
                var count = 0
                func dump(_ el: AXUIElement, _ depth: Int) {
                    if count > 4000 || depth > 40 { return }
                    count += 1
                    var parts: [String] = [string(el, kAXRoleAttribute) ?? "?"]
                    if let v = string(el, kAXSubroleAttribute) { parts.append("sub=" + v) }
                    if let v = string(el, kAXDescriptionAttribute), !v.isEmpty { parts.append("desc=" + v) }
                    if let v = string(el, kAXTitleAttribute), !v.isEmpty { parts.append("title=" + String(v.prefix(80))) }
                    if let v = url(el) { parts.append("url=" + v) }
                    if let v = string(el, "AXPlaceholderValue"), !v.isEmpty { parts.append("placeholder=" + String(v.prefix(60))) }
                    if let v = string(el, kAXValueAttribute), !v.isEmpty { parts.append("value=" + String(v.prefix(60))) }
                    out.append(String(repeating: "  ", count: depth) + parts.joined(separator: " | "))
                    for c in children(el) { dump(c, depth + 1) }
                }
                dump(window, 0)
                out.append("Elements listed: \(count)")
                out += whatWasRead(window, pid: app.processIdentifier)
            }
        } }

        let path = (NSHomeDirectory() as NSString).appendingPathComponent("Desktop/juggle-debug.txt")
        try? out.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        NSWorkspace.shared.selectFile(path, inFileViewerRootedAtPath: "")
    }

    /// What Juggle itself makes of a window, for the snapshot.
    private func whatWasRead(_ window: AXUIElement, pid: pid_t) -> [String] {
        guard let r = read(window, pid: pid, focused: false) else { return ["Juggle read: no page"] }
        let listed = ProjectRow.rows(from: r.projects)
        let rows = (listed + [threadShown(in: r, listed: listed)].compactMap { $0 }).map { "  \($0.id) | \($0.status) | \($0.title)" }
        return ["Juggle read: \(r.visited) elements, whole page: \(r.whole), at work: \(r.stop), asks: \(r.approval), "
            + "open thread at work: \(r.panelStop), named: \(r.panelTitle ?? "-"), "
            + "threads at work: \(r.threadsAtWork), project links: \(r.projects.count)"] + rows
    }

    // MARK: - Accessibility helpers

    private func value(_ el: AXUIElement, _ attr: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success ? v : nil
    }

    private func string(_ el: AXUIElement, _ attr: String) -> String? {
        value(el, attr) as? String
    }

    private func element(_ el: AXUIElement, _ attr: String) -> AXUIElement? {
        guard let v = value(el, attr), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        // (A CF type, checked by its type id above.) swiftlint:disable:next force_cast
        return (v as! AXUIElement)
    }

    private func children(_ el: AXUIElement) -> [AXUIElement] {
        (value(el, kAXChildrenAttribute) as? [AXUIElement]) ?? []
    }

    private func url(_ el: AXUIElement) -> String? {
        guard let v = value(el, "AXURL") else { return nil }
        if let url = v as? URL { return url.absoluteString }
        return v as? String
    }
}
