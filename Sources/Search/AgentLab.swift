import AppKit
import WebKit

// The Agent Lab: a window where you see the page a coding agent works in,
// on a display of its own when there is one to spare. It opens when an
// agent is let in and goes when the last one is done, and it never takes
// your focus: a panel that doesn't make Lun active, ordered in without
// becoming key, the pointer never moved. It becomes key only if you click
// it, and comes forward on its own only to a display you aren't working on.
//
// With one display, or once the display it was on is unplugged, it fills
// that screen behind your windows and stays there: Window › Agent Lab
// brings it forward when you ask. Drag it to another display and that is
// where it goes from then on, remembered for each set of displays, so a
// desk with three and a laptop alone each keep their own answer.
//
// The page is the agent's own view, moved in from the room off every
// screen (PageRoom.headless) and back again at its size, as the watch
// window's was. Its watch bar (AgentWatch) is the Lab's: what the agent
// asks, and Take Over / Hand Back.

/// A display as placement sees it: its UUID, which stays the same across
/// plugging in and restarts, where it is, and how busy it is.
struct LabDisplay: Equatable {
    let id: String
    let frame: CGRect
    let visibleFrame: CGRect
    /// Normal windows on it now, any app's, the Lab's own left out.
    var windows: Int = 0
}

/// Where the Lab goes, and whether in front of your windows or behind them.
struct LabPlace: Equatable {
    let display: LabDisplay
    let front: Bool
}

/// The Lab's display, worked out from the displays alone, so it can be
/// tried with displays that aren't there.
enum LabPlacement {
    /// The set of displays, in any order: what the choice is kept under.
    static func setKey(_ displays: [LabDisplay]) -> String {
        displays.map(\.id).sorted().joined(separator: "+")
    }

    /// `working`: the display of Lun's key window, or of whatever you are
    /// in. `memory`: the display chosen for each set. `previous`: the one
    /// the Lab is on now, when it is up; `behind`, whether it is behind
    /// your windows there.
    static func place(_ displays: [LabDisplay], working: String?, memory: [String: String],
                      previous: String? = nil, behind: Bool = false) -> LabPlace? {
        guard let first = displays.first else { return nil }
        let yours = displays.first { $0.id == working } ?? first
        func shown(_ id: String?) -> LabDisplay? { displays.first { $0.id == id } }
        // One screen is yours: the Lab waits behind what you're doing.
        guard displays.count > 1 else { return LabPlace(display: first, front: false) }
        if let chosen = memory[setKey(displays)] {
            return shown(chosen).map { LabPlace(display: $0, front: true) } ?? LabPlace(display: yours, front: false)
        }
        if let previous {
            // Its display unplugged: onto yours, but behind, never over
            // what you're doing.
            guard let still = shown(previous) else { return LabPlace(display: yours, front: false) }
            return LabPlace(display: still, front: !behind)
        }
        // The quietest display you aren't on; the first of them if even.
        let spare = displays.filter { $0.id != yours.id }
        let quietest = spare.min { $0.windows < $1.windows } ?? yours
        return LabPlace(display: quietest, front: true)
    }

    /// The display most of `frame` is on.
    static func display(under frame: CGRect, in displays: [LabDisplay]) -> LabDisplay? {
        let area = { (display: LabDisplay) -> CGFloat in
            let common = display.frame.intersection(frame)
            return common.isNull ? 0 : common.width * common.height
        }
        return displays.filter { area($0) > 0 }.max { area($0) < area($1) }
    }

    /// The memory once the Lab has landed on a display. Only a move of
    /// yours is remembered; Lun's own placing never is, and with one
    /// display there is nothing to choose.
    static func remember(_ memory: [String: String], displays: [LabDisplay], landedOn: String?, byLun: Bool) -> [String: String] {
        guard !byLun, displays.count > 1, let landedOn, displays.contains(where: { $0.id == landedOn }) else { return memory }
        var memory = memory
        memory[setKey(displays)] = landedOn
        return memory
    }
}

/// The page's size on the stage: as it is if it fits, smaller if not.
enum LabFit {
    /// From the stage's edge to the frame round the page.
    static let padding: CGFloat = 32
    /// The frame round the page.
    static let bezel: CGFloat = 10
    /// Under the frame, for the page's size.
    static let caption: CGFloat = 28

