import AppKit
import SwiftUI
import WebKit
import XCTest
@testable import Search

/// Where ⌘S's slide leaves a page (PageRide): at rest it has the size and
/// the place it would have had without one, to the point, whatever became of
/// it on the way.
@MainActor
final class PageRideRestTests: XCTestCase {
    private var windows: [NSWindow] = []
    private var browsers: [Browser] = []
    private var restore: (() -> Void)?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.closeAll() }
        windows.removeAll()
        browsers.removeAll()
        restore?()
        try await Task.sleep(for: .milliseconds(100))
        try await super.tearDown()
    }

    // MARK: - the stage by itself

    /// Every column width, both sides, and the pixels of a 1×, 2× and 3×
    /// screen: the card's edges are kept to those on the way (CardClip).
    func testTheStageLeavesAPageItsOwnSize() throws {
        for scale in [1, 2, 3] as [CGFloat] {
            for width in [160, 213.5, 240, 301.25, 480] as [CGFloat] {
                for right in [false, true] {
                    for away in [true, false] {
                        try slide(pages: 1, scale: scale, column: width, right: right, away: away)
                    }
                }
            }
        }
    }

    func testAndTwoPagesSideBySide() throws {
        for width in [160, 213.5, 301.25] as [CGFloat] {
            for right in [false, true] {
                for away in [true, false] { try slide(pages: 2, scale: 2, column: width, right: right, away: away) }
            }
        }
    }

    /// Room for two only with the column away: one on the way back, never
    /// a page of no width or less.
    func testTwoPagesInAWindowTooNarrowWithTheColumn() throws {
        for away in [true, false] { try slide(pages: 2, scale: 2, column: 400, right: false, away: away, window: 560) }
    }

    private func slide(pages: Int, scale: CGFloat, column: CGFloat, right: Bool, away: Bool, window across: CGFloat = 1100) throws {
        let what = "\(pages) at \(scale)×, column \(column) \(right ? "right" : "left"), \(away ? "away" : "back")"
        let whole = CGSize(width: across, height: 600)
        let tabs = (0..<pages).map { _ in Tab(bench: true) }
        let split = pages == 2 ? TabSplit(left: tabs[0].id, right: tabs[1].id) : nil
        let stage = PaneStage(frame: CGRect(origin: .zero, size: whole))
        stage.show(tabs, split: split, focused: tabs[0].id)
        let window = show(stage)
        defer { window.contentView = nil; window.close(); windows.removeAll { $0 === window } }
        stage.layoutSubtreeIfNeeded()

        func pixel(_ x: CGFloat) -> CGFloat { (x * scale).rounded() / scale }
        func insets(_ left: CGFloat) -> NSEdgeInsets {
            let side = pixel(column * left), gap = pixel(8 * left)
            return NSEdgeInsets(top: gap, left: right ? gap : side, bottom: gap, right: right ? side : gap)
        }
        // As Browser.holdPage has it: the stage the larger of the two sizes.
        for step in 0...12 {
            let gone = CGFloat(step) / 12
            stage.clip(card: nil, corner: 10, at: .zero,
                       ride: .init(now: insets(away ? 1 - gone : gone), goal: insets(away ? 0 : 1)))
            stage.layoutSubtreeIfNeeded()
            for tab in tabs {
                guard let web = tab.built, let slot = web.superview, !slot.isHidden else { continue }
                XCTAssertGreaterThanOrEqual(slot.frame.width, PaneStage.narrowest - 150, what)
                XCTAssertTrue(stage.bounds.contains(slot.frame), "\(what): \(slot.frame)")
            }
        }
        // Over: the stage takes its own size and the pages are in it.
        let end = insets(1)
        let rest = away ? whole : CGSize(width: whole.width - end.left - end.right, height: whole.height - end.top - end.bottom)
        stage.frame.size = rest
        stage.clip(card: nil, corner: 10)
        stage.layoutSubtreeIfNeeded()

        // The same pages put there with no slide.
        let others = (0..<pages).map { _ in Tab(bench: true) }
        let still = PaneStage(frame: CGRect(origin: .zero, size: rest))
        still.show(others, split: pages == 2 ? TabSplit(left: others[0].id, right: others[1].id) : nil, focused: others[0].id)
        let plain = show(still)
        defer { plain.contentView = nil; plain.close(); windows.removeAll { $0 === plain } }
        still.layoutSubtreeIfNeeded()

        for (tab, other) in zip(tabs, others) {
            guard let slot = other.built?.superview, !slot.isHidden else {
                XCTAssertTrue(tab.built?.superview?.isHidden ?? true, "\(what): a page that has no room")
                continue
            }
            let web = try XCTUnwrap(tab.built, what)
            let there = try XCTUnwrap(web.superview, what)
            XCTAssertEqual(there.frame, slot.frame, what)
            XCTAssertEqual(web.frame, other.built?.frame, what)
            XCTAssertEqual(web.frame, there.bounds, what)
        }
    }

    // MARK: - the window

    func testAPageRestsWhereItWasAfterEveryColumnWidthAndSide() async throws {
        let (browser, window, web) = try await page()
        for side in [SidebarPosition.left, .right] {
            browser.prefs.sidePosition = side
            for width in [200, 247.5, 330] as [CGFloat] {
                browser.prefs.sideWidth = width
                let out = try await still(browser, window, web, folded: false)
                let gone = try await still(browser, window, web, folded: true)
                XCTAssertNotEqual(out.width, gone.width, "the column takes its room")
                browser.toggleFold()
                try await rested()
                XCTAssertEqual(place(of: web), out, "\(side) \(width), back")
                browser.toggleFold()
                try await rested()
                XCTAssertEqual(place(of: web), gone, "\(side) \(width), away")
                settled(web, "\(side) \(width)")
            }
        }
    }

    func testPressedFastManyTimes() async throws {
        let (browser, window, web) = try await page()
        let gone = try await still(browser, window, web, folded: true)
        let out = try await still(browser, window, web, folded: false)
        for presses in 2...5 {
            let start = browser.folded
            for _ in 0..<presses {
                browser.toggleFold()
                try await Task.sleep(for: .milliseconds(45))
            }
            try await rested()
            XCTAssertEqual(browser.folded, presses % 2 == 0 ? start : !start)
            XCTAssertEqual(place(of: web), browser.folded ? gone : out, "\(presses) presses")
            settled(web, "\(presses) presses")
        }
    }

    func testTheWindowResizedOnTheWay() async throws {
        let (browser, window, web) = try await page()
        for folded in [false, true] {
            _ = try await still(browser, window, web, folded: folded)
            browser.toggleFold()
            try await Task.sleep(for: .milliseconds(90))
            window.setContentSize(NSSize(width: folded ? 1000 : 1180, height: folded ? 640 : 700))
            try await rested()
            let slid = place(of: web)
            let plain = try await still(browser, window, web, folded: !folded)
            XCTAssertEqual(slid, plain)
        }
    }

    /// A page that answers nothing for seconds: laid out at its size, in its
    /// place, and not watched or covered any longer.
    func testAPageThatHangsIsLeftInItsPlace() async throws {
        let (browser, window, web) = try await page()
        let gone = try await still(browser, window, web, folded: true)
        _ = try await still(browser, window, web, folded: false)
        web.evaluateJavaScript("const t = Date.now(); while (Date.now() - t < 5000) {}", completionHandler: nil)
        try await Task.sleep(for: .milliseconds(50))
        browser.toggleFold()
        try await Task.sleep(for: .milliseconds(2200))
        XCTAssertEqual(place(of: web), gone)
        settled(web, "hung")
    }

    func testAnotherTabChosenOnTheWay() async throws {
        let (browser, window, web) = try await page()
        let gone = try await still(browser, window, web, folded: true)
        _ = try await still(browser, window, web, folded: false)
        let other = browser.benchOpen(URL(string: "about:blank#two")!)
        let first = try XCTUnwrap(browser.tabs.first { $0.built === web })
        browser.activeID = first.id
        try await Task.sleep(for: .milliseconds(400))
        browser.toggleFold()
        try await Task.sleep(for: .milliseconds(80))
        browser.activeID = other.id
        try await rested()
        let shown = try XCTUnwrap(other.built)
        XCTAssertEqual(place(of: shown), gone)
        settled(shown, "the tab chosen")
        browser.activeID = first.id
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(place(of: web), gone)
        settled(web, "the tab left and chosen again")
    }

    // MARK: -

    private func show(_ view: NSView) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -20_000, y: -20_000), size: view.frame.size),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFrontRegardless()
        windows.append(window)
        return window
    }

    private func page() async throws -> (Browser, NSWindow, WKWebView) {
        _ = NSApplication.shared
        let policy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let was = (prefs.defaultSidebar, prefs.splitView, prefs.sideWidth, prefs.sideHides, prefs.sidePosition)
        restore = {
            (prefs.defaultSidebar, prefs.splitView, prefs.sideWidth, prefs.sideHides, prefs.sidePosition) = was
            NSApp.setActivationPolicy(policy)
        }
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        prefs.defaultSidebar = true
        prefs.splitView = true
        prefs.sideHides = false
        prefs.sideWidth = 240
        prefs.sidePosition = .left
        browser.folded = false
        browser.welcoming = false
        let tab = browser.benchOpen(URL(string: "about:blank#one")!)
        browser.activeID = tab.id
        let host = NSHostingView(rootView: ContentView(browser: browser))
        host.frame = CGRect(x: 0, y: 0, width: 1100, height: 660)
        let window = show(host)
        browser.window = window
        tab.web.loadHTMLString("<body style='margin:0;background:#c00'><header style='position:fixed;left:0;right:0;height:56px;background:#246'></header>",
                               baseURL: URL(string: "https://ride.invalid/"))
        try await Task.sleep(for: .milliseconds(800))
        return (browser, window, try XCTUnwrap(tab.built))
    }

    /// Where the page is with the column out or away, no slide to it.
    private func still(_ browser: Browser, _ window: NSWindow, _ web: WKWebView, folded: Bool) async throws -> CGRect {
        var plain = Transaction()
        plain.disablesAnimations = true
        withTransaction(plain) { browser.folded = folded }
        try await rested()
        window.contentView?.layoutSubtreeIfNeeded()
        return place(of: web)
    }

    /// The slide, the hold behind it, and WebKit's last drawing.
    private func rested() async throws { try await Task.sleep(for: .milliseconds(900)) }

    private func place(of web: WKWebView) -> CGRect { web.convert(web.bounds, to: nil) }

    private func settled(_ web: WKWebView, _ what: String) {
        guard let slot = web.superview as? StageView else { return XCTFail("\(what): not on a stage") }
        XCTAssertEqual(web.frame, slot.bounds, what)
        XCTAssertEqual(slot.pinnedShift, 0, what)
        XCTAssertFalse(slot.subviews.contains { $0 is FoldCover }, "\(what): nothing left over the page")
    }
}
