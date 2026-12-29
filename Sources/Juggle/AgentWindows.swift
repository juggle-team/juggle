import AppKit
import ApplicationServices

/// Only explicit control labels count. A quiet or inaccessible window isn't proof of completion.
struct AgentSignals: Encodable, Equatable {
    private var working = false
    private var asking = false
    private var approve = false
    private var deny = false
    private var ready = false
    private var finished = false
    private var stop = false
    private var composeAction = false
    var hasComposer = false
    var webArea = false
    var hasButtons = false

    /// Examine the placeholder only, never AXValue (the user's text).
    mutating func observeInput(multiline: Bool, placeholder: String?) {
        let hint = placeholder?.lowercased() ?? ""
        let chat = ["message", "ask ", "reply", "type here", "send a", "follow up", "to queue"]
            .contains { hint.contains($0) }
        hasComposer = hasComposer || multiline || chat
        if chat { composeAction = true }
        if hint.contains("to queue") { working = true }
    }

    mutating func observe(_ label: String, button: Bool) {
        let name = label.lowercased().replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".…")))
        if button {
            hasButtons = true
            switch name {
            case "stop generating", "stop responding", "stop response", "stop generation",
                 "stop agent", "stop task", "stop thinking", "stop streaming", "stop answering",
                 "stop generation button", "stop generating response": working = true
            case "stop", "stop button", "stop (esc)", "stop (escape)", "interrupt", "stop bot": stop = true
            case "attach", "attach files", "attach file", "add files", "add attachment",
                 "add photos and files", "dictate", "voice input", "record voice message",
                 "start voice mode", "voice mode", "add files or photos": composeAction = true
            case "allow", "allow once", "approve", "approve once", "allow this time": approve = true
            case "deny", "don't allow", "don’t allow", "reject", "decline": deny = true
            case "send", "send message", "send prompt", "submit message", "send button",
                 "send message button", "send (enter)", "send (return)": ready = true
            default: break
            }
        } else {
            switch name {
            case "working", "thinking", "generating", "responding", "typing": working = true
            case "needs attention", "waiting for approval", "needs approval", "waiting for your input",
                 "awaiting input", "waiting for you": asking = true
            case "task completed", "response complete", "response completed": finished = true
            default: break
            }
        }
    }

    func status(after previous: SessionStatus?) -> SessionStatus {
        if asking || (approve && deny) { return .waiting }
        if working || (stop && hasComposer) { return .thinking }
        if finished { return .done }
        // Both apps can restore their composer without exposing a Send button.
        // Only a return from observed work is a completion, never the initial idle scan.
        guard ready || (hasComposer && composeAction) else { return .unknown }
        return previous == .thinking || previous == .done ? .done : .ready
    }
}

struct AgentWindow {
    let app: AgentApp
    let id: String
    let title: String
    var signals = AgentSignals()
    var element: AXUIElement?
    private(set) var missedWorkScan = false

    mutating func bridgeRedraw(after old: AgentWindow?) {
        // Some windows briefly remove both Stop and the composer while redrawing.
        // Hold work for one sample only. Missing controls alone never mean Done.
        guard let old, old.id == id, !old.missedWorkScan,
              old.signals.status(after: nil) == .thinking,
              signals.status(after: nil) == .unknown else { return }
        signals = old.signals
        missedWorkScan = true
    }
}

/// One row per open window, not per hidden chat. AX reads run off the UI thread.
final class AgentWindowWatcher {
    private weak var store: SessionStore?
    private let queue = DispatchQueue(label: "Juggle.AgentWindows", qos: .utility)
    private var timer: Timer?
    private var busy = false
    private var windows: [AgentWindow] = []
    private var reported: [String: [AgentSignals]]?

