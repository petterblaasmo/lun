import AppKit
import Combine
import SwiftUI

// Several windows, each with its tabs (Drice: "un search dans une window et
// un nouveau search dans une autre window").
//
// Each window has a Browser of its own: its tabs, the space it shows, its
// field and panels. What every window shares lives in `Shared` — settings,
// History, bookmarks, downloads — and the spaces and pins are the same
// everywhere: each window shows one space at a time, of its own choosing.
//
// The first window is SwiftUI's scene, as it always was; any other is an
// AppKit window around the same ContentView. With one window, and nobody
// pressing ⌘N, nothing is different from before.
//
// The session: session.json and the other spaces' files belong to the
// oldest window still open — so 1.0.3 reads a real window's tabs — and every
// other window is a line in windows.json, frame and space included.

/// A window's saved state: where it was, which space it showed, and its
/// row of tabs in every space it has one in. The oldest window's rows are
/// in the session files instead, and its line here only holds the frame.
struct WindowRecord: Codable {
    var id = UUID()
    var frame: String?
    var space: UUID = Space.firstID
    /// Rows by space, keyed by the space's identifier.
    var rows: [String: Session.Shape] = [:]
    /// The merged window it was one of, and whether it was tucked behind
    /// the one on screen (see OneWindow.swift). A window of its own has no
    /// merge, and is tucked only while out of sight (see Browsers.outOfSight).
    var merge: UUID?
    var tucked: Bool?
    /// Its column, or the strip across the top, folded away with ⌘S (see
    /// Fold.swift). Nil, as in any line written before it was kept: shown.
    var folded: Bool?
    /// Its tabs down a side (true) or across the top (false), as ⇧⌘S left
    /// them in this window (#502). Nil, as in any line written before each
    /// window had its own: as Settings has them.
    var sidebar: Bool?

    init(space: UUID = Space.firstID) { self.space = space }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? values.decode(UUID.self, forKey: .id)) ?? UUID()
        frame = try? values.decode(String.self, forKey: .frame)
        space = (try? values.decode(UUID.self, forKey: .space)) ?? Space.firstID
        rows = (try? values.decode([String: Session.Shape].self, forKey: .rows)) ?? [:]
        merge = try? values.decode(UUID.self, forKey: .merge)
        tucked = try? values.decode(Bool.self, forKey: .tucked)
        folded = try? values.decode(Bool.self, forKey: .folded)
        sidebar = try? values.decode(Bool.self, forKey: .sidebar)
    }

    var rect: NSRect? { frame.map(NSRectFromString).flatMap { $0.width > 100 && $0.height > 100 ? $0 : nil } }
}

/// The browser whose window is in front, for the menus and everything else
/// that acts on "the" window. It passes on that browser's changes, so a menu
/// item's state follows the window you are in, and what the page in front
/// changes in the menus (PageInMenus). A tab says that itself, not through
/// its browser, and a page come to an empty tab had Share and Boost grey.
@MainActor
final class Front: ObservableObject {
    static let shared = Front()
    @Published private(set) var browser: Browser?
    private var relay: AnyCancellable?

    /// The tab in front, watched, and what the menus were last drawn with
    /// of its page.
    private weak var tab: Tab?
    private var page: AnyCancellable?
    private var drawn: PageInMenus?
    private var looking = false
    private var opening: AnyCancellable?

    init() {
        // The rest of what greys an item says nothing as it changes: a tab
        // that may sleep now, a page an agent has changed. It is looked at as
        // the menu bar is used.
        opening = NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification).sink { [weak self] note in
            MainActor.assumeIsolated {
                guard let menu = note.object as? NSMenu, menu === NSApp.mainMenu else { return }
                self?.objectWillChange.send()
            }
        }
    }

    func set(_ browser: Browser?) {
        guard browser !== self.browser else { return }
        self.browser = browser
        relay = browser?.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
            self?.look()
        }
        look()
    }

    /// The menus are being drawn, with the tab in front as it is now.
    func menusDrawn() {
        drawn = PageInMenus(browser?.active)
    }

    /// Once this turn is over, and what was about to change has: whether the
    /// menus say something else of the tab in front than they were drawn
    /// with. Most pages change nothing there, and draw nothing.
    private func look() {
        guard !looking else { return }
        looking = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.looking = false
                let front = self.browser?.active
                if front !== self.tab || self.page == nil {
                    self.tab = front
                    self.page = front.map { tab in
                        tab.objectWillChange.merge(with: tab.nav.objectWillChange).sink { [weak self] _ in self?.look() }
                    }
                }
                if PageInMenus(front) != self.drawn { self.objectWillChange.send() }
            }
        }
    }
}

/// What greys the menus' items about the tab in front, as far as a page
/// changes it. Not a small window's page: that window takes the keys of the
/// items about it itself (LittleWindow.commands), and greys them
/// (LittleWindow.greying).
private struct PageInMenus: Equatable {
    var back = false, forward = false, asleep = false
    /// Lun's own page in it, such as Settings: Find and the developer tools.
    var own: InternalPage.Kind?
    /// Its site, as asked for and as it came (Tab.pageAddress): Share, Print,
    /// Copy Clean Link, Boost, Developer Mode.
    var asked: String?, came: String?

    @MainActor init(_ tab: Tab?) {
        guard let tab else { return }
        (back, forward, asleep) = (tab.canGoBack, tab.canGoForward, tab.asleep)
        own = tab.page?.kind
        asked = tab.address.map(Self.site)
        came = tab.pageAddress.map(Self.site)
    }

    private static func site(_ url: URL) -> String { "\(url.scheme ?? "")://\(url.host ?? "")" }
}

extension NSWindow {
    /// What AppKit posts at the end of each layout pass of a window.
    static let didLayout = Notification.Name("NSWindowDidLayoutNotification")

    /// Its size left to AppKit and the person. On macOS 26 a hosting view
    /// that is a window's content view follows its root view's animated size
    /// with the window: at the end of each layout pass it sets the frame.
    /// Resized by anything but a drag (tiled, zoomed, set by an extension)
    /// while something at that root animates, the window was set back to a
    /// size on its way, which started the next pass, and so on past AppKit's
    /// limit (as many passes as views): "Layout Window" raised and the app
    /// quit. The frame is all the view does on this notification, and no
    /// window here is sized by an animation in it, so it no longer hears it.
    /// A view inside the content view, as in WindowSlot, never sets it.
    func keepSizeFromContent() {
        guard let contentView else { return }
        NotificationCenter.default.removeObserver(contentView, name: Self.didLayout, object: nil)
    }
}

/// One browser's live view: made once, with its window or the first time
/// a window shows the browser, and from then on moved, never made again,
/// when the browser trades windows (Browsers.rehost). Rebuilt, it laid
/// itself out afresh, favicons and all, at the moment a switch began.
final class BrowserView: NSHostingView<ContentView> {
    var browser: Browser { rootView.browser }

