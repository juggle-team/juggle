import AppKit
import ScriptingBridge

extension SessionStore {
    // MARK: - Jumping to a session

    /// Bring the session's window to the front, or open it again if it was closed.
    func jump(to s: Session) {
        // Going to a session is what "seeing" it means.
        if let i = sessions.firstIndex(where: { $0.id == s.id }), sessions[i].unseen {
            var list = sessions
            list[i].unseen = false
            sessions = list
        }
        if let agent = s.agentApp {
            if let chat = s.cursorChatURL {
                // Send the full conversation ID even when Cursor is already running.
                run("/usr/bin/open", ["-b", agent.bundle, chat.absoluteString])
                return
            }
            if agent != .cursor, agentAccessMissing {
                AgentWindowWatcher.requestAccess()
                return
            }
            // A native agent must never fall through to Claude's terminal resume.
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: agent.bundle).first {
                app.activate(options: [])
                agentWatcher?.raise(s.id)
            } else {
                run("/usr/bin/open", ["-b", agent.bundle])
            }
            return
        }
        if s.id.hasPrefix(ChatGPTWatcher.idPrefix) {
            openChatGPT(s.url)
            return
        }
        if s.url.hasPrefix("claude://") {
            // In the Claude desktop app: bring forward the window showing it (right copy of the app, right
            // account); if that window moved on and there's a single copy, its link reopens it.
            let key = s.desktopKey.isEmpty ? s.id : s.desktopKey
            if desktopWatcher?.focus(sessionID: key) == true { return }
            // The window moved on: open it again in the copy that showed it (copies can share a data folder).
            openDesktopLink(s.url, dataDir: s.dataDir, copy: desktopWatcher?.copy(showing: key))
            return
        }
        if s.kind == .web {
            if !s.url.isEmpty, focusChromeTab(url: s.url) { return }
            // No claude.ai tab is open: open it in a new one.
            run("/usr/bin/open", ["-b", "com.google.Chrome"] + (s.url.isEmpty ? [] : [s.url]))
            return
        }
        if s.kind == .desktop {
            openDesktopApp(dataDir: s.dataDir)
            return
        }
        if s.isEditor, !s.cwd.isEmpty {
            // Opening the project folder focuses the existing editor window for it.
            run("/usr/bin/open", ["-b", editorBundle(for: s), s.cwd])
            // Then switch to the session's own Claude tab in that window.
            if s.isEditorTab,
               let id = s.id.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
                let url = "\(s.editorScheme)://anthropic.claude-code/open?session=\(id)"
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                    self?.run("/usr/bin/open", [url])
                }
            }
            return
        }
        // A terminal session. If it's still open, bring its terminal forward.
        let pid = livePID(of: s)
        if let pid, let app = owningApp(of: pid) {
            remember(terminal: app.bundleIdentifier)
            // Its own tab, where the terminal lets us pick one; else the terminal as it is.
            if !focusTerminalTab(of: pid, in: app) { app.activate(options: [.activateAllWindows]) }
            return
        }
        // Running, but under no app we can find from its process (inside tmux or screen, say): the
        // terminal it was started from, as it is.
        if !s.appBundle.isEmpty, pid != nil || s.status != .done,
           let app = NSRunningApplication.runningApplications(withBundleIdentifier: s.appBundle).first {
            app.activate(options: [.activateAllWindows])
            return
        }
        if pid != nil { return } // still running: never start a second one beside it
        resumeInTerminal(s)
    }

    private func editorBundle(for s: Session) -> String {
        if !s.appBundle.isEmpty { return s.appBundle }
        let cursor = "com.todesktop.230313mzl4w4u92", vscode = "com.microsoft.VSCode"
        let cursorRuns = !NSRunningApplication.runningApplications(withBundleIdentifier: cursor).isEmpty
        let vscodeRuns = !NSRunningApplication.runningApplications(withBundleIdentifier: vscode).isEmpty
        return vscodeRuns && !cursorRuns ? vscode : cursor
    }

    /// Brings forward the copy of the Claude desktop app that uses this data folder, or starts it.
    private func openDesktopApp(dataDir: String) {
        let copies = NSRunningApplication.runningApplications(withBundleIdentifier: DesktopWatcher.bundleID)
        let folder = Profiles.real(dataDir)
        // Folders are compared by real path: a copy started on a link to this folder uses it too.
        if let app = copies.first(where: { DesktopWatcher.dataDir(ofPID: $0.processIdentifier) == folder })
            ?? (dataDir.isEmpty ? copies.first : nil) {
            app.activate(options: [.activateAllWindows])
            return
        }
        // No copy uses it: start one on it. (A plain `open` would bring forward whichever copy runs.)
        if dataDir.isEmpty, copies.isEmpty {
            run("/usr/bin/open", ["-b", DesktopWatcher.bundleID])
        } else if dataDir.isEmpty || folder == Profiles.defaultDesktop {
            run("/usr/bin/open", ["-n", "-b", DesktopWatcher.bundleID])
        } else {
            let path = Profiles.shared.launchPath(ofDesktop: folder)
            run("/usr/bin/open", ["-n", "-b", DesktopWatcher.bundleID, "--args", "--user-data-dir=\(path)"])
        }
    }

    /// Opens a claude:// link in the copy of the desktop app that uses this data folder.
    private func openDesktopLink(_ link: String, dataDir: String, copy: pid_t? = nil) {
        let copies = NSRunningApplication.runningApplications(withBundleIdentifier: DesktopWatcher.bundleID)
        let target = copies.first { $0.processIdentifier == copy }
            ?? copies.first { DesktopWatcher.dataDir(ofPID: $0.processIdentifier) == Profiles.real(dataDir) }
        if !dataDir.isEmpty, target == nil, !(copies.isEmpty && Profiles.real(dataDir) == Profiles.defaultDesktop) {
            // The session's copy of the app isn't running (and a link would go to another copy): start it.
            openDesktopApp(dataDir: dataDir)
            return
        }
        if copies.count > 1, let target {
            // macOS hands a link to any one of the running copies, so give it to the right one directly.
            let event = NSAppleEventDescriptor(
                eventClass: AEEventClass(kInternetEventClass), eventID: AEEventID(kAEGetURL),
                targetDescriptor: NSAppleEventDescriptor(processIdentifier: target.processIdentifier),
                returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID)
            )
            event.setParam(NSAppleEventDescriptor(string: link), forKeyword: keyDirectObject)
            if (try? event.sendEvent(options: [.noReply], timeout: 2)) != nil {
                target.activate(options: [.activateAllWindows])
                return
            }
        }
        run("/usr/bin/open", [link])
    }

    /// Claude Code keeps one small file per running session (<config folder>/sessions/<pid>.json).
    func liveSessions(in dirs: [String]) -> [(id: String, pid: pid_t)] {
        var found: [(id: String, pid: pid_t)] = []
        for dir in dirs {
            let folder = URL(fileURLWithPath: dir).appendingPathComponent("sessions")
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for file in files where file.pathExtension == "json" {
                guard let data = try? Data(contentsOf: file),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let id = json["sessionId"] as? String,
                      let pid = (json["pid"] as? NSNumber)?.int32Value,
                      Profiles.runsSession(json) else { continue }
                found.append((id, pid))
            }
        }
        return found
    }

    private func livePID(of s: Session) -> pid_t? {
        let dirs = s.configDir.isEmpty ? HistoryScanner.configDirs() : [s.configDir]
        return liveSessions(in: dirs).first { $0.id == s.id }?.pid
    }

    func remember(terminal bundle: String?) {
        guard let bundle, Self.scriptTerminals.contains(bundle) else { return }
        if UserDefaults.standard.string(forKey: "lastTerminal") != bundle {
            UserDefaults.standard.set(bundle, forKey: "lastTerminal")
        }
    }

    /// The terminal the user works in: where this session ran, else where a Claude Code session runs
    /// right now, else the one used last. Nil when unknown (macOS then picks, which means Terminal).
    private func terminalBundle(for s: Session) -> String? {
        if Self.scriptTerminals.contains(s.appBundle) { return s.appBundle }
        for live in liveSessions(in: HistoryScanner.configDirs()) {
            if let bundle = owningApp(of: live.pid)?.bundleIdentifier, Self.scriptTerminals.contains(bundle) {
                remember(terminal: bundle)
                return bundle
            }
        }
        return UserDefaults.standard.string(forKey: "lastTerminal")
    }

    /// The Claude Code program itself. A shell alias or function named `claude` can be something else.
    private static func claudeBinary() -> String? {
        let home = NSHomeDirectory()
        return ["\(home)/.local/bin/claude", "\(home)/.claude/local/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// The terminal device a process is attached to, e.g. "/dev/ttys012".
    private func terminalDevice(of pid: pid_t) -> String? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0,
              let name = devname(info.kp_eproc.e_tdev, S_IFCHR) else { return nil }
        let device = String(cString: name)
        return device.hasPrefix("tty") ? "/dev/\(device)" : nil
    }

    /// Selects the tab (and window) of iTerm or Terminal in which this process runs, found by its terminal
    /// device. The first time, macOS asks to let Juggle control that terminal.
    private func focusTerminalTab(of pid: pid_t, in app: NSRunningApplication) -> Bool {
        guard let tty = terminalDevice(of: pid),
              tty.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "/") }) else { return false }
        let script: String
        switch app.bundleIdentifier {
        case "com.googlecode.iterm2":
            script = """
            tell application id "com.googlecode.iterm2"
                repeat with w in windows
                    repeat with t in tabs of w
                        repeat with s in sessions of t
                            if (tty of s) is "\(tty)" then
                                select w
                                tell t to select
                                tell s to select
                                activate
                                return "ok"
                            end if
                        end repeat
                    end repeat
                end repeat
            end tell
            return "missing"
            """
        case "com.apple.Terminal":
            script = """
            tell application id "com.apple.Terminal"
                repeat with w in windows
                    repeat with t in tabs of w
                        if (tty of t) is "\(tty)" then
                            set selected tab of w to t
                            set index of w to 1
                            activate
                            return "ok"
                        end if
                    end repeat
                end repeat
            end tell
            return "missing"
            """
        default:
            return false
        }
        return runScript(script, what: "terminal tab lookup") == "ok"
    }

    /// The app whose window the process runs in: the first regular app among its parents.
    private func owningApp(of pid: pid_t) -> NSRunningApplication? {
        var current = pid
        for _ in 0..<12 {
            if let app = NSRunningApplication(processIdentifier: current), app.activationPolicy == .regular {
                return app
            }
            var info = kinfo_proc()
            var size = MemoryLayout<kinfo_proc>.stride
            var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, current]
            guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
            let parent = info.kp_eproc.e_ppid
            if parent <= 1 { return nil }
            current = parent
        }
        return nil
    }

    /// A terminal session that was closed: continue it in a new window or tab of the user's terminal,
    /// under the account (config folder) it belongs to.
    private func resumeInTerminal(_ s: Session) {
        // Only ids that look like Claude Code's are put on a command line.
        guard s.kind == .code, !s.id.isEmpty,
              s.id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { return }
        func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        var lines = ["#!/bin/zsh"]
        if !s.cwd.isEmpty { lines.append("cd \(quoted(s.cwd)) 2>/dev/null") }
        // The account is chosen by the config folder; the default folder means the variable is not set.
        let account = !s.configDir.isEmpty && Profiles.real(s.configDir) != Profiles.defaultCLI
            ? "export CLAUDE_CONFIG_DIR=\(quoted(s.configDir))" : "unset CLAUDE_CONFIG_DIR"
        // The program by its path where we can find it; else `command claude`, which skips aliases and
        // functions. Run through a login zsh, so it has the PATH and settings of their terminal.
        let program = Self.claudeBinary().map(quoted) ?? "command claude"
        lines.append("exec /bin/zsh -lic \(quoted("\(account); exec \(program) --resume \(s.id)"))")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("juggle-resume-\(s.id).command")
        do {
            try lines.joined(separator: "\n").appending("\n").write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
            if let terminal = terminalBundle(for: s),
               NSWorkspace.shared.urlForApplication(withBundleIdentifier: terminal) != nil {
                run("/usr/bin/open", ["-b", terminal, file.path])
            } else {
                run("/usr/bin/open", [file.path])
            }
        } catch {
            NSLog("Juggle: could not prepare the resume command: \(error)")
        }
    }

    /// Brings forward the Chrome tab that shows `url`. Without one, a claude.ai tab goes there (one in the
    /// same part of claude.ai first, then any; windows in front first), rather than a new tab every time.
    /// False when Chrome has no claude.ai tab at all.
    ///
    /// Each running copy of Chrome is asked by its process. Asked by name, a second copy started with a
    /// profile folder of its own (as some tools start one) answers for all of them, with no windows.
    private func focusChromeTab(url: String) -> Bool {
        struct Place { let chrome: SBApplication; let window: SBObject; let tabs: SBElementArray; let urls: [String] }
        var places: [Place] = []
        for copy in NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome") {
            guard let chrome = SBApplication(processIdentifier: copy.processIdentifier) else { continue }
            chrome.timeout = 180 // ticks: 3 seconds (this runs on the main thread)
            for case let window as SBObject in (chrome.value(forKey: "windows") as? SBElementArray) ?? SBElementArray() {
                guard let tabs = window.value(forKey: "tabs") as? SBElementArray,
                      let urls = tabs.value(forKey: "URL") as? [String] else { continue }
                places.append(Place(chrome: chrome, window: window, tabs: tabs, urls: urls))
            }
        }
        func show(_ place: Place, tab i: Int, goTo: String?) {
            if let goTo, let tab = place.tabs.object(at: i) as? SBObject { tab.setValue(goTo, forKey: "URL") }
            place.window.setValue(i + 1, forKey: "activeTabIndex")
            place.window.setValue(1, forKey: "index")
            place.chrome.activate()
        }
        for place in places {
            if let i = place.urls.firstIndex(where: { $0.hasPrefix(url) }) {
                show(place, tab: i, goTo: nil)
                return true
            }
        }
        let area = url.hasPrefix("https://claude.ai/code/") ? "https://claude.ai/code" : "https://claude.ai/chat"
        for wanted in [area, "https://claude.ai/"] {
            for place in places {
                if let i = place.urls.firstIndex(where: { $0.hasPrefix(wanted) }) {
                    show(place, tab: i, goTo: url)
                    return true
                }
            }
        }
        return false
    }

    /// Runs an AppleScript and gives what it returned. It runs on the main thread, so an app that does
    /// not answer is given a few seconds, not AppleScript's two minutes.
    private func runScript(_ source: String, what: String) -> String? {
        var error: NSDictionary?
        let result = NSAppleScript(source: "with timeout of 3 seconds\n\(source)\nend timeout")?.executeAndReturnError(&error)
        if let error { NSLog("Juggle: \(what) failed: \(error)") }
        return result?.stringValue
    }

    func run(_ path: String, _ args: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        try? p.run()
    }
}