    init(store: SessionStore) { self.store = store }
    deinit { timer?.invalidate() }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in self?.poll() }
        timer?.tolerance = 0.2
        poll()
    }

    static func requestAccess() {
        guard !AXIsProcessTrusted() else { return }
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        DesktopWatcher.openAccessibilitySettings()
    }

    func raise(_ id: String) {
        guard let window = windows.first(where: { $0.id == id })?.element else { return }
        queue.async {
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        }
    }

    private func poll() {
        guard !busy else { return }
        busy = true
        let previous = windows
        queue.async { [weak self] in
            let trusted = AXIsProcessTrusted()
            let found = [AgentApp.grok, .muse].flatMap { app in
                NSRunningApplication.runningApplications(withBundleIdentifier: app.bundle).flatMap {
                    Self.scan(app, pid: $0.processIdentifier, trusted: trusted, previous: previous)
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.busy = false
                self.windows = found
                if self.store?.agentAccessMissing != !trusted { self.store?.agentAccessMissing = !trusted }
                self.store?.applyAgentWindows(found)
                if trusted, CommandLine.arguments.contains("--agent-diagnostics") {
                    self.report(found)
                }
            }
        }
    }

    /// Opt-in diagnostics contain only presence flags, never labels or IDs.
    private func report(_ windows: [AgentWindow]) {
        let flags = Dictionary(grouping: windows, by: { $0.app.rawValue }).mapValues { $0.map(\.signals) }
        guard flags != reported, let data = try? JSONEncoder().encode(flags) else { return }
        do {
            try FileManager.default.createDirectory(at: Config.dataFolder, withIntermediateDirectories: true)
            try data.write(to: Config.dataFolder.appendingPathComponent("agent-diagnostics.json"), options: .atomic)
            reported = flags
        } catch {
            NSLog("Juggle: could not save agent diagnostics")
        }
    }

    private static func scan(_ app: AgentApp, pid: pid_t, trusted: Bool, previous: [AgentWindow]) -> [AgentWindow] {
        let prefix = app.prefix + "\(pid)-"
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.25)
        if trusted, app == .grok, !previous.contains(where: { $0.id.hasPrefix(prefix) && $0.signals.webArea }) {
            // Electron can expose its native window but omit the entire chat until an AX client asks.
            AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }
        guard trusted, let windows = attribute(root, kAXWindowsAttribute) as? [AXUIElement] else {
            let hint = trusted ? "Window unavailable" : "Allow Accessibility"
            return [AgentWindow(app: app, id: prefix + "app", title: "\(app.rawValue) · \(hint)")]
        }
        return windows.prefix(12).enumerated().compactMap { index, window in
            guard attribute(window, kAXSubroleAttribute) as? String != kAXFloatingWindowSubrole else { return nil }
            let old = previous.first { $0.app == app && $0.element.map { CFEqual($0, window) } == true }
            let id = old?.id ?? prefix + UUID().uuidString
            // Deliberately don't read the window title: it can contain the first message.
            let title = windows.count == 1 ? app.rawValue : "\(app.rawValue) · Window \(index + 1)"
            var reading = AgentWindow(app: app, id: id, title: title, signals: signals(in: window), element: window)
            reading.bridgeRedraw(after: old)
            return reading
        }
    }

    private static func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success ? value : nil
    }

    private static func signals(in window: AXUIElement) -> AgentSignals {
        var result = AgentSignals()
        var pending = [window]
        let deadline = ProcessInfo.processInfo.systemUptime + 0.7
        // Visit shallow controls before diving into long lists of old messages.
        var index = 0
        while index < pending.count && index < 900 && ProcessInfo.processInfo.systemUptime < deadline {
            let node = pending[index]
            index += 1
            guard let role = attribute(node, kAXRoleAttribute) as? String else { continue }
            switch role {
            case kAXButtonRole, kAXMenuButtonRole, kAXProgressIndicatorRole, "AXBusyIndicator", "AXStatus":
                let button = role == kAXButtonRole || role == kAXMenuButtonRole
                if button { result.hasButtons = true }
                for key in [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXIdentifierAttribute] {
                    if let label = attribute(node, key) as? String, label.utf8.count < 80 {
                        result.observe(label, button: button)
                    }
                }
            case kAXTextAreaRole, kAXTextFieldRole:
                result.observeInput(multiline: role == kAXTextAreaRole, placeholder: attribute(node, "AXPlaceholderValue") as? String)
            case kAXStaticTextRole, "AXLink", kAXImageRole:
                continue
            default:
                if role == "AXWebArea" { result.webArea = true }
                if let children = attribute(node, kAXChildrenAttribute) as? [AXUIElement] {
                    // Composer controls generally follow a long conversation.
                    pending.append(contentsOf: children.suffix(40).reversed())
                }
            }
        }
        return result
    }
}
