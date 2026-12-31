import AppKit
import SwiftUI

/// Borderless floating panel that shows on every Space and never activates the app.
/// Only the list takes the keyboard: after ⌃⌥J, or while its search box is in use.
final class FloatingPanel: NSPanel {
    var allowsKey = false
    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { false }

    /// Stay exactly where we are put. macOS would otherwise push a window back onto the screen when part
    /// of it is off it, and the list's window has invisible room around the list (for its shadow) that
    /// may be: the list would then slide over the button.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    /// Juggle has no menu bar, so nothing else turns ⌘A, ⌘C, ⌘V, ⌘X and ⌘Z into editing commands
    /// for the search box.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) { return true }
        guard event.type == .keyDown else { return false }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard flags == .command || flags == [.command, .shift] else { return false }
        // By key position too, so it also works on a keyboard layout without Latin letters.
        let byCode: [UInt16: String] = [0: "a", 6: "z", 7: "x", 8: "c", 9: "v"]
        let typed = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let key = ["a", "c", "v", "x", "z"].contains(typed) ? typed : (byCode[event.keyCode] ?? "")
        let action: Selector?
        switch (key, flags.contains(.shift)) {
        case ("a", false): action = #selector(NSText.selectAll(_:))
        case ("c", false): action = #selector(NSText.copy(_:))
        case ("v", false): action = #selector(NSText.paste(_:))
        case ("x", false): action = #selector(NSText.cut(_:))
        case ("z", false): action = Selector(("undo:"))
        case ("z", true): action = Selector(("redo:"))
        default: action = nil
        }
        guard let action else { return false }
        return NSApp.sendAction(action, to: nil, from: self)
    }
}

/// Hosting view that reports mouse enter/exit even though the panel is never active.
final class HoverHostingView<Content: View>: NSHostingView<Content> {
    var onHover: ((Bool) -> Void)?
    /// Margin of the window that doesn't count as "over it" (the room left around the list for its shadow).
    var hoverInset: CGFloat = 0
    private var area: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let a = NSTrackingArea(
            rect: bounds.insetBy(dx: hoverInset, dy: hoverInset),
            options: [.mouseEnteredAndExited, .cursorUpdate, .activeAlways],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(a)
        area = a
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onHover?(true)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onHover?(false)
    }

    /// AppKit asking for the pointer to be set again gets Juggle's, not its own arrow.
    override func cursorUpdate(with event: NSEvent) { Pointer.refresh() }
}

/// What Juggle keeps on screen.
enum WidgetStyle: String {
    /// A narrow strip at the screen's edge with an icon per session.
    case strip
    /// A round button that can sit anywhere.
    case button
}

/// One pop-up: a session that just stopped, and what happened.
struct ToastItem: Identifiable, Equatable {
    let id = UUID()
    let session: Session
    let text: String

    /// The notices that asked something of you whose session no longer waits (answered in the terminal, say, or
    /// gone): what they ask is out of date, so they go, even under the pointer.
    static func answered(_ items: [ToastItem], in sessions: [Session]) -> [UUID] {
        let waiting = Set(sessions.filter { $0.status == .waiting }.map(\.id))
        return items.filter { $0.session.status == .waiting && !waiting.contains($0.session.id) }.map(\.id)
    }

    /// The notices about sessions that left the list because they were archived (one can finish and be archived
    /// in the same moment): there is nothing left to go to.
    static func archived(_ items: [ToastItem], in sessions: [Session], isArchived: (Session) -> Bool) -> [UUID] {
        items.filter { item in isArchived(item.session) && !sessions.contains { $0.id == item.session.id } }.map(\.id)
    }
}

/// The pop-ups next to the closed widget, newest first.
final class ToastModel: ObservableObject {
    @Published var items: [ToastItem] = []
    /// The mouse is on the stack: the pop-ups are spread out, and stay.
    @Published var expanded = false
    /// The stack sits above the button (else below it).
    @Published var above = true
    /// Side strip: each pop-up sits beside its session's icon, this far below the strip's top (its middle).
    @Published var slots: [UUID: CGFloat] = [:]
    /// Side strip: the pop-ups are to the right of the strip (it is on the left edge).
    @Published var onRight = false
    /// The pop-ups are drawn beside the strip's icons (else as one stack next to the round button).
    @Published var beside = false
    var onHover: ((Bool) -> Void)?
    /// The mouse came onto one pop-up beside the strip, or left it.
    var onItemHover: ((ToastItem, Bool) -> Void)?
    var onOpen: ((ToastItem) -> Void)?
    var onClose: ((ToastItem) -> Void)?
}

/// The widget, in one of two styles (see `WidgetStyle`); each has its own section below.
///
/// Round button: a button that can be dragged anywhere; hovering it opens the list above it (below,
/// when there's no room above). Button and list are separate windows, and the button's never changes
/// size, so the button can't move when the list opens or closes.
///
/// Side strip: the list itself at the screen's edge, all but its column of icons out of sight; under the mouse it shows in full
/// size. One window and one set of views, so the icons of the strip are the icons of the rows.
///
/// What the two share is here once: where the widget was dropped, the open/closed state and its
/// timing (`hoverChanged`, `setExpanded`), dragging, and the pop-ups for sessions that just stopped.
final class PanelController: ObservableObject {
    /// The list is open (or opening). Closing sets this to false at once, while the list still fades out.
    private(set) var expanded = false
    /// The list's views exist. They are built just before it opens and kept a little after it closes,
    /// so neither the opening nor the closing animation has to wait for them.
    @Published private(set) var listMounted = false
    /// Where the list sits relative to the button: the list grows out of that side.
    private var listAbove = true
    /// Where the list is on screen while open (without the room around it for its shadow).
    private(set) var listRect = NSRect.zero
    private var listDragStart: (mouse: NSPoint, widget: NSPoint, list: NSPoint, anchor: NSPoint)?
    /// The widget is on the right half of the screen: the list lines up with its right edge.
    @Published private(set) var alignRight = true
    /// Whether a row's pin and remove buttons may come up under the mouse. Not while the mouse is still
    /// where the closed strip was, on the screen's right edge: it came there for a session's icon, and
    /// a click must go to that session, not to a button the opening list put under it.
    @Published private(set) var rowButtonsArmed = true
    /// The session the "needs you" card under the sessions is for; nil when there is no card (see `fitList`).
    @Published private(set) var waitingCard: String?
    /// One of Juggle's menus is up: nothing opens or closes under it.
    private var menuOpen = false
    private var openWork: DispatchWorkItem?
    private var menuWatch: [NSObjectProtocol] = []
    /// Side strip mode: the whole list shows (else only its column of icons: the strip).
    @Published private(set) var stripOpen = false
    /// Only the list's column of icons shows.
    var compact: Bool { style == .strip && !stripOpen }
    private var pointerWatch: [Any] = []
    private var pointerPoll: Timer?
    /// Height of the scrolling part of the list.
    @Published private(set) var scrollHeight: CGFloat = Metrics.row
    /// The list hangs from its window's bottom edge (it is above the round button), else from its top.
    @Published private(set) var listFromBottom = false
    /// A smaller window for a list that is shrinking, put in place once it has (see `place`).
    private var shrink: (frame: NSRect, work: DispatchWorkItem)?
    private var dragging = false
    /// The list stays open for as long as the widget shows. Otherwise it opens under the mouse only.
    @Published var keepListOpen = UserDefaults.standard.bool(forKey: "keepListOpen") {
        didSet {
            guard keepListOpen != oldValue else { return }
            UserDefaults.standard.set(keepListOpen, forKey: "keepListOpen")
            if keepListOpen { setExpanded(true) } else { hoverChanged() }
        }
    }
    /// What stays on screen: the side strip (an icon per session, at the screen's edge) or the round button.
    @Published var style = WidgetStyle(rawValue: UserDefaults.standard.string(forKey: "widgetStyle") ?? "") ?? .strip {
        didSet {
            guard style != oldValue else { return }
            UserDefaults.standard.set(style.rawValue, forKey: "widgetStyle")
            styleChanged()
        }
    }
    /// The widget is on screen (it can be hidden from the menu bar or its own menu).
    @Published private(set) var widgetShown = !UserDefaults.standard.bool(forKey: "widgetHidden")

