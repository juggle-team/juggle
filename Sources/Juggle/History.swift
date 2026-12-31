import Foundation

/// A session found on this Mac (or listed by the Chrome extension), with what Claude itself recorded about it.
struct ScannedSession {
    var id: String
    var title: String
    var titleSource: TitleSource
    /// The user gave it its name (/rename).
    var renamed = false
    /// Its latest messages, to name it by (see `TitleRefresher`).
    var talk = Talk()
    var cwd: String = ""
    var entrypoint: String = ""
    var lastActivity: Date
    var account: String = ""
    var sourceOverride: String = ""
    var url: String = ""
    var desktopKey: String = ""
    var configDir: String = ""
    var dataDir: String = ""
    /// Claude Code says this session is working right now.
    var busy = false
    /// Claude Code says this session is running and idle (not working), since this moment.
    var idleSince: Date?
    /// How it stands when it is first listed, when its source says (claude.ai's list of Code sessions).
    var status: SessionStatus = .done
}

/// Which account each place belongs to, by the name shown in the list (the account's email address).
struct AccountBook {
    /// Claude Code config folder (by real path, whatever it is called) → account.
    var byConfigDir: [String: String] = [:]
    /// Claude desktop app data folder (one per copy of the app) → account.
    var byDataDir: [String: String] = [:]
}

/// Lists sessions from what Claude already keeps on this Mac, in every profile `Profiles` knows (those of the
/// last 24 hours, and running ones however old):
/// - Claude Code transcripts: <config folder>/projects/<project>/<session id>.jsonl
/// - the Claude desktop app's records of its Code and Cowork sessions:
///   <data folder>/{claude-code-sessions,local-agent-mode-sessions}/<account>/<org>/local_*.json
/// Titles are the ones Claude wrote there. Nothing is changed in these files, and whole transcripts are never read:
/// only the first and last part of each, and only when the file changed.
final class HistoryScanner {
    /// Called on the main thread after every scan: the sessions found, the accounts, and the sessions the desktop
    /// app's records say are archived (see `archivedIDs`).
    var onResult: (([ScannedSession], AccountBook, Set<String>) -> Void)?

    private let queue = DispatchQueue(label: "Juggle.History", qos: .utility)
    /// How far back a look reaches: sessions active longer ago are left out (`SessionStore.reach`). Main thread.
    var maxAge: TimeInterval = SessionReach.standard.age
    private var timer: Timer?
    private var soon: DispatchWorkItem?
    // Used on `queue` only.
    private var transcripts: [String: (modified: Date, info: TranscriptInfo)] = [:]
    private var accountFiles: [String: (modified: Date, account: Account?)] = [:]

