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
        Motion.testReduceMotion = nil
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
        let pair = try stages(pages: 1)
        for scale in [1, 2, 3] as [CGFloat] {
            for width in [160, 213.5, 240, 301.25, 480] as [CGFloat] {
                for right in [false, true] {
                    for away in [true, false] {
                        try slide(pair, scale: scale, column: width, right: right, away: away)
                    }
                }
            }
        }
    }

    func testAndTwoPagesSideBySide() throws {
        let pair = try stages(pages: 2)
        for width in [160, 213.5, 301.25] as [CGFloat] {
            for right in [false, true] {
                for away in [true, false] { try slide(pair, scale: 2, column: width, right: right, away: away) }
            }
        }
    }

    func testAndTwoPagesOneAboveTheOther() throws {
        let pair = try stages(pages: 2, axis: .vertical)
        for width in [160, 213.5, 301.25] as [CGFloat] {
            for right in [false, true] {
                for away in [true, false] { try slide(pair, scale: 2, column: width, right: right, away: away) }
            }
        }
    }

    /// Room for two only with the column away: one on the way back, never
    /// a page of no width or less.
    func testTwoPagesInAWindowTooNarrowWithTheColumn() throws {
        let pair = try stages(pages: 2)
        for away in [true, false, true] {
            try slide(pair, scale: 2, column: 400, right: false, away: away, window: 560)
            for staged in [pair.slid, pair.still] {
                XCTAssertEqual(staged.webs.filter { $0.superview != nil }.count, away ? 2 : 1, away ? "away" : "back")
            }
        }
    }

    private struct Staged {
        let stage: PaneStage
        let webs: [WKWebView]
    }

    /// Two stages with as many pages: one ⌘S slides, and one it never does.
    private func stages(pages: Int, axis: TabSplit.Axis = .horizontal) throws -> (slid: Staged, still: Staged) {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        func one() throws -> Staged {
            let tabs = (0..<pages).map { _ in browser.benchOpen(URL(string: "about:blank")!) }
            let stage = PaneStage(frame: CGRect(x: 0, y: 0, width: 1100, height: 600))
            stage.show(tabs, split: pages == 2 ? TabSplit(tabs: tabs.map(\.id), axis: axis) : nil, focused: tabs[0].id)
            // In a window of its own size, the stage free to take others.
            let holder = NSView(frame: stage.frame)
            holder.addSubview(stage)
            _ = show(holder)
            stage.layoutSubtreeIfNeeded()
            let webs = tabs.compactMap(\.built)
            XCTAssertEqual(webs.count, pages)
            for web in webs { XCTAssertTrue(web.superview is StageView, "the page is on the stage") }
            return Staged(stage: stage, webs: webs)
        }
        return (try one(), try one())
    }

    private func slide(_ pair: (slid: Staged, still: Staged), scale: CGFloat, column: CGFloat, right: Bool, away: Bool,
                       window across: CGFloat = 1100) throws {
        let what = "\(pair.slid.webs.count) at \(scale)×, column \(column) \(right ? "right" : "left"), \(away ? "away" : "back")"
        let whole = CGSize(width: across, height: 600)
        let stage = pair.slid.stage

        func pixel(_ x: CGFloat) -> CGFloat { (x * scale).rounded() / scale }
        func insets(_ left: CGFloat) -> NSEdgeInsets {
            let side = pixel(column * left), gap = pixel(8 * left)
            return NSEdgeInsets(top: gap, left: right ? gap : side, bottom: gap, right: right ? side : gap)
        }
        // As Browser.holdPage has it: the stage the larger of the two sizes.
        stage.frame.size = whole
        for step in 0...12 {
            let gone = CGFloat(step) / 12
            stage.clip(card: nil, corner: 10, at: .zero,
                       ride: .init(now: insets(away ? 1 - gone : gone), goal: insets(away ? 0 : 1)))
            stage.layoutSubtreeIfNeeded()
            let slots = pair.slid.webs.compactMap(\.superview).filter { !$0.isHidden }
            XCTAssertFalse(slots.isEmpty, what)
            for slot in slots {
                XCTAssertGreaterThan(slot.bounds.width, 100, what)
                XCTAssertTrue(stage.bounds.contains(slot.frame), "\(what): \(slot.frame)")
            }
        }
        // Over: the stage takes its own size and the pages are in it.
        let end = insets(1)
        let rest = away ? whole : CGSize(width: whole.width - end.left - end.right, height: whole.height - end.top - end.bottom)
        for one in [pair.slid.stage, pair.still.stage] {
            one.frame.size = rest
            one.clip(card: nil, corner: 10)
            one.layoutSubtreeIfNeeded()
        }
        for (web, other) in zip(pair.slid.webs, pair.still.webs) {
            // No room for it beside the other: taken off its slot (PaneStage.feed).
            guard let plain = other.superview else {
                XCTAssertNil(web.superview, what)
                continue
            }
            let slot = try XCTUnwrap(web.superview, what)
            XCTAssertEqual(slot.isHidden, plain.isHidden, what)
            guard !plain.isHidden else { continue }
            XCTAssertEqual(slot.frame, plain.frame, what)
            XCTAssertEqual(web.frame.size, slot.bounds.size, what)
            XCTAssertEqual(web.frame.size, other.frame.size, what)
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
        // Sliding, and fading as under Reduce Motion.
        for fades in [false, true] {
            Motion.testReduceMotion = fades
            for presses in 2...5 {
                let start = browser.folded
                for _ in 0..<presses {
                    browser.toggleFold()
                    try await Task.sleep(for: .milliseconds(45))
                }
                try await rested()
                let what = "\(presses) presses, fades \(fades)"
                XCTAssertEqual(browser.folded, presses % 2 == 0 ? start : !start, what)
                XCTAssertFalse(browser.fadeHeld || browser.fadeWaits, what)
                XCTAssertEqual(place(of: web), browser.folded ? gone : out, what)
                settled(web, what)
            }
        }
    }

    /// Under Reduce Motion the column fades over a page that has its room at
    /// once: laid out one time, and what WebKit has yet to draw of it is
    /// where the column still stands, whole, not a flat band in the open
    /// (idea 1254).
    func testTheColumnStandsUntilThePageUnderItIsDrawn() async throws {
        let (browser, window, web) = try await page()
        Motion.testReduceMotion = true
        for side in [SidebarPosition.left, .right] {
            browser.prefs.sidePosition = side
            let gone = try await still(browser, window, web, folded: true)
            let out = try await still(browser, window, web, folded: false)
            browser.toggleFold()
            XCTAssertTrue(browser.folded, "\(side): the page has the room")
            XCTAssertTrue(browser.fadeWaits && browser.fadeHeld, "\(side): the column stands there")
            XCTAssertFalse(browser.foldingAway, "\(side)")
            XCTAssertFalse(browser.columnFloats, "\(side): as it stood, not as the card it is once away")
            var widths: [CGFloat] = [], beside = 0.0
            for _ in 0..<400 where browser.fadeHeld {
                if widths.last != web.frame.width { widths.append(web.frame.width) }
                beside = max(beside, Bench.band(web, in: browser).beside)
                try await Task.sleep(for: .milliseconds(5))
            }
            XCTAssertFalse(browser.fadeHeld || browser.fadeWaits, "\(side): over")
            XCTAssertEqual(widths, [out.width, gone.width], "\(side): laid out once")
            // The card's own gap, which the page takes as well.
            XCTAssertLessThanOrEqual(beside, 20, "\(side): a flat band beside the column")
            XCTAssertEqual(browser.columnFloats, browser.asCards, "\(side)")
            try await rested()
            XCTAssertEqual(place(of: web), gone, "\(side)")
            settled(web, "\(side), away")

            browser.toggleFold()
            try await rested()
            XCTAssertFalse(browser.folded || browser.fadeHeld || browser.fadeWaits, "\(side)")
            XCTAssertEqual(place(of: web), out, "\(side)")
            settled(web, "\(side), back")
        }
    }

    /// With "Page makes room for the sidebar" on, the folded column out for
    /// a look has the page make the very room ⌘S would, never coming over
    /// it; ⌘S then keeps it, and nothing moves.
    func testALookTakesTheRoomCommandSWouldAndKeepingItMovesNothing() async throws {
        let (browser, window, web) = try await page()
        let prefs = browser.prefs
        prefs.sideMakesRoom = true
        let (cards, place0, line) = (prefs.cards, prefs.addressPlace, prefs.addressLine)
        defer { (prefs.cards, prefs.addressPlace, prefs.addressLine) = (cards, place0, line) }
        prefs.addressLine = true
        for side in [SidebarPosition.left, .right] {
            for card in [true, false] {
                for address in [AddressPlace.side, .page] {
                    (prefs.sidePosition, prefs.cards, prefs.addressPlace) = (side, card, address)
                    let what = "\(side), card \(card), address \(address)"
                    let out = try await still(browser, window, web, folded: false)
                    let gone = try await still(browser, window, web, folded: true)
                    XCTAssertNotEqual(out.width, gone.width, what)

                    browser.peek(true)
                    try await rested()
                    XCTAssertTrue(browser.folded && browser.peeking, what)
                    XCTAssertEqual(place(of: web), out, "\(what): out for a look")
                    settled(web, what)
                    browser.peek(false)
                    try await rested()
                    XCTAssertEqual(place(of: web), gone, "\(what): away again")

                    browser.peek(true)
                    try await rested()
                    browser.toggleFold()
                    for _ in 0..<8 {
                        XCTAssertEqual(place(of: web), out, "\(what): kept, and nothing moved")
                        try await Task.sleep(for: .milliseconds(30))
                    }
                    XCTAssertFalse(browser.folded || browser.peeking, what)
                    settled(web, "\(what), kept")
                }
            }
        }
    }

    /// The pointer gone before the column was out, back before it was away,
    /// and ⌘S on the way.
    func testALookTurnedBackOnTheWay() async throws {
        let (browser, window, web) = try await page()
        browser.prefs.sideMakesRoom = true
        let out = try await still(browser, window, web, folded: false)
        let gone = try await still(browser, window, web, folded: true)
        func turn(_ looks: [Bool]) async throws {
            for look in looks {
                browser.peek(look)
                try await Task.sleep(for: .milliseconds(70))
            }
        }
        try await turn([true, false])
        try await rested()
        XCTAssertEqual(place(of: web), gone, "left before it was out")
        settled(web, "left")
        try await turn([true, false, true])
        try await rested()
        XCTAssertEqual(place(of: web), out, "back before it was away")
        settled(web, "back")
        try await turn([false, true])
        browser.toggleFold()
        try await rested()
        XCTAssertFalse(browser.folded)
        XCTAssertEqual(place(of: web), out, "⌘S on its way out keeps it")
        settled(web, "kept on the way")
    }

    /// Nothing slides: the page has its room at once, and the column fades,
    /// as with ⌘S.
    func testALookUnderReduceMotion() async throws {
        let (browser, window, web) = try await page()
        browser.prefs.sideMakesRoom = true
        Motion.testReduceMotion = true
        let out = try await still(browser, window, web, folded: false)
        let gone = try await still(browser, window, web, folded: true)
        browser.peek(true)
        try await rested()
        XCTAssertEqual(place(of: web), out)
        browser.peek(false)
        try await rested()
        XCTAssertFalse(browser.peeking || browser.fadeHeld || browser.fadeWaits)
        XCTAssertEqual(place(of: web), gone)
        // Asked back while it waits for the page to be drawn without it.
        browser.peek(true)
        try await rested()
        browser.peek(false)
        XCTAssertTrue(browser.fadeWaits)
        browser.peek(true)
        try await rested()
        XCTAssertTrue(browser.peeking)
        XCTAssertEqual(place(of: web), out)
        // And kept by ⌘S while it does.
        browser.peek(false)
        XCTAssertTrue(browser.fadeWaits)
        browser.toggleFold()
        try await rested()
        XCTAssertFalse(browser.folded || browser.peeking || browser.fadeHeld || browser.fadeWaits)
        XCTAssertEqual(place(of: web), out)
    }

    /// Out for a look and back, the page is laid out at its new size once,
    /// as the column starts, and only carried after that (PageRide.whole):
    /// given every size on the way, a heavy page fell behind the column.
    func testALookLaysThePageOutOnce() async throws {
        let (browser, window, web) = try await page()
        browser.prefs.sideMakesRoom = true
        let out = try await still(browser, window, web, folded: false)
        let gone = try await still(browser, window, web, folded: true)
        for look in [true, false, true, false] {
            browser.peek(look)
            var widths: [CGFloat] = []
            for _ in 0..<50 {
                if widths.last != web.frame.width { widths.append(web.frame.width) }
                try await Task.sleep(for: .milliseconds(8))
            }
            try await rested()
            let goal = look ? out.width : gone.width
            XCTAssertEqual(widths.filter { $0 != goal }.count, widths.count > 1 ? 1 : 0, "look \(look): \(widths)")
            XCTAssertEqual(widths.last, goal, "look \(look): \(widths)")
            settled(web, "look \(look)")
        }
    }

    /// What is on the page goes with the column: at every frame of a look,
    /// turned back on the way too, the page's drawing and its old one over it
    /// are as wide as the card, whatever size WebKit has drawn. Each frame
    /// given here, so a Mac that animates nothing tells as well.
    func testALookTakesThePageAlong() async throws {
        let (stage, slot, web) = try await staged("<body style='margin:0;background:#c00'>")
        for right in [false, true] {
            var ghosts = 0, stretches = 0
            // Out, away, and out half way and away again.
            for (from, to) in [(0, 12), (12, 0), (0, 6), (6, 0)] {
                for step in stride(from: from, through: to, by: from < to ? 1 : -1) {
                    ride(stage, gone: CGFloat(step) / 12, out: from < to, right: right)
                    let what = "right \(right), \(from) to \(to), at \(step)"
                    let clip = PinnedDrawing.drawing(try XCTUnwrap(PinnedDrawing.frameClip(web))), root = try XCTUnwrap(web.layer)
                    let drawn = root.convert(clip.bounds, from: clip).width
                    XCTAssertEqual(drawn * slot.stretched, slot.bounds.width, accuracy: 1, what)
                    if slot.stretched != 1 { stretches += 1 }
                    if let ghost = slot.ghost {
                        ghosts += 1
                        XCTAssertEqual(ghost.frame.width * slot.stretched, slot.bounds.width, accuracy: 1, what)
                    }
                    try await Task.sleep(for: .milliseconds(16))
                }
            }
            XCTAssertGreaterThan(stretches, 6, "right \(right): it went by way of the sizes between")
            XCTAssertGreaterThan(ghosts, 0, "right \(right): its old drawing over the new")
            stage.clip(card: nil, corner: 10)
            try await rested()
            settled(web, "right \(right)")
        }
    }

    /// A page wider than its window is laid out the same at both sizes: it
    /// goes along as it is, never stretched.
    func testALookAtAWidePageStretchesNothing() async throws {
        let (stage, slot, web) = try await staged("<body style='margin:0;width:1900px;height:900px;background:#dde'>wide", drawn: 1900)
        let clip = try XCTUnwrap(PinnedDrawing.frameClip(web))
        XCTAssertEqual(PinnedDrawing.contentWidth(clip), 1900)
        for (from, to) in [(0, 12), (12, 0)] {
            for step in stride(from: from, through: to, by: from < to ? 1 : -1) {
                ride(stage, gone: CGFloat(step) / 12, out: from < to, right: false)
                XCTAssertEqual(slot.stretched, 1, "\(from) to \(to), at \(step)")
                try await Task.sleep(for: .milliseconds(16))
            }
        }
        stage.clip(card: nil, corner: 10)
        try await rested()
        settled(web, "wide")
    }

    /// A page drawn on a stage by itself, and its slot there. Waits for WebKit
    /// to have drawn it, `drawn` points wide if given: a busy Mac takes seconds.
    private func staged(_ html: String, drawn: CGFloat? = nil) async throws -> (PaneStage, StageView, WKWebView) {
        let one = try stages(pages: 1).slid
        let web = try XCTUnwrap(one.webs.first)
        web.loadHTMLString(html, baseURL: URL(string: "https://ride.invalid/"))
        try await Task.sleep(for: .milliseconds(900))
        for _ in 0..<200 {
            if !web.isLoading, let clip = PinnedDrawing.frameClip(web),
               drawn == nil || PinnedDrawing.contentWidth(clip) == drawn { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        return (one.stage, try XCTUnwrap(web.superview as? StageView), web)
    }

    /// One frame of a look, the column (248 points) `gone` of its way out.
    private func ride(_ stage: PaneStage, gone: CGFloat, out: Bool, right: Bool) {
        func insets(_ x: CGFloat) -> NSEdgeInsets {
            NSEdgeInsets(top: 0, left: right ? 0 : (248 * x).rounded(), bottom: 0, right: right ? (248 * x).rounded() : 0)
        }
        stage.clip(card: nil, corner: 10, at: .zero, ride: .init(now: insets(gone), goal: insets(out ? 1 : 0), whole: true))
        stage.layoutSubtreeIfNeeded()
    }

    /// ⌘S's own slide is laid out as it goes: nothing stretched, no old
    /// drawing over it.
    func testCommandSStretchesNothing() async throws {
        let (browser, window, web) = try await page()
        browser.prefs.sideMakesRoom = true
        _ = try await still(browser, window, web, folded: false)
        let slot = try XCTUnwrap(web.superview as? StageView)
        for _ in 0..<2 {
            browser.toggleFold()
            for _ in 0..<40 {
                XCTAssertEqual(slot.stretched, 1)
                XCTAssertNil(slot.ghost)
                try await Task.sleep(for: .milliseconds(8))
            }
        }
    }

    /// Off, as it comes: the folded column comes out over the page, which
    /// keeps its size and its place.
    func testALookOverThePageLeavesItBe() async throws {
        let (browser, window, web) = try await page()
        XCTAssertFalse(browser.prefs.sideMakesRoom, "off unless asked for")
        let gone = try await still(browser, window, web, folded: true)
        for look in [true, false] {
            browser.peek(look)
            for _ in 0..<30 {
                XCTAssertEqual(place(of: web), gone, "look \(look)")
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertEqual(browser.peeking, look)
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
        let shown = try XCTUnwrap(other.built)
        await eventually("the tab chosen to be on the stage") { shown.superview is StageView }
        try await rested()
        XCTAssertEqual(place(of: shown), gone)
        settled(shown, "the tab chosen")
        browser.activeID = first.id
        await eventually("the tab left to be back on the stage") { web.superview is StageView }
        try await rested()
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
        let makesRoom = prefs.sideMakesRoom
        restore = {
            (prefs.defaultSidebar, prefs.splitView, prefs.sideWidth, prefs.sideHides, prefs.sidePosition) = was
            prefs.sideMakesRoom = makesRoom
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
        let web = try XCTUnwrap(tab.built)
        await eventually("the page to load") {
            (try? await web.evaluateJavaScript("document.readyState == 'complete' && !!document.querySelector('header')")) as? Bool == true
        }
        try await rested()
        return (browser, window, web)
    }

    /// Where the page is with the column out or away, no slide to it.
    private func still(_ browser: Browser, _ window: NSWindow, _ web: WKWebView, folded: Bool) async throws -> CGRect {
        var plain = Transaction()
        plain.disablesAnimations = true
        withTransaction(plain) { browser.folded = folded }
        // A column that has just changed side is built anew: on GitHub's
        // Macs the page was looked at before the window had come to it.
        // Every column here is 200 points or more, and a card's margins 16.
        await eventually(folded ? "the page to have the whole window" : "the column to take its room") {
            let taken = (window.contentView?.bounds.width ?? 0) - place(of: web).width
            return folded ? taken < 100 : taken > 100
        }
        try await rested()
        window.contentView?.layoutSubtreeIfNeeded()
        return place(of: web)
    }

    /// The slide, the hold behind it, and WebKit's last drawing: until the
    /// app has let go of the pages, each lies in its slot with nothing over
    /// it, and nothing has moved for a tenth of a second. What never gets
    /// there is for the lines after this to say.
    private func rested() async throws {
        // Five looks alike as well: see atRest.
        let start = Date()
        var last: [CGRect] = [], since = start, alike = 0, looks = 0
        try await Task.sleep(for: .milliseconds(100))
        while Date().timeIntervalSince(start) < 5 || looks < 20 {
            looks += 1
            let webs = windows.compactMap(\.contentView).flatMap(pages)
            let places = webs.flatMap { [$0.frame, place(of: $0)] }
            let held = browsers.contains { $0.foldHold.on || $0.foldingAway || $0.fadeHeld }
            if held || places != last || !webs.allSatisfy(liesStill) {
                (last, since, alike) = (places, Date(), 0)
            } else {
                alike += 1
            }
            if alike >= 5, Date().timeIntervalSince(since) >= 0.1 {
                // WebKit's drawing at the size, and the last of the app's
                // clocks (Motion.glideRested), move no page: waited for as
                // long as this always did, and no longer where WebKit
                // draws nothing off a screen.
                let drawn = webs.allSatisfy { isDrawn($0) && !FoldCover.sliding.contains($0) }
                if drawn || Date().timeIntervalSince(start) >= 0.9 { return }
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    /// The pages in sight on the stages under `view`.
    private func pages(under view: NSView) -> [WKWebView] {
        guard !view.isHidden else { return [] }
        if let web = view as? WKWebView { return web.superview is StageView ? [web] : [] }
        return view.subviews.flatMap(pages)
    }

    private func liesStill(_ web: WKWebView) -> Bool {
        guard let slot = web.superview as? StageView else { return false }
        return web.frame == slot.bounds && slot.pinnedShift == 0 && slot.stretched == 1 && slot.ghost == nil
            && !slot.subviews.contains { $0 is FoldCover }
    }

    private func isDrawn(_ web: WKWebView) -> Bool {
        guard let clip = PinnedDrawing.frameClip(web) else { return false }
        let drawn = PinnedDrawing.drawing(clip).bounds.size
        return abs(drawn.width - web.bounds.width) < 1 && abs(drawn.height - web.bounds.height) < 1
    }

    private func place(of web: WKWebView) -> CGRect { web.convert(web.bounds, to: nil) }

    private func settled(_ web: WKWebView, _ what: String) {
        guard let slot = web.superview as? StageView else { return XCTFail("\(what): not on a stage") }
        XCTAssertEqual(web.frame, slot.bounds, what)
        XCTAssertEqual(slot.pinnedShift, 0, what)
        XCTAssertEqual(slot.stretched, 1, what)
        XCTAssertFalse(slot.subviews.contains { $0 is FoldCover }, "\(what): nothing left over the page")
    }
}
