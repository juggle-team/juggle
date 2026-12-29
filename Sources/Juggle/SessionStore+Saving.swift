import AppKit

extension SessionStore {
    // MARK: - Remembering the list between restarts

    private struct Saved: Codable {
        var sessions: [Session]
        var dismissed: [String: Date]
        /// Pinned sessions, open or not (a pin waits for its session to open again). Optional for older lists.
        var pins: [String]?
        /// When each pin of a closed session started waiting. Optional for older lists.
        var pinsWaiting: [String: Date]?

        init(sessions: [Session], dismissed: [String: Date], pins: [String], pinsWaiting: [String: Date]) {
            self.sessions = sessions
            self.dismissed = dismissed
            self.pins = pins
            self.pinsWaiting = pinsWaiting
        }

        /// One session this build cannot read (written by a newer one, say) costs that session, not
        /// the whole list with its pins and removals.
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            sessions = try container.decode([Lenient].self, forKey: .sessions).compactMap(\.session)
            dismissed = (try? container.decode([String: Date].self, forKey: .dismissed)) ?? [:]
            pins = try? container.decode([String].self, forKey: .pins)
            pinsWaiting = try? container.decode([String: Date].self, forKey: .pinsWaiting)
        }

        private struct Lenient: Decodable {
            let session: Session?
            init(from decoder: Decoder) throws { session = try? Session(from: decoder) }
        }
    }

    private static var stateURL: URL {
        Config.dataFolder.appendingPathComponent("state.json")
    }

    func load(cursorRunning: Bool = !NSRunningApplication.runningApplications(withBundleIdentifier: AgentApp.cursor.bundle).isEmpty) {
        guard let data = try? Data(contentsOf: Self.stateURL) else { return }
        guard let saved = try? JSONDecoder().decode(Saved.self, from: data) else {
            // Not readable at all: set it aside instead of saving a fresh list over it.
            let aside = Self.stateURL.deletingLastPathComponent().appendingPathComponent("state.bad.json")
            _ = try? FileManager.default.replaceItemAt(aside, withItemAt: Self.stateURL)
            return
        }
        let now = Date()
        dismissed = saved.dismissed.filter { now.timeIntervalSince($0.value) < SessionReach.longest }
        // Only what is open now is listed. A Claude Code process that still runs is known at once; a window of
        // the desktop app or a Chrome tab says so in a moment, and its session comes back then.
        for id in (saved.pins ?? []) + saved.sessions.filter(\.pinned).map(\.id) {
            let key = Self.pinKey(id)
            let since = saved.pinsWaiting?[key] ?? now
            if now.timeIntervalSince(since) < Self.pinsWait { savedPins[key] = since }
        }
        let live = Set(liveSessions(in: HistoryScanner.configDirs()).map(\.id))
        running = live
        let copies = runningDesktopFolders()
        // Folders are known by their real path (a list saved before that may name a link): first, so the
        // test below compares like with like.
        var all = saved.sessions
        for i in all.indices {
            if !all[i].dataDir.isEmpty { all[i].dataDir = Profiles.real(all[i].dataDir) }
            if !all[i].configDir.isEmpty { all[i].configDir = Profiles.real(all[i].configDir) }
        }
        var list = all.filter { row in
            // Cursor's hooks only report changes. An already-open chat won't
            // announce itself again when Juggle, rather than Cursor, restarts.
            if row.agentApp == .cursor {
                return cursorRunning && row.cursorChatURL != nil && dismissed[row.id] == nil
                    && now.timeIntervalSince(row.lastUpdate) < reach.age
            }
            return !row.id.hasPrefix("chrome-") && (live.contains(row.id)
                || inRunningCopy(row, copies) && now.timeIntervalSince(row.lastUpdate) < reach.age)
        }
        for s in list where s.pinned { savedPins[Self.pinKey(s.id)] = nil }
        // Don't manufacture a completion for a Cursor chat. A stale active
        // status is uncertain until a new event arrives; keep the row clickable.
        for i in list.indices {
            if list[i].agentApp == .cursor {
                if [.thinking, .waiting].contains(list[i].status), now.timeIntervalSince(list[i].lastUpdate) > 120 {
                    list[i].status = .unknown
                    list[i].unseen = false
                }
                continue
            }
            guard list[i].status == .thinking else { continue }
            wereThinking.insert(list[i].id)
            list[i].status = .done
            list[i].since = list[i].lastUpdate
        }
        // The rows listed at quitting come back when their tab or window reports, finished or not, if it does
        // soon: one that doesn't was closed while Juggle was away.
        restorable = Set(all.map(\.id)).subtracting(dismissed.keys)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.restoreGrace) { [weak self] in self?.restorable = [] }
        sessions = sorted(list)
    }

    /// How long after launch the rows listed at quitting can come back from a tab or window's report.
    static let restoreGrace: TimeInterval = 120

    func scheduleSave() {
        guard saveWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    /// Writes the list to disk at once. (Changes are otherwise gathered for a second; on quitting there
    /// is no second.)
    func saveNow() {
        saveWork?.cancel()
        saveWork = nil
        let pins = Set(savedPins.keys).union(sessions.filter(\.pinned).map { Self.pinKey($0.id) })
        let saved = Saved(sessions: sessions, dismissed: dismissed, pins: pins.sorted(), pinsWaiting: savedPins)
        guard let data = try? JSONEncoder().encode(saved) else { return }
        let url = Self.stateURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