    /// 1 for a page that fits, less for one that doesn't; never more.
    static func scale(_ viewport: CGSize, in stage: CGSize) -> CGFloat {
        guard viewport.width > 0, viewport.height > 0 else { return 1 }
        let room = CGSize(width: stage.width - 2 * (padding + bezel),
                          height: stage.height - 2 * (padding + bezel) - caption)
        guard room.width > 1, room.height > 1 else { return 0.01 }
        return min(1, room.width / viewport.width, room.height / viewport.height)
    }

    /// "390×844", and "2560×1440 · 71%" for one shown smaller. Rounded
    /// down, so a page a little too big never says 100%.
    static func caption(_ viewport: CGSize, scale: CGFloat) -> String {
        let size = "\(Int(viewport.width))×\(Int(viewport.height))"
        guard scale < 1 else { return size }
        return "\(size) · \(max(1, Int((scale * 100).rounded(.down))))%"
    }

    /// Where the page goes on the stage: whole points, so it stays sharp.
    static func shown(_ viewport: CGSize, scale: CGFloat) -> CGSize {
        CGSize(width: max(1, (viewport.width * scale).rounded(.down)), height: max(1, (viewport.height * scale).rounded(.down)))
    }
}

// MARK: - the stage

/// The page on a dark stage, in a rounded frame, with its size under it.
/// A page too big for the stage is drawn smaller by its holder's bounds:
/// the holder's bounds are the page's own size and its frame the size
/// shown, so the page is still laid out at its own width, pictures of it
/// are still full size, and a point in it (a click of yours, or one the
/// agent hands the view) still converts to the page's own coordinates.
final class LabStage: NSView {
    let bezel = NSView()
    /// The page's corners clipped, unscaled.
    let screen = NSView()
    let holder = NSView()
    let cover = AgentWatch.Cover()
    let caption = NSTextField(labelWithString: "")
    let empty = NSTextField(labelWithString: "The page an agent works in shows here.")
    private(set) weak var web: WKWebView?
    private var watching: NSObjectProtocol?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Palette.NS.stage.cgColor
        bezel.wantsLayer = true
        bezel.layer?.backgroundColor = Palette.NS.bezel.cgColor
        bezel.layer?.cornerRadius = Radius.panel
        bezel.layer?.cornerCurve = .continuous
        screen.wantsLayer = true
        screen.layer?.cornerRadius = Radius.control
        screen.layer?.cornerCurve = .continuous
        screen.layer?.masksToBounds = true
        screen.addSubview(holder)
        addSubview(bezel)
        addSubview(screen)
        addSubview(cover)
        for label in [caption, empty] {
            label.font = .systemFont(ofSize: 12)
            label.textColor = Palette.NS.stageInk
            label.alignment = .center
            addSubview(label)
        }
        show(nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// The page on the stage, or none.
    func show(_ web: WKWebView?) {
        if let watching { NotificationCenter.default.removeObserver(watching) }
        watching = nil
        self.web = web
        if let web {
            web.removeFromSuperview()
            web.autoresizingMask = []
            web.setFrameOrigin(.zero)
            holder.addSubview(web)
            // emulate, a full-page picture and an audit resize the page
            // while it is here: the stage follows.
            web.postsFrameChangedNotifications = true
            watching = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: web, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.needsLayout = true }
            }
        }
        needsLayout = true
    }

    /// Whether the page is still here: the stage of your window takes a
    /// live tab you pick while it is shown.
    var holds: Bool { web.map { $0.superview === holder } ?? false }

    override func layout() {
        super.layout()
        let here = holds
        for view in [bezel, screen, caption] { view.isHidden = !here }
        empty.isHidden = here
        empty.sizeToFit()
        empty.frame.origin = NSPoint(x: ((bounds.width - empty.frame.width) / 2).rounded(), y: ((bounds.height - empty.frame.height) / 2).rounded())
        guard here, let web else {
            cover.frame = .zero
            return
        }
        let viewport = web.frame.size
        let scale = LabFit.scale(viewport, in: bounds.size)
        let size = LabFit.shown(viewport, scale: scale)
        caption.stringValue = LabFit.caption(viewport, scale: scale)
        caption.sizeToFit()
        // The frame and its caption together in the middle of the stage.
        let tall = size.height + 2 * LabFit.bezel + LabFit.caption
        let left = ((bounds.width - size.width) / 2).rounded()
        let bottom = ((bounds.height - tall) / 2).rounded() + LabFit.caption + LabFit.bezel
        screen.frame = NSRect(x: left, y: bottom, width: size.width, height: size.height)
        bezel.frame = screen.frame.insetBy(dx: -LabFit.bezel, dy: -LabFit.bezel)
        holder.frame = screen.bounds
        holder.bounds = NSRect(origin: .zero, size: viewport)
        web.setFrameOrigin(.zero)
        cover.frame = screen.frame
        caption.frame.origin = NSPoint(x: ((bounds.width - caption.frame.width) / 2).rounded(),
                                       y: bezel.frame.minY - LabFit.caption + ((LabFit.caption - caption.frame.height) / 2).rounded())
    }
}