    private let panel: FloatingPanel
    let listPanel: FloatingPanel
    /// The view that holds the list. Opening and closing animate its layer, not its content.
    private var listView = NSView()
    private let toastPanel: FloatingPanel
    private let toast = ToastModel()
    let store: SessionStore
    /// The list while it has the keyboard (see PanelController+Keyboard.swift).
    let keys = ListKeyboard()
    /// "Nothing needs you" (⌃⌥N with nothing waiting).
    let quiet = QuietNotice()
    private var collapseWork: DispatchWorkItem?
    private var toastTimers: [UUID: DispatchWorkItem] = [:]
    private let startedAt = Date()
    private var toastHoverWork: DispatchWorkItem?
    private var toastGeneration = 0
    private var unmountWork: DispatchWorkItem?
    /// Counts openings and closings, so a step scheduled for an earlier one doesn't act on a later one.
    private var generation = 0
    private var overButton = false
    private var overList = false
    /// Where the round button is on screen; in side strip mode, where the closed strip is.
    private(set) var circleRect = NSRect.zero
    private var dragOffset = CGPoint.zero

    // Which screen the widget lives on, and where on it. Saved, so it stays put
    // no matter which screen you're working on, and survives restarts.
    private var screenID: UInt32? {
        get { UserDefaults.standard.object(forKey: "screenID") as? UInt32 }
        set { UserDefaults.standard.set(newValue, forKey: "screenID") }
    }
    private var xFraction: CGFloat {
        get { (UserDefaults.standard.object(forKey: "xFraction") as? Double).map { CGFloat($0) } ?? 1 }
        set { UserDefaults.standard.set(Double(newValue), forKey: "xFraction") }
    }
    /// Side strip: where its top edge is, as a part of the screen's height (from the bottom).
    private var stripTop: CGFloat? {
        get { (UserDefaults.standard.object(forKey: "stripTop") as? Double).map { CGFloat($0) } }
        set { UserDefaults.standard.set(newValue.map { Double($0) }, forKey: "stripTop") }
    }
    private var yFraction: CGFloat {
        get { (UserDefaults.standard.object(forKey: "yFraction") as? Double).map { CGFloat($0) } ?? 0.2 }
        set { UserDefaults.standard.set(Double(newValue), forKey: "yFraction") }
    }

    init(store: SessionStore) {
        self.store = store
        func makePanel(width: CGFloat, height: CGFloat) -> FloatingPanel {
            let p = FloatingPanel(
                contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.level = .floating
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.hidesOnDeactivate = false
            p.isMovable = false
            p.appearance = NSAppearance(named: .darkAqua)
            // The pointer over Juggle is Juggle's to set (see `Pointer`): the window's own pointer areas,
            // which say "arrow" wherever no view asks for another, would take it back each time
            // something under the mouse is drawn again, and the pointer would flicker.
            p.disableCursorRects()
            return p
        }
        // A little larger than the button: the "unseen" count sits on its rim and reaches past it.
        panel = makePanel(width: Metrics.circle + 2 * Metrics.badgeRoom, height: Metrics.circle + 2 * Metrics.badgeRoom)
        listPanel = makePanel(width: Metrics.listWidth, height: 300)
        toastPanel = makePanel(width: Metrics.toastWidth, height: Metrics.toast)
        // The pop-ups draw their own shadows, so a shadow moves and shrinks with its pop-up.
        toastPanel.hasShadow = false
        listPanel.allowsKey = true
        listPanel.becomesKeyOnlyIfNeeded = true
        // The list draws its own shadow, so the shadow moves and fades with it.
        listPanel.hasShadow = false

        let buttonHost = HoverHostingView(rootView: WidgetButton(store: store, controller: self))
        buttonHost.sizingOptions = []
        buttonHost.hoverInset = Metrics.badgeRoom
        buttonHost.onHover = { [weak self] inside in
            guard let self, self.style == .button else { return }
            self.overButton = inside
            self.hoverChanged()
        }
        panel.contentView = buttonHost

        let listHost = HoverHostingView(rootView: ListWindowView(store: store, controller: self))
        listHost.sizingOptions = [] // the window decides its size; the content follows
        listHost.hoverInset = Metrics.shadowRoom
        listHost.onHover = { [weak self] inside in
            // (The side strip goes by where the mouse is, not by its window: see pointerMoved.)
            guard let self, self.style == .button else { return }
            self.overList = inside
            self.hoverChanged()
        }
        let stage = NSView(frame: NSRect(x: 0, y: 0, width: Metrics.listWidth, height: 300))
        stage.wantsLayer = true
        listHost.frame = stage.bounds
        listHost.autoresizingMask = [.width, .height]
        listHost.wantsLayer = true
        listHost.alphaValue = 0
        stage.addSubview(listHost)
        listPanel.contentView = stage
        listView = listHost

        let toastHost = HoverHostingView(rootView: ToastWindowView(model: toast))
        toastHost.sizingOptions = []
        toastPanel.contentView = toastHost
        toast.onHover = { [weak self] inside in self?.toastHoverChanged(inside) }
        // Beside the strip each pop-up stands alone: the one the mouse is on stays for as long as it is.
        toast.onItemHover = { [weak self] item, inside in
            guard let self, self.toast.items.contains(where: { $0.id == item.id }) else { return }
            if inside { self.toastTimers.removeValue(forKey: item.id)?.cancel() } else { self.startToastTimer(item.id) }
        }
        let center = NotificationCenter.default
        menuWatch = [
            center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
                self?.menuOpen = true
            },
            center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                self.menuOpen = false
                if self.style == .strip { self.pointerMoved() } else if !self.overButton, !self.overList { self.hoverChanged() }
            },
            // The search box gave the keyboard up (a click somewhere else): the list, which stayed open
            // for it, may close now if the mouse is away.
            center.addObserver(forName: NSWindow.didResignKeyNotification, object: listPanel, queue: .main) { [weak self] _ in
                guard let self, self.expanded else { return }
                if self.style == .strip { self.overList = NSMouseInRect(NSEvent.mouseLocation, self.listRect, false) }
                // Something typed would hold the list open with nobody at it: the search ends here.
                if !self.overList, !self.overButton, !self.store.query.isEmpty { self.store.query = "" }
                self.hoverChanged()
            },
        ]
        toast.onClose = { [weak self] item in self?.dismissToast(item.id) }
        toast.onOpen = { [weak self] item in
            self?.dismissToast(item.id)
            self?.store.jump(to: item.session)
        }