    required init(rootView: ContentView) {
        super.init(rootView: rootView)
        // Its window's slot sizes it, filling it; the window's least size
        // is the slot's (see Browsers.open, SceneRoot).
        sizingOptions = []
        autoresizingMask = [.width, .height]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// How deep in its own layout passes it is now.
    private var layingOut = 0
    /// A constraints update asked for in one of them, still to be passed on.
    private var constraintsDue = false
    /// Constraints updates passed on at once in this turn of the run loop.
    private var markedThisTurn = 0
    /// How many a turn passes on at once: SwiftUI asks for one or two in a
    /// turn of its own; any more in the same turn is a loop.
    static let marksPerTurn = 8

    override func layout() {
        duringLayout { super.layout() }
    }

    /// `body` run as part of this view's layout pass.
    func duringLayout(_ body: () -> Void) {
        layingOut += 1
        defer { layingOut -= 1 }
        body()
    }

    /// A constraints update SwiftUI asks for while this view lays itself out,
    /// or past the first few in one turn, is passed on at the next turn
    /// rather than at once. On macOS 15, in SwiftUI's own window, where the
    /// view sits in a constraint-based host (SceneRoot), each animation frame
    /// rendered in layout asked for one, and so did each Update Constraints
    /// pass that called off SwiftUI's drawing in the background
    /// (cancelAsyncRendering), which marked the window for another pass
    /// inside the same one. A window ran over AppKit's limit (as many passes
    /// as views in it), "Update Constraints in Window" raised and the app
    /// quit, as tabs opened, closed, changed or had their address typed in
    /// (#1097). Sized by its slot (sizingOptions empty above), the view has
    /// no constraints of its own to wait for.
    override var needsUpdateConstraints: Bool {
        get { super.needsUpdateConstraints }
        set {
            guard newValue else {
                super.needsUpdateConstraints = false
                return
            }
            if layingOut == 0, markedThisTurn < Self.marksPerTurn {
                if markedThisTurn == 0 {
                    DispatchQueue.main.async { [weak self] in self?.markedThisTurn = 0 }
                }
                markedThisTurn += 1
                super.needsUpdateConstraints = true
                return
            }
            guard !constraintsDue else { return }
            constraintsDue = true
            DispatchQueue.main.async { [weak self] in self?.passConstraintsOn() }
        }
    }

    private func passConstraintsOn() {
        constraintsDue = false
        super.needsUpdateConstraints = true
    }
}

/// What a browser window shows: the live view of the browser it holds,
/// and for a turn after a trade in full screen (see Browsers.rehost), the
/// one leaving, hidden, over it. Each window `open` makes has one as its
/// content view; SwiftUI's shows its own (SceneSlot) through SceneRoot. A
/// window keeps its slot, and only the views in it move.
@MainActor
class WindowSlot: NSView {
    private(set) var browser: Browser
    /// Each browser's view here, bottom to top. Empty while the browser
    /// this slot holds is still leaving another window, hidden there for a
    /// turn: its web views can be in one view only.
    var shown: [BrowserView] { subviews.compactMap { $0 as? BrowserView } }
    /// The last step of a trade here still to come, if one is: the leaving
    /// view's move to the window out of sight (Browsers.rehost).
    fileprivate var move: (() -> Void)?

    /// Whether its browser's live view is still to be made, as the slot
    /// joins its window (`later`, the scene's below macOS 26: see
    /// SceneSlot.viewsAtOnce).
    private var viewDue: Bool

    init(_ browser: Browser, later: Bool = false) {
        self.browser = browser
        viewDue = later
        super.init(frame: NSRect(x: 0, y: 0, width: 640, height: 420))
        if !later { put(BrowserView(rootView: ContentView(browser: browser))) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The live view held back at `init`, made as the slot joins its
    /// window, once; none if one is here by then (`hold`, a trade's), or a
    /// trade still to finish or the browser in another window by then
    /// (Browsers.rehost) will bring its own.
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        guard viewDue, newWindow != nil else { return }
        viewDue = false
        if shown.isEmpty, move == nil, browser.window == nil || browser.window === newWindow {
            put(BrowserView(rootView: ContentView(browser: browser)))
        }
    }

    /// The trade's move still to come here, if one is, done at once: its
    /// leaving view where it was going.
    func endMove() { move?() }

    /// `browser` held from now on, drawn at once: its view here if it has
    /// one, or a fresh one.
    func hold(_ browser: Browser) {
        endMove()
        let view = shown.first { $0.browser === browser } ?? BrowserView(rootView: ContentView(browser: browser))
        take(browser)
        for other in shown where other !== view { other.removeFromSuperview() }
        if view.superview !== self { put(view) }
    }

    /// The one place `browser` changes, for the scene's to follow.
    fileprivate func take(_ browser: Browser) {
        self.browser = browser
    }

    /// `browser`'s view, taken out of here to go elsewhere; made now if it
    /// has none here yet.
    fileprivate func give(_ browser: Browser) -> BrowserView {
        let view = shown.first { $0.browser === browser } ?? BrowserView(rootView: ContentView(browser: browser))
        view.removeFromSuperview()
        return view
    }

    /// `view` filling this slot: on top, or under `below`.
    fileprivate func put(_ view: BrowserView, below: NSView? = nil) {
        view.frame = bounds
        addSubview(view, positioned: below == nil ? .above : .below, relativeTo: below)
    }
}

/// The browser in SwiftUI's own window. Closed while other windows stay
/// open, that window's tabs go (⇧⌘T brings them back) and the scene, opened
/// again, comes with a fresh browser rather than the old one.
@MainActor
final class SceneSlot: WindowSlot {
    static let shared = SceneSlot()

    private init() {
        let browser = Browser()
        browser.inScene = true
        super.init(browser, later: !SceneSlot.viewsAtOnce)
        Browsers.register(browser)
    }

    /// Whether the scene's live view is made with the slot. Not on macOS
    /// 14: SwiftUI makes `shared` while it builds the App's scenes (the
    /// Window's content, the menus' browser), before NSApplication is up,
    /// and an NSHostingView made in the middle of that leaves SwiftUI 14
    /// with no subgraph for the scene's next attribute: "attempting to
    /// create attribute with no subgraph", a trap at launch (#1370, upstream
    /// Search 659f6d0c). There it is made as the slot joins its window.
    /// macOS 15.0 traps the same way, in the same place (upstream's crash
    /// reports, 7ae04f94), and which later 15 stopped doing it nobody
    /// knows: every macOS before 26 takes the path 14 has run since.
    /// SEARCH_SCENE_VIEW_LATE takes it on 26 and later too, for probes.
    static var viewsAtOnce: Bool {
        if Store.testing, ProcessInfo.processInfo.environment["SEARCH_SCENE_VIEW_LATE"] != nil { return false }
        if #available(macOS 26, *) { return true }
        return false
    }

