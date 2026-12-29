import Combine
import SwiftUI
import UniformTypeIdentifiers
import WebKit

// Little Lun: a small window for a link from another app, and for a tab you
// already have (Open in Small Window): the page, and a line over it with
// Back, the site and Open in — to read and close, or to keep. Arc calls it
// Little Arc; the idea came to Search as #227. It looks and behaves as Zen's
// Little Zen (zen-browser/desktop, src/zen/little-window, MPL-2.0), ported:
// a 1200 by 800 window around the pointer the first time, then where and
// at the size it was last left (Zen keeps only the size), opening as an
// alert does, its address centred in a field, and a split Open in
// button naming the space the page goes to, with a menu of the others
// (#681).
//
// Over another app it is a panel that takes the keys and leaves that app the
// one in front (see StayBehind.swift). Opened from inside Lun it is a window
// as any other, and closed it hands the front back if it took it.
//
// On unless turned off, in Settings › Browsing (Links from other apps open
// in a small window); off, a link from Mail opens as a tab in the browser's
// window.
//
// The page is a tab of its own, as a peek is (see Peek.swift), only in a
// window of its own: Open in Search moves it into the browser's row, where
// the space on screen is, loaded as it is and nothing loaded twice.
//
// It comes alone. The browser's window stays where it was — closed, in the
// Dock, behind another app — until Open in Search asks for it (see
// Links.little).

@MainActor
final class LittleWindow: NSObject, NSWindowDelegate {
    /// Open ones, each until it is closed or kept.
    private static var open: [LittleWindow] = []

    let tab: Tab
    /// Taken out of the row, rather than opened for a link. A quit puts it back.
    private(set) var lifted = false
    /// The space it was lifted from: a quit writes it back there, not into
    /// whatever space is on screen then.
    private(set) var liftedSpace: UUID?
    /// The browser it was opened for: the planet for ⌃Tab when no window is in front.
    private weak var browser: Browser?
    /// The space chosen for its page (see Links.open), whose sign-ins it
    /// loaded with; nil for the space of the window it was opened for.
    let chosenSpace: UUID?
    let window: NSWindow
    private var kept = false
    /// What it says for a moment at its foot: "Address copied".
    private let note = LittleNote()
    /// What Open in says, and the spaces its menu offers.
    let openIn = LittleOpenIn()
    /// The file its link turned out to be, in place of a page.
    let file = LittleFile()
    /// Come forward once already, so the next time is a second look.
    private var looked = false
    /// Over another app, which stays the one in front: a panel, not a
    /// window of the app in front (StayBehind). Said as the window is made,
    /// and so for good.
    let staysBehind: Bool
    /// The app a link came from, given the front back when this window
    /// closes while it has it, as Zen does; nil once another of Lun's
    /// windows takes the front, or the page is kept, and for one that
    /// `staysBehind`, which took nothing.
    private var returnsTo: NSRunningApplication?
    private var titling: AnyCancellable?
    /// The menus, drawn again as what greys them changes on this page.
    private var greying: AnyCancellable?
    /// Its page filling the screen.
    private var filling: AnyCancellable?
    /// No smaller than this, by hand or from a kept size: Zen's least.
    static let smallest = NSSize(width: 400, height: 300)
    /// Its size until one is left by hand: Zen's.
    static let standard = NSSize(width: 1200, height: 800)
    /// Its name in the Window menu and Mission Control, after the page's.
    static let name = "Small Window"
    /// The menu of spaces ⇧⌘O last made, on a test run, where it is never
    /// put up: the bench reads it and picks from it.
    static var spacesForTest: NSMenu?

    /// A link from another app, in a small window in front of it.
    /// `front: false` makes it without showing it — for the bench, which
    /// must never put a window on screen. `from`: the app it came from,
    /// where it is known. `over`: the app you are in, while it isn't Lun
    /// (StayBehind.over); none, and it is a window of Lun's own.
    /// `typed`: an address typed in the field raised over that app instead.
    static func show(_ url: URL, for browser: Browser, front: Bool = true, space: UUID? = nil, from: pid_t? = nil,
                     over: StayBehind.Over? = nil, typed: Bool = false) {
        let tab = Tab(configuration: Web.configuration(space: space ?? browser.spaceID))
        tab.errand.link = !typed
        browser.prepare(tab)
        tab.go(to: url)
        show(tab, for: browser, front: front, space: space, from: from, over: over)
    }

    /// A page already made for it: a new window a small window's page asked
    /// for (see Browser's createWebViewWith), which WebKit loads itself, or
    /// a tab lifted out of the row (`lifted`). Both are asked for in Lun, and
    /// are windows of its own (no `over`).
    static func show(_ tab: Tab, for browser: Browser, front: Bool = true, lifted: Bool = false, space: UUID? = nil,
                     from: pid_t? = nil, over: StayBehind.Over? = nil) {
        let little = LittleWindow(tab: tab, browser: browser, space: space, staysBehind: over != nil)
        little.lifted = lifted
        little.liftedSpace = lifted ? browser.spaceID : nil
        // A tab from the row has its own history: back from its first page
        // goes nowhere, as in the row, rather than closing the window.
        if lifted {
            tab.leave = nil
            tab.errand.used = true
        }
        // A step down and in from the newest one on screen, so that five
        // links from Mail are five windows you can see are there, not one
        // on top of four.
        if let last = open.last(where: { $0.window.isVisible || StayBehind.waits($0.window) }) {
            little.window.cascadeTopLeft(from: last.window.cascadeTopLeft(from: .zero))
        }
        open.append(little)
        // Not in the row until kept: extensions are told of it here, as of a
        // window of its own. A tab lifted from the row is told once the row
        // has let it go (Extensions.follow), not twice.
        if #available(macOS 15.4, *), !lifted { tab.extensionOwner.openedInSmallWindow(little) }
        little.openIn.read(chosen: space)
        watchKeys()
        watch()
        guard front else { return }
        // On a test run neither way does more than say it was asked for
        // (StayBehind.Stage): a probe started hidden stays off every screen.
        if let over { return StayBehind.bring(little.window, over: over) }
        // The app it came from: the sender of a link, or the app in front.
        // Not Lun, for a tab of its own.
        let came = from.flatMap(NSRunningApplication.init(processIdentifier:)) ?? NSWorkspace.shared.frontmostApplication
        if !lifted, let came, came != NSRunningApplication.current { little.returnsTo = came }
        // Lun in front with only this window: the browser's stay behind the
        // app the link came from until Open in asks for one. Asked again if
        // the app in front didn't hand the front over (#1494).
        StayBehind.stage.forward(little.window)
    }

    /// The app it is over still, for what is asked for in it: none once Lun
    /// is in front, however it came to be.
    var over: StayBehind.Over? { staysBehind && !StayBehind.stage.look().active ? StayBehind.over : nil }

    // MARK: Lun in front after all

    /// It came in with Lun in front, the front not having gone back to `app`:
    /// closed, it is handed over then.
    func hasFront(from app: pid_t) {
        returnsTo = NSRunningApplication(processIdentifier: app)
    }

    /// Whether Lun has to come in front for what this window is about to do.
    /// Only while it has the keys, so only for what was asked for in it: a
    /// page you have left for another app takes no screen for a question.
    var needsFront: Bool { staysBehind && StayBehind.stage.hasKeys(window) && !StayBehind.stage.look().active }

    /// Lun in front for something a window over another app can't have: a
    /// sheet's keys, a page filling the screen, a window of the browser's.
    /// `window`: the one to come with it, if not this one as it is.
    func takeFront(for window: NSWindow? = nil) {
        // Taken now, so given back when it closes.
        returnsTo = NSWorkspace.shared.frontmostApplication
        StayBehind.stage.take(window)
    }

    /// A file chooser, a sign-in, a page's own question: a sheet of an app
    /// that isn't in front never has the keys.
    func windowWillBeginSheet(_ notification: Notification) { if needsFront { takeFront() } }

