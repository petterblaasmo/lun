import AppKit
import SwiftUI
import WebKit
import XCTest
@testable import Search

/// One live page for each tab (PageHandover.swift): which window gets a page,
/// worked out on its own; then two windows of the test world, far off every
/// screen, with Same tabs in every window on and one real page between them,
/// a number set in it by script before it changes windows and read after.
/// The card drawn, light and dark: LUN_PICTURES keeps the pictures.
@MainActor
final class PageHandoverTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    // MARK: - who gets the page

    private func holder(shown: Bool = false, held: Bool = false, busy: Bool = false) -> PageHandover.Holder {
        PageHandover.Holder(shown: shown, held: held, busy: busy)
    }

    func testNoneLiveElsewhereIsItsOwn() {
        XCTAssertEqual(PageHandover.decide([]), .own)
        XCTAssertEqual(PageHandover.decide([], asked: true), .own)
    }

    func testOneOutOfSightIsTaken() {
        XCTAssertEqual(PageHandover.decide([holder()]), .take(0))
        // Playing or typed into out of sight: nobody there loses it.
        XCTAssertEqual(PageHandover.decide([holder(busy: true)]), .take(0))
    }

    func testTheWindowLookedAtTakesOneOnScreen() {
        XCTAssertEqual(PageHandover.decide([holder(shown: true)]), .take(0))
    }

    func testABusyPageOnScreenStaysUntilAskedFor() {
        XCTAssertEqual(PageHandover.decide([holder(shown: true, busy: true)]), .wait(0))
        XCTAssertEqual(PageHandover.decide([holder(shown: true, busy: true)], asked: true), .take(0))
    }

    func testAHeldPageIsNeverTaken() {
        XCTAssertEqual(PageHandover.decide([holder(shown: true, held: true)]), .wait(0))
        XCTAssertEqual(PageHandover.decide([holder(shown: true, held: true)], asked: true), .wait(0))
        XCTAssertEqual(PageHandover.decide([holder(held: true)], asked: true), .wait(0))
    }

    func testOneOutOfSightBeforeOneOnScreen() {
        XCTAssertEqual(PageHandover.decide([holder(shown: true), holder()]), .take(1))
        XCTAssertEqual(PageHandover.decide([holder(held: true), holder(shown: true, busy: true)]), .wait(1))
    }

    // MARK: - two windows

    private var made: [Browser] = []
    private var windows: [NSWindow] = []
    private var saved: (Bool, Bool, Bool)?

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        saved = (prefs.mirrorsTabs, prefs.usesTabGroups, prefs.splitView)
        prefs.mirrorsTabs = true
        prefs.usesTabGroups = false
        prefs.splitView = false
    }

    override func tearDown() async throws {
        for browser in made.reversed() where Browsers.all.contains(where: { $0 === browser }) {
            browser.closeAll()
            Browsers.discard(browser)
        }
        made.removeAll()
        // The twins are the run's: the next test's windows start afresh.
        Twins.turnedOff()
        for window in windows { window.contentView = nil; window.close() }
        windows.removeAll()
        if let saved {
            Shared.prefs.mirrorsTabs = saved.0
            Shared.prefs.usesTabGroups = saved.1
            Shared.prefs.splitView = saved.2
        }
        try await Task.sleep(for: .milliseconds(100))
        try await super.tearDown()
    }

    /// A window of the test world, far off every screen.
    private func window(privately: Bool = false) -> Browser {
        let browser = Browser(record: WindowRecord(), privately: privately)
        Browsers.register(browser)
        made.append(browser)
        let window = NSWindow(contentRect: NSRect(x: -30_000, y: -30_000, width: 800, height: 600),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        windows.append(window)
        browser.window = window
        return browser
    }

    /// A page in `browser`, loaded, with a number its script set: a page
    /// loaded again would have none.
    private func livePage(in browser: Browser) async throws -> Search.Tab {
        browser.newTab()
        let tab = try XCTUnwrap(browser.active)
        await withCheckedContinuation { (ready: CheckedContinuation<Void, Never>) in
            Shield.shared.whenReady { ready.resume() }
        }
        try await waitFor { !tab.web.isLoading }
        tab.web.loadHTMLString("<!doctype html><title>Handed over</title><p>one page</p>",
                               baseURL: URL(string: "https://handover.invalid/"))
        try await waitFor { tab.address?.host == "handover.invalid" && !tab.web.isLoading }
        _ = try await inPage(tab, "window.counted = 42; true")
        return tab
    }

    private func inPage(_ tab: Search.Tab, _ script: String) async throws -> Any? {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Any?, Error>) in
            tab.web.evaluateJavaScript(script, in: nil, in: .page) { result in
                done.resume(with: result.map { $0 as Any? })
            }
        }
    }

    private func counted(_ tab: Search.Tab) async throws -> Int? {
        try await inPage(tab, "window.counted || 0") as? Int
    }

    private func waitFor(_ condition: () async throws -> Bool) async throws {
        for _ in 0..<150 {
            if (try? await condition()) == true { return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    /// Two windows listing the same tabs, the page live in the first.
    private func pair() async throws -> (one: Browser, two: Browser, live: Search.Tab, twin: Search.Tab) {
        let one = window(), two = window()
        let live = try await livePage(in: one)
        one.joinTwins()
        two.joinTwins()
        one.publishTwins()
        let twin = try XCTUnwrap(two.tabs.first { $0.address?.host == "handover.invalid" })
        XCTAssertTrue(twin.asleep, "the second window's tab for it is asleep, as today")
        XCTAssertNil(twin.built)
        return (one, two, live, twin)
    }

    func testAPageOutOfSightComesOverLive() async throws {
        let (one, two, live, twin) = try await pair()
        let web = try XCTUnwrap(live.built)
        let at = try XCTUnwrap(one.tabs.firstIndex { $0 === live })
        // Out of sight in the first window: another tab in front there.
        one.newTab()
        XCTAssertFalse(one.visibleTabIDs.contains(live.id))

        two.select(twin)

        XCTAssertTrue(two.active === live, "the window picking it gets the live page itself")
        XCTAssertTrue(live.built === web, "the same web view: not a second copy")
        let number = try await counted(live)
        XCTAssertEqual(number, 42, "set before it changed windows, still there: not loaded again")
        XCTAssertTrue(one.tabs[at] === twin, "the first window has the sleeping one in the live one's place")
        XCTAssertTrue(twin.asleep)
        XCTAssertNil(twin.built)
        XCTAssertEqual(twin.address?.host, "handover.invalid")
        XCTAssertNil(twin.elsewhere, "nobody there was looking at it: no card")
        XCTAssertEqual(one.tabs.filter { $0.twinID == live.twinID }.count, 1)
        XCTAssertEqual(two.tabs.filter { $0.twinID == live.twinID }.count, 1)
        XCTAssertTrue(live.delegate === two, "the page answers to its new window")
        XCTAssertTrue(twin.delegate === one)

        // And back: the first window picks it again.
        one.select(twin)
        XCTAssertTrue(one.active === live)
        let again = try await counted(live)
        XCTAssertEqual(again, 42)
    }

    /// Previous and Next Visited Tab: the page is where it was on each
    /// window's trail, whichever of the two tabs stands there now.
    func testTheTrailsGoOnThroughAHandOver() async throws {
        let (one, two, live, twin) = try await pair()
        func trail(_ browser: Browser) -> [Search.Tab.ID] { browser.tabJumps[browser.spaceID]?.trail ?? [] }
        one.newTab()
        two.select(twin)
        XCTAssertTrue(two.active === live)
        XCTAssertEqual(trail(two).last, live.id)
        XCTAssertTrue(trail(one).contains(twin.id))
        XCTAssertFalse(trail(one).contains(live.id))

        one.select(twin)
        XCTAssertTrue(one.active === live)
        XCTAssertEqual(trail(one).last, live.id)
        XCTAssertFalse(trail(one).contains(twin.id))
        XCTAssertEqual(trail(two).last, twin.id)
        XCTAssertFalse(trail(two).contains(live.id))
    }

    /// The page went to sleep in the window it was last read in: this
    /// window's own tab for it catches up (Browser.catchUp) with what it kept
    /// beside its history too.
    func testAWindowCatchingUpGetsWhatTheSleepingPageKept() async throws {
        let (one, two, live, twin) = try await pair()
        one.newTab()
        live.sleep(picture: nil, session: .page("[\"kept\"]"), place: "[\"place\"]")
        live.touch()
        two.catchUp(twin)
        XCTAssertTrue(twin.asleep)
        XCTAssertNotNil(twin.sleepingSession)
        XCTAssertEqual(twin.sleepingPlace, "[\"place\"]")
    }

    func testTheWindowLookedAtTakesItAndTheOtherShowsTheCard() async throws {
        let (one, two, live, twin) = try await pair()
        XCTAssertTrue(one.visibleTabIDs.contains(live.id), "on screen in the first window")

        two.select(twin)

        XCTAssertTrue(two.active === live, "the window you're looking at gets the live page")
        let number = try await counted(live)
        XCTAssertEqual(number, 42)
        XCTAssertTrue(one.active === twin, "the first window's own, in its place, in front there")
        XCTAssertTrue(twin.asleep, "not loaded there")
        XCTAssertNotNil(twin.elsewhere, "the first window shows the card")

        // Show Here takes it back, and the card goes to the second window.
        one.showHere(twin)
        XCTAssertTrue(one.active === live)
        XCTAssertTrue(two.active === twin)
        XCTAssertNotNil(twin.elsewhere)
        XCTAssertNil(live.elsewhere)
        let back = try await counted(live)
        XCTAssertEqual(back, 42)
    }

    func testAPageBeingTypedIntoStaysInTheWindowShowingIt() async throws {
        let (one, two, live, twin) = try await pair()
        live.typing = true
        defer { live.typing = false }

        two.select(twin)

        XCTAssertTrue(one.active === live, "the page being typed into stays where it is")
        XCTAssertTrue(two.active === twin)
        XCTAssertTrue(twin.asleep, "and isn't loaded a second time")
        XCTAssertNotNil(twin.elsewhere, "the second window shows the card")

        // Asked for, it comes: the page and what is typed in it move whole.
        two.showHere(twin)
        XCTAssertTrue(two.active === live)
        XCTAssertTrue(one.active === twin)
        let number = try await counted(live)
        XCTAssertEqual(number, 42)
    }

    func testAPageInFullScreenIsNeverTaken() async throws {
        let (one, two, live, twin) = try await pair()
        live.immersed = true
        defer { live.immersed = false }

        two.select(twin)
        XCTAssertTrue(one.active === live)
        XCTAssertNotNil(twin.elsewhere)
        two.showHere(twin)
        XCTAssertTrue(one.active === live, "Show Here goes to it there, never moves it")
        XCTAssertTrue(two.active === twin)
        XCTAssertTrue(twin.asleep)
    }

    func testACardTakesThePageOnceTheOtherWindowLeavesIt() async throws {
        let (one, two, live, twin) = try await pair()
        live.typing = true
        two.select(twin)
        XCTAssertNotNil(twin.elsewhere)
        live.typing = false

        // The first window goes to another tab: the page is nobody's there.
        one.newTab()
        try await waitFor { two.active === live }
        XCTAssertTrue(two.active === live, "the card takes the page the other window left")
        XCTAssertTrue(one.tabs.contains { $0 === twin })
        XCTAssertNil(twin.elsewhere, "and the window that left it shows no card")
    }

    func testACardWakesItsOwnOnceTheOtherWindowCloses() async throws {
        let (one, two, live, twin) = try await pair()
        two.select(twin)
        XCTAssertTrue(two.active === live)
        XCTAssertNotNil(twin.elsewhere)

        Browsers.discard(two)
        try await waitFor { twin.elsewhere == nil }
        XCTAssertNil(twin.elsewhere, "the card goes with the window that had the page")
        XCTAssertFalse(twin.asleep, "and the first window's own wakes, as before")
        XCTAssertTrue(one.active === twin)
    }

    /// `set URL of tab N of window 2`, with the page live in window 1: the
    /// page itself goes, once, and window 2's row follows. Not a second copy
    /// in window 2, with the one being read left where it was.
    func testAScriptNamingTheTabInAnyWindowSendsItsLivePage() async throws {
        let (one, two, live, twin) = try await pair()
        let window = try XCTUnwrap(two.window)
        let at = try XCTUnwrap(two.tabs.firstIndex { $0 === twin })
        let web = try XCTUnwrap(live.built)
        let rows = (one.tabs.map(\.id), two.tabs.map(\.id))

        window.scriptTabs[at].setValue("https://focus.invalid/", forKey: "url")
        XCTAssertEqual(live.address?.host(), "focus.invalid", "on screen in the first window, it goes there")
        XCTAssertTrue(live.built === web, "in the page it has")
        XCTAssertNil(twin.built, "and none is made here")

        try await waitFor { twin.address?.host() == "focus.invalid" }
        XCTAssertEqual(window.scriptTabs[at].url, "https://focus.invalid/", "a script reads the same in both")
        XCTAssertTrue(twin.asleep)
        XCTAssertNil(twin.built)
        XCTAssertEqual(one.tabs.map(\.id), rows.0)
        XCTAssertEqual(two.tabs.map(\.id), rows.1)
    }

    /// Asleep in every window, the tab wakes in the one the script named.
    func testAScriptWakesATabAsleepInEveryWindowWhereItIsNamed() async throws {
        let (one, two, live, twin) = try await pair()
        one.newTab()
        live.sleep(picture: nil)
        let window = try XCTUnwrap(two.window)
        let at = try XCTUnwrap(two.tabs.firstIndex { $0 === twin })
        window.scriptTabs[at].setValue("https://focus.invalid/", forKey: "url")
        XCTAssertFalse(twin.asleep)
        XCTAssertEqual(twin.address?.host(), "focus.invalid")
        try await waitFor { live.address?.host() == "focus.invalid" }
        XCTAssertEqual(live.address?.host(), "focus.invalid")
        XCTAssertTrue(live.asleep, "the other window's follows, asleep")
        XCTAssertNil(live.built)
    }

    func testAPrivateWindowNeverShares() async throws {
        let one = window(), shy = window(privately: true)
        let live = try await livePage(in: one)
        one.joinTwins()
        shy.joinTwins()
        one.publishTwins()
        XCTAssertFalse(shy.tabs.contains { $0.twinID == live.twinID }, "a private window lists no twins")
        XCTAssertTrue(shy.holders(of: live).isEmpty)
    }

    func testSwitchOffIsEachWindowsOwnPage() async throws {
        let (_, two, live, twin) = try await pair()
        Shared.prefs.mirrorsTabs = false
        two.select(twin)
        XCTAssertTrue(two.active === twin, "with the switch off, a window's own tab, as before")
        XCTAssertFalse(twin === live)
    }

    // MARK: - the card, drawn

    func testTheCardDraws() async throws {
        for dark in [false, true] {
            let view = ElsewhereCard(picture: Self.pagePicture(dark: dark), corner: 10) {}
                .frame(width: 720, height: 460)
                .padding(10)
                .background(Palette.frame)
            let host = NSHostingView(rootView: view)
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: host.frame.size),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = host
            window.orderFrontRegardless()
            windows.append(window)
            try await Task.sleep(for: .milliseconds(400))
            host.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            XCTAssertGreaterThan(rep.pixelsWide, 0)
            guard let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
                  let png = rep.representation(using: .png, properties: [:]) else { continue }
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("handover-card-\(dark ? "dark" : "light").png"))
        }
    }

    /// A page's last picture, made up: a heading, lines of text, a picture.
    private static func pagePicture(dark: Bool) -> NSImage {
        NSImage(size: NSSize(width: 720, height: 460), flipped: true) { rect in
            (dark ? NSColor(white: 0.12, alpha: 1) : .white).setFill()
            rect.fill()
            let ink = dark ? NSColor(white: 0.85, alpha: 1) : NSColor(white: 0.15, alpha: 1)
            ink.setFill()
            NSRect(x: 60, y: 50, width: 340, height: 26).fill()
            NSColor(calibratedRed: 0.35, green: 0.55, blue: 0.85, alpha: 1).setFill()
            NSRect(x: 60, y: 100, width: 600, height: 150).fill()
            ink.withAlphaComponent(0.35).setFill()
            for line in 0..<6 {
                NSRect(x: 60, y: 280 + CGFloat(line) * 24, width: line == 5 ? 320 : 600, height: 10).fill()
            }
            return true
        }
    }
}
