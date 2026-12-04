import AppKit
import Combine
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
    /// What macOS calls it, for the status line.
    var name = ""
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

    /// "390×844", "393×852 · iPhone", and "2560×1440 · 1440p · 71%" for
    /// one shown smaller. Rounded down, so a page a little too big never
    /// says 100%.
    static func caption(_ viewport: CGSize, scale: CGFloat, device: String? = nil) -> String {
        let size = "\(Int(viewport.width))×\(Int(viewport.height))" + (device.map { " · \($0)" } ?? "")
        guard scale < 1 else { return size }
        return "\(size) · \(max(1, Int((scale * 100).rounded(.down))))%"
    }

    /// Where the page goes on the stage: whole points, so it stays sharp.
    static func shown(_ viewport: CGSize, scale: CGFloat) -> CGSize {
        CGSize(width: max(1, (viewport.width * scale).rounded(.down)), height: max(1, (viewport.height * scale).rounded(.down)))
    }
}

// MARK: - the stage

/// The page on a dark, dotted stage, in a frame like the device it is
/// the size of, with its size under it. A page too big for the stage is
/// drawn smaller by its holder's bounds: the holder's bounds are the
/// page's own size and its frame the size shown, so the page is still
/// laid out at its own width, pictures of it are still full size, and a
/// point in it (a click of yours, or one the agent hands the view) still
/// converts to the page's own coordinates.
final class LabStage: NSView {
    let bezel = NSView()
    /// The page's corners clipped, unscaled.
    let screen = NSView()
    let holder = NSView()
    let cover = AgentWatch.Cover()
    let captionPill = NSView()
    let caption = NSTextField(labelWithString: "")
    let empty = NSTextField(labelWithString: "The page an agent works in shows here.")
    /// The agent's marks, over everything and in the way of nothing.
    var marks: NSView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let marks { addSubview(marks) }
        }
    }
    /// The page's size, its scale, and where it is drawn from the stage's
    /// top left, each time the stage is laid out.
    var laidOut: (CGSize, CGFloat, CGRect) -> Void = { _, _, _ in }
    private(set) weak var web: WKWebView?
    private var watching: NSObjectProtocol?
    private var drawnSize = CGSize.zero

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        bezel.wantsLayer = true
        bezel.layer?.backgroundColor = Palette.NS.stageShell.cgColor
        bezel.layer?.borderColor = Palette.NS.stageRing.cgColor
        bezel.layer?.borderWidth = 1
        bezel.layer?.cornerCurve = .continuous
        screen.wantsLayer = true
        screen.layer?.backgroundColor = NSColor.white.cgColor
        screen.layer?.cornerRadius = Radius.control
        screen.layer?.cornerCurve = .continuous
        screen.layer?.masksToBounds = true
        screen.addSubview(holder)
        captionPill.wantsLayer = true
        captionPill.layer?.backgroundColor = Palette.NS.stageFill.cgColor
        captionPill.addSubview(caption)
        addSubview(bezel)
        addSubview(screen)
        addSubview(cover)
        addSubview(captionPill)
        addSubview(empty)
        caption.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        empty.font = .systemFont(ofSize: 13)
        for label in [caption, empty] {
            label.textColor = Palette.NS.stageInk
            label.alignment = .center
        }
        show(nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var mouseDownCanMoveWindow: Bool { false }

    /// The stage, a little lighter in its middle, dotted every 22 points.
    override func draw(_ dirtyRect: NSRect) {
        Palette.NS.stage.setFill()
        dirtyRect.fill()
        NSGradient(starting: Palette.NS.stageGlow, ending: Palette.NS.stage)?
            .draw(in: bounds.insetBy(dx: -bounds.width * 0.2, dy: -bounds.height * 0.2), relativeCenterPosition: NSPoint(x: 0, y: 0.15))
        let dots = NSBezierPath()
        let step: CGFloat = 22
        var y = (dirtyRect.minY / step).rounded(.down) * step + step / 2
        while y < dirtyRect.maxY {
            var x = (dirtyRect.minX / step).rounded(.down) * step + step / 2
            while x < dirtyRect.maxX {
                dots.appendOval(in: NSRect(x: x - 0.75, y: y - 0.75, width: 1.5, height: 1.5))
                x += step
            }
            y += step
        }
        Palette.NS.stageDot.setFill()
        dots.fill()
    }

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
        if drawnSize != bounds.size {
            drawnSize = bounds.size
            needsDisplay = true
        }
        marks?.frame = bounds
        let here = holds
        for view in [bezel, screen, captionPill] { view.isHidden = !here }
        empty.isHidden = here
        empty.sizeToFit()
        empty.frame.origin = NSPoint(x: ((bounds.width - empty.frame.width) / 2).rounded(), y: ((bounds.height - empty.frame.height) / 2).rounded())
        guard here, let web else {
            cover.frame = .zero
            laidOut(.zero, 1, .zero)
            return
        }
        let viewport = web.frame.size
        let scale = LabFit.scale(viewport, in: bounds.size)
        let size = LabFit.shown(viewport, scale: scale)
        let look = LabDevices.frame(viewport, scale: scale)
        caption.stringValue = LabFit.caption(viewport, scale: scale, device: LabDevices.name(for: viewport))
        caption.sizeToFit()
        // The frame and its caption together in the middle of the stage.
        let tall = size.height + 2 * LabFit.bezel + LabFit.caption
        let left = ((bounds.width - size.width) / 2).rounded()
        let bottom = ((bounds.height - tall) / 2).rounded() + LabFit.caption + LabFit.bezel
        screen.frame = NSRect(x: left, y: bottom, width: size.width, height: size.height)
        screen.layer?.cornerRadius = look.corner
        bezel.frame = screen.frame.insetBy(dx: -look.border, dy: -look.border)
        bezel.layer?.cornerRadius = look.corner + look.border
        holder.frame = screen.bounds
        holder.bounds = NSRect(origin: .zero, size: viewport)
        web.setFrameOrigin(.zero)
        cover.frame = screen.frame
        let pill = NSSize(width: caption.frame.width + 16, height: caption.frame.height + 6)
        captionPill.frame = NSRect(x: ((bounds.width - pill.width) / 2).rounded(),
                                   y: bezel.frame.minY - 10 - pill.height, width: pill.width, height: pill.height)
        captionPill.layer?.cornerRadius = pill.height / 2
        caption.frame.origin = NSPoint(x: 8, y: 3)
        laidOut(viewport, scale, LabGeometry.fromTop(screen.frame, height: bounds.height))
    }
}