        store.onChange = { [weak self] in
            DispatchQueue.main.async { self?.storeChanged() }
        }
        store.onNotice = { [weak self] session, text in
            DispatchQueue.main.async { self?.showToast(session, text) }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in self?.layout() }
        watchKeys()

        styleChanged()
    }

    /// Puts on screen what the current style shows, and takes away what belongs to the other one.
    /// Also the starting point: called once when Juggle starts.
    private func styleChanged() {
        collapseWork?.cancel()
        collapseWork = nil
        openWork?.cancel()
        openWork = nil
        unmountWork?.cancel()
        unmountWork = nil
        generation += 1
        expanded = false
        overButton = false
        overList = false
        rowButtonsArmed = true
        dragging = false
        listDragStart = nil
        hideToast()
        if !store.query.isEmpty { store.query = "" }
        panel.orderOut(nil)
        listPanel.orderOut(nil)
        listView.layer?.removeAllAnimations()
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { stripOpen = false }
        switch style {
        case .button:
            // The list is a window of its own that comes and goes.
            listMounted = false
            listView.alphaValue = 0
        case .strip:
            // The list is always there (while the widget shows): as the strip, or at full size.
            listMounted = widgetShown
            listView.alphaValue = 1
        }
        watchPointer(style == .strip && widgetShown)
        toast.beside = style == .strip
        layout()
        if widgetShown {
            widgetWindow.orderFrontRegardless()
            if keepListOpen { DispatchQueue.main.async { [weak self] in self?.setExpanded(true) } }
        }
    }

    /// The window that is on screen whenever the widget is: the button, or the strip (which is the list).
    private var widgetWindow: NSWindow { style == .strip ? listPanel : panel }

    /// Shows a window that comes and goes (the round button's list, the pop-ups) under or over the widget's.
    /// While hidden, such a window can be missing from an app's full screen Space, and ordering it in does
    /// not add it there: it counts as visible and is never drawn. Attaching it to the widget's window, which
    /// is on every Space, does. It is let go at once: each window is still moved and hidden on its own.
    private func showBesideWidget(_ window: NSWindow, _ place: NSWindow.OrderingMode) {
        widgetWindow.addChildWindow(window, ordered: place)
        widgetWindow.removeChildWindow(window)
    }

    /// A click on the button. With the list kept open there is nothing to toggle.
    func toggle() {
        if !keepListOpen { setExpanded(!expanded) }
    }

    /// Hide the whole widget, or bring it back (menu bar, right-click menu).
    /// Hidden stays hidden the next time Juggle starts: the menu bar icon brings it back.
    func toggleVisibility() {
        forgetThisUse()
        setShown(!widgetShown)
    }

    func show() {
        forgetThisUse()
        setShown(true)
    }

    /// The widget is hidden or shown on purpose: it no longer goes back to how it was before ⌃⌥J.
    private func forgetThisUse() {
        keys.shownForThisUse = false
        keys.hideAgain?.cancel()
        keys.hideAgain = nil
    }

    /// `remember`: the next start shows or hides it the same way (not when ⌃⌥J shows a hidden widget
    /// for one use).
    func setShown(_ shown: Bool, remember: Bool = true) {
        if widgetShown != shown { widgetShown = shown }
        if remember { UserDefaults.standard.set(!shown, forKey: "widgetHidden") }
        watchPointer(style == .strip && shown)
        if shown {
            if style == .strip { listMounted = true }
            layout()
            widgetWindow.orderFrontRegardless()
            if keepListOpen { setExpanded(true) }
        } else {
            dragging = false
            listDragStart = nil
            setExpanded(false, animated: false)
            hideToast()
            panel.orderOut(nil)
            listPanel.orderOut(nil)
            // Nothing of a hidden widget is kept drawing (its marks and clocks would run on unseen).
            listMounted = false
        }
    }

    /// Esc in the empty search box: the keyboard goes back to the app it came from, and the list closes
    /// as soon as the mouse is off it.
    func leaveSearch() {
        if listPanel.isKeyWindow {
            listPanel.makeFirstResponder(nil)
            listPanel.orderOut(nil) // (a window that only gives up the keyboard keeps it: it has to go and come back)
            if style == .button { showBesideWidget(listPanel, .below) } else { listPanel.orderFrontRegardless() }
        }
        if style == .strip { overList = NSMouseInRect(NSEvent.mouseLocation, listRect, false) }
        hoverChanged()
    }

    // MARK: - Opening and closing the list

    private func hoverChanged() {
        if dragging { return }
        if overButton || overList || keepListOpen {
            collapseWork?.cancel()
            collapseWork = nil
            setExpanded(true)
        } else {
            // While something is typed in the search box, the list stays open (Esc clears the search),
            // and so it does while the box has the keyboard or one of Juggle's menus is up.
            // A close that is already on its way stays on its way.
            guard store.query.isEmpty, !menuOpen, !listPanel.isKeyWindow, collapseWork == nil else { return }
            // A short delay: time to cross from the button to the list, and no flicker at the edges.
            let work = DispatchWorkItem { [weak self] in
                self?.collapseWork = nil
                self?.setExpanded(false)
            }
            collapseWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
        }
    }

    private func storeChanged() {
        ToastItem.answered(toast.items, in: store.sessions).forEach(dismissToast)
        ToastItem.archived(toast.items, in: store.sessions, isArchived: store.isArchived).forEach(dismissToast)
        layout()
        keysFollowList()
        // The search was just cleared with the mouse already away: close as if it had left now.
        if expanded, !keepListOpen, store.query.isEmpty, !overButton, !overList, collapseWork == nil { hoverChanged() }
    }

    func setExpanded(_ value: Bool, animated: Bool = true) {
        collapseWork?.cancel()
        collapseWork = nil
        guard value != expanded, widgetShown || !value else { return }
        generation += 1
        unmountWork?.cancel()
        unmountWork = nil
        if value { hideToast(fading: animated) }
        expanded = value
        if !value { overList = false }
        switch style {
        case .button:
            if value { openButtonList() } else { closeButtonList(animated: animated) }
        case .strip: setStripOpen(value, animated: animated)
        }
    }

    // MARK: - Side strip mode: the strip is the list itself, at its smallest

    /// How the strip grows into the list and back: a spring without bounce. It starts from rest, lands
    /// softly, and keeps its speed when the mouse turns round half-way.
    static let stripMotion = Animation.spring(response: 0.28, dampingFraction: 1)
    /// Whether things move at all (System Settings › Accessibility › Display › Reduce Motion).
    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// The strip is not a second view: it is the open list with everything but its column of icons
    /// covered. So an icon is in the same place closed and open (you keep your eye on the session you
    /// were looking at), and opening only uncovers what is beside the icons. The window always has
    /// the list's size (what is not drawn lets the mouse through), so nothing moves or is resized.
    private func setStripOpen(_ open: Bool, animated: Bool) {
        if open {
            layout()
            // On the right edge the list opens under a mouse that came for an icon, and puts the ends
            // of its rows there: see `rowButtonsArmed`.
            let armed = !alignRight || keepListOpen
            if rowButtonsArmed != armed { rowButtonsArmed = armed }
        } else {
            if !store.query.isEmpty { store.query = "" }
            // The search box may hold the keyboard, and this window stays on screen: hand it back.
            if listPanel.isKeyWindow {
                listPanel.makeFirstResponder(nil)
                listPanel.orderOut(nil)
                listPanel.orderFrontRegardless()
            }
        }
        let animated = animated && !Self.reduceMotion
        var change = Transaction(animation: animated ? Self.stripMotion : nil)
        change.disablesAnimations = !animated
        withTransaction(change) { stripOpen = open }
    }

    /// The strip has no window of its own to tell the mouse came or went, so it goes by where the mouse
    /// is: on the strip while closed, on the list while open.
    private func pointerMoved() {
        guard style == .strip, widgetShown, !dragging, !menuOpen else { return }
        if expanded, !rowButtonsArmed {
            let mouse = NSEvent.mouseLocation
            if NSMouseInRect(mouse, listRect, false), !NSMouseInRect(mouse, circleRect, false) { rowButtonsArmed = true }
        }
        let inside = NSMouseInRect(NSEvent.mouseLocation, hoverZone, false)
        guard inside != overList || (inside && !expanded) else { return }
        overList = inside
        // A pointer that only crosses the strip on its way elsewhere does not open it: it has to
        // still be there a moment later.
        if inside, !expanded, !keepListOpen {
            guard openWork == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.openWork = nil
                self.pointerRested()
            }
            openWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
        } else {
            openWork?.cancel()
            openWork = nil
            hoverChanged()
        }
    }

    /// Where the pointer counts as on the strip (closed) or on the list (open): out to the screen's
    /// edge, since a pointer thrown against the edge is on it.
    private var hoverZone: NSRect {
        let zone = expanded ? listRect : circleRect
        return NSRect(x: alignRight ? zone.minX : zone.minX - Metrics.edge, y: zone.minY,
                      width: zone.width + Metrics.edge, height: zone.height)
    }

    /// The moment after the pointer came onto the closed strip: open, if it is still there.
    private func pointerRested() {
        guard style == .strip, widgetShown, !dragging, !menuOpen, !expanded else { return }
        overList = NSMouseInRect(NSEvent.mouseLocation, hoverZone, false)
        if overList { hoverChanged() }
    }

    /// Follows the mouse (in other apps too) while the strip is what's on screen. The slow timer is
    /// only a net under it: for a mouse that holds still while the strip changes around it.
    private func watchPointer(_ on: Bool) {
        pointerWatch.forEach { NSEvent.removeMonitor($0) }
        pointerWatch = []
        pointerPoll?.invalidate()
        pointerPoll = nil
        guard on else { return }
        let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: moves, handler: { [weak self] _ in self?.pointerMoved() }) {
            pointerWatch.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: moves, handler: { [weak self] event in
            self?.pointerMoved()
            return event
        }) {
            pointerWatch.append(local)
        }
        let poll = Timer(timeInterval: 0.3, repeats: true) { [weak self] _ in self?.pointerMoved() }
        poll.tolerance = 0.1
        RunLoop.main.add(poll, forMode: .common)
        pointerPoll = poll
    }

    /// The list on the screen's left or right edge (the nearer one to where it was dropped), at the
    /// height it was dropped at; the strip is
    /// the list's left end, where its icons are. (At the screen's right edge the closed list is drawn pushed
    /// over, see `SessionList`, so that end is at the edge.)
    private func layoutStrip(in visible: NSRect) {
        let inset = Metrics.edge
        let room = (visible.height - 2 * inset).rounded(.down)
        let (scroll, rest, card) = fitList(room: min(Metrics.maxListHeight, room))
        let height = rest + scroll
        if card != waitingCard { waitingCard = card }
        if listFromBottom { listFromBottom = false }
        let right = xFraction > 0.5
        if right != alignRight { alignRight = right }
        // It hangs from its top edge and grows and shrinks at the bottom, so that a session coming or
        // going moves no icon above it. (Until the strip has been dropped somewhere, its top is where
        // it would be around the saved place of the round button, or in the screen's upper part.)
        let saved = stripTop ?? (UserDefaults.standard.object(forKey: "yFraction") == nil
            ? 0.8 : yFraction + height / 2 / max(visible.height, 1))
        if stripTop == nil { stripTop = min(max(saved, 0), 1) }
        let top = min(max(visible.minY + visible.height * saved, visible.minY + inset + height), visible.maxY - inset)
        listRect = NSRect(x: right ? visible.maxX - inset - Metrics.listWidth : visible.minX + inset,
                          y: (top - height).rounded(), width: Metrics.listWidth, height: height)
        // The strip: the part of the list that holds the icons.
        circleRect = NSRect(x: right ? listRect.maxX - Metrics.strip : listRect.minX,
                            y: listRect.minY, width: Metrics.strip, height: height)
        place(list: listRect.insetBy(dx: -Metrics.shadowRoom, dy: -Metrics.shadowRoom), scroll: scroll)
        if toastPanel.isVisible { layoutToasts(count: toast.items.count) }
    }

    /// Where a session's icon is in the strip: how far below the list's top its middle lies.
    /// Nil when it has none in view (its group is folded, or it is further down than the list shows).
    private func stripSlot(of id: String) -> CGFloat? {
        guard let top = rowTop(of: id), top + Metrics.row <= scrollHeight else { return nil }
        return Metrics.header + Metrics.search + top + Metrics.row / 2
    }

    // MARK: - The list's size (both modes)

    /// How far below the top of the sessions a session's row begins, with the list not searched and
    /// scrolled to its top (as the closed strip always is). Nil for one in a folded group: it has no row.
    private func rowTop(of id: String) -> CGFloat? {
        var y: CGFloat = 0
        for group in store.allGroups {
            y += group.headed ? Metrics.groupLabel : Metrics.pinnedTop
            if store.isFolded(group.label) { continue }
            for session in group.sessions {
                if session.id == id { return y }
                y += Metrics.row + Metrics.rowSpacing
            }
            y -= Metrics.rowSpacing
        }
        return nil
    }

    /// Sizes the list for the `room` it has: how tall its sessions' part is, how tall all the rest, and
    /// which session the "needs you" card under the sessions is for, if any. Its height follows all the
    /// sessions, not the search result, so it holds still while you type.
    /// The card is for a waiting session whose own row is out of sight (further down than fits, or in a
    /// folded group); one whose row shows says so itself.
    private func fitList(room: CGFloat) -> (scroll: CGFloat, rest: CGFloat, card: String?) {
        let sizes = store.groupSizes, loose = store.looseCount
        var rest = Metrics.header + Metrics.search + Metrics.bottom
        if store.desktopNeedsPermission { rest += Metrics.cardTop + Metrics.card }
        if store.sharedFolder != nil { rest += Metrics.cardTop + Metrics.card }
        var scroll = Metrics.sessionsHeight(sizes, loose: loose, room: room - rest)
        let waiting = store.sessions.filter { $0.status == .waiting }.map { ($0.id, rowTop(of: $0.id)) }
        func hidden(_ top: CGFloat?) -> Bool { top.map { $0 + Metrics.row > scroll } ?? true }
        guard waiting.contains(where: { hidden($0.1) }) else { return (scroll, rest, nil) }
        rest += Metrics.cardTop + Metrics.card
        scroll = Metrics.sessionsHeight(sizes, loose: loose, room: room - rest)
        return (scroll, rest, waiting.first { hidden($0.1) }?.0)
    }

    // MARK: - Round button mode: the list is a window of its own, next to the button

    private func openButtonList() {
        let current = generation
        // 1. Build the list (still invisible) and put its window in place, under the button's.
        listMounted = true
        layout()
        showBesideWidget(listPanel, .below)
        // 2. On the next turn, with the list built, let it spring in. Starting the animation only now
        //    keeps the building out of it, and a list that was closing turns around from where it is.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.generation == current else { return }
            self.animateList(open: true)
        }
    }

    private func closeButtonList(animated: Bool) {
        let current = generation
        let finish = { [weak self] in
            guard let self, self.generation == current else { return }
            // Closing the list's window also hands the keyboard back, if the search box had it.
            self.listPanel.orderOut(nil)
            if !self.store.query.isEmpty { self.store.query = "" }
            // Keep the views a while: opening again soon is then instant.
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.generation == current else { return }
                self.listMounted = false
            }
            self.unmountWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: work)
        }
        if animated {
            // The list fades and settles back toward the button; only then is its window taken away.
            animateList(open: false, completion: finish)
        } else {
            listView.layer?.removeAllAnimations()
            listView.alphaValue = 0
            finish()
        }
    }

    /// Where the list is while hidden: a little smaller and a little nearer to the button, shrunk toward
    /// the button's side. With "Reduce motion" on it does not move at all, it only fades.
    private func restingTransform(of layer: CALayer) -> CATransform3D {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return CATransform3DIdentity }
        let frame = layer.frame, room = Metrics.shadowRoom
        let scale: CGFloat = 0.96, slide: CGFloat = 8
        // Layers count y upward unless a parent is flipped.
        let yUp = !(layer.superlayer?.contentsAreFlipped() ?? false)
        let buttonIsLow = listAbove == yUp
        let pivot = CGPoint(
            x: alignRight ? frame.maxX - room - Metrics.circle / 2 : frame.minX + room + Metrics.circle / 2,
            y: buttonIsLow ? frame.minY + room : frame.maxY - room
        )
        var t = CATransform3DMakeScale(scale, scale, 1)
        t.m41 = (pivot.x - layer.position.x) * (1 - scale)
        t.m42 = (pivot.y - layer.position.y) * (1 - scale) + (buttonIsLow ? -slide : slide)
        return t
    }

    /// Opening and closing are Core Animation on the list's layer: the system moves and fades the
    /// finished picture of the list, so it stays smooth even while the app itself is busy, and
    /// the list's content is not laid out or drawn again for any frame of it.
    private func animateList(open: Bool, completion: (() -> Void)? = nil) {
        guard let layer = listView.layer else {
            listView.alphaValue = open ? 1 : 0
            completion?()
            return
        }
        listPanel.contentView?.layoutSubtreeIfNeeded()
        // (With Reduce Motion the list only fades: it stays where it is.)
        let resting = Self.reduceMotion ? CATransform3DIdentity : restingTransform(of: layer)
        // Start from what is on screen right now, so a change of mind mid-way turns around smoothly.
        let moving = layer.animation(forKey: "list.move") != nil || layer.animation(forKey: "list.fade") != nil
        let shown = layer.presentation()
        let fromOpacity = moving ? (shown?.opacity ?? layer.opacity) : (open ? 0 : layer.opacity)
        let fromTransform = moving ? (shown?.transform ?? resting) : (open ? resting : CATransform3DIdentity)
        layer.removeAnimation(forKey: "list.move")
        layer.removeAnimation(forKey: "list.fade")

        CATransaction.begin()
        CATransaction.setCompletionBlock(completion)
        listView.alphaValue = open ? 1 : 0

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = fromOpacity
        fade.toValue = open ? 1 : 0
        let move: CABasicAnimation
        if open {
            // A quick spring with almost no overshoot: it arrives, it doesn't bounce.
            let spring = CASpringAnimation(keyPath: "transform")
            spring.mass = 1
            spring.stiffness = 520
            spring.damping = 40
            spring.duration = min(spring.settlingDuration, 0.6)
            move = spring
            fade.duration = 0.14
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        } else {
            move = CABasicAnimation(keyPath: "transform")
            move.duration = 0.14
            move.timingFunction = CAMediaTimingFunction(name: .easeIn)
            fade.duration = 0.14
            fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
            // Stay in the resting place until the window is taken away.
            move.fillMode = .forwards
            move.isRemovedOnCompletion = false
        }
        move.fromValue = NSValue(caTransform3D: fromTransform)
        move.toValue = NSValue(caTransform3D: open ? CATransform3DIdentity : resting)
        layer.add(move, forKey: "list.move")
        layer.add(fade, forKey: "list.fade")
        CATransaction.commit()
    }

    // MARK: - Dragging

    /// The open list is dragged by its header: everything on screen moves together and the list stays
    /// open. On release the widget settles (the strip on the nearer edge) and the list takes its place.
    func listDragChanged(to mouse: NSPoint = NSEvent.mouseLocation) {
        guard expanded || listDragStart != nil else { return }
        if listDragStart == nil {
            hideToast()
            finishShrink()
            dragging = true
            listDragStart = (mouse, panel.frame.origin, listPanel.frame.origin, circleRect.origin)
        }
        guard let start = listDragStart else { return }
        let dx = mouse.x - start.mouse.x, dy = mouse.y - start.mouse.y
        if style == .button { panel.setFrameOrigin(NSPoint(x: start.widget.x + dx, y: start.widget.y + dy)) }
        listPanel.setFrameOrigin(NSPoint(x: start.list.x + dx, y: start.list.y + dy))
        circleRect.origin = NSPoint(x: start.anchor.x + dx, y: start.anchor.y + dy)
    }

    func listDragEnded() {
        guard listDragStart != nil else { return }
        listDragStart = nil
        dragEnded()
        if style == .strip { pointerMoved() }
    }

    /// Called continuously while the round button is dragged: it follows the mouse.
    func dragChanged() {
        let mouse = NSEvent.mouseLocation
        if !dragging {
            setExpanded(false, animated: false)
            hideToast()
            finishShrink()
            dragOffset = CGPoint(x: mouse.x - circleRect.minX, y: mouse.y - circleRect.minY)
            dragging = true
        }
        circleRect.origin = NSPoint(x: mouse.x - dragOffset.x, y: mouse.y - dragOffset.y)
        panel.setFrameOrigin(NSPoint(x: circleRect.minX - Metrics.badgeRoom, y: circleRect.minY - Metrics.badgeRoom))
    }

    /// On release: the widget stays where it was dropped (kept inside the screen).
    func dragEnded() {
        guard dragging else { return }
        dragging = false
        let center = NSPoint(x: circleRect.midX, y: circleRect.midY)
        let screen = NSScreen.screens.first { NSMouseInRect(center, $0.frame, false) } ?? currentScreen
        if let screen {
            screenID = Self.id(of: screen)
            let visible = screen.visibleFrame
            xFraction = min(max((center.x - visible.minX) / max(visible.width, 1), 0), 1)
            yFraction = min(max((center.y - visible.minY) / max(visible.height, 1), 0), 1)
            if style == .strip { stripTop = min(max((circleRect.maxY - visible.minY) / max(visible.height, 1), 0), 1) }
        }
        layout()
        if keepListOpen { setExpanded(true) }
    }

    private static func id(of screen: NSScreen) -> UInt32? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    /// The saved screen if it's still connected; otherwise the main screen.
    var currentScreen: NSScreen? {
        if let id = screenID, let s = NSScreen.screens.first(where: { Self.id(of: $0) == id }) { return s }
        return NSScreen.screens.first ?? NSScreen.main
    }

    /// The screen the widget is on (where Juggle's own windows open, such as "Set Up Juggle").
    var widgetScreen: NSScreen? { currentScreen }

    // MARK: - Layout

    func layout() {
        if dragging { return }
        guard let screen = currentScreen else { return }
        if screenID == nil { screenID = Self.id(of: screen) }
        let visible = screen.visibleFrame
        let d = Metrics.circle, inset = Metrics.edge
        if style == .strip {
            layoutStrip(in: visible)
            return
        }

        // The round button: at its saved place, always fully on screen.
        let cx = min(max(visible.minX + visible.width * xFraction, visible.minX + inset + d / 2), visible.maxX - inset - d / 2)
        let cy = min(max(visible.minY + visible.height * yFraction, visible.minY + inset + d / 2), visible.maxY - inset - d / 2)
        // On whole points: windows are placed on whole points anyway, and the list is measured from here.
        circleRect = NSRect(x: (cx - d / 2).rounded(), y: (cy - d / 2).rounded(), width: d, height: d)
        let buttonFrame = circleRect.insetBy(dx: -Metrics.badgeRoom, dy: -Metrics.badgeRoom)
        if panel.frame != buttonFrame { panel.setFrame(buttonFrame, display: true) }

        guard expanded else { return }

        // The list: above the button when it fits there (or there's more room), else below.
        let ideal = fitList(room: Metrics.maxListHeight)
        let wanted = ideal.rest + ideal.scroll
        let spaceAbove = (visible.maxY - inset - circleRect.maxY - Metrics.gap).rounded(.down)
        let spaceBelow = (circleRect.minY - Metrics.gap - (visible.minY + inset)).rounded(.down)
        let above = spaceAbove >= wanted || spaceAbove >= spaceBelow
        if above != listAbove { listAbove = above }
        let right = cx > visible.midX
        if right != alignRight { alignRight = right }
        let (scroll, rest, card) = fitList(room: min(Metrics.maxListHeight, above ? spaceAbove : spaceBelow))
        let height = rest + scroll
        if card != waitingCard { waitingCard = card }
        if above != listFromBottom { listFromBottom = above }

        let x = right ? circleRect.maxX - Metrics.listWidth : circleRect.minX
        listRect = NSRect(
            x: min(max(x, visible.minX + inset), visible.maxX - inset - Metrics.listWidth),
            y: above ? circleRect.maxY + Metrics.gap : circleRect.minY - Metrics.gap - height,
            width: Metrics.listWidth,
            height: height
        )
        // The window is larger than the list by the room its shadow needs.
        place(list: listRect.insetBy(dx: -Metrics.shadowRoom, dy: -Metrics.shadowRoom), scroll: scroll)
    }

    /// A drag moves the window from where it is: a shrink still to come is done now, not after it.
    private func finishShrink() {
        guard let pending = shrink else { return }
        pending.work.cancel()
        shrink = nil
        listPanel.setFrame(pending.frame, display: true)
    }

    /// Gives the list its window `frame` and its sessions' part its height. When a session comes or goes,
    /// the list grows or shrinks with the same motion as its rows: a list that grows gets its larger
    /// window first and grows into it; one that shrinks keeps its window until it has, so that its last
    /// rows and its bottom edge are never cut off ahead of the rows moving up.
    private func place(list frame: NSRect, scroll: CGFloat) {
        let animate = listPanel.isVisible && !dragging && !Self.reduceMotion
        if let pending = shrink, pending.frame == frame {
            // (Already on its way.)
        } else {
            if let pending = shrink { pending.work.cancel() }
            shrink = nil
            let old = listPanel.frame
            let sameEdge = listFromBottom ? abs(old.minY - frame.minY) < 0.5 : abs(old.maxY - frame.maxY) < 0.5
            if animate, frame.height < old.height, old.minX == frame.minX, old.width == frame.width, sameEdge {
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.shrink = nil
                    self.listPanel.setFrame(frame, display: true)
                }
                shrink = (frame, work)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
            } else if old != frame {
                // The window's new size is laid out before the list starts to grow, so the growing
                // is all the animation moves (with both in one update the whole list would slide
                // from the window's middle).
                listPanel.setFrame(frame, display: true)
                listPanel.contentView?.layoutSubtreeIfNeeded()
            }
        }
        if scroll != scrollHeight {
            if animate { withAnimation(Self.stripMotion) { scrollHeight = scroll } } else { scrollHeight = scroll }
        }
    }

    // MARK: - Pop-ups

    /// How long a pop-up stays.
    private static let toastTime: TimeInterval = 5

    private func showToast(_ session: Session, _ text: String) {
        // Only news: what Juggle learns while it is starting up is the state of things, not an event.
        guard Date().timeIntervalSince(startedAt) > 5 else { return }
        guard !expanded, !dragging, widgetShown, currentScreen != nil else { return }
        toastGeneration += 1
        let item = ToastItem(session: session, text: text)
        // News about a session replaces what was showing about it.
        var stale = toast.items.filter { $0.session.id == session.id }.map(\.id)
        if style == .strip {
            // Beside its session's icon (beside the mark, when the session has no icon in view). What
            // stood in that place makes way: two pop-ups cannot share it.
            let slot = stripSlot(of: session.id) ?? Metrics.markSlot
            stale += toast.items.filter { toast.slots[$0.id] == slot && !stale.contains($0.id) }.map(\.id)
            toast.slots[item.id] = slot
        }
        stale.forEach { toastTimers.removeValue(forKey: $0)?.cancel() }
        layoutToasts(count: toast.items.count - stale.count + 1)
        showBesideWidget(toastPanel, .above)
        withAnimation(ToastStack.motion) {
            toast.items.removeAll { stale.contains($0.id) }
            toast.items.insert(item, at: 0)
            // Past the three that show, a few wait their turn; older ones than that are let go.
            if toast.items.count > 6 { toast.items.removeLast(toast.items.count - 6) }
        }
        if !toast.expanded { startToastTimer(item.id) }
    }

    private func startToastTimer(_ id: UUID) {
        toastTimers[id]?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.dismissToast(id) }
        toastTimers[id] = work
        // What asks something of you (a question, an error) is given twice as long to be noticed.
        let asks = toast.items.first { $0.id == id }.map { $0.session.status == .waiting || $0.session.failed } ?? false
        DispatchQueue.main.asyncAfter(deadline: .now() + (asks ? 2 : 1) * Self.toastTime, execute: work)
    }

    private func dismissToast(_ id: UUID) {
        toastTimers.removeValue(forKey: id)?.cancel()
        guard toast.items.contains(where: { $0.id == id }) else { return }
        toastGeneration += 1
        let current = toastGeneration
        withAnimation(ToastStack.motion) { toast.items.removeAll { $0.id == id } }
        toast.slots[id] = nil
        // Once the leaving animation is over: fit the window to what is left, or take it away.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
            guard let self, self.toastGeneration == current else { return }
            if self.toast.items.isEmpty {
                self.toast.expanded = false
                self.toastPanel.orderOut(nil)
            } else {
                self.layoutToasts(count: self.toast.items.count)
            }
        }
    }

    /// The mouse came onto the stack or left it. On it, the pop-ups spread out and their clocks stop;
    /// when it leaves, they gather again and each gets its full time back.
    private func toastHoverChanged(_ inside: Bool) {
        toastHoverWork?.cancel()
        toastHoverWork = nil
        if style == .strip { return } // beside the strip each stands alone: nothing to spread out
        if inside {
            guard !toast.expanded, !toast.items.isEmpty else { return }
            toastTimers.values.forEach { $0.cancel() }
            toastTimers = [:]
            toastGeneration += 1
            layoutToasts(count: toast.items.count, expanded: true) // room first, then the movement
            withAnimation(ToastStack.motion) { toast.expanded = true }
        } else {
            // A moment's grace, so crossing the edge of the stack doesn't fold it.
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.toast.expanded else { return }
                self.toastGeneration += 1
                let current = self.toastGeneration
                withAnimation(ToastStack.motion) { self.toast.expanded = false }
                self.toast.items.forEach { self.startToastTimer($0.id) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
                    guard let self, self.toastGeneration == current, !self.toast.items.isEmpty else { return }
                    self.layoutToasts(count: self.toast.items.count)
                }
            }
            toastHoverWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
        }
    }

    /// Places the pop-ups' window next to the button, just large enough for the stack as it is
    /// (or is about to be). It only ever grows before a movement and shrinks after one.
    private func layoutToasts(count: Int, expanded: Bool? = nil) {
        guard let screen = currentScreen else { return }
        let visible = screen.visibleFrame
        let spread = expanded ?? toast.expanded
        let tallest = ToastStack.height(count: ToastStack.limit, expanded: true)
        let height = max(ToastStack.height(count: count, expanded: spread),
                         toastPanel.isVisible ? ToastStack.height(count: toast.items.count, expanded: toast.expanded) : 0)
        if style == .strip {
            // One beside each session's icon (beside the mark, for a session without an icon in view).
            var slots = toast.slots // (one just being added has its place already, and keeps it)
            for item in toast.items {
                slots[item.id] = stripSlot(of: item.session.id) ?? Metrics.markSlot
            }
            if toast.slots != slots { toast.slots = slots }
            if toast.onRight == alignRight { toast.onRight = !alignRight }
            let beside = NSRect(
                x: alignRight ? circleRect.minX - Metrics.gap - Metrics.toastWidth : circleRect.maxX + Metrics.gap,
                y: circleRect.minY, width: Metrics.toastWidth, height: circleRect.height
            )
            let frame = beside.insetBy(dx: -Metrics.toastRoom, dy: -Metrics.toastRoom)
            if toastPanel.frame != frame { toastPanel.setFrame(frame, display: true) }
            return
        }
        let above = circleRect.maxY + Metrics.gap + tallest <= visible.maxY - Metrics.edge
        if toast.above != above { toast.above = above }
        let x = circleRect.midX > visible.midX ? circleRect.maxX - Metrics.toastWidth : circleRect.minX
        let stack = NSRect(
            x: min(max(x, visible.minX + Metrics.edge), visible.maxX - Metrics.edge - Metrics.toastWidth),
            y: above ? circleRect.maxY + Metrics.gap : circleRect.minY - Metrics.gap - height,
            width: Metrics.toastWidth,
            height: height
        )
        let frame = stack.insetBy(dx: -Metrics.toastRoom, dy: -Metrics.toastRoom)
        if toastPanel.frame != frame { toastPanel.setFrame(frame, display: true) }
    }

    /// Takes every pop-up away at once (the list is opening, or the widget is being moved or hidden).
    /// `fading`: quickly, but not in one frame (the list is opening where they are).
    private func hideToast(fading: Bool = false) {
        toastHoverWork?.cancel()
        toastHoverWork = nil
        toastTimers.values.forEach { $0.cancel() }
        toastTimers = [:]
        toastGeneration += 1
        guard toastPanel.isVisible || !toast.items.isEmpty else { return }
        toast.slots = [:]
        toast.expanded = false
        guard fading, !toast.items.isEmpty, !Self.reduceMotion else {
            toast.items = []
            toastPanel.orderOut(nil)
            return
        }
        let current = toastGeneration
        withAnimation(.easeOut(duration: 0.12)) { toast.items = [] }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self] in
            guard let self, self.toastGeneration == current else { return }
            self.toastPanel.orderOut(nil)
        }
    }
}