    /// Its browser gone with its window: the next time the scene shows, a
    /// fresh one, counted once its window is really there.
    func refresh() {
        let fresh = Browser(record: WindowRecord(space: Browsers.front?.spaceID ?? Space.firstID))
        fresh.inScene = true
        hold(fresh)
    }

    /// `browser` the scene's from now on, in place of the one there, which
    /// goes on in a window made for it (see Browsers.rehost).
    override fileprivate func take(_ browser: Browser) {
        if browser !== self.browser {
            self.browser.inScene = false
            browser.inScene = true
        }
        super.take(browser)
    }
}

@MainActor
enum Browsers {
    /// Every window's browser, oldest first. The first is the one whose tabs
    /// the session files hold.
    private(set) static var all: [Browser] = []
    /// The window around each browser that isn't the scene's: kept, since
    /// AppKit only lends it.
    private static var frames: [ObjectIdentifier: NSWindow] = [:]
    /// Windows closed while others were open, newest last, for ⇧⌘T and
    /// History (ClosedWindows.swift).
    static var closed: [ClosedWindow] {
        ClosedWindows.shared.load()
        return ClosedWindows.shared.list
    }

    /// SwiftUI's window's id, which is also the name its frame is kept
    /// under (#204); a test run's own.
    static let sceneID = Store.world.map { "search (\($0))" } ?? "search"

    /// Never a private window, which keeps no session files (#352).
    static var primary: Browser? { all.first { !$0.isPrivate } }
    static var front: Browser? { Front.shared.browser ?? all.last }
    /// The browser to act on when a menu or a link needs one.
    static var acting: Browser { front ?? SceneSlot.shared.browser }
    /// As `acting`, but never a popup's: with one in front, the first
    /// window's. The one whose space a link from another app takes when
    /// nothing asks for another.
    static var frontBrowser: Browser {
        front.flatMap { !$0.isPopup && !$0.isPrivate ? $0 : nil } ?? primary ?? SceneSlot.shared.browser
    }

    static func register(_ browser: Browser) {
        guard !all.contains(where: { $0 === browser }) else { return }
        all.append(browser)
        // One made up in a window closed since, or by an earlier Lun.
        DispatchQueue.main.async { MainActor.assumeIsolated { MadePasswords.shared.askNext() } }
        if Front.shared.browser == nil { Front.shared.set(browser) }
        // Start each controller once, then attach subsequent windows to it.
        if #available(macOS 15.4, *) { Extensions.of(browser.profileID).start(for: browser) }
    }

    static func browser(for window: NSWindow?) -> Browser? {
        guard let window else { return nil }
        return all.first { $0.window === window }
    }

    /// Where the tabs were in the window last in front, for a window opened
    /// when none is open to take it from (#502).
    static var lastSidebar: Bool?
    /// Where a new window's tabs go: as the window in front has them, the
    /// one it is opened from, or as the last window had them, or else as
    /// Settings has them.
    static var startingSidebar: Bool { front?.sidebar ?? lastSidebar ?? Shared.prefs.defaultSidebar }

    /// Whether `window` holds a browser other than `mine` by now: a trade
    /// (rehost) gave it away after a view of `mine` was put in it.
    static func tradedAway(_ window: NSWindow, from mine: Browser) -> Bool {
        browser(for: window).map { $0 !== mine } ?? false
    }

    /// A window of ours came to the front.
    static func becameKey(_ browser: Browser) {
        // One kept away for a small window, brought forward by something
        // other than bringBack: off screen again (see putAway).
        if keptAway, isAway(browser.window) { return putAway() }
        // A tucked window brought forward by something else — SwiftUI
        // showing its own window again, a script: it is the one in front
        // now, and the one it was tucked behind steps out of sight.
        if browser.tucked, let head = OneWindow.head(of: browser) {
            bring(browser, over: head)
            return
        }
        // One out of sight on its own (see outOfSight), its window made key
        // by something other than show, which brings it into sight first
        // (the bench's windows front, for one): a window like any other
        // now, or closing it would retire it.
        if browser.tucked, browser.mergeID == nil { OneWindow.untuck(browser) }
        register(browser)
        // In the Window menu and the Dock icon's, where ⌘` finds it too:
        // SwiftUI leaves its own window out of both (idea 1047).
        if !browser.tucked, let window = browser.window, window.isExcludedFromWindowsMenu { window.isExcludedFromWindowsMenu = false }
        browser.shut = false
        if !browser.isPopup, !browser.tucked, browser.window?.isVisible == true { everShown = true }
        Front.shared.set(browser)
        if !browser.isPopup { lastSidebar = browser.sidebar }
        Spaces.current = browser.spaceID
        LittleWindow.wentBehind()
        if #available(macOS 15.4, *) { Extensions.of(browser.profileID).focused(browser) }
    }

    // MARK: - opening

    /// ⌘N. A window that is closed but kept — the last one, closed with the
    /// app running — comes back first, as a window always did; otherwise a
    /// new one, with one empty tab, in the space of the window in front.
    static func newWindow() {
        if bringBack() { return }
        if let kept = all.first(where: { !$0.isOpen && !$0.tucked }) {
            show(kept)
            return
        }
        // Folded or not as the window it came from, as in Safari and Arc.
        var fresh = WindowRecord(space: front?.spaceID ?? Space.firstID)
        if front?.isPopup == false, front?.folded == true { fresh.folded = true }
        let browser = Browser(record: fresh)
        open(browser, frame: nil)
    }

    /// ⇧⌘N, the File menu and a link's or a bookmark's Open in Private
    /// Window: a window of private tabs, as Safari's (#352), with none of
    /// the spaces or pins, a ground of its own (Palette.privateWash) and
    /// nothing written down. Each its own window; `url` in its one tab.
    @discardableResult
    static func newPrivateWindow(opening url: URL? = nil) -> Browser {
        bringBack()
        // The profile of the window behind, for its bookmarks and settings.
        let behind = front.flatMap { !$0.isPopup ? $0 : nil } ?? primary
        let browser = Browser(record: WindowRecord(space: behind?.spaceID ?? Space.firstID), privately: true)
        if let url, let blank = browser.active {
            blank.go(to: url)
            browser.editing = false
        }
        open(browser, frame: nil)
        return browser
    }

    /// Where a private tab's link goes when the window asked isn't private:
    /// the private window holding that tab, else the last one open, else a
    /// new one.
    static func privateWindow(holding tab: Tab) -> Browser {
        let open = all.filter { $0.isPrivate && $0.isOpen }
        return open.first { $0.tabs.contains { $0 === tab } } ?? open.last ?? newPrivateWindow()
    }

