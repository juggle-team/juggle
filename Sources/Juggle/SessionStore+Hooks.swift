import AppKit

extension SessionStore {
    // MARK: - Events from the hook and the Chrome extension

    func handle(body: Data, headers: [String: String]) {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let p = try? decoder.decode(HookPayload.self, from: body) else {
            NSLog("Juggle: could not read hook payload")
            return
        }
        let event = p.hookEventName ?? headers["x-hook-event"] ?? ""
        let now = Date()
        if let chat = Config.trialChat, p.sessionId != chat { return }
        if event == "CursorStatus" {
            handleCursor(p, now: now)
            return
        }
        if Config.trialChat != nil { return }
        if event.hasPrefix("External") { noteExtension(at: now) }

        if event == "ExternalList" {
            mergeExternalList(p)
            return
        }
        if event == "ExternalCode" {
            lastWebCode = p
            mergeWebCode(p)
            return
        }
        if event == "ExternalOpen" {
            applyWebOpen(p)
            return
        }
        // Codex's hook (sessions-hook.sh codex): its sessions are listed from its own files, not as Claude's.
        if headers["x-juggle-source"] == "codex" {
            handleCodex(p, event: event, now: now)
            return
        }
        guard let id = p.sessionId, !id.isEmpty else { return }
        // Version 0.2 of the browser extension named rows after the tab, not the chat, with the tab's
        // title. Until the extension is reloaded it keeps sending them: they are not listed.
        if id.hasPrefix("chrome-") { return }
        // Scripted runs (claude -p, the SDKs) aren't sessions someone sits in.
        if event != "ExternalStatus", (headers["x-entrypoint"] ?? "").lowercased().hasPrefix("sdk") { return }

        switch event {
        case "SessionStart":
            // A session that was just opened: list it before its first message.
            let known = sessions.contains { $0.id == id }
            upsert(id, payload: p, headers: headers, now: now) { s in
                if !known { s.status = .done }
            }
            history.rescanSoon()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.watchExits() }
        case "UserPromptSubmit":
            upsert(id, payload: p, headers: headers, now: now) { s in
                // Until Claude names the session, show the first line of the first message.
                if s.titleSource == .placeholder, let prompt = p.prompt, !Self.titleFrom(prompt).isEmpty {
                    s.title = Self.titleFrom(prompt)
                    s.titleSource = .prompt
                }
                s.status = .thinking
                s.failed = false
            }
            clearLive(id) // (a new turn: what the last one did or asked is over)
            history.rescanSoon()
        case "PreToolUse", "PostToolUse", "PostToolUseFailure":
            toolEvent(event, p, id: id, headers: headers, now: now)
        case "PermissionRequest":
            // Claude Code is about to ask: the exact call, for the ask's words. The status switches when the
            // prompt's Notification comes (an approval given at once never shows).
            var tracker = liveBook.tools[id] ?? ToolTracker()
            tracker.permissionRequested(tool: p.toolName ?? "", input: p.toolInput, at: now)
            liveBook.tools[id] = tracker
        case "Notification":
            switch p.notificationType {
            case "permission_prompt"?, "elicitation_dialog"?, "elicitation_url_dialog"?, "agent_needs_input"?:
                let ask = ask(for: p, id: id, now: now)
                upsert(id, payload: p, headers: headers, now: now) { s in
                    s.status = .waiting
                    s.live = ask
                }
            case "idle_prompt"?:
                // "Finished about a minute ago and nothing typed since": no question. If the session
                // still shows as working, its turn was interrupted (that sends no "Stop"): it is over,
                // and the user, who stopped it, knows.
                settle(id, payload: p, headers: headers, now: now)
            case .some:
                return // signed in, a background agent finished, ...: nothing that waits for the user
            case nil:
                // A Claude Code that does not say which kind. "Claude is waiting for your input" comes
                // about a minute after a turn: not a question, so a finished session stays as it is.
                let msg = (p.message ?? "").lowercased()
                if msg.contains("waiting for your input") {
                    settle(id, payload: p, headers: headers, now: now)
                    return
                }
                let ask = ask(for: p, id: id, now: now)
                upsert(id, payload: p, headers: headers, now: now) { s in
                    s.status = .waiting
                    s.live = ask
                }
            }
        case "Interrupt":
            settle(id, payload: p, headers: headers, now: now)
            // (A denied permission interrupts too: what was asked is over.)
            if sessions.first(where: { $0.id == id })?.status == .waiting {
                update(id, payload: p, headers: headers, now: now) { s in s.status = .done }
            }
            clearLive(id)
        case "Stop":
            update(id, payload: p, headers: headers, now: now) { s in
                s.status = .done
                s.failed = false
            }
            clearLive(id)
            history.rescanSoon() // Claude may have just named or renamed the session
        case "StopFailure":
            // The turn ended on an error (for example the API refused the request).
            update(id, payload: p, headers: headers, now: now, note: Session.failedLabel) { s in
                s.status = .done
                s.failed = true
            }
            clearLive(id)
        case "SessionEnd":
            // Closed (its tab or terminal was closed, or it exited): it leaves the list, pinned or not, and
            // comes back only if it is resumed.
            liveBook.reset(id)
            ended(id, at: now)
        case "ExternalClosed":
            // The last Chrome tab showing a claude.ai chat was closed: the same as above, for a chat.
            ended(id, at: now)
        case "ExternalStatus":
            // A claude.ai tab in Chrome: the extension sends its status, title and URL directly.
            let status: SessionStatus
            switch p.status {
            case "thinking": status = .thinking
            case "waiting": status = .waiting
            default: status = .done
            }
            if staysRemoved(id, status: status) { return }
            // The same chat open in the Claude app has its row already: the tab only tells its status.
            let twin = "desktop-" + id.dropFirst("web-".count)
            if id.hasPrefix("web-"), sessions.contains(where: { $0.id == twin }) {
                upsert(twin, payload: p, headers: headers, now: now, hooked: false, seen: p.visible == true) { s in
                    s.status = status
                }
                return
            }
            upsert(id, payload: p, headers: headers, now: now, hooked: false, seen: p.visible == true) { s in
                s.status = status
                Self.setExternalTitle(&s, p.title ?? "")
                if let u = p.url, u.hasPrefix("https://claude.ai/") { s.url = u }
                if let a = p.account, !a.isEmpty { s.account = a }
                s.sourceOverride = "Chrome"
            }
        default:
            break
        }
    }

    /// A tool call started or ended. What the session is doing goes its own light way (see `noteTool`); the
    /// status only when it changes. A call that ends while the session waits on another call's prompt
    /// doesn't end that wait.
    private func toolEvent(_ event: String, _ p: HookPayload, id: String, headers: [String: String], now: Date) {
        // A question or a plan to approve waits for a person by its nature: it needs you now.
        if event == "PreToolUse", ["AskUserQuestion", "ExitPlanMode"].contains(p.toolName ?? "") {
            var tracker = liveBook.tools[id] ?? ToolTracker()
            _ = tracker.started(id: p.toolUseId, tool: p.toolName ?? "", input: p.toolInput, subagent: false, at: now)
            tracker.asking(p.toolUseId)
            liveBook.tools[id] = tracker
            let ask = LiveWording.ask(tool: p.toolName ?? "", input: p.toolInput)
            upsert(id, payload: p, headers: headers, now: now) { s in
                s.status = .waiting
                s.failed = false
                s.live = ask
            }
            return
        }
        // The main agent moving on means it was answered; a subagent working in the background does not, unless
        // it is the one that asked (see `ToolTracker.endsAsk`).
        let endsAsk = (event == "PreToolUse" && p.agentId == nil)
            || (liveBook.tools[id] ?? ToolTracker()).endsAsk(p.toolUseId, starting: event == "PreToolUse", agent: p.agentId)
        let current = sessions.first { $0.id == id }
        // A working session reports every tool it uses. A report that changes nothing that shows is let
        // pass, so the list is not sorted, drawn and saved again many times a second. (A session counts as
        // stalled after minutes of silence, so its clock need not be exact.)
        let unchanged = current.map { $0.status == .thinking && !$0.failed && now.timeIntervalSince($0.lastUpdate) < 60 } ?? false
        if !unchanged, current?.status != .waiting || endsAsk {
            update(id, payload: p, headers: headers, now: now) { s in
                s.status = .thinking
                s.failed = false
            }
        }
        noteTool(event, p, id: id, now: now)
    }

    /// The Chrome extension's list of the account's recent chats.
    private func mergeExternalList(_ p: HookPayload) {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        var shownElsewhere: Set<String> = []
        let found: [ScannedSession] = (p.sessions ?? []).prefix(300).compactMap { item in
            guard !item.id.isEmpty, item.id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }),
                  let stamp = item.updatedAt,
                  let date = withFraction.date(from: stamp) ?? plain.date(from: stamp) else { return nil }
            // A chat opened in the Claude desktop app is listed from there already: one row for it.
            if sessions.contains(where: { $0.id == "desktop-\(item.id)" }) {
                shownElsewhere.insert("web-\(item.id)")
                return nil
            }
            let title = (item.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return ScannedSession(
                id: "web-\(item.id)",
                title: title.isEmpty ? "New chat" : title,
                titleSource: title.isEmpty ? .placeholder : .claude,
                lastActivity: date,
                account: p.account ?? "",
                sourceOverride: "Chrome",
                url: "https://claude.ai/chat/\(item.id)"
            )
        }
        if !shownElsewhere.isEmpty { sessions.removeAll { shownElsewhere.contains($0.id) } }
        merge(found)
    }

    /// The Chrome extension's list of the account's Claude Code sessions on the web (claude.ai/code),
    /// each with its state. It comes every half minute, so a session's state is kept up to date from it.
    /// `rowsOnly`: only list the sessions it lets in, leaving the states of those listed as they are.
    func mergeWebCode(_ p: HookPayload, rowsOnly: Bool = false) {
        if let v = p.extensionVersion, v != extensionVersion {
            extensionVersion = v
            NSLog("Juggle: Chrome extension %@", v)
            // (Readable with `defaults read io.github.francisziv.juggle chromeExtensionVersion`.)
            UserDefaults.standard.set(v, forKey: "chromeExtensionVersion")
        }
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        var states: [String: (SessionStatus, Bool, Date)] = [:]
        var blocked: Set<String> = [] // the rows whose session the list says is "blocked"
        var shownElsewhere: Set<String> = []
        // The running copy of the desktop app signed in to this account: its cloud Code sessions are that
        // copy's sessions, listed while it runs, as its sessions on disk are.
        let account = p.account ?? ""
        let copies = runningDesktopFolders()
        let cloudCopy = account.isEmpty ? nil : copies.sorted().first { folder in
            var labels = desktopWatcher?.accountsOfCopies(usingFolder: folder) ?? []
            if labels.isEmpty, let known = accounts.byDataDir[folder] { labels = [known] }
            return labels.contains { $0 == account || $0.hasPrefix(account + " · ") }
        }
        let now = Date()
        var finishedOutOfCopy: [String] = []
        let found: [ScannedSession] = (p.sessions ?? []).prefix(300).compactMap { item in
            guard item.id.hasPrefix("session_"), item.id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }),
                  let stamp = item.updatedAt,
                  let date = withFraction.date(from: stamp) ?? plain.date(from: stamp) else { return nil }
            let status: SessionStatus
            // claude.ai's "blocked" also covers a turn that ended with a question in its text, which blocks
            // nothing. Only a real ask (a button to press, a choice to make) is "Needs you", and only a window
            // or tab showing the session can see one: from this list, "blocked" is a finished turn (see `listedStatus`).
            switch item.status {
            case "working": status = .thinking
            default: status = .done
            }
            // A session opened in the Claude desktop app is listed from there already: one row for it.
            if let here = sessions.first(where: { $0.kind != .web && ($0.url.hasSuffix(item.id) || $0.desktopKey.hasSuffix(item.id)) }) {
                shownElsewhere.insert("web-\(item.id)")
                // The copy of the desktop app showing it is signed in to the account claude.ai lists it under.
                desktopWatcher?.learnAccount(account, from: here.desktopKey.isEmpty ? here.id : here.desktopKey)
                // A cloud session no window shows: claude.ai says how it stands (a window, when one shows
                // it, says so itself). Finished and of no running copy, it was only listed for its work.
                if Self.isCloudCode(here), !desktopShown.contains(here.id),
                   here.desktopKey.isEmpty || !desktopShown.contains(here.desktopKey) {
                    if status == .done, !inRunningCopy(here, copies) {
                        finishedOutOfCopy.append(here.id)
                    } else {
                        states[here.id] = (status, item.status == "failed", date)
                        if item.status == "blocked" { blocked.insert(here.id) }
                    }
                }
                return nil
            }
            let title = (item.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !webOpen.contains("web-\(item.id)") {
                // Not in a tab: listed as a session of the desktop copy on this account (last 24 hours), or not at all.
                guard let cloudCopy, now.timeIntervalSince(date) < reach.age else { return nil }
                let id = "desktop-code-\(item.id)"
                states[id] = (status, item.status == "failed", date)
                if item.status == "blocked" { blocked.insert(id) }
                return ScannedSession(
                    id: id,
                    title: title.isEmpty ? "New session" : title,
                    titleSource: title.isEmpty ? .placeholder : .claude,
                    lastActivity: date,
                    account: account,
                    sourceOverride: "Claude app",
                    url: "claude://claude.ai/epitaxy/\(item.id)",
                    dataDir: cloudCopy,
                    status: status // (listed as it stands at once: "In Use" lists only a session at work)
                )
            }
            // (Its tab says itself when it asks something; the list's finished turn would undo that.)
            if item.status != "blocked" { states["web-\(item.id)"] = (status, item.status == "failed", date) }
            webCodeHeard["web-\(item.id)"] = Date()
            return ScannedSession(
                id: "web-\(item.id)",
                title: title.isEmpty ? "New session" : title,
                titleSource: title.isEmpty ? .placeholder : .claude,
                lastActivity: date,
                account: p.account ?? "",
                sourceOverride: "Chrome",
                url: "https://claude.ai/code/\(item.id)",
                status: status
            )
        }
        if !shownElsewhere.isEmpty { sessions.removeAll { shownElsewhere.contains($0.id) } }
        for id in finishedOutOfCopy { close(id, at: now) }
        merge(found)
        if rowsOnly { return }

        // A cloud session claude.ai no longer lists, however old, was deleted or archived: it leaves, pin
        // and all, unless a window of the desktop app shows it this moment. (Only from a whole list: one
        // page of it may leave some out. One that only got old leaves the way the others do, keeping its pin.)
        if !account.isEmpty, p.complete == true, let all = p.allIds {
            let ids = Set(all.map { "desktop-code-\($0)" })
            let gone = Set(sessions.lazy.filter { s in
                s.id.hasPrefix("desktop-code-session_") && !ids.contains(s.id) && !self.desktopShown.contains(s.id)
                    && (s.account == account || s.account.hasPrefix(account + " · "))
            }.map(\.id))
            if !gone.isEmpty {
                sessions.removeAll { gone.contains($0.id) }
                for id in gone { savedPins[Self.pinKey(id)] = nil }
                scheduleSave()
            }
        }

        var list = sessions
        var notices: [Session] = []
        for i in list.indices {
            var s = list[i]
            guard let (listed, failed, date) = states[s.id] else { continue }
            let status = Self.listedStatus(listed, blocked: blocked.contains(s.id), activity: date, current: s)
            let before = s.status
            if s.status != status || s.failed != failed {
                s.status = status
                s.failed = failed
                s.since = max(s.since, date)
                s.lastUpdate = max(s.lastUpdate, date)
            }
            // Only news is announced: what Juggle hears first is how things stand, not something that happened.
            if Self.markStopped(&s, before: before), heardFrom.contains(s.id) { notices.append(s) }
            heardFrom.insert(s.id)
            if p.seen.map({ "web-\($0)" }) == s.id { s.unseen = false }
            list[i] = s
        }
        let result = sorted(list)
        if result != sessions { sessions = result }
        for s in notices { onNotice?(s, s.statusLabel) }
    }

    /// Chat titles come from Claude; "New chat" is only a stand-in until the chat has one.
    static func setExternalTitle(_ s: inout Session, _ raw: String) {
        let title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let isStandIn = title.isEmpty || ["claude", "claude chat", "new chat"].contains(title.lowercased())
        if !isStandIn {
            s.title = title
            s.titleSource = .claude
        } else if s.title.isEmpty {
            s.title = "New chat"
        }
    }

    /// `seen`: the user is looking at the session right now, so its changes aren't "unseen".
    func upsert(_ id: String, payload p: HookPayload, headers: [String: String], now: Date,
                hooked: Bool = true, seen: Bool = false, _ change: (inout Session) -> Void) {
        dismissed[id] = nil
        var list = sessions
        var s: Session
        let index = list.firstIndex { $0.id == id }
        if let index {
            s = list[index]
        } else {
            s = Session(id: id, title: "", cwd: p.cwd ?? "", appBundle: "", termProgram: "",
                        status: .thinking, since: now, lastUpdate: now)
            s.pinned = takePin(id)
        }
        if hooked { fill(&s, from: p, headers: headers) }

        let before = s.status
        let liveBefore = s.live
        change(&s)
        if s.status != before { s.since = now }
        // A new state ends what the old one asked or did (unless this change says what the new one asks).
        if s.status != before, s.live == liveBefore { s.live = nil }
        s.lastUpdate = now
        if s.title.isEmpty { s.title = s.project.isEmpty ? "Claude session" : s.project }
        let stopped = Self.markStopped(&s, before: index == nil ? nil : before)
        if seen { s.unseen = false }

        if let index { list[index] = s } else { list.append(s) }
        sessions = sorted(list)
        if stopped, hooked || heardFrom.contains(s.id) { onNotice?(s, s.status.label) }
        if !hooked { heardFrom.insert(s.id) }
    }

    /// What a hook event says about where its session runs. A session first listed from disk has none of it
    /// yet: its first hook event fills it in.
    private func fill(_ s: inout Session, from p: HookPayload, headers: [String: String]) {
        s.hooked = true
        if s.cwd.isEmpty, let cwd = p.cwd { s.cwd = cwd }
        if s.appBundle.isEmpty, let b = headers["x-app-bundle"], !b.isEmpty { s.appBundle = b }
        remember(terminal: headers["x-app-bundle"])
        if s.termProgram.isEmpty, let t = headers["x-term-program"], !t.isEmpty { s.termProgram = t }
        if let e = headers["x-entrypoint"], !e.isEmpty { s.entrypoint = e }
        if let path = p.transcriptPath, let range = path.range(of: "/projects/", options: .backwards) {
            s.configDir = Profiles.shared.saw(.cli, String(path[..<range.lowerBound]))
            if s.account.isEmpty { s.account = accounts.byConfigDir[s.configDir] ?? "" }
        }
    }

    /// The session's turn is over without an answer to announce (the user interrupted it): a working
    /// session becomes a finished one, quietly. Any other is left as it is.
    private func settle(_ id: String, payload p: HookPayload, headers: [String: String], now: Date) {
        guard let i = sessions.firstIndex(where: { $0.id == id }), sessions[i].status == .thinking else { return }
        var list = sessions
        fill(&list[i], from: p, headers: headers)
        list[i].status = .done
        list[i].failed = false
        list[i].since = now
        list[i].lastUpdate = now
        list[i].live = nil
        sessions = sorted(list)
    }

    private func update(_ id: String, payload p: HookPayload, headers: [String: String], now: Date,
                        note: String? = nil, _ change: (inout Session) -> Void) {
        guard let i = sessions.firstIndex(where: { $0.id == id }) else { return }
        var list = sessions
        var s = list[i]
        fill(&s, from: p, headers: headers)
        let before = s.status
        let liveBefore = s.live
        change(&s)
        if s.status != before { s.since = now }
        if s.status != before, s.live == liveBefore { s.live = nil }
        s.lastUpdate = now
        let stopped = Self.markStopped(&s, before: before)
        list[i] = s
        sessions = sorted(list)
        if stopped { onNotice?(s, note ?? s.status.label) }
    }

    /// True when the session just stopped working: it now needs the user, or it was running and ended.
    /// Such a session is marked unseen until the user goes to it; one that is working again was clearly seen.
    /// `before` is nil for a session that was just added to the list.
    static func markStopped(_ s: inout Session, before: SessionStatus?) -> Bool {
        let nowWaiting = s.status == .waiting && before != .waiting
        let finished = s.status == .done && before == .thinking
        if nowWaiting || finished {
            s.unseen = true
            return true
        }
        if s.status == .thinking { s.unseen = false }
        return false
    }

    /// The state claude.ai's list of Code sessions gives a row. Its "blocked" says only that the turn is over and
    /// waits for the user, with a real ask or with a question in its text. A row a window saw asking keeps its
    /// ask while the session has done nothing since (turned to done, it would be asked anew, and announced again,
    /// the next time a window shows it). Activity after the ask began means it was answered: the list wins.
    static func listedStatus(_ listed: SessionStatus, blocked: Bool, activity: Date, current: Session) -> SessionStatus {
        let sameAsk = activity <= current.since.addingTimeInterval(askClockSlack)
        return blocked && current.status == .waiting && sameAsk ? .waiting : listed
    }

    /// How far claude.ai's clock, and its stamp for the turn that asked, may run ahead of the moment a window
    /// here saw the ask. (Answering and a whole new turn take longer than this.)
    static let askClockSlack: TimeInterval = 10
}