/// The Lab's whole content: the bar on top, the stage, the steps beside
/// it (under it in a narrow Lab), and the status line at the foot. Drawn
/// dark whatever the Mac's appearance, as the stage is.
final class LabView: NSView {
    static let barHeight: CGFloat = 48
    static let footHeight: CGFloat = 30
    /// Narrower than this, the steps go under the stage.
    static let narrow: CGFloat = 980
    /// The steps' height under the stage, at most.
    static let below: CGFloat = 260

    let model = LabModel()
    let stage = LabStage(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
    let bar: LabHost<LabTopBar>
    let side: LabHost<LabStepsList>
    let foot: LabHost<LabStatusLine>
    let marks: LabHost<LabMarksView>
    private let sideLine = NSView()

    override init(frame: NSRect) {
        bar = LabHost(rootView: LabTopBar(model: model))
        side = LabHost(rootView: LabStepsList(model: model))
        foot = LabHost(rootView: LabStatusLine(model: model))
        marks = LabHost(rootView: LabMarksView(model: model))
        super.init(frame: frame)
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.backgroundColor = Palette.NS.stageRaised.cgColor
        marks.passesClicks = true
        stage.marks = marks
        stage.laidOut = { [weak self] viewport, scale, screen in
            guard let model = self?.model else { return }
            // After layout, not in it: what the marks and the bar draw
            // follows on the next pass.
            DispatchQueue.main.async {
                model.set(\.viewport, viewport)
                model.set(\.scale, scale)
                model.set(\.screen, screen)
            }
        }
        sideLine.wantsLayer = true
        sideLine.layer?.backgroundColor = Palette.NS.stageLine.cgColor
        for view in [stage, side, sideLine, foot, bar] as [NSView] { addSubview(view) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// Whether the steps are under the stage rather than beside it.
    var sideBelow: Bool { bounds.width < Self.narrow }

    override func layout() {
        super.layout()
        let width = bounds.width
        bar.frame = NSRect(x: 0, y: bounds.height - Self.barHeight, width: width, height: Self.barHeight)
        foot.frame = NSRect(x: 0, y: 0, width: width, height: Self.footHeight)
        let middle = NSRect(x: 0, y: Self.footHeight, width: width, height: max(0, bounds.height - Self.barHeight - Self.footHeight))
        if sideBelow {
            let tall = min(Self.below, (middle.height * 0.4).rounded())
            side.frame = NSRect(x: 0, y: middle.minY, width: width, height: tall)
            sideLine.frame = NSRect(x: 0, y: side.frame.maxY - 1, width: width, height: 1)
            stage.frame = NSRect(x: 0, y: side.frame.maxY, width: width, height: max(0, middle.height - tall))
        } else {
            let wide = Metrics.side
            side.frame = NSRect(x: width - wide, y: middle.minY, width: wide, height: middle.height)
            sideLine.frame = NSRect(x: side.frame.minX, y: middle.minY, width: 1, height: middle.height)
            stage.frame = NSRect(x: 0, y: middle.minY, width: max(0, width - wide), height: middle.height)
        }
    }

    /// What the bar, the cover and the stage's foot say for the page shown.
    func say(client: String?, ask: String?, held: Bool, hasPage: Bool) {
        stage.cover.isHidden = held || !hasPage
        model.set(\.client, client)
        model.set(\.ask, hasPage ? ask : nil)
        model.set(\.held, hasPage && held)
        model.set(\.hasPage, hasPage)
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
    /// What the Lab shows, once it has been made.
    var model: LabModel? { view?.model }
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
    /// A tab you picked in the strip: shown until you pick another, even
    /// while the agent works in another of its tabs.
    private var picked: Tab.ID?
    /// What the bar follows of the tab shown and its agent.
    private var following: [AnyCancellable] = []
    private var loading: NSKeyValueObservation?
    private var refreshing = false
    /// The step whose keys the bubble shows.
    private var keysOf: Int?
    private var clicks: Any?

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

    /// The last agent done: the Lab goes, unless it is kept open, when
    /// it stays with the hub's tabs.
    func sessionsEnded() {
        guard AgentHub.shared.pinned else { return close() }
        client = nil
        refresh()
    }

    /// Keep Open, pressed: pinned, or unpinned and the hub's tabs closed.
    func togglePin() {
        AgentHub.shared.pinned.toggle()
        if !AgentHub.shared.pinned { AgentControl.shared.unpinned() }
        refresh()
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
        // A hub's tab on the stage again.
        if hosted == nil, let first = sessionTabs().first { host(first, client: client ?? session()?.client ?? "") }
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
        picked = nil
        // The next agent's steps start afresh.
        if let model = view?.model {
            model.steps = LabSteps()
            model.marks = LabMarks()
            model.tally = nil
            model.you = nil
        }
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
        // The title bar the Lab's own dark, its words left to the bar.
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.backgroundColor = Palette.NS.stageRaised
        panel.appearance = NSAppearance(named: .darkAqua)
        let view = LabView(frame: panel.contentLayoutRect)
        view.model.press = { [weak self] in self?.pressed() }
        view.model.stop = { AgentControl.shared.stopSession() }
        view.model.pick = { [weak self] id in self?.pick(id) }
        view.model.pin = { [weak self] in self?.togglePin() }
        view.model.pinnable = true
        // Your clicks in the Lab, for the You mark and view_state. Agents'
        // clicks are handed to the page's view and never come this way.
        clicks = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            MainActor.assumeIsolated { self?.clicked(event) }
            return event
        }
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
            return LabDisplay(id: id, frame: screen.frame, visibleFrame: screen.visibleFrame, windows: count, name: screen.localizedName)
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
    /// left there. `byYou`: picked in the strip, and kept there while the
    /// agent works in its other tabs.
    @discardableResult
    func host(_ tab: Tab, client: String, byYou: Bool = false) -> Bool {
        guard isOpen, let view else { return false }
        if hosted === tab, view.stage.holds {
            self.client = client
            picked = byYou ? tab.id : nil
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
        picked = byYou ? tab.id : nil
        view.stage.show(web)
        if tab.agent { PageRoom.seen(web) }
        follow(tab)
        view.model.set(\.tally, nil)
        refresh()
        tallied()
        return true
    }

    /// The tab an agent works in now: on the stage, unless you picked
    /// another of its tabs in the strip and it is still open.
    func working(on tab: Tab, client: String) {
        if let picked, picked != tab.id, sessionTabs().contains(where: { $0.id == picked }) { return }
        host(tab, client: client)
    }

    /// A tab of the strip, picked: on the stage, the agent's own choice of
    /// tab unchanged.
    func pick(_ id: Tab.ID) {
        guard let tab = sessionTabs().first(where: { $0.id == id }) else { return }
        host(tab, client: client ?? session()?.client ?? "", byYou: true)
    }

    /// The page back in the room at its size, if it is the one shown.
    func release(_ id: Tab.ID) {
        guard let tab = hosted, tab.id == id, let view else { return }
        let here = view.stage.holds
        let size = tab.web.frame.size
        hosted = nil
        client = nil
        if picked == id { picked = nil }
        follow(nil)
        view.stage.show(nil)
        if here {
            tab.web.removeFromSuperview()
            PageRoom.headless.house(tab, size: hostedHeadless ? size : nil)
        }
        refresh()
    }

    /// A page moved to another window: the one shown here taken by your
    /// window's stage, as a live tab is when you pick it, says so at once.
    func moved(_ web: WKWebView) {
        guard isOpen, let view, hosted?.web === web else { return }
        view.stage.needsLayout = true
        refresh()
    }

    /// The bar and the cover, and the title, for what is on the stage now.
    func refresh() {
        guard let view, let panel else { return }
        let tab = view.stage.holds ? hosted : nil
        let state = tab.flatMap { AgentWatch.shared.watch(for: $0.id) }
        let session = session()
        let who = client ?? session?.client
        view.say(client: who, ask: state?.ask, held: state?.held == true, hasPage: tab != nil)
        panel.title = who.map { "\(Self.title) — \($0)" } ?? Self.title
        let model = view.model
        // Kept open and no agent working: the page is yours to browse, no
        // Take Over needed. While one works, the cover is back.
        let free = tab != nil && AgentHub.shared.pinned && !(session?.busy ?? false)
        model.set(\.free, free)
        model.set(\.pinned, AgentHub.shared.pinned)
        if free { view.stage.cover.isHidden = true }
        model.set(\.busy, session?.busy ?? false)
        model.set(\.away, hosted != nil && tab == nil)
        model.set(\.shownTab, hosted?.id)
        model.set(\.address, hosted?.address)
        model.set(\.loading, hosted?.loading ?? false)
        model.set(\.display, place.map { $0.display.name.isEmpty ? nil : $0.display.name } ?? nil)
        model.set(\.tabs, sessionTabs().map { each in
            LabModel.TabItem(id: each.id, title: each.title.isEmpty ? (each.address?.host ?? "") : each.title,
                             icon: each.icon, shown: each === hosted)
        })
        view.needsLayout = true
    }

    /// Refreshed once, after whatever is changing now has changed.
    private func soon() {
        guard !refreshing else { return }
        refreshing = true
        DispatchQueue.main.async { [weak self] in
            self?.refreshing = false
            self?.refresh()
        }
    }

    /// The tab shown and its agent, watched for the bar: its title,
    /// address and loading, and whether the agent is working.
    private func follow(_ tab: Tab?) {
        following = []
        loading = nil
        guard let tab else { return }
        following.append(tab.objectWillChange.sink { [weak self] _ in MainActor.assumeIsolated { self?.soon() } })
        if let session = session() {
            following.append(session.objectWillChange.sink { [weak self] _ in MainActor.assumeIsolated { self?.soon() } })
        }
        let model = view?.model
        loading = tab.web.observe(\.estimatedProgress, options: [.initial, .new]) { web, _ in
            MainActor.assumeIsolated { model?.set(\.progress, web.estimatedProgress) }
        }
    }

    /// The agent whose page is shown, or else the first let in.
    private func session() -> AgentSession? {
        let all = AgentControl.shared.sessions.filter { $0.consent.state == .allowed }
        if let hosted, let owner = all.first(where: { $0.own.contains(hosted.id) }) { return owner }
        return all.first { $0.client == client } ?? all.first
    }

    /// The tabs of that agent: its headless pages, then its live tabs.
    private func sessionTabs() -> [Tab] {
        guard let session = session(), let browser = session.browser else {
            let hub = AgentHub.shared.tabs
            return hub.isEmpty ? (hosted.map { [$0] } ?? []) : hub
        }
        return (browser.agentPages + browser.tabs).filter { session.own.contains($0.id) }
    }

    // MARK: steps and marks

    /// A step begun, for the list: the marks of the one before go.
    func began(_ verb: String, _ request: [String: Any], tab: Tab.ID?) -> Int? {
        guard let model = view?.model else { return nil }
        model.marks.box = nil
        model.marks.keys = nil
        keysOf = nil
        return model.steps.begin(verb, target: LabSteps.target(verb, request), tab: tab, at: ProcessInfo.processInfo.systemUptime)
    }

    /// The element a step acts on, as found just before it acts; and for
    /// one typed into, what of the text may be shown.
    func located(_ step: Int?, _ element: [String: Any], typed: String?) {
        guard let step, let model = view?.model, element["role"] != nil else { return }
        model.steps.located(step, role: element["role"] as? String ?? "", name: element["name"] as? String ?? "",
                            secret: element["secret"] as? Bool == true, typed: typed)
    }

    func ended(_ step: Int?, error: String?) {
        guard let step, let model = view?.model else { return }
        model.steps.end(step, error: error, at: ProcessInfo.processInfo.systemUptime)
        tallied()
        // The keys a while longer, then gone.
        guard keysOf == step else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.keysOf == step else { return }
            self.keysOf = nil
            self.view?.model.marks.keys = nil
        }
    }

    enum Mark { case click, hover, drag, type, select, press }

    /// What the agent does on a page, marked over it while it is shown:
    /// `at` and `to` in the page's CSS pixels from its top left, `box` the
    /// element's as the page measured it just before.
    func mark(_ kind: Mark, on tab: Tab, at: CGPoint? = nil, to: CGPoint? = nil, box: CGRect? = nil,
              keys: String? = nil, step: Int? = nil) {
        guard isOpen, let model = view?.model else { return }
        var marks = model.marks
        if marks.tab != tab.id { marks = LabMarks(tab: tab.id) }
        marks.zoom = tab.web.pageZoom > 0 ? tab.web.pageZoom : 1
        if let box { marks.box = box }
        let point = at ?? box.map { CGPoint(x: $0.midX, y: $0.midY) }
        if let point, kind != .type {
            marks.pointer = point
            marks.moves += 1
        }
        switch kind {
        case .type:
            marks.keys = keys ?? model.steps.step(step)?.keys
            keysOf = step
        case .press:
            marks.keys = keys
            keysOf = step
        default:
            break
        }
        model.marks = marks
        // The ripple once the pointer is there, and a drag's far end after:
        // at once where nothing should move.
        let later: (@escaping @MainActor () -> Void) -> Void = { change in
            let there = Motion.duration(.slow)
            guard there > 0 else { return change() }
            DispatchQueue.main.asyncAfter(deadline: .now() + there) { MainActor.assumeIsolated { change() } }
        }
        if kind == .click {
            later { [weak model] in
                guard let model, model.marks.tab == tab.id else { return }
                model.marks.clicks += 1
            }
        }
        if kind == .drag, let to {
            later { [weak model] in
                guard let model, model.marks.tab == tab.id else { return }
                model.marks.pointer = to
                model.marks.moves += 1
            }
        }
    }

    /// The console's errors and the failed requests of the page shown,
    /// from its inspector, after each step.
    private func tallied() {
        guard let tab = hosted, let model = view?.model else { return }
        AgentControl.shared.tally(tab) { [weak self, weak model] tally in
            guard self?.hosted === tab else { return }
            model?.set(\.tally, tally)
        }
    }

    /// A click of yours: on the page shown, where the cover lets it through,
    /// kept as where you last clicked.
    func clicked(_ event: NSEvent) {
        guard isOpen, let view, let panel, event.window === panel, let tab = hosted, view.stage.holds,
              view.stage.cover.isHidden else { return }
        let stage = view.stage
        let spot = stage.convert(event.locationInWindow, from: nil)
        guard stage.screen.frame.contains(spot) else { return }
        let web = tab.web
        let inPage = web.convert(event.locationInWindow, from: nil)
        let zoom = web.pageZoom > 0 ? web.pageZoom : 1
        let css = CGPoint(x: inPage.x / zoom, y: (web.isFlipped ? inPage.y : web.bounds.height - inPage.y) / zoom)
        view.model.you = LabYou(tab: tab.id, point: css, zoom: zoom)
        web.evaluateJavaScript(PageScripts.youClicked(x: css.x, y: css.y), in: nil, in: Web.world) { _ in }
    }

    /// Ordered in front again, if it is in front already: a question the
    /// agent asks, never one that brings it from behind your windows.
    func nudge() {
        guard let panel, isOpen, place?.front == true else { return }
        panel.orderFrontRegardless()
    }

    private func pressed() {
        guard let tab = hosted, let client = client ?? session()?.client else { return }
        AgentWatch.shared.press(tab, client: client)
    }

    /// The page given the keys in the Lab, for you once you have taken it
    /// over; or taken from it when you hand it back.
    func keys(to web: WKWebView?) {
        guard let panel else { return }
        if let web, web.window === panel { panel.makeFirstResponder(web) } else if web == nil { panel.makeFirstResponder(nil) }
    }
}