    /// A key that is one of Lun's own menus' and not about this page: New
    /// Tab, Settings, Quit. It is about Lun, so Lun comes forward for it, as
    /// it was before there were panels. The menus answer their keys whether
    /// Lun is in front or not, but what they did was in a window behind the
    /// app you are in. Copy, Undo, Minimize and Hide are not among them.
    static func isLuns(_ event: NSEvent?) -> Bool {
        guard let event, event.type == .keyDown, let combo = KeyCombo(event: event) else { return false }
        return combo == KeyCombo("q") || Command.all.contains {
            $0.section != .edit && !commands.contains($0.id) && ShortcutStore.shared.key(for: $0.id) == combo
        }
    }

    /// As a menu's item is about to run, not as the key goes down: the page
    /// may have a use for it, and then nothing of Lun's happens.
    private static func menuRuns(_ event: NSEvent?) {
        guard !NSApp.isActive, let little = owning(NSApp.keyWindow), little.staysBehind, isLuns(event) else { return }
        little.returnsTo = nil
        Links.comeForward()
    }

    /// The small windows open now, newest last — for the bench.
    static var all: [LittleWindow] { open }

    /// Its space goes to another profile, and its page with it (SpaceMove):
    /// closed with nothing for ⇧⌘T, or for the row, which has it already.
    func leave() {
        (lifted, liftedSpace, returnsTo) = (false, nil, nil)
        tab.errand.left = false
        window.close()
    }

    /// Closed as its button closes it — for the bench.
    func close() { window.performClose(nil) }

    /// In sight on a screen, not behind another window or on another desktop.
    var inView: Bool { window.isVisible && window.occlusionState.contains(.visible) }

    /// Come forward, or uncovered, after the first time: a page whose
    /// process went while nobody looked, or that holds nothing, comes back
    /// as a tab's does when it is picked (Tab.revive). Left alone it stayed
    /// white, and with links going to the window that has them already, the
    /// same link clicked again only brought that white window forward. Not
    /// the first time: a window a page just opened has its load still to
    /// come from WebKit.
    private func lookedAt() {
        guard looked else { return looked = true }
        guard !kept, file.name == nil else { return }
        tab.revive()
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        if inView { lookedAt() }
    }

    // MARK: a link that is no page

    /// A small window that has shown nothing, and whose link turned out to
    /// be a file: it says so, with the file's name, rather than staying
    /// white. Not closed, as an empty tab is (Browser.dropEmpty): clicked in
    /// another app, the link would have flashed a window and left nothing to
    /// say where the file went. False for any other page.
    static func becameFile(_ webView: WKWebView, _ download: WKDownload) -> Bool {
        guard let little = empty(webView) else { return false }
        little.file.began(download)
        return true
    }

    static func fileGoes(_ download: WKDownload, to url: URL) {
        open.first { $0.file.download === download }?.file.name = url.lastPathComponent
    }

    /// `saved`: where it is, or nil when it didn't come.
    static func fileEnded(_ download: WKDownload, saved url: URL?) {
        open.first { $0.file.download === download }?.file.ended(url)
    }

    /// Lun asks for the same file again by itself: the window waits for it.
    static func fileAskedAgain(_ download: WKDownload, as again: WKDownload) {
        open.first { $0.file.download === download }?.file.download = again
    }

    /// A page came after all, on Try again or Reload.
    static func pageCame(_ webView: WKWebView) {
        open.first { $0.tab.built === webView }?.file.clear()
    }

    /// Its link was another app's (a meeting, an app's own sign-in) and has
    /// been handed over, or refused: nothing is left to show. The front
    /// stays with the app it went to.
    static func handedOff(_ webView: WKWebView) {
        guard let little = empty(webView), !little.lifted else { return }
        little.returnsTo = nil
        little.close()
    }

    /// The small window `webView` is in, while no page has ever come in it.
    static func empty(_ webView: WKWebView) -> LittleWindow? {
        guard let little = open.first(where: { $0.tab.built === webView }), little.tab.committed == nil,
              webView.backForwardList.currentItem == nil else { return nil }
        return little
    }

    /// Its window, for the bench to press keys on, and what its foot says.
    var windowNumber: Int { window.windowNumber }
    var said: String? { note.text }

    /// The small window a key was pressed in, if it was one.
    static func owning(_ window: NSWindow?) -> LittleWindow? {
        guard let window else { return nil }
        return open.first { $0.window === window }
    }

    /// The small window a tab is the page of, if it is one's.
    static func holding(_ id: Tab.ID) -> LittleWindow? {
        open.first { $0.tab.id == id }
    }

    /// Tabs lifted out of this window's row. A quit writes them back into
    /// it (see Browser.writeSession); a link from another app is not one
    /// of them, and goes when its window does.
    static func parked(beside browser: Browser, space: UUID) -> [Tab] {
        open.filter { $0.browser === browser && $0.space(in: browser) == space }.map(\.tab)
    }

    /// The space a lifted tab is written into: the one it came from, or the
    /// one on screen once that space has been deleted.
    private func space(in browser: Browser) -> UUID? {
        guard lifted, let liftedSpace else { return nil }
        return browser.spaces.contains { $0.id == liftedSpace } ? liftedSpace : browser.spaceID
    }

    /// The browser window a tab was lifted from is closing, with another of
    /// its profile still open: that one keeps the tab now, so a quit still
    /// writes it down, and ⇧⌘T after closing it still finds a row.
    static func rehome(from leaving: Browser, to heir: Browser) {
        for little in open where little.browser === leaving {
            little.browser = heir
            // Its page answers to the window that has it now, or nobody hears
            // it crash, or its address change. Not prepare: that would undo
            // what this window set on the tab after it (leave, onZoom).
            little.tab.delegate = heir
            heir.listen(to: little.tab)
            if let space = little.liftedSpace, !heir.spaces.contains(where: { $0.id == space }) {
                little.liftedSpace = heir.spaceID
            }
        }
    }

    /// The small windows' tabs as the Mac stacks their windows, the one in
    /// front first; any never shown after them, newest first. The browser's
    /// switcher shows them in this order, beside its tabs.
    static var stacked: [Tab.ID] {
        // The numbers of those on screen, front first. NSApp.orderedWindows
        // leaves panels out, which those over another app are.
        let stack = NSWindow.windowNumbers(options: .allSpaces)?.map(\.intValue) ?? []
        let depth = { (little: LittleWindow) in stack.firstIndex(of: little.window.windowNumber) ?? stack.count }
        return open.reversed().enumerated()
            .sorted { (depth($0.element), $0.offset) < (depth($1.element), $1.offset) }
            .map(\.element.tab.id)
    }

    /// ⌃Tab in a small window: the browser's switcher as it looks from
    /// here, the tabs as the planet and the small windows as its moons,
    /// walked from this moon. One for all of them, so the moons' order is
    /// the same whichever one it starts in; it shows over the one it started
    /// in, its home.
    static let switcher = TabSwitcher()

    /// The one with the keys, until another of Lun's browser windows takes
    /// them: the window you are in, to extensions (see Extensions.focused).
    private(set) static weak var inFront: LittleWindow?

    private func cameForward() {
        LittleWindow.inFront = self
        if #available(macOS 15.4, *) { tab.extensionOwner.focused(self) }
    }

    static func wentBehind() { inFront = nil }

    /// The browser whose tabs are the planet for this gesture: the window
    /// in front, as Open in Search takes.
    private(set) static weak var planet: Browser?

    /// The last one brought forward on a test run, which never puts one
    /// on a screen — for the bench.
    private(set) static var fronted: Tab.ID?

    /// In front, with the keys, as a click on it would leave it. `over`: the
    /// app a link to the page it has was clicked in.
    func front(over asked: StayBehind.Over? = nil) {
        guard !Store.testing else {
            LittleWindow.fronted = tab.id
            cameForward()
            return lookedAt()
        }
        if window.isMiniaturized { window.deminiaturize(nil) }
        // Over another app still, or again: the page's link clicked there
        // once more, or ⌃Tab from another one over it.
        if staysBehind, let over = asked ?? over { return StayBehind.bring(window, over: over) }
        window.makeKeyAndOrderFront(nil)
        Links.comeForward()
    }

    /// The card the switcher is on, or the one clicked: a small window
    /// forward, or a tab in its browser window.
    static func commit(picking id: Tab.ID? = nil) {
        guard let target = switcher.finish(picking: id) else { return }
        if let little = holding(target) { return little.front() }
        planet?.bringForward(target)
        // From one over another app, the browser's window came up behind it.
        if !NSApp.isActive { Links.comeForward(showing: planet) }
    }