    func start() {
        scan()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.scan() }
    }

    /// Something just happened in a session (a hook fired): look again shortly, once.
    func rescanSoon(after requested: TimeInterval = 2) {
        let delay = max(requested, 1 - Date().timeIntervalSince(lastScanEnd))
        let due = Date().addingTimeInterval(delay)
        // One pending look at a time, the sooner one winning.
        if soon != nil, let soonDue, soonDue <= due { return }
        soon?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.soon = nil
            self?.soonDue = nil
            self?.scan()
        }
        soon = work
        soonDue = due
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
    private var soonDue: Date?

    /// One look at a time, and a second between the end of one and the start of the next: changes come in
    /// bursts, and each look reads every profile.
    private var scanning = false
    private var scanAgain = false
    private var lastScanEnd = Date.distantPast

    private func scan() {
        guard !scanning else { scanAgain = true; return }
        scanning = true
        let maxAge = maxAge // (read here, on the main thread)
        queue.async { [weak self] in
            guard let self else { return }
            let (found, book, archived) = self.collect(maxAge: maxAge)
            DispatchQueue.main.async {
                self.scanning = false
                self.lastScanEnd = Date()
                self.onResult?(found, book, archived)
                if self.scanAgain {
                    self.scanAgain = false
                    self.rescanSoon(after: 0)
                }
            }
        }
    }

    // MARK: - Where to look

    /// Claude Code config folders, by real path: every one Juggle has seen in use (see `Profiles`).
    static func configDirs() -> [String] { Profiles.shared.cliFolders() }

    /// Data folders of the Claude desktop app, by real path: every one Juggle has seen in use.
    private static func desktopDataDirs() -> [String] { Profiles.shared.desktopFolders() }

    // MARK: - One scan

    private struct Account: Equatable {
        var accountID: String
        var orgID: String
        var email: String
        var orgName: String
    }

    /// A session before its account is given a name.
    private struct Raw {
        var session: ScannedSession
        var accountID = ""
        var orgID = ""
    }

    /// The ids an archived session of the desktop app can be listed under, from the app's record of it: Claude
    /// Code's id and the app's own. Empty when the record doesn't say it is archived.
    static func archivedIDs(record: [String: Any], localID: String) -> Set<String> {
        guard record["isArchived"] as? Bool == true else { return [] }
        let cliID = record["cliSessionId"] as? String ?? ""
        return cliID.isEmpty ? [localID] : [cliID, localID]
    }

    private func collect(maxAge: TimeInterval) -> ([ScannedSession], AccountBook, Set<String>) {
        Profiles.shared.lookAtRunningIfDue()
        let cutoff = Date().addingTimeInterval(-maxAge)
        var known: [Account] = []
        var dirAccount: [String: Account] = [:]
        var raws: [String: Raw] = [:]
        var hidden = Set<String>() // archived in the desktop app
        var livePaths = Set<String>()
        var busy = Set<String>()
        var idle: [String: Date] = [:]
        var running = Set<String>()

        // Claude Code: one transcript per session.
        for dir in Self.configDirs() {
            if let account = self.account(ofConfigDir: dir) {
                known.append(account)
                dirAccount[dir] = account
            }
            // Claude Code keeps a small file per running session, with whether it is working right now.
            for file in Self.children(of: URL(fileURLWithPath: dir).appendingPathComponent("sessions"))
            where file.pathExtension == "json" {
                guard let record = Self.json(file), let id = record["sessionId"] as? String,
                      Profiles.runsSession(record) else { continue }
                running.insert(id)
                if record["status"] as? String == "busy" { busy.insert(id) }
                if record["status"] as? String == "idle", let ms = record["statusUpdatedAt"] as? Double {
                    idle[id] = Date(timeIntervalSince1970: ms / 1000)
                }
            }
            let projects = URL(fileURLWithPath: dir).appendingPathComponent("projects")
            for project in Self.children(of: projects) where project.hasDirectoryPath {
                for file in Self.children(of: project) where file.pathExtension == "jsonl" {
                    let id = file.deletingPathExtension().lastPathComponent
                    // (A session still open is read however long ago it last did something.)
                    guard !id.hasPrefix("agent-"), let modified = Self.modified(file),
                          modified > cutoff || running.contains(id) else { continue }
                    livePaths.insert(file.path)
                    let info: TranscriptInfo
                    if let cached = transcripts[file.path], cached.modified == modified {
                        info = cached.info
                    } else {
                        info = TranscriptInfo.read(file, before: transcripts[file.path]?.info.talk ?? Talk())
                        transcripts[file.path] = (modified, info)
                    }
                    // Not sessions someone sat in: scripted runs (claude -p, the SDKs) and empty files.
                    if info.entrypoint.lowercased().hasPrefix("sdk") || (info.title.isEmpty && !info.hasPrompt) { continue }
                    if let other = raws[id], other.session.lastActivity >= modified { continue }
                    var raw = Raw(session: ScannedSession(
                        id: id, title: info.title, titleSource: info.titleSource, renamed: info.renamed, talk: info.talk, cwd: info.cwd,
                        entrypoint: info.entrypoint, lastActivity: modified, configDir: dir
                    ))
                    raw.accountID = info.accountID
                    raw.orgID = info.orgID
                    raws[id] = raw
                }
            }
        }
        transcripts = transcripts.filter { livePaths.contains($0.key) }

        // The desktop app: its own record of each Code and Cowork session, with the title it shows.
        var dataDirAccount: [String: (accountID: String, orgID: String)] = [:]
        for dataDir in Self.desktopDataDirs() {
            if let config = Self.json(URL(fileURLWithPath: dataDir).appendingPathComponent("config.json")),
               let accountID = config["lastKnownAccountUuid"] as? String {
                dataDirAccount[dataDir] = (accountID, config["lastActiveOrgUuid"] as? String ?? "")
            }
            for (folder, isCowork) in [("claude-code-sessions", false), ("local-agent-mode-sessions", true)] {
                let root = URL(fileURLWithPath: dataDir).appendingPathComponent(folder)
                for accountDir in Self.children(of: root) where accountDir.hasDirectoryPath {
                    for orgDir in Self.children(of: accountDir) where orgDir.hasDirectoryPath {
                        let accountID = accountDir.lastPathComponent, orgID = orgDir.lastPathComponent
                        let files = Self.children(of: orgDir)
                            .filter { $0.lastPathComponent.hasPrefix("local_") && $0.pathExtension == "json" }
                        // Cowork records carry the account's email: one of them is enough to learn it.
                        if isCowork, !known.contains(where: { $0.accountID == accountID && $0.orgID == orgID }),
                           let newest = files.max(by: { (Self.modified($0) ?? .distantPast) < (Self.modified($1) ?? .distantPast) }),
                           let email = Self.json(newest)?["emailAddress"] as? String, !email.isEmpty {
                            known.append(Account(accountID: accountID, orgID: orgID, email: email, orgName: ""))
                        }
                        for file in files {
                            guard let modified = Self.modified(file), modified > cutoff,
                                  let record = Self.json(file) else { continue }
                            let localID = record["sessionId"] as? String ?? file.deletingPathExtension().lastPathComponent
                            let cliID = record["cliSessionId"] as? String ?? ""
                            let id = cliID.isEmpty ? localID : cliID
                            let archived = Self.archivedIDs(record: record, localID: localID)
                            if !archived.isEmpty {
                                hidden.formUnion(archived)
                                continue
                            }
                            var last = modified
                            if let ms = (record["lastActivityAt"] as? NSNumber)?.doubleValue, ms > 0 {
                                last = Date(timeIntervalSince1970: ms / 1000)
                            }
                            guard last > cutoff else { continue }
                            let title = (record["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                            var raw = raws[id] ?? Raw(session: ScannedSession(
                                id: id, title: "", titleSource: .placeholder, lastActivity: last
                            ))
                            if !title.isEmpty {
                                raw.session.title = title
                                raw.session.titleSource = .claude
                                // (The app writes its own names as custom ones too: they can't be told apart.)
                                raw.session.renamed = false
                            } else if raw.session.title.isEmpty {
                                raw.session.title = isCowork ? "Cowork session" : ""
                            }
                            if raw.session.cwd.isEmpty, !isCowork { raw.session.cwd = record["cwd"] as? String ?? "" }
                            raw.session.lastActivity = max(raw.session.lastActivity, last)
                            raw.session.sourceOverride = "Claude app"
                            // A Code session of the app has a link that opens exactly it (Cowork has none we know).
                            if !isCowork, localID.range(of: "^local_[A-Za-z0-9-]{1,64}$", options: .regularExpression) != nil {
                                raw.session.url = SessionStore.desktopSessionLink + localID
                                raw.session.desktopKey = "desktop-code-\(localID)"
                            }
                            raw.session.dataDir = dataDir
                            raw.accountID = accountID
                            raw.orgID = orgID
                            raws[id] = raw
                        }
                    }
                }
            }
        }

        // Give every account its name. Usually the email; if one email is in two organizations, add which.
        let names = Self.names(for: known)
        func name(_ accountID: String, _ orgID: String) -> String? {
            if accountID.isEmpty { return nil }
            return names["\(accountID)|\(orgID)"] ?? known.first { $0.accountID == accountID }.flatMap { names["\($0.accountID)|\($0.orgID)"] }
        }

        var book = AccountBook()
        for (dir, account) in dirAccount { book.byConfigDir[dir] = name(account.accountID, account.orgID) ?? "" }
        // Two config folders signed in to the same account are still two places to the user (one per
        // `claude-…` command): their groups are told apart by the folder's name.
        var perFolder: [String: String] = [:]
        for (_, dirs) in Dictionary(grouping: book.byConfigDir.filter { !$0.value.isEmpty }, by: \.value) where dirs.count > 1 {
            for (dir, account) in dirs {
                var folder = (dir as NSString).lastPathComponent
                if folder.hasPrefix(".") { folder.removeFirst() }
                perFolder[dir] = "\(account) · \(folder)"
            }
        }
        for (dir, label) in perFolder { book.byConfigDir[dir] = label }
        for dataDir in Self.desktopDataDirs() {
            let ids = dataDirAccount[dataDir]
            // An account we can't name is told apart by its folder ("Claude", "Claude-Second").
            book.byDataDir[dataDir] = ids.flatMap { name($0.accountID, $0.orgID) } ?? (dataDir as NSString).lastPathComponent
        }

        let found: [ScannedSession] = raws.values.compactMap { raw in
            if hidden.contains(raw.session.id) { return nil }
            var s = raw.session
            s.busy = busy.contains(s.id)
            s.idleSince = idle[s.id]
            s.account = (s.dataDir.isEmpty ? perFolder[s.configDir] : nil)
                ?? name(raw.accountID, raw.orgID)
                ?? (s.dataDir.isEmpty ? nil : book.byDataDir[s.dataDir])
                ?? book.byConfigDir[s.configDir]
                ?? ""
            return s
        }
        return (found, book, hidden)
    }

    private static func names(for accounts: [Account]) -> [String: String] {
        var unique: [Account] = []
        for a in accounts where !a.email.isEmpty && !unique.contains(where: { $0.accountID == a.accountID && $0.orgID == a.orgID }) {
            unique.append(a)
        }
        var result: [String: String] = [:]
        for a in unique {
            let sameEmail = unique.filter { $0.email.caseInsensitiveCompare(a.email) == .orderedSame }
            let shared = Set(sameEmail.map(\.orgID)).count > 1
            result["\(a.accountID)|\(a.orgID)"] = shared && !a.orgName.isEmpty ? "\(a.email) (\(a.orgName))" : a.email
        }
        return result
    }

    /// The account signed in to a Claude Code config folder. Claude Code keeps it in `.claude.json`:
    /// inside the folder, or in the home folder for the default ~/.claude.
    private func account(ofConfigDir dir: String) -> Account? {
        // (The default folder keeps its account in the home folder, not in itself.)
        let candidates = Profiles.shared.accountFiles(ofConfigDir: dir)
        for path in candidates {
            let url = URL(fileURLWithPath: path)
            guard let modified = Self.modified(url) else { continue }
            let account: Account?
            if let cached = accountFiles[path], cached.modified == modified {
                account = cached.account
            } else {
                let oauth = Self.json(url)?["oauthAccount"] as? [String: Any]
                account = (oauth?["accountUuid"] as? String).map {
                    Account(accountID: $0,
                            orgID: oauth?["organizationUuid"] as? String ?? "",
                            email: oauth?["emailAddress"] as? String ?? "",
                            orgName: oauth?["organizationName"] as? String ?? "")
                }
                accountFiles[path] = (modified, account)
            }
            if let account, !account.email.isEmpty { return account }
        }
        return nil
    }

    // MARK: - File helpers

    private static func children(of folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey]
        )) ?? []
    }

    private static func modified(_ url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    private static func json(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}

/// What we take from a Claude Code transcript.
struct TranscriptInfo {
    var title = ""
    var titleSource = TitleSource.placeholder
    /// The title is the user's own (/rename).
    var renamed = false
    /// The latest messages.
    var talk = Talk()
    var cwd = ""
    var entrypoint = ""
    var accountID = ""
    var orgID = ""
    /// The user wrote at least one message.
    var hasPrompt = false

    /// Reads the first 128 KB and the last 512 KB of the transcript: enough for the session's folder and
    /// account (written at the start) and for its title (Claude rewrites it as the session goes on).
    /// `before`: the messages the last look found (a long turn can push them out of the part that is read).
    static func read(_ url: URL, before: Talk = Talk()) -> TranscriptInfo {
        var info = TranscriptInfo()
        info.talk = before
        var lastReply: Substring?
        guard let handle = try? FileHandle(forReadingFrom: url) else { return info }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let headSize: UInt64 = 128 << 10, tailSize: UInt64 = 512 << 10

        var customTitle = "", aiTitle = "", firstPrompt = "", lastPrompt = ""
        func take(from offset: UInt64, count: UInt64) {
            guard count > 0, (try? handle.seek(toOffset: offset)) != nil,
                  let data = try? handle.read(upToCount: Int(count)) else { return }
            // A cut-off first or last line simply fails to parse and is skipped.
            for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
                let isUser = line.contains("\"type\":\"user\"")
                if !isUser, line.contains("\"type\":\"assistant\""), line.contains("\"type\":\"text\""),
                   !line.contains("\"isSidechain\":true") { lastReply = line }
                let wanted = line.contains("-title\"") || line.contains("\"session-owner\"")
                    || line.contains("\"last-prompt\"")
                    || (info.cwd.isEmpty && line.contains("\"cwd\""))
                    || (isUser && (firstPrompt.isEmpty || !line.contains("\"tool_result\"")))
                guard wanted, let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
                else { continue }
                switch object["type"] as? String {
                case "custom-title": customTitle = object["customTitle"] as? String ?? customTitle
                case "ai-title": aiTitle = object["aiTitle"] as? String ?? aiTitle
                case "last-prompt": lastPrompt = object["lastPrompt"] as? String ?? lastPrompt
                case "session-owner":
                    info.accountID = object["accountUuid"] as? String ?? info.accountID
                    info.orgID = object["organizationUuid"] as? String ?? info.orgID
                case "user":
                    if object["isMeta"] as? Bool != true, object["isSidechain"] as? Bool != true,
                       let text = Self.text(of: object["message"]) {
                        if firstPrompt.isEmpty { firstPrompt = text }
                        if object["isCompactSummary"] as? Bool != true, !text.hasPrefix("[Request interrupted") {
                            info.talk.add(id: object["uuid"] as? String ?? "", at: object["timestamp"] as? String ?? "", text)
                        }
                    }
                default: break
                }
                if info.cwd.isEmpty, let cwd = object["cwd"] as? String { info.cwd = cwd }
                if info.entrypoint.isEmpty, let e = object["entrypoint"] as? String { info.entrypoint = e }
            }
        }
        take(from: 0, count: min(size, headSize))
        if size > headSize {
            let count = min(size - headSize, tailSize)
            take(from: size - count, count: count)
        }

        if let lastReply, let object = try? JSONSerialization.jsonObject(with: Data(lastReply.utf8)) as? [String: Any],
           let text = Self.text(of: object["message"]) {
            info.talk.reply = String(text.prefix(Talk.replyLength))
        }

        info.hasPrompt = !firstPrompt.isEmpty || !lastPrompt.isEmpty
        // The name the user gave it (/rename), else Claude's, else the first message until there is a name.
        if !customTitle.isEmpty {
            info.title = customTitle
            info.renamed = true
            info.titleSource = .claude
        } else if !aiTitle.isEmpty {
            info.title = aiTitle
            info.titleSource = .claude
        } else if info.hasPrompt {
            info.title = SessionStore.titleFrom(firstPrompt.isEmpty ? lastPrompt : firstPrompt)
            info.titleSource = .prompt
        }
        return info
    }

    /// The text the user typed (or Claude wrote), or nil for lines that hold none (tool results, command output).
    private static func text(of message: Any?) -> String? {
        guard let message = message as? [String: Any] else { return nil }
        var text: String?
        if let content = message["content"] as? String {
            text = content
        } else if let parts = message["content"] as? [[String: Any]] {
            text = parts.lazy.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }
                .first { !$0.hasPrefix("<") }
        }
        guard let clean = text?.trimmingCharacters(in: .whitespacesAndNewlines), !clean.isEmpty,
              !clean.hasPrefix("<") else { return nil }
        return clean
    }
}