    /// Brings a browser's window on screen, the scene's included.
    static func show(_ browser: Browser) {
        // One tucked behind another profile's window: it takes that one's place.
        if browser.tucked {
            if let head = OneWindow.head(of: browser) {
                bring(browser, over: head)
                comeForward()
                return
            }
            browser.tucked = false
            browser.fullScreen = browser.window?.styleMask.contains(.fullScreen) ?? false
            // Out of sight on its own (see outOfSight): a window like any
            // other from now on.
            browser.window?.isExcludedFromWindowsMenu = false
        }
        // The last window, closed and kept, comes back as a launch would
        // leave it, with Start with a fresh window: not only after quitting
        // (#1060).
        if browser.shut, browser.prefs.startsFresh { browser.startFreshAgain() }
        browser.shut = false
        if let window = browser.window {
            Bench.keepOff(window)
            // A hidden probe stays hidden: ordered front, its window shows
            // the app again (an extension's windows.update focused, which
            // Claude's panel asks for whenever its window isn't key).
            if !(Store.testing && NSApp.isHidden) { window.makeKeyAndOrderFront(nil) }
        } else if browser.inScene {
            _ = NSApp.delegate?.applicationOpenUntitledFile?(NSApp)
        }
        comeForward()
    }

    /// Some window on screen for a link or a menu to act in: the one in
    /// front, or one brought back.
    @discardableResult
    static func ensureWindow() -> Browser {
        bringBack()
        // Never a private window: a link from another app, a menu's page,
        // goes to a window that keeps things, as in Safari.
        if let front, front.isOpen, !front.isPopup, !front.isPrivate { return front }
        if let open = all.last(where: { $0.isOpen && !$0.isPopup && !$0.isPrivate }) { return open }
        let kept = all.first { $0.shut && !$0.isPopup } ?? primary ?? SceneSlot.shared.browser
        show(kept)
        return kept
    }

    /// Whether a click on the Dock icon brings a browser window, given
    /// whether AppKit counts any window of the app as shown (`anyShown`).
    /// The small window on screen counts as one to macOS, and so do the
    /// floating video's, a download's and a recording's: with the browser's
    /// windows minimised, covered or on another Space, the click did
    /// nothing, the browser nowhere to be seen (idea 1047). So one comes
    /// whenever none is in sight; one already in sight is macOS's to bring
    /// forward with the app.
    static func reopening(anyShown: Bool) -> Bool {
        if !anyShown || keptAway { return true }
        return !all.contains { browser in
            guard browser.isOpen, !browser.isPopup, let window = browser.window, !isAway(window) else { return false }
            return !window.isMiniaturized && window.occlusionState.contains(.visible)
        }
    }