    /// Letting go of ⌃, and a click while the switcher is up, in whichever
    /// small window it is up in. The browser windows' own monitors hear
    /// these too, and leave them: a small window isn't theirs.
    private static var watching: [Any] = []

    private static func watch() {
        guard watching.isEmpty else { return }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .leftMouseDown, .leftMouseUp], handler: { event in
            if event.type == .leftMouseUp {
                // The button coming up after it went down on a card: that
                // press is over wherever it comes up, and only over its card
                // is the card taken (TabSwitcher.lift).
                guard switcher.pressedID != nil else { return event }
                var at = CGPoint(x: -1, y: -1)
                if let little = owning(event.window), switcher.home == little.tab.id,
                   let height = little.window.contentView?.bounds.height {
                    at = CGPoint(x: event.locationInWindow.x, y: height - event.locationInWindow.y)
                }
                return switcher.lift(at: at) { commit(picking: $0) } ? nil : event
            }
            guard switcher.active, let little = owning(event.window), switcher.home == little.tab.id
            else { return event }
            if event.type == .flagsChanged {
                if !ShortcutStore.shared.recentHeld(event.modifierFlags) { commit() }
                return event
            }
            // As in a browser window (Browser.pressTabSwitcher): ⌃ is held,
            // and a ⌃-click is a right-click to AppKit, so the switcher
            // takes the press before any view does.
            guard let height = little.window.contentView?.bounds.height else { return event }
            let at = event.locationInWindow
            return switcher.press(at: CGPoint(x: at.x, y: height - at.y)) ? nil : event
        }) {
            watching.append(monitor)
        }
        watching.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { _ in MainActor.assumeIsolated { switcher.cancel() } })
        watching.append(NotificationCenter.default.addObserver(
            forName: NSMenu.willSendActionNotification, object: nil, queue: nil
        ) { _ in MainActor.assumeIsolated { menuRuns(NSApp.currentEvent) } })
    }

    /// Its window: any other of Lun's, or over another app the panel that
    /// leaves that app in front. A panel in nothing else: at a window's own
    /// level, in the Window menu and Mission Control, minimized to the Dock,
    /// and there when another app is clicked. macOS lets no plain window of
    /// an app with a Dock icon onto another app's full screen, whatever its
    /// collection behaviour: it opened on another desktop and took you there
    /// (Search, 062c9b08).
    static func make(staysBehind: Bool) -> NSWindow {
        let frame = NSRect(x: 0, y: 0, width: 900, height: 640)
        let style: NSWindow.StyleMask = [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView]
        // Over another app's full screen, rather than taking the Mac to a
        // desktop of its own (Zen's float-over-fullscreen).
        guard staysBehind else {
            let window = NSWindow(contentRect: frame, styleMask: style, backing: .buffered, defer: false)
            window.collectionBehavior.insert(.fullScreenAuxiliary)
            return window
        }
        // Said as it is made: macOS doesn't take the style in later.
        let panel = OverPanel(contentRect: frame, styleMask: style.union(.nonactivatingPanel), backing: .buffered, defer: false)
        panel.isFloatingPanel = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.isExcludedFromWindowsMenu = false
        // To the desktop you are on each time it comes, and as Lun is made
        // the app in front with it there: never you to the one it was left
        // on (Search, 7478e9e4).
        panel.collectionBehavior = [.fullScreenAuxiliary, .fullScreenDisallowsTiling, .moveToActiveSpace]
        return panel
    }

    private final class OverPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        // The menus' own (Zoom, Enter Full Screen) go on to the main window
        // when the one with the keys has no use for them.
        override var canBecomeMain: Bool { true }
        // A panel closes on Escape by itself; the page has it first here
        // (see take), and a lifted tab never goes on it.
        override func cancelOperation(_ sender: Any?) {}
        // Said to be a window like the others, to VoiceOver and to what
        // moves windows about, which leave a panel's dialog alone.
        override func accessibilitySubrole() -> NSAccessibility.Subrole? { .standardWindow }
    }

    private init(tab: Tab, browser: Browser, space: UUID?, staysBehind: Bool) {
        self.tab = tab
        self.browser = browser
        self.chosenSpace = space
        self.staysBehind = staysBehind
        window = Self.make(staysBehind: staysBehind)
        super.init()
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.minSize = Self.smallest
        // Where it was last left, at the size it was left; the first time,
        // or with that screen gone, around the pointer on the screen it is
        // on, where the link was clicked, as Zen opens it.
        let pointer = NSEvent.mouseLocation
        let pointed = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) }) ?? NSScreen.main
        if let frame = Self.opening(kept: Self.rememberedFrame, around: pointer, on: pointed?.visibleFrame,
                                    screens: NSScreen.screens.map(\.visibleFrame)) {
            window.setFrame(frame, display: false)
        } else {
            window.center()
        }
        // Grows in from nothing, as an alert does: Zen asks macOS for the
        // same (macanimationtype="alert").
        window.animationBehavior = .alertPanel
        window.delegate = self
        let id = tab.id
        window.contentView = NSHostingView(rootView: LittleView(tab: tab, note: note, keep: { [weak self] in self?.keep() },
                                                                openIn: openIn, file: file, keepIn: { [weak self] in self?.keep(in: $0) },
                                                                holds: { [weak self] in self?.kept == false })
            .overlay {
                TabSwitcherOverlay(
                    switcher: LittleWindow.switcher,
                    tab: { id in LittleWindow.holding(id)?.tab ?? LittleWindow.planet?.tabs.first { $0.id == id } },
                    current: id, host: id,
                    pick: { LittleWindow.commit(picking: $0) }
                )
            })
        window.keepSizeFromContent()
        // Back from the page it opened on is back to before it opened: a
        // swipe closes it (see PageView.leave).
        tab.leave = { [weak self] in self?.close() }
        // A zoom said at this window's foot, not the browser's behind it,
        // where Browser.prepare pointed it; kept, the tab is prepared again
        // and says it there.
        tab.onZoom = { [weak note] _, value in note?.say("\(Int((value * 100).rounded()))%") }
        // The lights centred in the line over the page, which is taller
        // than the browser's strip.
        Lights.keep(window, centreX: { _ in Lights.centreX }, strip: { _ in LittleBar.height }) {}
        retitle()
        titling = tab.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.retitle() }
        }
        greying = Publishers.Merge4(
            tab.$address.map { $0 != nil }.removeDuplicates(), tab.nav.$canGoBack.removeDuplicates(),
            tab.nav.$canGoForward.removeDuplicates(), tab.$dusked.removeDuplicates()
        ).receive(on: RunLoop.main).sink { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.window.isKeyWindow else { return }
                Front.shared.objectWillChange.send()
            }
        }
        // WebKit's full screen is a window and a desktop of its own, which
        // are Lun's to have only in front.
        filling = tab.immersion.sink { [weak self] on in
            MainActor.assumeIsolated { if on, let self, self.needsFront { self.takeFront() } }
        }
    }

    /// "Page — Small Window", as Zen names its window: the Window menu, the
    /// Dock's list and Mission Control tell it from the browser's.
    private func retitle() {
        let page = tab.label
        let title = page.isEmpty ? Self.name : "\(page) — \(Self.name)"
        if window.title != title { window.title = title }
    }

    /// Where it opens: `kept`, the frame it was last left at, on the screen
    /// it was on and kept inside it; without one, or with its screen gone,
    /// the size kept (or the standard one) around `pointer` on `pointed`.
    static func opening(kept: NSRect?, around pointer: NSPoint, on pointed: NSRect?, screens: [NSRect]) -> NSRect? {
        func overlap(_ screen: NSRect) -> CGFloat {
            let shared = screen.intersection(kept ?? .zero)
            return shared.isNull ? 0 : shared.width * shared.height
        }
        if let kept, let screen = screens.max(by: { overlap($0) < overlap($1) }), overlap(screen) > 0 {
            let width = min(kept.width, screen.width), height = min(kept.height, screen.height)
            let x = min(max(kept.minX, screen.minX), screen.maxX - width)
            let y = min(max(kept.minY, screen.minY), screen.maxY - height)
            return NSRect(x: x.rounded(), y: y.rounded(), width: width, height: height)
        }
        guard let pointed else { return nil }
        return placed(kept?.size ?? standard, around: pointer, in: pointed)
    }

    /// Where it opens without a place kept: `size` centred on `pointer`,
    /// kept inside `visible`, and no larger than it.
    static func placed(_ size: NSSize, around pointer: NSPoint, in visible: NSRect) -> NSRect {
        let width = min(size.width, visible.width), height = min(size.height, visible.height)
        let x = min(max(pointer.x - width / 2, visible.minX), visible.maxX - width)
        let y = min(max(pointer.y - height / 2, visible.minY), visible.maxY - height)
        return NSRect(x: x.rounded(), y: y.rounded(), width: width, height: height)
    }

    /// Its own key monitor, the only one that handles a small window's keys.
    /// A browser window's (ContentView.watchKeys) leaves them alone: a link
    /// that launched the app has no browser window at all, and a key the
    /// page should have first was gone before it got there.
    private static var keys: Any?

    private static func watchKeys() {
        guard keys == nil else { return }
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in handle(event) }
    }

    /// A key press on the app, before its window has it: nil when a small
    /// window took it.
    static func handle(_ event: NSEvent) -> NSEvent? {
        guard let little = owning(event.window) else { return event }
        if little.pageFirst(event) { return event }
        if little.take(event) { return nil }
        little.leaveCaretKey(event)
        return event
    }

    /// ⌘[ and ⌘] while the page has the keyboard go to the page first, as
    /// in the browser's window (ContentView.pageFirst): an editor outdents
    /// and indents with them. So do the commands of `afterPage`. WebKit
    /// sends one the page leaves unused back through the app, and then it
    /// is this window's. Several, as PageView.handed keeps: pressed twice
    /// before WebKit answered, the first came back as a stranger and went
    /// to the menu, which ran Back in the browser's window.
    private static var passed: [NSEvent] = []

    private func pageFirst(_ event: NSEvent) -> Bool {
        let bracket = event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command
            && ["[", "]"].contains(event.charactersIgnoringModifiers)
        guard bracket || Self.command(of: event).map(Self.afterPage.contains) == true,
              let page = tab.built, window.firstResponder === page else { return false }
        if let index = LittleWindow.passed.firstIndex(where: { PageView.same($0, event) }) {
            LittleWindow.passed.remove(at: index)
            return false
        }
        // One the page used never comes back: none older than two seconds.
        LittleWindow.passed.removeAll { event.timestamp - $0.timestamp > 2 }
        LittleWindow.passed.append(event)
        return true
    }

    /// An arrow bound to a command, while the caret is in a field here, is
    /// the field's. The menu would run the command on the window behind,
    /// so its arrow items stand aside for this one press.
    private func leaveCaretKey(_ event: NSEvent) {
        guard let combo = KeyCombo(event: event), combo.movesCaret, typing else { return }
        let stolen = ContentView.silenceCaretEquivalents()
        if !stolen.isEmpty { DispatchQueue.main.async { ContentView.restoreCaretEquivalents(stolen) } }
    }

    /// The commands about a page or its window, which are this window's
    /// while it has the keys: from their keys, whatever Settings › Shortcuts
    /// gives them (`take`), and from the menu bar (`menu`). Left to the
    /// menus, they acted on the browser's tab, in a window behind this one
    /// or none: ⇧⌘W closed that window with all its tabs.
    static let commands = [
        "file.closeTab", "file.closeWindow", "file.share", "file.savePage", "file.exportPDF", "file.print",
        "edit.copyCleanLink", "edit.find", "edit.findNext", "edit.findPrevious",
        "view.reload", "view.reloadOrigin", "view.clearSiteData", "view.reader", "view.dusk",
        "view.zoomIn", "view.zoomOut", "view.actualSize",
        "tabs.back", "tabs.forward", "tabs.next", "tabs.previous",
        "tabs.pinHome", "tabs.duplicate", "tabs.copyAddress", "tabs.copyMarkdown", "tabs.copyPage", "tabs.pasteAndGo", "tabs.mute",
        "bookmarks.add",
    ]

    /// Those a page that uses the key itself has first, as in the browser's
    /// window: an editor's own ⌘F or ⌘D still works in a small window.
    static let afterPage: Set = [
        "edit.copyCleanLink", "edit.find", "edit.findNext", "edit.findPrevious", "view.reader", "view.dusk",
        "tabs.pinHome", "tabs.duplicate", "tabs.pasteAndGo", "tabs.mute", "bookmarks.add",
    ]

    /// The one of `commands` a key press is, if it is one's.
    private static func command(of event: NSEvent) -> String? {
        guard let combo = KeyCombo(event: event) else { return nil }
        return commands.first { ShortcutStore.shared.key(for: $0) == combo }
    }

    /// One of `commands` on this window and its page. False for any other.
    ///
    /// Find, Find Next and Previous, Back to Pinned Page and Duplicate Tab do
    /// nothing: a small window has no find bar, no pin and no row, and the
    /// tab behind isn't what was asked about.
    @discardableResult
    func run(_ id: String) -> Bool {
        let owner = browser ?? Browsers.acting
        switch id {
        case "file.closeTab", "file.closeWindow": window.performClose(nil)
        // This page, and the sheet on this window.
        case "file.print": owner.printPage(in: window)
        case "file.share": owner.share(in: window)
        case "file.savePage": owner.savePage(in: window)
        case "file.exportPDF": owner.exportPDF(in: window)
        case "edit.copyCleanLink": owner.copyCleanLink(of: tab)
        case "edit.find", "edit.findNext", "edit.findPrevious", "tabs.pinHome", "tabs.duplicate": break
        case "view.reload": tab.reload(fromOrigin: false)
        case "view.reloadOrigin": tab.reload(fromOrigin: true)
        case "view.clearSiteData": if Browser.hasSiteData(tab.pageAddress) { owner.clearSiteData(of: tab) }
        case "view.reader": owner.toggleReader(tab)
        case "view.dusk": owner.toggleDusk(tab)
        // By the same factor as the browser's window, and remembered for
        // the site the same way (see Tab.magnify).
        case "view.zoomIn": tab.magnify(by: 1.1)
        case "view.zoomOut": tab.magnify(by: 1 / 1.1)
        case "view.actualSize": tab.resetZoom()
        case "tabs.back": tab.back()
        case "tabs.forward": tab.forward()
        // Previous and next tab walk the small windows, not the row in the
        // window behind this one.
        case "tabs.next": step(1)
        case "tabs.previous": step(-1)
        case "tabs.copyAddress": copy(markdown: false)
        case "tabs.copyMarkdown": copy(markdown: true)
        case "tabs.copyPage": owner.copyPageMarkdown(of: tab)
        case "tabs.pasteAndGo": owner.pasteAndGo(in: tab)
        case "tabs.mute": owner.pauseMedia(tab)
        case "bookmarks.add": owner.bookmarkCurrent(tab)
        default: return false
        }
        return true
    }

    /// One of `commands` picked in the menu bar: the small window's that has
    /// the keys, as its key is, and `browser`'s otherwise.
    static func menu(_ id: String, in browser: Browser, key: NSWindow? = NSApp.keyWindow) {
        if let little = owning(key), little.run(id) { return }
        Command.named(id)?.run(browser)
    }

    /// Whether something is being typed in this window: in its page, in any
    /// frame of it, or in a field laid over it.
    private var typing: Bool {
        tab.typing || tab.built?.inputContext != nil || window.firstResponder is NSTextView
    }

    /// Its keys, before the browser's: ⌃Tab goes to the other small
    /// windows, ⌘O keeps it, ⇧⌘O opens Open in's menu of spaces, Escape and
    /// ⌘W close it, and `commands` act on this page. Everything else is the
    /// page's.
    func take(_ event: NSEvent) -> Bool {
        if let id = Self.command(of: event) {
            // An arrow the text system uses moves the caret in this page.
            if typing, KeyCombo(event: event)?.movesCaret == true { return false }
            // ⇧⌘V while you type is paste without formatting, as in the
            // browser's window, never a page loaded over what you typed.
            if id == "tabs.pasteAndGo", typing {
                _ = window.firstResponder?.tryToPerform(#selector(NSTextView.pasteAsPlainText(_:)), with: nil)
                return true
            }
            return run(id)
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = event.shortcutCharacters
        let switcher = LittleWindow.switcher
        // ⌃Tab, or the key Settings › Shortcuts gave the switcher.
        if let backwards = ShortcutStore.shared.recentSwitch(event) {
            // A Tab held down doesn't race through them.
            guard !event.isARepeat else { return true }
            if !switcher.active {
                let browser = Browsers.front ?? self.browser
                LittleWindow.planet = browser
                switcher.partners = browser?.switcherPartners ?? [:]
            }
            switcher.step(fromMoon: tab.id, moons: LittleWindow.stacked,
                          planet: LittleWindow.planet?.switcherPlanet ?? [], backwards: backwards)
            return true
        }
        // While the switcher is up, ⌃ and the arrows move through it; any
        // other key puts it away. Escape does nothing else: it would close
        // this window too, on the way out of the switcher.
        if switcher.active {
            if ShortcutStore.shared.recentOnly(flags) {
                let direction: TabSwitcher.Direction? = switch event.keyCode {
                case 123: .left
                case 124: .right
                case 125: .down
                case 126: .up
                default: nil
                }
                if let direction {
                    switcher.move(direction)
                    return true
                }
            }
            // ⌃W, ⌃R, ⌃M, ⌃O on the card picked, a moon or a tab, when
            // Settings › Tabs has them on.
            if Shared.prefs.switcherKeys, let action = TabSwitcher.Action(event), let id = switcher.selectedID {
                guard !event.isARepeat else { return true }
                if let little = LittleWindow.holding(id) {
                    little.act(action, in: switcher)
                } else {
                    LittleWindow.planet?.act(action, onCard: id, in: switcher)
                }
                return true
            }
            switcher.cancel()
            if event.keyCode == 53 { return true }
        }
        // Escape is a link's way out. A lifted tab is one of yours, and a
        // page's own Escape closing it lost it: ⌘W or the window's button.
        if event.keyCode == 53 && flags.isEmpty && !lifted || key == "w" && flags == .command {
            window.performClose(nil)
            return true
        }
        if key == "o" && flags == .command {
            keep()
            return true
        }
        // Arc's More Spaces has a key (#1658). With spaces off there is no
        // menu, and the key is the page's.
        if key == "o" && flags == [.command, .shift], !openIn.choices.isEmpty {
            chooseSpace()
            return true
        }
        return false
    }

    /// Open in's menu of spaces, by its key: the same spaces, the one it goes
    /// to ticked, and one picked does what picking it there does. A SwiftUI
    /// menu can't be opened from a key, so it is an NSMenu, put up at the
    /// bar's foot with its right edge on the button's.
    private func chooseSpace() {
        let menu = NSMenu()
        for choice in openIn.choices {
            let item = NSMenuItem(title: choice.name, action: #selector(pickedSpace(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = choice.id
            item.state = choice.id == openIn.current ? .on : .off
            menu.addItem(item)
        }
        if Store.testing {
            Self.spacesForTest = menu
            return
        }
        guard let view = window.contentView else { return }
        let x = view.bounds.maxX - LittleBar.gap - menu.size.width
        let y = view.isFlipped ? LittleBar.height : view.bounds.maxY - LittleBar.height
        menu.popUp(positioning: nil, at: NSPoint(x: x, y: y), in: view)
    }

    @objc private func pickedSpace(_ item: NSMenuItem) {
        guard let id = item.representedObject as? UUID else { return }
        keep(in: id)
    }

    /// Previous and next tab, while this window has the keys: the other
    /// small windows. One window has nowhere to go, and the row behind
    /// stays where it is either way.
    private func step(_ direction: Int) {
        // In the order they were opened: by their stacking, the one just
        // left is always next, and with three the third is never reached.
        let ids = LittleWindow.open.map(\.tab.id)
        guard ids.count > 1, let here = ids.firstIndex(of: tab.id) else { return }
        let index = ((here + direction) % ids.count + ids.count) % ids.count
        LittleWindow.holding(ids[index])?.front()
    }

    /// A letter pressed on this window's card in a switcher (see
    /// TabSwitcher.Action): closed, reloaded, muted, or kept in the row.
    func act(_ action: TabSwitcher.Action, in switcher: TabSwitcher) {
        switch action {
        case .close:
            switcher.remove(tab.id)
            close()
        case .reload:
            tab.reload()
        case .mute:
            tab.toggleMute()
            switcher.redraw()
        case .keep:
            // Going to it in the row: nothing left to switch between here.
            switcher.cancel()
            keep()
        }
    }

    /// A line at its foot, where the browser's window says its own.
    func say(_ text: String, for time: TimeInterval = LittleNote.stay) { note.say(text, for: time) }
    /// A line no longer true, taken down if it is still up.
    func takeBack(_ text: String) { note.takeBack(text) }

    /// Its page's address on the pasteboard, plain or as a Markdown link,
    /// said at the foot of the window as the browser's window says it.
    private func copy(markdown: Bool) {
        guard let url = tab.address else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(markdown ? Browser.markdownLink(tab.label, url) : url.absoluteString, forType: .string)
        note.say(markdown ? "Link copied" : "Address copied")
    }

    /// Into the browser's row, after the tab on screen (never among the
    /// pins), and in front; the small window goes. The one time a link in
    /// a small window brings the browser's window: the window in front, or
    /// one brought back for it, or the one showing the space chosen for it.
    /// With no window for that space, it isn't kept (see askAgain).
    ///
    /// `space`: one picked from Open in's menu, in place of the one it was
    /// going to (#681).
    func keep(in space: UUID? = nil) {
        guard let browser = destination(space) else { return askAgain() }
        // A file is in the downloads, not a page to keep: kept as a tab, it
        // would come down again with every look at it.
        if file.name != nil {
            returnsTo = nil
            window.close()
            browser.window?.makeKeyAndOrderFront(nil)
            if !StayBehind.stage.look().active { Links.stage.forward(browser) }
            return
        }
        kept = true
        returnsTo = nil
        // In the row, back from the first page goes nowhere, as any tab's.
        tab.leave = nil
        // As a tab moved from another window is: this window's delegate,
        // and this window's space, with its sign-ins.
        if #available(macOS 15.4, *) {
            let owner = tab.extensionOwner
            browser.receive(tab)
            // In a space of another profile now, whose extensions hear of it
            // as a new tab: gone, for the ones that had it here.
            if owner !== tab.extensionOwner { owner.closedAside(tab) }
        } else {
            browser.receive(tab)
        }
        window.close()
        guard let front = browser.window else { return }
        // Put away in the Dock, it stayed there (#95).
        if front.isMiniaturized { front.deminiaturize(nil) }
        front.makeKeyAndOrderFront(nil)
        // Over another app until now: that app has the front, and keeping
        // the page is asking for Lun.
        if !StayBehind.stage.look().active { Links.stage.forward(browser) }
    }

    /// A page opened in a space chosen for it goes to a window showing that
    /// space, not the one on screen, so it keeps those sign-ins. Nil once
    /// that space is gone, and while spaces are off.
    private func destination(_ asked: UUID?) -> Browser? {
        if let asked { return Browsers.window(showing: asked) }
        guard let chosenSpace else { return Browsers.ensureWindow() }
        return Browsers.window(showing: chosenSpace)
    }

    /// Its space gone, the page goes nowhere else: the panel asks again
    /// which space it opens in, and the small window goes. With spaces off
    /// the space is still there, and the small window stays as it is.
    private func askAgain() {
        guard let chosenSpace, Spaces.known[chosenSpace] == nil, let url = tab.address else { return }
        LinkChooserPanel.shared.ask(url, sender: nil)
        window.close()
    }

    /// File's Share, Save Page As, Export as PDF and Print are about this
    /// page while this window has the keys (Browser.filed): the menus are
    /// drawn again as it takes them and gives them up, so those items are
    /// greyed by the page they would act on.
    func windowDidBecomeKey(_ notification: Notification) {
        // Clicked, with another app in front: over that app's windows, where
        // a window of an app behind doesn't go by itself.
        if staysBehind, !NSApp.isActive, window.isVisible, !Store.testing { window.orderFrontRegardless() }
        Front.shared.objectWillChange.send()
        cameForward()
        lookedAt()
        // The space it goes to may have changed while it was behind.
        openIn.read(chosen: chosenSpace)
    }

    /// Stepping away puts the switcher away, and makes this the one ⌃Tab
    /// comes back to first.
    func windowDidResignKey(_ notification: Notification) {
        Front.shared.objectWillChange.send()
        // What a password field left on, given back (#693). Lun hears it
        // when it stops being the app in front, which it never was here.
        SecureInput.scheduleRelease()
        // Another of Lun's windows in front now: closing this one later
        // leaves Lun where it is (Zen's onDeactivated). Not a sheet of its own.
        DispatchQueue.main.async { [weak self] in
            guard let self, NSApp.isActive, let key = NSApp.keyWindow, key !== self.window,
                  key.sheetParent !== self.window else { return }
            self.returnsTo = nil
        }
        let switcher = LittleWindow.switcher
        if switcher.home == tab.id { switcher.cancel() }
        guard !kept else { return }
        switcher.left(tab, alive: Set(LittleWindow.open.map(\.tab.id)))
    }

    /// The frame it was last left at, moved or resized; nil before it has
    /// been, or for one too small to be a window.
    static var rememberedFrame: NSRect? {
        guard let text = Store.settings.string(forKey: "little.frame") else { return nil }
        let frame = NSRectFromString(text)
        guard frame.minX.isFinite, frame.minY.isFinite, frame.width.isFinite, frame.height.isFinite,
              frame.width >= smallest.width, frame.height >= smallest.height else { return nil }
        return frame
    }

    /// The size last left, or the standard one.
    static var rememberedSize: NSSize { rememberedFrame?.size ?? standard }

    /// Not in full screen: the screen's whole size, given back to a window
    /// that is not in full screen, covered the menu bar.
    private func rememberFrame() {
        guard !window.styleMask.contains(.fullScreen) else { return }
        Store.settings.set(NSStringFromRect(window.frame), forKey: "little.frame")
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        rememberFrame()
    }

    /// Moved where you want it: kept for the next one. Only once it is on
    /// screen: a new one stepped down from the last (show) is not a place
    /// anyone chose.
    func windowDidMove(_ notification: Notification) {
        guard window.isVisible else { return }
        rememberFrame()
    }

    func windowWillClose(_ notification: Notification) {
        rememberFrame()
        titling = nil
        greying = nil
        filling = nil
        // Back to the app the link came from, if this window still had the
        // front: Zen's returnToPreviousApplication.
        if let app = returnsTo, !kept, window.isKeyWindow, NSApp.isActive, Links.live {
            NSApp.yieldActivation(to: app)
            app.activate()
        }
        // Quitting writes a lifted page back into the row (see
        // Browser.writeSession). Taking it off the list here would forget it.
        if Browsers.quitting { return }
        if LittleWindow.switcher.home == tab.id { LittleWindow.switcher.cancel() }
        LittleWindow.switcher.forget(tab.id)
        tab.leave = nil
        let owner = browser
        let from = owner.flatMap { self.space(in: $0) }
        // Out of the list before the session is written, so a closed one
        // isn't put back into the row.
        LittleWindow.open.removeAll { $0 === self }
        if LittleWindow.inFront === self { LittleWindow.wentBehind() }
        // Closed, a lifted tab is a tab closed: ⇧⌘T brings it back. A link's
        // page that closed by itself too (LeftoverTabs.swift).
        if lifted || tab.errand.left, !kept { owner?.rememberLifted(tab) }
        if !kept { tab.close() }
        // Kept, it is in the row on screen, maybe another space's: the one
        // it came from still forgets it, or a relaunch would bring it twice.
        if let from { owner?.dropLifted(tab, from: from) }
    }
}

/// The page, and the line over it. Little Lun's (`openIn`): Back, the site
/// in a field of its own and the split Open in button, as Zen's Little Zen
/// lays them out (zen-little-window.css). A website's pop-up or an
/// extension's popup window has no such button: a thin line with the site.
struct LittleView: View {
    @ObservedObject var tab: Tab
    /// Its window's line at the foot; an extension's popup has none.
    var note: LittleNote? = nil
    let keep: (() -> Void)?
    /// What Open in says and offers, and the page kept in a space picked
    /// from its menu. Nil for a pop-up's window.
    var openIn: LittleOpenIn? = nil
    /// The file its link turned out to be; nil for a pop-up's window.
    var file: LittleFile? = nil
    var keepIn: ((UUID) -> Void)? = nil
    /// The browser whose window this is, for the accounts under a sign-in
    /// box and the code card, laid over the page (CardsOverPage); none for
    /// a window that has no such list.
    var cards: Browser? = nil
    /// Whether the page is still this window's. Kept into the browser, it
    /// isn't: the tab's next view is the browser's stage's to show, and
    /// asked for here as the window closed, SwiftUI's last update of it
    /// took that view into the closing window. The browser's stage went on
    /// thinking it held the page, and the tab stayed an empty grey for good.
    var holds: () -> Bool = { true }

    var body: some View {
        if let keep, let openIn {
            little(keep: keep, openIn: openIn)
        } else {
            popup
        }
    }

    /// Little Lun: the page a card on the window's ground, under its line.
    private func little(keep: @escaping () -> Void, openIn: LittleOpenIn) -> some View {
        VStack(spacing: 0) {
            LittleBar(tab: tab, nav: tab.nav, site: site, openIn: openIn, keep: keep, keepIn: keepIn ?? { _ in },
                      copy: { note?.say($0) })
            page(corner: Radius.card)
                .padding([.horizontal, .bottom], Metrics.cardGap)
                .overlay(alignment: .topTrailing) {
                    LittleIntro(tint: openIn.current.flatMap { Spaces.known[$0]?.tint }).padding(Metrics.cardGap * 2)
                }
        }
        .background(Palette.frame)
        .overlay(alignment: .bottom) {
            VStack(spacing: 0) {
                if let note { LittleToast(note: note) }
                SavingLine().padding(.bottom, 24)
            }
        }
        .ignoresSafeArea()
    }

    private var popup: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                // Room for the window's own buttons, which sit on this line.
                Spacer().frame(width: 64)
                Spacer(minLength: 0)
                Text(site)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
                    // The end of a long name is the part that counts: the
                    // registrable domain, which a cut tail would lose.
                    .truncationMode(.head)
                Spacer(minLength: 0)
                Spacer().frame(width: 64)
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            // The line is the window's title bar (see LittleBar).
            .background(DragStrip())
            page(corner: 0)
                // Seen only as the page leans under a swipe.
                .background(Palette.frame)
        }
        .background(Palette.ground)
        .overlay(alignment: .bottom) { if let note { LittleToast(note: note) } }
        .ignoresSafeArea()
    }

    private func page(corner: CGFloat) -> some View {
        ZStack {
            // Its own ground before WebKit has drawn into it, as Zen's is
            // the page's white while it loads: the stage's, not drawn behind
            // it, where a page leaning would leave a strip of it.
            WebStage(page: holds() ? tab.built ?? tab.web : nil, corner: corner, grounded: true)
                .environment(\.spaceTint, tint)
            if let cards { CardsOverPage(browser: cards, tab: tab.id) }
            // A page that never came says so, with Try again, as in a tab.
            if let failure = tab.failure {
                // With its tab, so that it says which site and why, as a tab
                // does, and offers a Wi-Fi's sign-in page here.
                Trouble(message: failure, tab: tab, signIn: tab.wifiSignIn) { tab.reload() }
                    .transition(.opacity)
            }
            if let file { LittleFileCard(file: file) { tab.reload() } }
            // Its browser's questions about this page, over this page.
            if openIn != nil, let browser = tab.delegate as? Browser { LittleQuestions(browser: browser, tab: tab) }
            Swiping(pulling: tab.pulling)
        }
        .animation(Motion.quick, value: tab.failure)
    }

    /// The colour of the space Open in names, as the button's intro wears
    /// it; a pop-up's is its browser's.
    private var tint: Color? {
        guard let openIn else { return (tab.delegate as? Browser)?.washSpace.tint }
        return openIn.current.flatMap { Spaces.known[$0]?.tint }
    }

    /// The page on screen — not one still on its way, which a page can
    /// start and never finish — named as the site, or as what it is when
    /// it isn't a website, and marked when it came over plain http. Only
    /// what has arrived (`committed`): the address a pop-up was asked to
    /// open is not on screen until its page is. A page with nothing of its
    /// own yet, about:blank or blob:, is its opener's, and named as that.
    /// A link's first page, which nothing on the web opened, is named as
    /// it loads, as Zen's field shows it: it is the address you clicked.
    private var site: String {
        let arrived = tab.committed.flatMap { url -> URL? in
            ["about", "blob"].contains(url.scheme?.lowercased() ?? "") ? nil : url
        }
        let clicked = openIn != nil && tab.committed == nil && tab.opener == nil ? tab.address : nil
        guard let url = arrived ?? opened ?? clicked else { return "" }
        switch url.scheme?.lowercased() {
        case "https": return SiteCard.site(url)
        case "http": return "Not secure — " + SiteCard.site(url)
        case "chrome-extension", "webkit-extension": return "Extension page"
        default: return url.absoluteString == "about:blank" ? "" : "Not a website"
        }
    }

    /// What the tab that opened this one has on screen.
    private var opened: URL? {
        guard let id = tab.opener else { return nil }
        return Browsers.all.lazy.flatMap { $0.tabs }.first { $0.id == id }?.committed
    }
}

