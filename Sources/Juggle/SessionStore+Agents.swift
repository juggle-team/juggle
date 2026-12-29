import AppKit

enum AgentApp: String {
    case cursor = "Cursor"
    case grok = "Grok Bot"
    case muse = "Muse"

    var bundle: String {
        switch self {
        case .cursor: return "com.todesktop.230313mzl4w4u92"
        case .grok: return "com.anysphere.sand"
        case .muse: return "com.meta.endo"
        }
    }

    var prefix: String { "agent-\(bundle)-" }

    static func validCursorID(_ key: String) -> Bool {
        !key.isEmpty && key.utf8.count <= 128 &&
            key.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }
}

extension Session {
    var agentApp: AgentApp? {
        guard let app = AgentApp(rawValue: sourceOverride), id.hasPrefix(app.prefix) else { return nil }
        return app
    }

    /// Only native Cursor chats use this route. The prefix is Juggle's own namespace.
    var cursorChatURL: URL? {
        guard agentApp == .cursor else { return nil }
        let key = String(id.dropFirst(AgentApp.cursor.prefix.count))
        guard AgentApp.validCursorID(key) else { return nil }
        return URL(string: "cursor://anysphere.cursor-deeplink/agent?id=\(key)")
    }

    var isWindowCompletion: Bool {
        status == .done && (agentApp == .grok || agentApp == .muse)
    }
}

extension SessionStore {
    /// A native Cursor conversation isn't a Claude extension tab. Never use the
    /// supplied id as a URL, a command, or a path to a transcript.
    func handleCursor(_ p: HookPayload, now: Date) {
        guard let key = p.sessionId, AgentApp.validCursorID(key) else { return }
        let app = AgentApp.cursor
        let id = app.prefix + key
        let status: SessionStatus
        switch p.status {
        case "closed":
            close(id, at: now)
            return
        case "thinking": status = .thinking
        case "waiting": status = .waiting
        case "done", "error", "aborted": status = .done
        default: return
        }
        guard !staysRemoved(id, status: status) else { return }
        let previous = sessions.first { $0.id == id }
        if status == .thinking, let previous, previous.status == .thinking,
           now.timeIntervalSince(previous.lastUpdate) < 30 { return }
        let project = Self.titleFrom(p.title ?? "")
        let title = project.isEmpty ? previous?.title ?? "Agent · \(key.prefix(8))" : "\(project) · \(key.prefix(8))"
        let failure = p.status == "aborted" ? Session.interruptedLabel : p.status == "error" ? Session.failedLabel : nil
        updateAgent(app, id: id, title: title, status: status, failure: failure, now: now)
    }

    func applyAgentWindows(_ windows: [AgentWindow]) {
        let ids = Set(windows.map(\.id))
        let gone = sessions.filter { ($0.agentApp == .grok || $0.agentApp == .muse) && !ids.contains($0.id) }
        if !gone.isEmpty {
            keepPins(of: gone)
            sessions.removeAll { s in gone.contains { $0.id == s.id } }
        }
        let now = Date()
        for window in windows {
            let previous = sessions.first { $0.id == window.id }
            let status = window.signals.status(after: previous?.status)
            if dismissed[window.id] != nil, status != .thinking && status != .waiting { continue }
            if previous?.title == window.title, previous?.status == status { continue }
            updateAgent(window.app, id: window.id, title: window.title, status: status, failure: nil, now: now)
        }
    }

    private func updateAgent(_ app: AgentApp, id: String, title: String, status: SessionStatus,
                             failure: String?, now: Date) {
        let old = sessions.first { $0.id == id }
        var row = old ?? Session(id: id, title: title, cwd: "", appBundle: app.bundle,
                                 termProgram: "", status: status, since: now, lastUpdate: now)
        if old == nil { row.pinned = takePin(id) }
        dismissed[id] = nil
        row.sourceOverride = app.rawValue
        row.title = title
        if row.status != status { row.since = now }
        row.status = status
        row.lastUpdate = now
        row.failed = failure != nil
        row.failNote = failure
        let notify = Self.markStopped(&row, before: old?.status)
        if status == .unknown || status == .ready { row.unseen = false }
        sessions = sorted(sessions.filter { $0.id != id } + [row])
        if notify { onNotice?(row, row.statusLabel) }
    }
}
