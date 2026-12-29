import AppKit
import SwiftUI
import WebKit
import XCTest
@testable import Search

/// The side panel sliding in and out (Browser.slidePanel): the page beside it
/// rests where it would have without a slide, and what the panel closed on
/// stays in it until it is out of the window, and no longer. How the two move
/// is Tests/panel_slide.py's.
@MainActor
final class PanelSlideTests: XCTestCase {
    private var windows: [NSWindow] = []
    private var browsers: [Browser] = []
    private var restore: (() -> Void)?
    private let site = URL(string: "https://panel.invalid/")!

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        try await super.setUp()
        // Whatever the Mac running the tests has chosen.
        Motion.testReduceMotion = false
    }

    override func tearDown() async throws {
        Motion.testReduceMotion = nil
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.closeAll(); browser.window = nil }
        windows.removeAll()
        browsers.removeAll()
        restore?()
        try await Task.sleep(for: .milliseconds(100))
        try await super.tearDown()
    }

    func testThePageRestsWhereItWouldWithoutASlide() async throws {
        let (browser, window, web) = try await page()
        for (sidebar, side, folded) in [(true, SidebarPosition.left, false), (true, .left, true), (true, .right, false), (false, .left, false)] {
            let what = sidebar ? "the sidebar \(side)\(folded ? ", hidden" : "")" : "tabs across the top"
            browser.prefs.defaultSidebar = sidebar
            browser.prefs.sidePosition = side
            browser.folded = folded
            let up = try await still(browser, window, web, up: true)
            let gone = try await still(browser, window, web, up: false)
            XCTAssertLessThan(up.width, gone.width, "\(what): the panel takes its room")
            browser.toggleDownloadsPanel()
            XCTAssertTrue(browser.foldHold.on, what)
            try await rested()
            XCTAssertEqual(place(of: web), up, "\(what), open")
            settled(browser, web, what)
            browser.toggleDownloadsPanel()
            XCTAssertFalse(browser.sidePanelShown, "closed as far as anyone asks")
            XCTAssertEqual(browser.foldHold.closing, .downloads, "\(what): still drawn, sliding away")
            try await rested()
            XCTAssertEqual(place(of: web), gone, "\(what), closed")
            settled(browser, web, what)
        }
    }

    /// Under Reduce Motion nothing slides, and the page rests the same.
    func testUnderReduceMotionThePageHasItsRoomAtOnce() async throws {
        let (browser, window, web) = try await page()
        let up = try await still(browser, window, web, up: true)
        let gone = try await still(browser, window, web, up: false)
        Motion.testReduceMotion = true
        for (place, what) in [(up, "open"), (gone, "closed")] {
            browser.toggleDownloadsPanel()
            XCTAssertFalse(browser.foldHold.on, what)
            XCTAssertNil(browser.foldHold.closing, what)
            try await rested()
            XCTAssertEqual(self.place(of: web), place, what)
            settled(browser, web, what)
        }
    }

    func testPressedFastManyTimesAndWithTheColumnOnItsWay() async throws {
        let (browser, window, web) = try await page()
        let up = try await still(browser, window, web, up: true)
        let gone = try await still(browser, window, web, up: false)
        for presses in 2...5 {
            let start = browser.sidePanelShown
            for _ in 0..<presses {
                browser.toggleDownloadsPanel()
                try await Task.sleep(for: .milliseconds(45))
            }
            try await rested()
            XCTAssertEqual(browser.sidePanelShown, presses % 2 == 0 ? start : !start)
            XCTAssertEqual(place(of: web), browser.sidePanelShown ? up : gone, "\(presses) presses")
            settled(browser, web, "\(presses) presses")
        }
        // ⌘S twice in the middle of the panel's slide: the column where it was.
        if browser.sidePanelShown { _ = try await still(browser, window, web, up: false) }
        browser.toggleDownloadsPanel()
        for _ in 0..<2 {
            try await Task.sleep(for: .milliseconds(60))
            browser.toggleFold()
        }
        try await rested()
        XCTAssertEqual(place(of: web), up, "⌘S twice on the way")
        settled(browser, web, "⌘S twice on the way")
    }

    /// Closing, its page is on screen until the panel is out of the window,
    /// and is then let go; the panel itself is closed at once.
    func testThePanelsPageIsLetGoOnceItIsOutOfSight() async throws {
        let (browser, _, _) = try await page()
        let pages = SidePanelPages.shared
        XCTAssertTrue(browser.showSiteInPanel(site))
        try await rested()
        let web = try XCTUnwrap(pages.web(in: browser))
        XCTAssertNotNil(web.window)
        browser.closeSidePanel()
        XCTAssertNil(browser.sidePanel)
        XCTAssertNil(pages.web(in: browser), "closed as far as anyone asks")
        XCTAssertIdentical(pages.seenWeb(in: browser), web)
        XCTAssertNotNil(web.superview)
        try await rested()
        XCTAssertNil(pages.seenWeb(in: browser))
        XCTAssertNil(web.superview, "gone with the slide")
        XCTAssertNil(web.navigationDelegate)

        // Opened again before it was gone: the old page goes, the new one stays.
        XCTAssertTrue(browser.showSiteInPanel(site))
        try await rested()
        let second = try XCTUnwrap(pages.web(in: browser))
        browser.closeSidePanel()
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertTrue(browser.showSiteInPanel(site))
        let third = try XCTUnwrap(pages.web(in: browser))
        XCTAssertNotIdentical(second, third)
        XCTAssertNil(second.navigationDelegate, "let go as the new one comes")
        try await rested()
        XCTAssertIdentical(pages.seenWeb(in: browser), third)
        XCTAssertNotNil(third.window)
        XCTAssertNotNil(third.navigationDelegate)
    }

    /// Nothing slides, and nothing is kept, where it comes and goes with a
    /// tab, under Reduce Motion, and with no window to see it.
    func testACutLeavesNothingBehind() async throws {
        let (browser, window, _) = try await page()
        let pages = SidePanelPages.shared
        func cut(_ what: String, _ close: () -> Void) throws {
            XCTAssertTrue(browser.showSiteInPanel(site), what)
            browser.foldHold.end()
            let web = try XCTUnwrap(pages.web(in: browser), what)
            close()
            XCTAssertFalse(browser.sidePanelShown, what)
            XCTAssertFalse(browser.foldHold.on, what)
            XCTAssertNil(browser.foldHold.closing, what)
            XCTAssertNil(pages.seenWeb(in: browser), what)
            XCTAssertNil(web.navigationDelegate, what)
        }
        try cut("with a tab") { browser.closeSidePanel(sliding: false) }
        Motion.testReduceMotion = true
        try cut("Reduce Motion") { browser.closeSidePanel() }
        Motion.testReduceMotion = false
        browser.window = nil
        try cut("no window") { browser.closeSidePanel() }
        browser.window = window
    }

    // MARK: -

    private func page() async throws -> (Browser, NSWindow, WKWebView) {
        _ = NSApplication.shared
        let policy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let was = (prefs.defaultSidebar, prefs.sideWidth, prefs.sideHides, prefs.sidePosition, prefs.panelSite)
        restore = {
            (prefs.defaultSidebar, prefs.sideWidth, prefs.sideHides, prefs.sidePosition, prefs.panelSite) = was
            NSApp.setActivationPolicy(policy)
        }
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        prefs.defaultSidebar = true
        prefs.sideHides = false
        prefs.sideWidth = 240
        prefs.sidePosition = .left
        browser.folded = false
        browser.welcoming = false
        let tab = browser.benchOpen(URL(string: "about:blank#one")!)
        browser.activeID = tab.id
        let host = NSHostingView(rootView: ContentView(browser: browser))
        host.frame = CGRect(x: 0, y: 0, width: 1200, height: 660)
        // Far off every screen, as PageRideRestTests has it.
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -20_000, y: -20_000), size: host.frame.size),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        windows.append(window)
        browser.window = window
        tab.web.loadHTMLString("<body style='margin:0;background:#c00'>", baseURL: URL(string: "https://ride.invalid/"))
        try await Task.sleep(for: .milliseconds(800))
        return (browser, window, try XCTUnwrap(tab.built))
    }

    /// Where the page is with the panel up or closed, no slide to it.
    private func still(_ browser: Browser, _ window: NSWindow, _ web: WKWebView, up: Bool) async throws -> CGRect {
        if browser.sidePanelShown != up {
            browser.slidePanel(out: up, sliding: false) {
                browser.sidePanel = up ? .downloads : nil
                browser.sidePanelShown = up
            }
        }
        try await rested()
        window.contentView?.layoutSubtreeIfNeeded()
        return place(of: web)
    }

    /// The slide, the hold behind it, and WebKit's last drawing.
    /// A busy Mac ends it later.
    private func rested() async throws {
        try await Task.sleep(for: .milliseconds(900))
        for _ in 0..<100 where browsers.contains(where: { $0.foldHold.on }) { try await Task.sleep(for: .milliseconds(100)) }
    }

    private func place(of web: WKWebView) -> CGRect { web.convert(web.bounds, to: nil) }

    private func settled(_ browser: Browser, _ web: WKWebView, _ what: String) {
        XCTAssertFalse(browser.foldHold.on, what)
        XCTAssertNil(browser.foldHold.closing, what)
        guard let slot = web.superview as? StageView else { return XCTFail("\(what): not on a stage") }
        XCTAssertEqual(web.frame, slot.bounds, what)
        XCTAssertEqual(slot.pinnedShift, 0, what)
        XCTAssertFalse(slot.subviews.contains { $0 is FoldCover }, "\(what): nothing left over the page")
    }
}