    /// The Dock icon clicked with no browser window in sight (see
    /// reopening): the one in front comes, out of the Dock if it is there.
    /// AppKit takes one out of the Dock itself only when nothing of the app
    /// is shown.
    static func reopen(anyShown: Bool) {
        let browser = ensureWindow()
        guard !browser.isPopup, let window = browser.window else { return }
        // A window left out of sight without being minimised, as state
        // restoration after quitting in full screen leaves one, comes too (#2003).
        guard anyShown || (!window.isVisible && !window.isMiniaturized) else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    /// Whether a browser window has been shown and made key since launch:
    /// launch recovery never brings back one you saw and went away from.
    private(set) static var everShown = false

    /// What launch recovery does when a launch finishes with no browser
    /// window in sight (#2003).
    enum LaunchRecovery: Equatable {
        case none
        case summon
        case front
    }

    /// Whether a launch still needs a browser window made or brought
    /// forward: one that came to open something (`open -j`) makes a missing
    /// window without unhiding the app; a plain one that state restoration
    /// after quitting in full screen left with none in sight makes one or
    /// brings it forward (#2003).
    nonisolated static func launchRecovery(
        plain: Bool,
        keptAway: Bool,
        hidden: Bool,
        testing: Bool,
        hasLittle: Bool,
        hasBrowserWindow: Bool,
        hasShownBrowserWindow: Bool,
        everShown: Bool
    ) -> LaunchRecovery {
        guard !keptAway, !hasLittle else { return .none }
        if !hasBrowserWindow {
            if !plain { return .summon }
            return (!hidden && !testing && !everShown) ? .summon : .none
        }
        guard !hasShownBrowserWindow, !everShown, !hidden, !testing else { return .none }
        return .front
    }

    /// The browser windows among `windows`: no panels, small windows,
    /// popups, tucked ones, or AppKit's own (macOS 26's
    /// `_NSGlassEffectWindow`).
    static func browserWindows(in windows: [NSWindow]) -> [NSWindow] {
        windows.filter { isBrowserWindow($0) }
    }

    /// Whether a browser window among `windows` is in sight, or in the Dock.
    static func hasShownBrowserWindow(in windows: [NSWindow]) -> Bool {
        browserWindows(in: windows).contains { window in
            window.isMiniaturized || (window.isVisible && window.occlusionState.contains(.visible))
        }
    }

    /// A browser window there but never shown, made key and brought
    /// forward at launch.
    @discardableResult
    static func frontLaunchWindow() -> Bool {
        let candidate = [front, primary]
            .compactMap { browser -> NSWindow? in
                guard let browser, !browser.isPopup, !browser.tucked, let window = browser.window,
                      !isAway(window), !window.isMiniaturized else { return nil }
                return window
            }
            .first
            ?? browserWindows(in: NSApp.windows).first { !isAway($0) && !$0.isMiniaturized }
        guard let window = candidate else { return false }
        Bench.keepOff(window)
        window.makeKeyAndOrderFront(nil)
        comeForward()
        return true
    }

    /// A window showing the space `id`, found from the one ensureWindow
    /// gives (see SpaceRoutes.window). Nil when the space is gone, and
    /// while spaces are off, even for a space a window shows.
    static func window(showing id: UUID) -> Browser? {
        // Before ensureWindow, which brings the windows kept away back:
        // for a choice that opens nowhere, they stay away.
        guard Shared.prefs.usesSpaces, let space = Spaces.known[id] else { return nil }
        return SpaceRoutes.window(for: space, from: ensureWindow())
    }

    /// A browser of `profile` for a small window's page, so that its visits
    /// and bookmarks are that profile's, with the window in front left in
    /// its own profile: one already there, or one made out of sight, as a
    /// merged window's tucked ones are, until a space of the profile is
    /// chosen (see open(profile:)). Not by keepAway, which takes every
    /// browser window off screen.
    static func outOfSight(profile id: UUID) -> Browser {
        if let there = all.last(where: { $0.profileID == id && !$0.isPopup && !$0.isPrivate }) { return there }
        let space = lastSpace(profile: id)
        // With profiles in one window, tucked behind the one in front, where
        // choosing that profile's space looks for it.
        if OneWindow.on { return sibling(of: frontBrowser, in: id, at: space) }
        let made = Browser(record: WindowRecord(space: space))
        made.tucked = true
        open(made, frame: nil)
        return made
    }

    /// What a window made here holds for `browser`: a slot showing its
    /// ContentView, or a popup's own view, no smaller than it can be laid
    /// out in.
    static func host(for browser: Browser) -> NSView {
        if browser.isPopup {
            let view = NSHostingView(rootView: PopupWindowView(browser: browser).frame(minWidth: 200, minHeight: 150))
            view.sizingOptions = [.minSize]
            return view
        }
        return WindowSlot(browser)
    }

    /// The slot of a browser window: one `open` made, or SwiftUI's.
    static func slot(of window: NSWindow) -> WindowSlot? {
        if let slot = window.contentView as? WindowSlot { return slot }
        return window === SceneSlot.shared.browser.window ? SceneSlot.shared : nil
    }

    /// `next` and `current` trade windows, each window staying where it is,
    /// as it is: how one profile's window takes another's place in full
    /// screen, where ordering one in and the other out would leave a
    /// full-screen space behind (idea 670). Tucked, merged and folded are
    /// the browsers' own, and bring's to set; the Window menu, the window's.
    /// The caller swaps tucked in the same turn: a moved view's dress
    /// orders a tucked browser's window out, and the one on screen must not be.
    /// Reached only through bring (discard's included).
    ///
    /// Each browser's own view moves, never made again (BrowserView). The
    /// window on screen shows the coming one at once, as the swap out of
    /// full screen does: anything slower shows the leaving profile's tabs
    /// over the coming one's rows as they slide in. The leaving view is
    /// hidden in the same turn and goes to the window out of sight on the
    /// next, once the frame is drawn: the move, measured once at about
    /// 55–114 ms of main-thread work, never holds the switch up. A move
    /// still to come is done at once first.
    static func rehost(_ next: Browser, over current: Browser) {
        guard next !== current else { return }
        guard let there = current.window, let here = next.window,
              let onScreen = slot(of: there), let behind = slot(of: here) else {
            assertionFailure("rehost needs both browsers in windows")
            return
        }
        onScreen.endMove()
        behind.endMove()
        let scene = SceneSlot.shared.browser.window
        // Each one's key monitor compares events to the window its view was
        // in, which now holds the other browser: gone, and watched again as
        // each moved view sets itself up in its new window (ContentView.setUp).
        ContentView.forget(next)
        ContentView.forget(current)
        for (browser, window) in [(next, there), (current, here)] {
            // Now, not a turn later as WindowSetup would: bring and
            // becameKey look for each browser in its new window at once.
            browser.window = window
            // Nothing offered from the other profile's page: the moved view's
            // Handoff offers again only if this browser has a tab in front.
            Handoff.offer(nil, in: window)
            // SwiftUI's window is SwiftUI's to keep, never one of `frames`.
            frames[ObjectIdentifier(browser)] = window === scene ? nil : window
        }
        // The window out of sight at the size of the one on screen first:
        // each view goes on at the size it had, never laid out again. The
        // one coming laid out for full screen too, before it is put in: laid
        // out as a window, it changed size once dressed there, after the
        // switch. The one leaving keeps its own (dress leaves a tucked one's).
        OneWindow.fit(here, to: there)
        next.fullScreen = there.styleMask.contains(.fullScreen)
        let coming = behind.give(next)
        behind.take(current)
        onScreen.take(next)
        // The one leaving stays where it is, hidden, until its move: taken
        // out and put back, a hosting view appears again, and current's
        // view took the keyboard and its key monitor back in a window that
        // is next's by now.
        guard let leaving = onScreen.shown.first(where: { $0.browser === current }) else {
            // Nothing of current's on screen to hide (its view not made
            // there yet): both at once.
            let leaving = onScreen.give(current)
            onScreen.put(coming)
            behind.put(leaving)
            return
        }
        // Under the one leaving, laid out now at its size, never shown
        // blank or at another size; the one leaving hidden over it, so the
        // next frame shows the coming one alone.
        onScreen.put(coming, below: leaving)
        coming.layoutSubtreeIfNeeded()
        leaving.isHidden = true
        // On screen now: from an event, the next turn's move came before the commit.
        CATransaction.flush()
        var over = false
        let end = {
            guard !over else { return }
            over = true
            onScreen.move = nil
            behind.move = nil
            leaving.removeFromSuperview()
            // Never left hidden: the tucked window would show blank on the next switch.
            leaving.isHidden = false
            // Closed meanwhile (a deleted profile's): its view goes nowhere.
            if all.contains(where: { $0 === current }) { behind.put(leaving) }
        }
        onScreen.move = end
        behind.move = end
        DispatchQueue.main.async { end() }
    }

    /// A window around `browser`, made here rather than by SwiftUI.
    static func open(_ browser: Browser, frame: NSRect?) {
        let popup = browser.isPopup
        let host = Self.host(for: browser)
        // A new window from one in full screen: in full screen of its own,
        // in a Space of its own, as Safari and Chrome do — sized as a window
        // for when it leaves full screen, not as the screen.
        let fullScreen = !popup && frame == nil && front?.window?.styleMask.contains(.fullScreen) == true
        let size = popup ? NSSize(width: 480, height: 600)
            : fullScreen ? NSSize(width: 1180, height: 780)
            : front?.window?.frame.size ?? NSSize(width: 1180, height: 780)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        // A popup has no ContentView.dress() to tie the browser to its window;
        // tied here, before extensions hear of it (#408, lulkebit).
        browser.window = window
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.contentView = host
        window.keepSizeFromContent()
        // No smaller than a browser can be laid out in: its slot fills the
        // window whatever its size (SceneRoot sets the scene's).
        if !popup { window.contentMinSize = NSSize(width: 640, height: 420) }
        if popup {
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.minSize = NSSize(width: 200, height: 150)
        }
        if let frame {
            window.setFrame(frame, display: false)
        } else if popup || fullScreen {
            window.center()
        } else if let beside = front?.window {
            // Down and to the right of the window in front, as new windows go.
            window.setFrameTopLeftPoint(window.cascadeTopLeft(from: NSPoint(x: beside.frame.minX, y: beside.frame.maxY)))
        } else {
            window.center()
        }
        frames[ObjectIdentifier(browser)] = window
        // Extensions hear of the window only now, with its real frame there
        // to report: told first, a popup's windows.update and getCurrent met
        // a window with no frame and no NSWindow behind it (#408, lulkebit).
        register(browser)
        Bench.keepOff(window)
        // One of a merged window: never animated in or out, and one tucked
        // behind another profile's stays out of sight (see OneWindow.swift).
        if browser.mergeID != nil { window.animationBehavior = .none }
        if browser.tucked {
            window.isExcludedFromWindowsMenu = true
            return
        }
        // A window brought back from last time while a link's small window
        // keeps them away: off screen with the rest (see keepAway).
        if keptAway, !popup {
            away.append(window)
            return
        }
        window.makeKeyAndOrderFront(nil)
        // The window just opened is the one in front from now on. Its own
        // didBecomeKey goes by before its view knows its window (WindowSetup
        // waits a turn), so the menus, Bookmarks among them, went on acting
        // on the window behind until you clicked away and back (#1146).
        becameKey(browser)
        // Never in a test run: full screen would put a probe's window on a screen.
        if fullScreen, !Store.testing { window.toggleFullScreen(nil) }
        comeForward()
    }

    /// A website controls the requested size, never the bounds of the display.
    static func popupFrame(width: Double?, height: Double?, on screen: NSRect) -> NSRect {
        let width = min(max(width.flatMap { $0.isFinite ? $0 : nil } ?? 480, 200), screen.width)
        let height = min(max(height.flatMap { $0.isFinite ? $0 : nil } ?? 600, 150), screen.height)
        return NSRect(x: screen.midX - width / 2, y: screen.midY - height / 2, width: width, height: height)
    }

    // MARK: - kept away

    /// A launch made for a link's small window keeps every browser window
    /// off screen until one is wanted: Open in Search, another link, the
    /// Dock icon or ⌘N (see Links.little). So does one made for the panel
    /// that asks which space a link opens in: a tab chosen there brings
    /// them back. Put away, never closed: a window closed while another is
    /// open is retired (see closing), its tabs out of the session and
    /// windows.json, and a launch with several windows came back with one.
    private(set) static var keptAway = false
    private static var away: [NSWindow] = []

    static func keepAway() {
        keptAway = true
        // Each time the app is shown again after ⌘H, it brings back every
        // window it had when it was hidden: the browser's came up beside
        // the small window or the panel. They go again.
        guard unhiding == nil else { return }
        unhiding = NotificationCenter.default.addObserver(
            forName: NSApplication.didUnhideNotification, object: nil, queue: .main
        ) { _ in MainActor.assumeIsolated { putAway() } }
    }
    private static var unhiding: Any?

    /// Whether a window is one kept off screen — for the bench.
    static func isAway(_ window: NSWindow?) -> Bool { away.contains { $0 === window } }

    /// Every browser window there is now goes off screen, kept as it is.
    /// Asked as the app finishes launching and as each window is dressed,
    /// so SwiftUI's window, which it opens at every launch and asks nobody
    /// about, goes before it is drawn; and whenever one of them is back on
    /// screen while they are kept away — the app shown again after ⌘H, or
    /// SwiftUI bringing its window forward after all — since only
    /// bringBack is meant to bring them. One in the Dock stays there.
    static func putAway() {
        guard keptAway else { return }
        for window in NSApp.windows where isBrowserWindow(window) && !window.isMiniaturized
            && (!isAway(window) || window.isVisible) {
            window.orderOut(nil)
            if !isAway(window) { away.append(window) }
        }
    }

    /// A browser's window, or SwiftUI's own before ContentView has tied it to
    /// its browser: known then by the name its frame is kept under.
    static func isBrowserWindow(_ window: NSWindow) -> Bool {
        guard window.contentView != nil, !(window is NSPanel), LittleWindow.owning(window) == nil else { return false }
        if let browser = browser(for: window) { return !browser.isPopup && !browser.tucked }
        return window.frameAutosaveName == sceneID
    }

    /// The windows kept away, back on screen all together, with any of last
    /// time's not brought back yet, the one in front key. True if there were
    /// any to bring.
    @discardableResult
    static func bringBack() -> Bool {
        guard keptAway else { return false }
        keptAway = false
        let windows = away
        away = []
        for window in windows {
            Bench.keepOff(window)
            window.orderFront(nil)
        }
        restoreOnce()
        (front?.window ?? windows.first)?.makeKeyAndOrderFront(nil)
        comeForward()
        return true
    }

    /// Hidden again (⌘H), as the app was when a link came that opened
    /// nothing: the windows kept away go back behind every other app's
    /// first, never in front, or ⌘Tab would bring the app back with none.
    /// Never while it is hidden: a window ordered in shows it, a hidden
    /// probe's too.
    static func hideAgain() {
        keptAway = false
        for window in away { window.orderBack(nil) }
        away = []
        NSApp.hide(nil)
    }

    /// An extension unloaded, turned off or removed: the popup windows it
    /// opened go with it.
    static func closePopups(of id: String, in browsers: [Browser]) {
        for browser in browsers where browser.extensionPopup == id { browser.window?.close() }
    }

    private static func comeForward() {
        // Never a test run's: a probe started hidden stays off every screen.
        guard !Store.testing else { return }
        if #available(macOS 14, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
    }

    // MARK: - closing

    /// A window is closing. The last one on screen stays, its browser kept,
    /// as the one window always was: opened again, it has its tabs, their
    /// pages asleep meanwhile but for what can't be (see sleepShut). One
    /// closed while others stay open goes, tabs and all, and ⇧⌘T can bring
    /// it back.
    /// The app is quitting: windows closing are not windows closed.
    static var quitting = false

    static func closing(_ window: NSWindow) {
        guard !quitting, let browser = browser(for: window) else { return }
        browser.cancelFileImport()
        browser.cancelDisplay()
        // A popup goes, and isn't one ⇧⌘T brings back. Nor is a private
        // window: closed, its tabs and their stores go with it, and its
        // pages are nowhere to come back from, the last window or not.
        if browser.isPopup || browser.isPrivate {
            retire(browser, remembered: false)
            return
        }
        // A tucked window closed by something other than you (a script, an
        // extension): it goes alone.
        if browser.tucked {
            retire(browser)
            return
        }
        // A private window open doesn't make this one any less the last:
        // it is kept, tabs and all, for when it comes back.
        let others = all.filter { $0 !== browser && $0.isOpen && !$0.isPopup && !$0.isPrivate }
        guard !others.isEmpty else {
            // Its tucked windows stay with it, kept as they are: the merged
            // window comes back whole.
            // The last one: kept, tabs and all, and written down now. Its
            // pages sleep, as Safari and Chrome close theirs: the tabs are
            // there when it comes back, the one in front woken.
            browser.shut = true
            browser.flushSession()
            save(now: true)
            // Its sound stops with it (#540); a moment on, once WebKit says
            // the paused pages are quiet, they can sleep too.
            let hushed = browser.hushShut()
            browser.sleepShut()
            browser.letPanelPageGo()
            if !hushed.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak browser] in browser?.sleepShut(again: false) }
            }
            return
        }
        // A merged window closes whole: the windows tucked behind this one go
        // with it, written down first so ⇧⌘T brings them back together.
        for sibling in OneWindow.siblings(of: browser) {
            let window = sibling.window
            retire(sibling)
            window?.close()
        }
        retire(browser)
    }