/// The bar over the stage: what the agent is doing or asks, and the
/// button that takes the page over or hands it back.
final class LabBar: NSView {
    static let height: CGFloat = 52
    let words = NSTextField(wrappingLabelWithString: "")
    let button = NSButton(title: "Take Over", target: nil, action: nil)

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        words.font = .systemFont(ofSize: 13)
        words.textColor = Palette.NS.ink
        words.maximumNumberOfLines = 2
        words.lineBreakMode = .byTruncatingTail
        button.bezelStyle = .rounded
        button.controlSize = .regular
        let row = NSStackView(views: [words, button])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        words.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        words.setContentHuggingPriority(.defaultLow, for: .horizontal)
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        addSubview(row)
        // In the middle of the bar, whatever the words' height.
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        let line = NSBox(frame: NSRect(x: 0, y: 0, width: frame.width, height: 1))
        line.boxType = .separator
        line.autoresizingMask = [.width]
        addSubview(line)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = Palette.NS.ground.cgColor
        }
    }
}

/// The Lab's whole content: the bar on top, the stage under it.
final class LabView: NSView {
    let bar = LabBar(frame: NSRect(x: 0, y: 0, width: 800, height: LabBar.height))
    let stage = LabStage(frame: NSRect(x: 0, y: 0, width: 800, height: 600))

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(stage)
        addSubview(bar)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        bar.frame = NSRect(x: 0, y: bounds.height - LabBar.height, width: bounds.width, height: LabBar.height)
        stage.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(0, bounds.height - LabBar.height))
    }

    /// The bar's words and button for the page shown.
    func say(client: String?, ask: String?, held: Bool, hasPage: Bool) {
        bar.button.isHidden = !hasPage
        stage.cover.isHidden = held || !hasPage
        guard hasPage, let client else {
            bar.words.stringValue = "No agent is working in a page right now."
            return
        }
        if held {
            bar.words.stringValue = "This tab is yours now: \(client) waits until you hand it back." + (ask.map { "\n\($0)" } ?? "")
            bar.button.title = "Hand Back"
        } else {
            bar.words.stringValue = ask.map { "\(client) asks: \($0)" } ?? "Watching \(client)'s tab. Nothing you do here reaches the page."
            bar.button.title = "Take Over"
        }
    }
}

/// Becomes key only when you click it, and never main: Lun's windows stay
/// as they were.
final class LabPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Where Lun puts it, exactly: a display's visible frame, or a test
    /// run's far off every screen, never pulled onto one.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

// MARK: - the window

@MainActor
final class AgentLab: NSObject, NSWindowDelegate {
    static let shared = AgentLab()
    static let title = "Agent Lab"
    /// Where the choice of display is kept, for each set of displays.
    static let memoryKey = "agentLab.displays"

    private(set) var panel: LabPanel?
    private var view: LabView?
    /// The tab whose page is on the stage, and whose agent.
    private(set) weak var hosted: Tab?
    private var client: String?
    /// Whether the page shown is a headless one, put back at its size, or a
    /// live tab of yours, put back at the room's.
    private var hostedHeadless = true
    /// Where it is now, and whether behind your windows there.
    private(set) var place: LabPlace?
    /// Set while Lun moves it, so only your moves are remembered.
    private var placing = false
    private var screens: NSObjectProtocol?
    private var settling = false

    /// Whether a window is the Lab.
    static func holds(_ window: NSWindow?) -> Bool {
        guard let window, let panel = shared.panel else { return false }
        return window === panel
    }

    /// Up, whether or not it shows: a hidden Lun's windows are put away,
    /// and the Lab is still where the agent's page is.
    private(set) var isOpen = false