/// The camera, the microphone, the screen, a place or a framed site's
/// cookies, asked for by a small window's page: over that page. The card
/// came up in the browser's window, behind or on no screen, and a call
/// opened from Mail or Slack waited for an answer nobody was asked for; the
/// screen and a place were refused without a word.
struct LittleQuestions: View {
    @ObservedObject var browser: Browser
    let tab: Tab

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear.allowsHitTesting(false)
            if let ask = browser.asking, browser.asks(tab) {
                Group {
                    if ask.screen { ScreenQuestion(browser: browser, ask: ask) }
                    else { CaptureQuestion(browser: browser, ask: ask) }
                }
                .transition(.card(from: .top))
            }
        }
        .padding(12)
        .animation(Motion.settle, value: browser.asking)
    }
}

/// A link that turned out to be a file: what it is called, and how it went.
@MainActor
final class LittleFile: ObservableObject {
    enum State: Equatable { case coming, saved(URL), failed }

    /// Nil while the window has a page, or waits for one.
    @Published var name: String?
    @Published private(set) var state = State.coming
    fileprivate(set) weak var download: WKDownload?

    func began(_ download: WKDownload) {
        self.download = download
        let asked = download.originalRequest?.url?.lastPathComponent ?? ""
        name = asked.isEmpty || asked == "/" ? "A file" : DownloadNames.clean(asked)
        state = .coming
    }