    private static func retire(_ browser: Browser, remembered: Bool = true) {
        let wasPrimary = browser === primary
        // Its profile's session files: to another window of the profile, or
        // kept as they are for the next one (see Profiles.swift).
        let owned = browser.usesFiles && !browser.isPopup
        if owned { browser.leaveFiles() }
        if !browser.isPopup { lastSidebar = browser.sidebar }
        if remembered {
            // Its profile's last: the files keep its rows, for the next one.
            let last = owned && !all.contains {
                $0 !== browser && $0.profileID == browser.profileID && !$0.isPopup && !$0.isPrivate
            }
            ClosedWindows.shared.add(ClosedWindow(record: record(of: browser, rows: true, keeping: true), at: Date(),
                                                  profile: browser.profileID, inFiles: last ? true : nil,
                                                  brief: !browser.prefs.keepsHistory))
        }
        all.removeAll { $0 === browser }
        // Its window's own frame, kept while fitted, goes with it.
        browser.window.map(OneWindow.dropOwnFrame)
        // A trade's move still to come through its window is done now: with
        // the browser out of `all`, a view of its leaving goes nowhere.
        browser.window.flatMap(slot(of:))?.endMove()
        // Its tabs in small windows (Open in Small Window) stay open: another
        // window of the profile keeps them, and writes them down now.
        if let heir = all.first(where: { $0.isOpen && !$0.isPopup && !$0.isPrivate && $0.profileID == browser.profileID }) {
            LittleWindow.rehome(from: browser, to: heir)
            heir.writeSession(now: true)
        }
        if #available(macOS 15.4, *) { Extensions.of(browser.profileID).detach(browser) }
        browser.closeAll()
        // Its pages gone, a card another window showed for one wakes that
        // window's own (PageHandover.swift).
        NotificationCenter.default.post(name: PageHandover.shown, object: browser)
        ContentView.forget(browser)
        frames[ObjectIdentifier(browser)] = nil
        if Front.shared.browser === browser {
            Front.shared.set(all.last { $0.isOpen && !$0.isPopup } ?? all.last { !$0.isPopup })
        }
        if owned, let heir = all.first(where: { $0.profileID == browser.profileID && !$0.isPopup && !$0.isPrivate }) { heir.takeFiles() }
        if wasPrimary, let next = primary { next.becomePrimary() }
        // Only now, with the files taken: made first, the scene's next
        // browser found them with no window to their name and took them for
        // its own, came up with the closed window's row, and went on writing
        // that row into the space's file, over the tabs of the window that
        // stayed. A quit from another space then brought back the closed
        // window's tabs there and lost the open one's.
        if browser.inScene { SceneSlot.shared.refresh() }
        save(now: true)
    }