/// Fixed sizes shared by the panel and the SwiftUI views, so the window always fits its content.
enum Metrics {
    /// The round button.
    static let circle: CGFloat = 56
    /// The side strip: the list's left end, as far as its icons and their margin.
    static let strip: CGFloat = symbol + 2 * margin
    /// A pop-up beside the strip, level with its session's icon: two lines (the title, then the ask).
    static let callout: CGFloat = 44
    /// Room around the button, inside its window, for the count that sits on its rim.
    static let badgeRoom: CGFloat = 8
    /// Between the button and the list or pop-up.
    static let gap: CGFloat = 8
    /// Closest the widget gets to the screen's edge.
    static let edge: CGFloat = 8
    static let listWidth: CGFloat = 360
    /// Room around the list, inside its window, for the list's shadow and its opening movement.
    static let shadowRoom: CGFloat = 30
    static let maxListHeight: CGFloat = 640
    // The list's grid. Filled shapes (search box, row highlight, cards) start `gutter` from the list's
    // edge, and what is inside them starts `inner` further in. So every symbol stands in one column
    // (from `margin`, `symbol` wide), every text starts on one line after it, and whatever is at the
    // right ends `margin` from the right edge. The top keeps the same distance as the sides.
    static let gutter: CGFloat = 6
    static let inner: CGFloat = 8
    static let margin: CGFloat = gutter + inner
    /// The mark in the header, the status symbol of a row, the symbol of a card.
    static let symbol: CGFloat = 32
    static let symbolGap: CGFloat = 10
    /// Header: the margin above it, the mark, and the gap to the search box.
    static let header: CGFloat = margin + symbol + 8
    static let searchField: CGFloat = 32
    /// The search box and the gap under it.
    static let search: CGFloat = searchField + 4
    /// A group's header: taller than its text, which sits at its foot, so a label is nearer its own rows
    /// than the rows above it (25.5 pt of air above, 14 below, rows 19.5 apart) and reads as theirs.
    static let groupLabel: CGFloat = 32
    static let row: CGFloat = 48
    /// Corner radius of what lies on the list (a row's plate, the search box, a card): half a row, so a
    /// plate's ends run round its symbol at the same distance all the way (`inner` + half a `symbol`).
    /// Anything lower than a row is simply round at the ends.
    static let plate: CGFloat = row / 2
    static let rowSpacing: CGFloat = 2
    static let cardTop: CGFloat = 8
    static let card: CGFloat = 48
    static let bottom: CGFloat = gutter
    static let toast: CGFloat = 58
    /// Room around the pop-ups, inside their window, for their shadows.
    static let toastRoom: CGFloat = 18
    static let toastWidth: CGFloat = 320

