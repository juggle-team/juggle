import AppKit
import Combine

/// Juggle's icon in the menu bar: how many sessions need you, and the app's few switches. It is also the
/// way back to a hidden widget.
final class MenuBarItem: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let store: SessionStore
    private let panel: PanelController
    private var watching: AnyCancellable?

    init(store: SessionStore, panel: PanelController) {
        self.store = store
        self.panel = panel
        super.init()
        item.button?.image = Self.icon()
        item.button?.imagePosition = .imageLeading
        item.button?.toolTip = "Juggle"
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        // On the icon: how many sessions are waiting for you (today's icon when none is). See `MenuBadge`.
        watching = store.$sessions
            .map { $0.filter { $0.status == .waiting }.count }
            .removeDuplicates() // (the list changes many times a minute; this number seldom does)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] waiting in
                guard let button = self?.item.button else { return }
                button.image = MenuBadge.icon(count: waiting)
                button.title = ""
                button.setAccessibilityLabel(MenuBadge.accessibilityLabel(waiting))
            }
    }

    /// The menu is put together each time it opens, so it always shows how things stand. At the top, how
    /// things stand and the two ways to keep Juggle on screen, as pictures; then the switches, each with
    /// its symbol, in titled sections.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(HostedMenuItem.make(MenuHeader(store: store), height: MenuMetrics.header))
        menu.addItem(.separator())

        for entry in MenuEntries.top(waiting: store.waitingCount, widgetShown: panel.widgetShown) { add(to: menu, entry) }
        menu.addItem(.separator())

        header(menu, "Show As")
        menu.addItem(HostedMenuItem.make(MenuModePicker(controller: panel), height: MenuMetrics.modes))
        menu.addItem(.separator())

        header(menu, "The List")
        add(to: menu, "Opens on Hover", #selector(listOnHover), symbol: "cursorarrow.rays").state = panel.keepListOpen ? .off : .on
        add(to: menu, "Always Open", #selector(listAlwaysOpen), symbol: "pin").state = panel.keepListOpen ? .on : .off
        add(to: menu, "Group by Account", #selector(toggleGroups), symbol: "person.2").state = store.grouped ? .on : .off
        menu.addItem(.separator())

        header(menu, "Show Sessions")
        menu.addItem(HostedMenuItem.make(MenuReachPicker(store: store), height: MenuMetrics.reach))
        menu.addItem(.separator())

        header(menu, "Sessions")
        add(to: menu, "Clear Finished Sessions", #selector(clearFinished), symbol: "checkmark.circle")
        add(to: menu, "Remove All Sessions…", store.sessions.isEmpty ? nil : #selector(clearAll), symbol: "trash")
        add(to: menu, "Watch Claude Chats (Beta)", #selector(toggleDesktop), symbol: "macwindow")
            .state = store.watchDesktop ? .on : .off
        add(to: menu, "Watch Grok Bot & Muse (Beta)", #selector(toggleAgents), symbol: "macwindow.on.rectangle")
            .state = store.watchAgents ? .on : .off
        if store.agentAccessMissing {
            add(to: menu, "Allow Accessibility for Grok Bot & Muse…", #selector(allowAgents), symbol: "lock")
        }
        menu.addItem(.separator())
        for entry in MenuEntries.end(updates: Updates.shared != nil) { add(to: menu, entry) }
    }

    /// One of the items both menus share (`MenuEntries`).
    private func add(to menu: NSMenu, _ entry: MenuEntry) {
        let selector: Selector
        switch entry.action {
        case .openList: selector = #selector(openList)
        case .nextNeedsYou: selector = #selector(nextNeedsYou)
        case .toggleWidget: selector = #selector(toggleWidget)
        case .setUp: selector = #selector(openSetup)
        case .checkForUpdates: selector = #selector(checkForUpdates)
        case .quit: selector = #selector(quit)
        }
        let item = add(to: menu, entry.title, entry.enabled ? selector : nil, symbol: entry.symbol, key: entry.key)
        switch entry.modifiers {
        case .none, .command: break // (⌘ is a key equivalent's own)
        case .controlOption: item.keyEquivalentModifierMask = [.control, .option]
        }
    }

    /// A section's title (the system's own section header from macOS 14; before, a quiet label).
    private func header(_ menu: NSMenu, _ title: String) {
        if #available(macOS 14.0, *) {
            menu.addItem(.sectionHeader(title: title))
        } else {
            add(to: menu, title)
        }
    }

    /// Adds a menu item; one without an action is a label.
    @discardableResult
    private func add(to menu: NSMenu, _ title: String, _ action: Selector? = nil, symbol: String? = nil,
                     key: String = "") -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: key)
        entry.target = self
        entry.isEnabled = action != nil
        if let symbol { entry.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        menu.addItem(entry)
        return entry
    }

    @objc private func toggleWidget() { panel.toggleVisibility() }
    // (Once the menu has closed: the list takes the keyboard after it.)
    @objc private func openList() { DispatchQueue.main.async { self.panel.toggleKeyboard() } }
    @objc private func nextNeedsYou() { DispatchQueue.main.async { self.panel.nextNeedsYou() } }
    @objc private func showStrip() { panel.style = .strip }
    @objc private func showButton() { panel.style = .button }
    @objc private func listOnHover() { panel.keepListOpen = false }
    @objc private func listAlwaysOpen() { panel.keepListOpen = true }
    @objc private func toggleGroups() { store.grouped.toggle() }
    @objc private func clearFinished() { store.clearDone() }
    @objc private func clearAll() { RemoveAllSessions.confirm(store) }
    @objc private func toggleDesktop() { store.watchDesktop.toggle() }
    @objc private func toggleAgents() { store.watchAgents.toggle() }
    @objc private func allowAgents() { AgentWindowWatcher.requestAccess() }
    @objc private func openSetup() { SetupWindow.shared?.show() }
    @objc private func checkForUpdates() { Updates.shared?.checkForUpdates() }
    @objc private func quit() { NSApp.terminate(nil) }

    /// Juggle's mark for the menu bar: the trefoil with one ball riding it. A template image, so macOS
    /// colours it like the other icons there (dark bar, light bar, highlighted).
    static func icon() -> NSImage {
        let image = NSImage(size: NSSize(width: 22, height: 16), flipped: false) { rect in
            // The trefoil of the panel's mark (see `JuggleMark`), as large as the bar's height allows.
            // The ball rides at the tip of the lower right loop, so the knot and the ball are centred together
            // a little up and to the left. (This image is not flipped: y goes up.)
            let k = 2.6
            let centre = NSPoint(x: rect.midX - 0.83, y: rect.midY - 1.22)
            MenuBadge.knot(centre: centre).stroke()
            // The ball, at the tip of the lower right loop, with a little clear space around it.
            let u = 0.867
            let ball = NSPoint(x: centre.x + k * (sin(u) + 2 * sin(2 * u)), y: centre.y - k * (cos(u) - 2 * cos(2 * u)))
            func disc(_ radius: Double) -> NSBezierPath {
                NSBezierPath(ovalIn: NSRect(x: ball.x - radius, y: ball.y - radius, width: radius * 2, height: radius * 2))
            }
            NSGraphicsContext.current?.compositingOperation = .clear
            disc(3.8).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            NSColor.black.setFill()
            disc(2.4).fill()
            return true
        }
        image.isTemplate = true
        return image
    }
}

/// "Remove all sessions…": asks first, since it empties the list.
enum RemoveAllSessions {
    static func confirm(_ store: SessionStore) {
        // After the menu that asked has closed.
        DispatchQueue.main.async {
            let count = store.sessions.count
            guard count > 0 else { return }
            let alert = NSAlert()
            alert.messageText = count == 1 ? "Remove the 1 session?" : "Remove all \(count) sessions?"
            alert.informativeText = "They leave the list. A session comes back only if it gets new activity."
            alert.addButton(withTitle: "Remove")
            alert.addButton(withTitle: "Cancel")
            // Juggle has no Dock icon and its panel never takes focus: bring it forward so the question shows.
            if #available(macOS 14.0, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
            if alert.runModal() == .alertFirstButtonReturn { store.clearAll() }
        }
    }
}