    /// A window gone with its profile (see Profiles.delete): closed, its
    /// tabs not kept for ⇧⌘T.
    static func discard(_ browser: Browser) {
        // The one on screen of a merged window: another of it takes its place.
        if !browser.tucked, let heir = OneWindow.siblings(of: browser).first(where: \.tucked) {
            bring(heir, over: browser)
            // Traded in full screen (rehost): the move done now, nothing
            // pending of a browser whose tabs are about to go.
            heir.window.flatMap(slot(of:))?.endMove()
        }
        let window = browser.window
        retire(browser, remembered: false)
        window?.close()
    }

    /// ⇧⌘T, when the last thing closed was a window rather than a tab, or
    /// one picked in History (`id`): the window comes back where it was,
    /// with its tabs, asleep until looked at.
    @discardableResult
    static func reopenWindow(_ id: UUID? = nil) -> Bool {
        let going = ClosedWindows.shared.remove(id, merged: OneWindow.on)
        guard let last = going.first else { return false }
        func record(_ window: ClosedWindow) -> WindowRecord {
            window.returning(spaces: Spaces.read(profile: window.profile))
        }
        let browser = Browser(record: record(last))
        open(browser, frame: last.record.rect)
        // The windows that were tucked behind it, back behind it.
        if OneWindow.on, let merge = last.record.merge {
            browser.mergeID = merge
            for sibling in going.dropFirst() {
                let tucked = Browser(record: record(sibling))
                tucked.mergeID = merge
                tucked.tucked = true
                open(tucked, frame: browser.window?.frame ?? sibling.record.rect)
            }
            OneWindow.tidy()
        }
        // Open on disk before it is no longer closed there.
        save(now: true)
        ClosedWindows.shared.write()
        return true
    }

    /// The windows closed at `since` or after, gone with their profile's
    /// history (Browser.clearHistory), on disk too; with `spaces`, only
    /// those spaces' rows in them.
    static func forgetClosed(of profile: UUID, in spaces: Set<UUID>? = nil, since: Date) {
        ClosedWindows.shared.forget(of: profile, in: spaces, since: since)
    }

    /// When the newest closed window was closed, to weigh against the newest
    /// closed tab. Nil while the windows of earlier runs are still to be
    /// read: those were all closed before any tab ⇧⌘T knows.
    static var lastClosedAt: Date? { ClosedWindows.shared.list.last?.at }

    /// Every window there is, and last time's that aren't brought back yet.
    static var openIDs: Set<UUID> {
        Set(all.map(\.record.id)).union(restored ? [] : read().map(\.id))
    }

    /// Whether a window has a profile's session files.
    static func holdsFiles(of profile: UUID) -> Bool {
        all.contains { $0.profileID == profile && $0.usesFiles && !$0.isPopup }
    }

    // MARK: - saving

    /// A window's state as a record: frame, space, and — for any but the
    /// oldest, or when it is going away — its rows.
    static func record(of browser: Browser, rows: Bool, keeping: Bool = false) -> WindowRecord {
        var record = browser.record
        record.space = browser.spaceID
        // Its own frame, never the full-screen size a fit gave it meanwhile.
        if let window = browser.window { record.frame = NSStringFromRect(OneWindow.ownFrame(of: window)) }
        if rows { record.rows = browser.allRows(keeping: keeping) }
        record.merge = browser.mergeID
        record.tucked = browser.tucked ? true : nil
        record.folded = browser.folded ? true : nil
        record.sidebar = browser.sidebar
        return record
    }

    private static var file: URL { Store.file("windows.json") }

    /// The windows that are written down, oldest first: popups and private
    /// windows never come back.
    static var saved: [Browser] { all.filter { !$0.isPopup && !$0.isPrivate } }

