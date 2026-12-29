// Run with scripts/test-agents.sh, using SwiftPM's debug module on a Mac without XCTest.
import AppKit
@testable import Juggle

precondition(Config.agentsOnly)
let suite = "Juggle.test.\(UUID().uuidString)"
let prefs = UserDefaults(suiteName: suite)!
precondition(SessionStore.groupingPreference(prefs))
prefs.set(false, forKey: "groupSessions")
precondition(!SessionStore.groupingPreference(prefs))
prefs.removePersistentDomain(forName: suite)

let now = Date()
var claude = Session(id: "desktop-example", title: "Example", cwd: "", appBundle: "", termProgram: "",
                     status: .done, since: now, lastUpdate: now)
claude.sourceOverride = "Claude app"
claude.account = "example"
precondition(claude.groupLabel == "Claude · example" && claude.sourceLabel == "Claude")
precondition(SetupWording.desktopRow(SetupFacts(home: Config.home)).title == "Claude")
MainActor.assumeIsolated {
    var examples = [claude]
    for app in [AgentApp.cursor, .grok, .muse] {
        var session = Session(id: app.prefix + "test", title: "Test", cwd: "", appBundle: app.bundle,
                              termProgram: "", status: .thinking, since: now, lastUpdate: now)
        session.sourceOverride = app.rawValue
        precondition(session.iconBundle == app.bundle)
        examples.append(session)
    }
    for session in examples {
        if NSWorkspace.shared.urlForApplication(withBundleIdentifier: session.iconBundle!) != nil {
            precondition(SessionAppIcon.image(for: session)?.isValid == true)
            print("Loaded installed icon: \(session.sourceLabel)")
        }
    }
}
let store = SessionStore()
var notices: [String] = []
store.onNotice = { _, word in notices.append(word) }

func cursor(_ id: String, _ status: String) {
    let payload = ["hook_event_name": "CursorStatus", "session_id": id, "status": status, "title": "project"]
    store.handle(body: try! JSONEncoder().encode(payload), headers: [:])
}

cursor("chat-1", "thinking")
cursor("chat-2", "thinking")
cursor("../bad", "thinking")
cursor("chat-3", "bogus")
precondition(store.sessions.count == 2)
precondition(store.sessions.allSatisfy { $0.agentApp == .cursor && !$0.isEditorTab && $0.groupName == "Cursor" })
cursor("chat-1", "waiting")
cursor("chat-1", "waiting")
precondition(store.waitingCount == 1 && notices == ["Needs you"])
cursor("chat-1", "thinking")
cursor("chat-1", "error")
precondition(store.sessions.contains { $0.failed && $0.status == .done })
cursor("chat-1", "closed")
cursor("chat-2", "done")
precondition(store.sessions.count == 1 && notices.last == "Done")
print("Cursor: distinct sessions, input validation, notices, error, completion and close passed")

// A restart with two chats, no new hook events, and two IDs with the same short display prefix.
let first = "12345678-0000-4000-b000-000000000001"
let second = "12345678-0000-4000-b000-000000000002"
cursor(first, "thinking")
cursor(second, "waiting")
store.togglePin(AgentApp.cursor.prefix + first)
cursor("removed", "thinking")
store.remove(AgentApp.cursor.prefix + "removed")
cursor("expired", "done")
store.sessions[store.sessions.firstIndex { $0.id == AgentApp.cursor.prefix + "expired" }!].lastUpdate =
    now.addingTimeInterval(-SessionReach.longest - 60)
store.saveNow()
let reopened = SessionStore()
reopened.onNotice = { _, _ in preconditionFailure("Restoring a session should not notify") }
reopened.load(cursorRunning: true)
precondition(reopened.sessions.count == 3)
for (key, status) in [(first, SessionStatus.thinking), (second, .waiting), ("chat-2", .done)] {
    let row = reopened.sessions.first { $0.id == AgentApp.cursor.prefix + key }!
    precondition(row.status == status && row.pinned == (key == first))
    precondition(row.cursorChatURL?.absoluteString == "cursor://anysphere.cursor-deeplink/agent?id=\(key)")
}
precondition(claude.cursorChatURL == nil)
precondition(!AgentApp.validCursorID("chat&extra=1"))
let closed = SessionStore()
closed.load(cursorRunning: false)
precondition(closed.sessions.isEmpty)
cursor(first, "closed")
cursor(second, "closed")
cursor("expired", "closed")
print("Cursor: save/relaunch, pins, expiry, removals and exact conversation URLs passed")

for app in [AgentApp.grok, .muse] {
    let id = app.prefix + "one"
    func observe(_ buttons: [String], indicator: String? = nil) -> SessionStatus {
        var w = AgentWindow(app: app, id: id, title: app.rawValue)
        for button in buttons { w.signals.observe(button, button: true) }
        if let indicator { w.signals.observe(indicator, button: false) }
        store.applyAgentWindows([w])
        return store.sessions.first(where: { $0.id == id })!.status
    }
    let before = notices.count
    var idle = AgentWindow(app: app, id: id, title: app.rawValue)
    idle.signals.observeInput(multiline: true, placeholder: nil)
    idle.signals.observe("Attach files", button: true)
    store.applyAgentWindows([idle])
    precondition(notices.count == before)
    var busy = idle
    busy.signals.observe("Stop", button: true)
    store.applyAgentWindows([busy])
    var redraw = AgentWindow(app: app, id: id, title: app.rawValue)
    redraw.bridgeRedraw(after: busy)
    store.applyAgentWindows([redraw])
    var missing = AgentWindow(app: app, id: id, title: app.rawValue)
    missing.bridgeRedraw(after: redraw)
    precondition(missing.signals.status(after: .thinking) == .unknown)
    store.applyAgentWindows([idle])
    store.applyAgentWindows([idle])
    precondition(notices.count == before + 1 && notices.last == "Done")
    precondition(store.sessions.contains { $0.id == id && $0.isWindowCompletion && $0.unseen })
    store.applyAgentWindows([busy])
    store.applyAgentWindows([idle])
    precondition(notices.count == before + 2)
    store.applyAgentWindows([])
    precondition(observe(["Send"]) == .ready)
    precondition(observe(["Stop"]) == .unknown)
    var composer = AgentSignals()
    composer.observeInput(multiline: false, placeholder: "Search")
    precondition(composer.status(after: nil) == .unknown)
    composer.observeInput(multiline: false, placeholder: "Message \(app.rawValue)…")
    precondition(composer.status(after: nil) == .ready)
    composer.observe("stop-button", button: true)
    precondition(composer.status(after: nil) == .thinking)
    precondition(observe(["Approve"]) == .unknown)
    precondition(observe(["Stop generating"]) == .thinking)
    precondition(observe(["Stop generating", "Approve", "Deny"]) == .waiting)
    precondition(observe([], indicator: "Working") == .thinking)
    precondition(observe([]) == .unknown)
    precondition(observe([], indicator: "Needs attention") == .waiting)
    precondition(observe(["Stop response"]) == .thinking)
    precondition(observe(["Send message"]) == .done)
    precondition(store.sessions.contains { $0.agentApp == app && $0.groupName == app.rawValue })
    store.remove(id)
    store.applyAgentWindows([AgentWindow(app: app, id: id, title: app.rawValue)])
    precondition(!store.sessions.contains { $0.id == id })
    precondition(observe(["Stop generating"]) == .thinking)
    store.applyAgentWindows([])
    precondition(store.sessions.count == 1 && store.sessions.first?.agentApp == .cursor)
    print("\(app.rawValue): simulated control states, dismissal, reactivation and window close passed")
}