    func ended(_ url: URL?) {
        if let url { name = url.lastPathComponent }
        state = url.map { .saved($0) } ?? .failed
    }

    func clear() {
        download = nil
        if name != nil { name = nil }
    }
}

/// The file, in place of the page that never was: its icon and name, and
/// the way to it.
struct LittleFileCard: View {
    @ObservedObject var file: LittleFile
    let retry: () -> Void

    private var line: String {
        switch file.state {
        case .coming: "This link is a file. Downloading…"
        case .saved(let url): "This link is a file. It’s saved in \(FileManager.default.displayName(atPath: url.deletingLastPathComponent().path))."
        case .failed: "This link is a file. The download didn’t finish."
        }
    }

    private func icon(_ name: String) -> NSImage {
        if case .saved(let url) = file.state { return NSWorkspace.shared.icon(forFile: url.path) }
        return NSWorkspace.shared.icon(for: UTType(filenameExtension: (name as NSString).pathExtension) ?? .data)
    }

    var body: some View {
        if let name = file.name {
            VStack(spacing: 20) {
                Image(nsImage: icon(name))
                    .resizable()
                    .frame(width: 64, height: 64)
                    .accessibilityHidden(true)
                VStack(spacing: 6) {
                    Text(name)
                        .font(.system(size: 22, weight: .semibold))
                        .kerning(-0.3)
                        .foregroundStyle(Palette.ink)
                        .lineLimit(2)
                        .truncationMode(.middle)
                    Text(line)
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.muted)
                }
                .multilineTextAlignment(.center)
                switch file.state {
                case .coming: ProgressView().controlSize(.small).accessibilityLabel("Downloading")
                case .saved(let url):
                    HStack(spacing: 8) {
                        Pill("Open", filled: true, large: true) { NSWorkspace.shared.open(url) }
                        Pill("Show in Finder", large: true) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    }
                case .failed: Pill("Try again", filled: true, large: true, action: retry)
                }
            }
            .frame(maxWidth: 460)
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.ground)
        }
    }
}