    // MARK: memory

    static var memory: [String: String] {
        get { Store.settings.dictionary(forKey: memoryKey) as? [String: String] ?? [:] }
        set { Store.settings.set(newValue, forKey: memoryKey) }
    }

    // MARK: opening and closing

    /// Up, where placement says, for an agent let in. Never key, never
    /// Lun made active.
    func open() {
        let panel = made()
        guard !isOpen else { return }
        isOpen = true
        settle(opening: true)
        refresh()
    }

    /// The last agent done. (Keep Open goes here.)
    func sessionsEnded() {
        close()
    }

    /// Window › Agent Lab: forward, because you asked. The one place the
    /// Lab makes Lun active.
    func bringForward() {
        let panel = made()
        if !isOpen {
            isOpen = true
            settle(opening: true)
        }
        if let place { self.place = LabPlace(display: place.display, front: true) }
        refresh()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    /// Gone, its watches ended and its page back in the room at its size.
    func close() {
        AgentWatch.shared.endAll()
        if let hosted { release(hosted.id) }
        panel?.orderOut(nil)
        isOpen = false
        place = nil
    }

    private func made() -> LabPanel {
        if let panel { return panel }
        let panel = LabPanel(contentRect: NSRect(x: PageRoom.far.x, y: PageRoom.far.y, width: 1280, height: 800),
                             styleMask: [.titled, .closable, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = Self.title
        panel.identifier = NSUserInterfaceItemIdentifier("AgentLab")
        panel.isReleasedWhenClosed = false
        // A panel hides when its app isn't active; this one is for watching
        // while you are in another app.
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = false
        panel.level = .normal
        panel.becomesKeyOnlyIfNeeded = false
        // Its own item in the Window menu, not one in the list as well.
        panel.isExcludedFromWindowsMenu = true
        panel.collectionBehavior = [.managed, .fullScreenNone]
        panel.animationBehavior = .none
        // Not put away with Lun hidden (⌘H, or a test run opened hidden):
        // a page in a hidden window counts as out of sight and is slowed,
        // as in the room (PageRoom.headless).
        panel.canHide = false
        let view = LabView(frame: panel.contentLayoutRect)
        view.bar.button.target = self
        view.bar.button.action = #selector(pressed)
        panel.contentView = view
        panel.delegate = self
        self.panel = panel
        self.view = view
        screens = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                         object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.settle(opening: false) }
            // And once the window server has settled the new layout.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self?.settle(opening: false) }
        }
        return panel
    }

    // MARK: placing

    /// The display of Lun's key window, or of whatever you are in.
    static func workingScreen() -> NSScreen? {
        if NSApp.isActive, let key = NSApp.keyWindow, !holds(key), let screen = key.screen { return screen }
        return NSScreen.main
    }

    static func uuid(of screen: NSScreen) -> String? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(CGDirectDisplayID(number.uint32Value))?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String
    }