    /// windows.json: the oldest window's frame and space first, then every
    /// other window whole.
    static func save(now: Bool = false) {
        guard let primary else { return }
        var records = [record(of: primary, rows: false)]
        records[0].rows = [:]
        for browser in saved.dropFirst() { records.append(record(of: browser, rows: true)) }
        // Last time's other windows, while they haven't been brought back:
        // as they were written, not dropped. They come back once the first
        // window is on screen, and a launch for a small window can end
        // before one ever is.
        if !restored { records = carried(records, over: read()) }
        // Frozen before it goes to the Disk queue.
        let snapshot = records
        Disk.write(file, now: now, brisk: true) { try? JSONEncoder().encode(snapshot) }
    }

    /// The windows open, then last time's that aren't among them: each
    /// window once, an open one as it is now. Appending the file whole wrote
    /// a window brought up before the others twice, and the file doubled up
    /// from save to save until they were brought back.
    static func carried(_ open: [WindowRecord], over stored: [WindowRecord]) -> [WindowRecord] {
        var seen = Set(open.map(\.id))
        return open + stored.dropFirst().filter { seen.insert($0.id).inserted }
    }

    /// A space's rows in last time's other windows, while they haven't been
    /// brought back (see `save`).
    static func waitingRows(of space: UUID) -> [Session.Shape] {
        guard !restored else { return [] }
        let open = Set(saved.map(\.record.id))
        return read().dropFirst().filter { !open.contains($0.id) }.compactMap { $0.rows[space.uuidString] }
    }

    /// Soon, not now: a window being dragged moves many times a second.
    static func saveSoon() {
        guard !saving else { return }
        saving = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            saving = false
            save()
        }
    }
    private static var saving = false

    static func read() -> [WindowRecord] {
        // As last saved, when that save is still on its way (see Disk).
        Disk.settle(file)
        // Damaged, it is set aside, never written over: every window after
        // the first has its tabs in here alone (#1401).
        return Store.read(file) { try? JSONDecoder().decode([WindowRecord].self, from: $0) } ?? []
    }

    /// Start with a fresh window (see Session.startFresh): the first window
    /// where it was, and each other window that held something kept (see
    /// `fresh`). Only the first line was kept before, and a group in a
    /// second window went with that window's loose tabs (#1368).
    static func startFresh() {
        startedFresh = true
        let records = read()
        guard records.count > 1 else { return }
        let left = fresh(records)
        Disk.write(file, now: true, brisk: true) { try? JSONEncoder().encode(left) }
    }

    /// Whether this launch cut the files down.
    private(set) static var startedFresh = false

    /// windows.json as a fresh start leaves it: each window's rows cut down
    /// as the first window's files are (Session.fresh), its groups, their
    /// tabs and its named tabs kept. The first window always stays; another
    /// stays while it keeps more than pins, which are every window's anyway
    /// (Pins.swift).
    static func fresh(_ records: [WindowRecord]) -> [WindowRecord] {
        records.enumerated().compactMap { index, record in
            var kept = record
            kept.rows = record.rows.mapValues(Session.fresh)
            let holds = kept.rows.values.contains { $0.tabs.contains { $0.pin == nil } }
            return index == 0 || holds ? kept : nil
        }
    }

    /// At launch, once the first window is up.
    static func restoreOnce() {
        guard !restored else { return }
        restored = true
        restore()
        ClosedWindows.shared.warm()
    }
    private static var restored = false

    /// At launch: the other windows there were, each as it was left.
    static func restore() {
        let records = read()
        guard records.count > 1 else { return }
        // Merged windows come back merged (see OneWindow.swift): the one
        // you were in on screen, the others tucked behind it.
        let merging = OneWindow.on
        if merging, let primary { primary.mergeID = records[0].merge }
        for record in records.dropFirst() {
            let browser = Browser(record: record)
            if merging, let merge = record.merge {
                browser.mergeID = merge
                browser.tucked = record.tucked == true
            } else if record.merge == nil {
                // Out of sight on its own (see outOfSight), it stays so
                // until a space of its profile is chosen.
                browser.tucked = record.tucked == true
            }
            open(browser, frame: record.rect)
        }
        if merging, let primary, records[0].tucked == true,
           let head = OneWindow.siblings(of: primary).first(where: { !$0.tucked }) {
            bring(head, over: primary)
        }
        if merging { OneWindow.tidy() }
        // The first window in front, as the app opens; not while they are
        // kept away. Of a merged window, the one on screen.
        DispatchQueue.main.async {
            guard !keptAway, let primary else { return }
            (OneWindow.head(of: primary) ?? primary).window?.makeKeyAndOrderFront(nil)
        }
    }

    /// Quitting: every window written, now.
    static func flush() {
        for browser in all { browser.flushSession() }
        save(now: true)
        // A visit or an icon from the last second or so, still waiting to be
        // written.
        Profiles.flushHistories()
        Spaces.flushHistories()
        Favicons.shared.flush()
    }

    /// The window has moved or changed size.
    static func watchFrames() {
        guard watching.isEmpty else { return }
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
            watching.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { note in
                MainActor.assumeIsolated {
                    let window = note.object as? NSWindow
                    guard let browser = browser(for: window) else { return }
                    saveSoon()
                    // A live resize (a split's divider dragged) fits once it ends.
                    if name == NSWindow.didResizeNotification, window?.inLiveResize == false { OneWindow.fitTucked(around: browser) }
                }
            })
        }
        // Once in full screen, the tucked windows at its size (OneWindow.fit),
        // and again once a live resize of it ends; once out of it, back at
        // their own.
        for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didEndLiveResizeNotification] {
            watching.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { note in
                MainActor.assumeIsolated {
                    guard let browser = browser(for: note.object as? NSWindow) else { return }
                    OneWindow.fitTucked(around: browser)
                }
            })
        }
        watching.append(NotificationCenter.default.addObserver(forName: NSWindow.didExitFullScreenNotification, object: nil, queue: .main) { note in
            MainActor.assumeIsolated {
                guard let browser = browser(for: note.object as? NSWindow) else { return }
                OneWindow.unfitTucked(around: browser)
            }
        })
        watching.append(NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            MainActor.assumeIsolated {
                guard let window = note.object as? NSWindow else { return }
                closing(window)
            }
        })
    }
    nonisolated(unsafe) private static var watching: [Any] = []
}

extension Browser {
    /// How a menu names this window: the page in front, as the Window menu
    /// does, and the space when there are spaces.
    var windowName: String {
        let page = active.map { $0.isBlank ? "New Tab" : $0.label } ?? "Window"
        var name = isPrivate ? "\(page) — Private" : prefs.usesSpaces ? "\(page) — \(space.name)" : page
        if Profiles.shared.several { name += " (\(Profiles.shared.profile(profileID).name))" }
        return name
    }
}