/// What Open in says: the space a kept page goes to, and the others its
/// menu offers, read as the window opens and each time it comes forward.
@MainActor
final class LittleOpenIn: ObservableObject {
    struct Choice: Identifiable, Equatable {
        let id: UUID
        let name: String
    }

    /// The space's name, cut to fit the button; nil while spaces are off,
    /// when it is Open in Lun, as Zen says Open in Zen with no space.
    @Published private(set) var name: String?
    /// The whole name, for the tooltip.
    @Published private(set) var full = ""
    @Published private(set) var current: UUID?
    @Published private(set) var choices: [Choice] = []

    /// `chosen`: the space picked for the link before it opened (see
    /// Links.open); else the space of the window it would go to.
    func read(chosen: UUID?) {
        guard Shared.prefs.usesSpaces else {
            (name, full, current, choices) = (nil, "", nil, [])
            return
        }
        let id = chosen ?? Browsers.frontBrowser.spaceID
        let space = Spaces.known[id]
        current = id
        full = space?.name ?? ""
        name = space.map { Self.shortened($0.name) }
        choices = SpaceRoutes.choices.map { Choice(id: $0.id, name: $0.name) }
    }

    /// A long name cut in its middle, so both ends can still be read: at
    /// most `most` characters, an ellipsis among them, never half an emoji
    /// (Zen's shortenSpaceName).
    nonisolated static func shortened(_ name: String, to most: Int = 12) -> String {
        let characters = Array(name)
        guard characters.count > most else { return name }
        let kept = most - 1
        let head = (kept + 1) / 2
        return String(characters.prefix(head)) + "…" + String(characters.suffix(kept - head))
    }
}