    /// Above the rows that have no group header (the pinned ones, or all of them in a list without groups).
    static let pinnedTop: CGFloat = 4
    /// Where a pop-up beside the strip goes whose session has no icon in view: beside the mark (this far
    /// below the strip's top).
    static let markSlot: CGFloat = margin + symbol / 2

    /// The height the list gives its sessions when it has `room` for them: all of them, or, when they
    /// don't all fit, as many whole rows as do (never part of one), and at least one.
    static func sessionsHeight(_ groups: [Int], loose: Int, room: CGFloat) -> CGFloat {
        let all = rowsHeight(groups, loose: loose)
        if all <= room { return all }
        // Where each row ends (and each folded group's header, which stands alone).
        var ends: [CGFloat] = []
        var y: CGFloat = loose > 0 ? pinnedTop : 0
        for i in 0..<loose {
            y += row
            ends.append(y)
            if i < loose - 1 { y += rowSpacing }
        }
        for size in groups {
            y += groupLabel
            if size == 0 { ends.append(y) }
            for i in 0..<size {
                y += row
                ends.append(y)
                if i < size - 1 { y += rowSpacing }
            }
        }
        return max(ends.last { $0 <= room } ?? row, row)
    }

    /// Height of the sessions, given how many each group has and how many stand under no header.
    static func rowsHeight(_ groups: [Int], loose: Int = 0) -> CGFloat {
        if groups.isEmpty && loose == 0 { return row } // the empty state takes one row
        let top = loose > 0 ? pinnedTop + CGFloat(loose) * row + CGFloat(loose - 1) * rowSpacing : 0
        return groups.reduce(top) { $0 + groupLabel + CGFloat($1) * row + CGFloat(max($1 - 1, 0)) * rowSpacing }
    }
}