    /// The displays connected now, each with how many normal windows are on
    /// it: their bounds only, never their names or what's in them.
    static func displays(leaving lab: Int? = nil) -> [LabDisplay] {
        let listed = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let boxes: [CGRect] = listed.compactMap { window in
            guard (window[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  (window[kCGWindowNumber as String] as? NSNumber)?.intValue != lab,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: bounds as CFDictionary)
        }
        return NSScreen.screens.compactMap { screen in
            guard let id = uuid(of: screen),
                  let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            // The window list counts from the top left of the first display.
            let bounds = CGDisplayBounds(CGDirectDisplayID(number.uint32Value))
            let count = boxes.filter { bounds.contains(CGPoint(x: $0.midX, y: $0.midY)) }.count
            return LabDisplay(id: id, frame: screen.frame, visibleFrame: screen.visibleFrame, windows: count)
        }
    }

    /// Where it goes, and there. `opening`: just opened, so ordered as
    /// placement says; otherwise it is only ordered again if its display
    /// changed, so it never comes forward by itself.
    private func settle(opening: Bool) {
        guard let panel, opening || isOpen else { return }
        let displays = Self.displays(leaving: panel.windowNumber)
        let working = Self.workingScreen().flatMap(Self.uuid(of:))
        let before = opening ? nil : place
        guard let next = LabPlacement.place(displays, working: working, memory: Self.memory,
                                            previous: before?.display.id, behind: before.map { !$0.front } ?? false) else {
            put(NSRect(origin: PageRoom.far, size: panel.frame.size))
            if opening { panel.orderBack(nil) }
            return
        }
        place = next
        // A test run's Lab is never on a screen of yours.
        put(Store.testing ? NSRect(origin: PageRoom.far, size: next.display.visibleFrame.size) : next.display.visibleFrame)
        guard opening || before?.display.id != next.display.id else { return }
        if next.front { panel.orderFrontRegardless() } else { panel.orderBack(nil) }
    }

    private func put(_ frame: NSRect) {
        guard let panel, panel.frame != frame else { return }
        placing = true
        panel.setFrame(frame, display: true)
        placing = false
    }

    func windowDidMove(_ notification: Notification) {
        guard !placing, !settling else { return }
        settling = true
        landed()
    }

    /// Your drag over: remembered for this set of displays, and the Lab
    /// filling the display it landed on.
    private func landed() {
        guard NSEvent.pressedMouseButtons & 1 == 0 else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.landed() }
            return
        }
        settling = false
        guard let panel, isOpen else { return }
        let displays = Self.displays(leaving: panel.windowNumber)
        guard let on = LabPlacement.display(under: panel.frame, in: displays) else { return }
        Self.memory = LabPlacement.remember(Self.memory, displays: displays, landedOn: on.id, byLun: false)
        place = LabPlace(display: on, front: true)
        put(Store.testing ? NSRect(origin: PageRoom.far, size: on.visibleFrame.size) : on.visibleFrame)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        // Clicked: in front because you brought it there.
        if let place, !place.front { self.place = LabPlace(display: place.display, front: true) }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        close()
        return false
    }

    // MARK: the page

    /// `tab`'s page on the stage, from the room. A page you have taken
    /// over stays until you hand it back; a tab of yours in your window is
    /// left there.
    @discardableResult
    func host(_ tab: Tab, client: String) -> Bool {
        guard isOpen, let view else { return false }
        if hosted === tab, view.stage.holds {
            self.client = client
            refresh()
            return true
        }
        if let hosted, hosted !== tab, AgentWatch.shared.held(hosted.id) { return false }
        let web = tab.web
        guard web.window === PageRoom.headless.window || web.window === PageRoom.shared.window || Self.holds(web.window) else { return false }
        if let hosted, hosted !== tab { release(hosted.id) }
        // The room lays a headless page out at its own size, fixed, and a
        // live tab at the room's (PageRoom.house).
        if !Self.holds(web.window) { hostedHeadless = web.autoresizingMask.isEmpty }
        hosted = tab
        self.client = client
        view.stage.show(web)
        if tab.agent { PageRoom.seen(web) }
        refresh()
        return true
    }

    /// The page back in the room at its size, if it is the one shown.
    func release(_ id: Tab.ID) {
        guard let tab = hosted, tab.id == id, let view else { return }
        let here = view.stage.holds
        let size = tab.web.frame.size
        hosted = nil
        client = nil
        view.stage.show(nil)
        if here {
            tab.web.removeFromSuperview()
            PageRoom.headless.house(tab, size: hostedHeadless ? size : nil)
        }
        refresh()
    }

    /// The bar and the cover, and the title, for what is on the stage now.
    func refresh() {
        guard let view, let panel else { return }
        let tab = view.stage.holds ? hosted : nil
        let state = tab.flatMap { AgentWatch.shared.watch(for: $0.id) }
        view.say(client: client, ask: state?.ask, held: state?.held == true, hasPage: tab != nil)
        panel.title = client.map { "\(Self.title) — \($0)" } ?? Self.title
        view.needsLayout = true
    }

    /// Ordered in front again, if it is in front already: a question the
    /// agent asks, never one that brings it from behind your windows.
    func nudge() {
        guard let panel, isOpen, place?.front == true else { return }
        panel.orderFrontRegardless()
    }

    @objc private func pressed() {
        guard let tab = hosted, let client else { return }
        AgentWatch.shared.press(tab, client: client)
    }

    /// The page given the keys in the Lab, for you once you have taken it
    /// over; or taken from it when you hand it back.
    func keys(to web: WKWebView?) {
        guard let panel else { return }
        if let web, web.window === panel { panel.makeFirstResponder(web) } else if web == nil { panel.makeFirstResponder(nil) }
    }
}