/// Little Lun's line over the page, 46 points as Zen's is (a 34-point field
/// and 6 round it): room for the window's lights, Back while there is
/// somewhere to go back to, the site centred in its field, and Open in.
struct LittleBar: View {
    static let height: CGFloat = 46
    /// The field's height, and the gap between what is on the line.
    static let field: CGFloat = 34
    static let gap: CGFloat = 6

    @ObservedObject var tab: Tab
    @ObservedObject var nav: Navigation
    let site: String
    @ObservedObject var openIn: LittleOpenIn
    let keep: () -> Void
    let keepIn: (UUID) -> Void
    let copy: (String) -> Void

    var body: some View {
        HStack(spacing: Self.gap) {
            Spacer().frame(width: Metrics.sideLights - Self.gap)
            if nav.canGoBack {
                IconButton("chevron.left", label: "Back", glyph: 13, size: 28, hit: Self.field) { tab.back() }
                    .transition(.opacity)
            }
            LittleField(tab: tab, nav: nav, site: site, copy: copy)
            // A window the page was refused is said here, as beside a tab's
            // title: a link that does nothing looked broken.
            if let browser = tab.delegate as? Browser {
                PopupSign(browser: browser, tab: tab).animation(Motion.quick, value: tab.blockedPopups.isEmpty)
            }
            LittleOpenButton(openIn: openIn, keep: keep, keepIn: keepIn)
        }
        .padding(.trailing, Self.gap)
        .frame(height: Self.height)
        // The line is the window's title bar: a press on it moves the
        // window and a double-click does what a title bar's does (fills the
        // screen and back, as System Settings says). The page's view took
        // the clicks a title bar would have had, and a double-click did
        // nothing (#2104). Back, Copy and Open in are still their own.
        .background(DragStrip())
        .animation(Motion.quick, value: nav.canGoBack)
    }
}

/// The site in a field as wide as the line allows, centred, with Copy at
/// its end and the loading line along its foot; the site lifts a little
/// while the page loads, as Zen's address does.
private struct LittleField: View {
    /// The run at the field's end that is Copy's: the button and its inset.
    static let copyRun: CGFloat = 32

    @ObservedObject var tab: Tab
    /// Its line follows the page's view, which comes with a load.
    @ObservedObject var nav: Navigation
    let site: String
    let copy: (String) -> Void
    @State private var hovering = false

    var body: some View {
        ZStack {
            Text(site)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                // The end of a long name is the part that counts.
                .truncationMode(.head)
                .padding(.horizontal, 34)
                .offset(y: nav.loading ? -3 : 0)
                .animation(Motion.quick, value: nav.loading)
            HStack {
                Spacer(minLength: 0)
                IconButton("link", label: "Copy Address", glyph: 11, size: 24, tip: "Copy Address") {
                    guard let url = tab.address else { return }
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                    copy("Address copied")
                }
                .disabled(tab.address == nil)
            }
            .padding(.horizontal, 5)
            VStack {
                Spacer(minLength: 0)
                LoadingLine(web: tab.isWeb ? tab.built : nil)
                    .frame(height: Metrics.loadingLine)
                    .padding(.horizontal, Radius.card)
                    .padding(.bottom, 3)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: LittleBar.field)
        .background(hovering ? Palette.fillHover : Palette.fill,
                    in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        // Title bar too (see LittleBar), over the field, whose ground would
        // take the press from a strip under it; not over Copy at its end.
        .overlay(DragStrip(trailing: LittleField.copyRun))
        .hovers($hovering)
    }
}

/// Open in: "Open in Work ⌘O", the space in its own colour, and beside it
/// the menu of every space, the one it goes to ticked. Split as Zen's is,
/// on a raised card with a hairline round it and between the two halves.
private struct LittleOpenButton: View {
    @ObservedObject var openIn: LittleOpenIn
    let keep: () -> Void
    let keepIn: (UUID) -> Void
    @State private var hovering = false
    @State private var menuHovering = false

    var body: some View {
        HStack(spacing: 0) {
            Button(action: keep) {
                HStack(spacing: LittleBar.gap) {
                    label
                    Text("⌘O")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Palette.muted)
                        .padding(.vertical, 2)
                        .padding(.horizontal, 5)
                        .background(Palette.fill, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                .padding(.leading, 10)
                .padding(.trailing, openIn.choices.isEmpty ? 10 : LittleBar.gap)
                .frame(maxHeight: .infinity)
                .background(hovering ? Palette.chip : Color.clear)
                .contentShape(Rectangle())
            }
            .buttonStyle(Gives(to: 0.97))
            .hovers($hovering)
            .help(openIn.full.isEmpty ? "Open in Lun   ⌘O" : "Open in \(openIn.full)   ⌘O")
            .accessibilityLabel(openIn.full.isEmpty ? "Open in Lun" : "Open in \(openIn.full)")
            if !openIn.choices.isEmpty {
                Palette.rule.frame(width: 1)
                Menu {
                    ForEach(openIn.choices) { choice in
                        Button { keepIn(choice.id) } label: {
                            if choice.id == openIn.current {
                                Label(choice.name, systemImage: "checkmark")
                            } else {
                                Text(choice.name)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Palette.muted)
                        .padding(.horizontal, 10)
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                // Drawn as its label says, not as a pop-up button.
                .menuStyle(.button)
                // Plain: its menu comes up on the press itself, with nothing to give.
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize(horizontal: true, vertical: false)
                .background(menuHovering ? Palette.chip : Color.clear)
                .hovers($menuHovering)
                .help("Choose a Space   ⇧⌘O")
                .accessibilityLabel("Choose a Space")
            }
        }
        .frame(height: LittleBar.field + 2)
        .background(Palette.raised)
        .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .strokeBorder(Palette.rule, lineWidth: 1)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder private var label: some View {
        if let name = openIn.name {
            (Text("Open in ").foregroundStyle(Palette.muted) + Text(name).foregroundStyle(Palette.eyebrow))
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
        } else {
            Text("Open in Lun")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
        }
    }
}

/// Said once, the first time Little Lun opens, in its corner: what it is
/// and the two ways out of it. Its close button puts it away for good, as
/// Zen's intro does.
struct LittleIntro: View {
    static let key = "little.introSeen"
    /// The colour of the space Open in goes to, as Zen's wears its own;
    /// the dark of a card over a page where the space has none.
    var tint: Color?
    @AppStorage(LittleIntro.key, store: Store.settings) private var seen = false
    @State private var hovering = false

    var body: some View {
        ZStack {
            if !seen {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .top) {
                        Text("Opened in a small window")
                            .font(.system(size: 14, weight: .semibold))
                        Spacer(minLength: 0)
                        Button { seen = true } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .bold))
                                .frame(width: 18, height: 18)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(Gives(to: 0.88))
                        .opacity(hovering ? 1 : 0.7)
                        .hovers($hovering)
                        .accessibilityLabel("Close")
                    }
                    Text("Click “Open in” to move this page to a full window, or ⌘W to close")
                        .font(.system(size: 13))
                        .opacity(0.8)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(Color.white)
                .padding(.vertical, 12)
                .padding(.horizontal, 14)
                .frame(width: 300, alignment: .leading)
                .background(tint ?? Palette.overPage,
                            in: RoundedRectangle(cornerRadius: Radius.row, style: .continuous))
                .transition(.card(from: .topTrailing))
            }
        }
        .animation(Motion.settle, value: seen)
    }
}

/// A line said for a moment, as the browser's window says it (see
/// ContentView.announcement): an address copied.
@MainActor
final class LittleNote: ObservableObject {
    @Published private(set) var text: String?
    private var hush: DispatchWorkItem?

    nonisolated static let stay: TimeInterval = 1.7

    func say(_ text: String, for time: TimeInterval = stay) {
        self.text = text
        hush?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.text = nil }
        hush = work
        DispatchQueue.main.asyncAfter(deadline: .now() + time, execute: work)
    }

    func takeBack(_ said: String) {
        guard text == said else { return }
        hush?.cancel()
        text = nil
    }
}

private struct LittleToast: View {
    @ObservedObject var note: LittleNote

    var body: some View {
        ZStack {
            if let text = note.text {
                Text(text)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.ink)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 9)
                    .elevated(.float, in: Capsule())
                    .transition(.bar(.bottom))
            }
        }
        .padding(.bottom, 24)
        .animation(Motion.settle, value: note.text)
        .allowsHitTesting(false)
    }
}

/// A website's sized pop-up or an extension's popup window: the
/// browser's tab on screen as the small window shows a page, the site over
/// it. Its tabs, checks and passwords are the browser's, as in any window.
struct PopupWindowView: View {
    @ObservedObject var browser: Browser

    var body: some View {
        if let tab = browser.active {
            LittleView(tab: tab, keep: nil, cards: browser).id(tab.id)
                .overlay(alignment: .bottom) {
                    VStack(spacing: 8) {
                        if let ask = browser.asking {
                            Group {
                                if ask.screen { ScreenQuestion(browser: browser, ask: ask) }
                                else { CaptureQuestion(browser: browser, ask: ask) }
                            }
                            .transition(.card(from: .bottom))
                        }
                        if let offer = browser.offering {
                            PasswordOffer(browser: browser, offer: offer)
                                .transition(.card(from: .bottom))
                        } else if let offer = browser.cardOffering {
                            CardSaveOffer(browser: browser, offer: offer)
                                .transition(.card(from: .bottom))
                        }
                    }
                    .padding(12)
                    .animation(Motion.settle, value: browser.asking)
                    .animation(Motion.settle, value: browser.offering)
                    .animation(Motion.settle, value: browser.cardOffering)
                }
        } else {
            Palette.ground
        }
    }
}
