import AppKit
import SwiftUI
import WebKit
import XCTest
@testable import Search

/// Two fingers together on a page, and it goes to its card among all the
/// tabs: which pinch is taken, how far the page comes with it, and where it
/// is left. What a page says to a pinch is asked for real in
/// Tests/pinch_to_tabs.py.
@MainActor
final class PinchToTabsTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private var taps: [Touch] = []

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        Touch.listener = { [weak self] in self?.taps.append($0) }
        Motion.testReduceMotion = false
    }

    override func tearDown() async throws {
        Touch.listener = nil
        Motion.testReduceMotion = nil
        try await super.tearDown()
    }

    // MARK: - the numbers

    func testOnlyFingersComingTogetherAreMeantForTheGrid() {
        var pinch = TabsPinch(from: .page)
        pinch.move(by: -0.01)
        XCTAssertFalse(pinch.sets, "hardly moved")
        XCTAssertFalse(pinch.turnsBack)
        pinch.move(by: -0.02)
        XCTAssertTrue(pinch.sets)
        var spread = TabsPinch(from: .page)
        spread.move(by: 0.02)
        XCTAssertFalse(spread.sets)
        XCTAssertTrue(spread.turnsBack, "WebKit's, to zoom")
    }

    func testThePageGoesStraightWithTheFingersFromWhereItWasTaken() {
        var pinch = TabsPinch(from: .page)
        pinch.move(by: -0.1)
        pinch.take()
        XCTAssertEqual(pinch.progress, 0, "no jump as it is taken")
        pinch.move(by: -0.3)
        XCTAssertEqual(pinch.progress, 0.5, accuracy: 0.0001)
        pinch.move(by: 0.15)
        XCTAssertEqual(pinch.progress, 0.25, accuracy: 0.0001, "and back as straight")
        pinch.move(by: -0.45)
        XCTAssertEqual(pinch.progress, 1, accuracy: 0.0001, "in its card where the fingers land")
        pinch.move(by: -0.3)
        XCTAssertEqual(pinch.progress, 1, "and no further")
        pinch.move(by: 2)
        XCTAssertEqual(pinch.progress, 0)
    }

    func testLettingGoCountsFromAThirdOfTheWayAndIsTakenBack() {
        var pinch = TabsPinch(from: .page)
        pinch.move(by: -0.05)
        XCTAssertFalse(pinch.armed)
        pinch.take()
        pinch.move(by: -0.24)
        XCTAssertFalse(pinch.armed)
        XCTAssertEqual(pinch.goal, .page)
        pinch.move(by: -0.02)
        XCTAssertTrue(pinch.armed)
        XCTAssertEqual(pinch.goal, .grid)
        pinch.move(by: 0.05)
        XCTAssertEqual(pinch.goal, .page, "drawn back")
    }

    /// A page busy for a while answers late, the fingers long on their way:
    /// it sets off from its place all the same, with way left to go.
    func testALateAnswerNeverJumps() {
        var pinch = TabsPinch(from: .page)
        pinch.move(by: -0.6)
        XCTAssertFalse(pinch.armed, "not ours yet, so nothing comes of letting go")
        pinch.take()
        XCTAssertEqual(pinch.progress, 0)
        XCTAssertTrue(pinch.armed)
        pinch.move(by: -0.15)
        XCTAssertEqual(pinch.progress, 0.5, accuracy: 0.0001)
    }

    func testSpreadOnTheGridIsTheSameWayBack() {
        var pinch = TabsPinch(from: .grid)
        XCTAssertEqual(pinch.progress, 1)
        pinch.move(by: 0.05)
        XCTAssertTrue(pinch.sets)
        pinch.take()
        pinch.move(by: 0.325)
        XCTAssertEqual(pinch.progress, 0.5, accuracy: 0.0001)
        XCTAssertEqual(pinch.goal, .page)
        pinch.move(by: -0.2)
        XCTAssertEqual(pinch.goal, .grid)
        var together = TabsPinch(from: .grid)
        together.move(by: -0.2)
        XCTAssertFalse(together.sets, "together on the grid is nothing")
    }

    /// A page caught on its way stays where it is seen, goes on to where it
    /// was going if nothing more is said, and turns round for a little.
    func testCaughtInTheMiddleItGoesOnFromThere() {
        var pinch = TabsPinch(catching: 0.6, to: .grid)
        XCTAssertEqual(pinch.owner, .ours, "nobody to ask: the page is on its way")
        XCTAssertEqual(pinch.progress, 0.6)
        XCTAssertEqual(pinch.goal, .grid)
        pinch.move(by: 0.07)
        XCTAssertEqual(pinch.progress, 0.5, accuracy: 0.0001)
        XCTAssertEqual(pinch.goal, .page)
        var home = TabsPinch(catching: 0.3, to: .page)
        XCTAssertEqual(home.goal, .page)
        home.move(by: -0.14)
        XCTAssertEqual(home.progress, 0.5, accuracy: 0.0001)
        XCTAssertEqual(home.goal, .grid)
    }

    /// The rest of the way: from where the fingers let go, at their speed,
    /// and there once it reaches the end.
    func testTheRestOfTheWayNeverPassesItsEnd() throws {
        XCTAssertEqual(try XCTUnwrap(Motion.left(of: -0.6, after: 0)), -0.6, accuracy: 0.0001)
        for speed: CGFloat in [0, 1, 6] {
            var last: CGFloat = -0.6
            var time = 0.0
            while let left = Motion.left(of: -0.6, speed: speed, after: time) {
                XCTAssertGreaterThanOrEqual(left, last, "ever nearer")
                XCTAssertLessThan(left, 0)
                last = left
                time += 1.0 / 120
                if time > 1 { break }
            }
            XCTAssertLessThan(time, 0.4)
            XCTAssertGreaterThan(last, -0.05, "no leap at the end")
        }
        let slow = try XCTUnwrap(Motion.left(of: 0.6, after: 0.05)), fast = try XCTUnwrap(Motion.left(of: 0.6, speed: -3, after: 0.05))
        XCTAssertLessThan(fast, slow)
        Motion.testReduceMotion = true
        XCTAssertNil(Motion.left(of: 0.6, after: 0), "there at once")
    }

    // MARK: - the way

    func testThePageCoversItsCardAllTheWay() {
        let place = CGRect(x: 240, y: 8, width: 992, height: 784)
        let picture = PinchPath.picture(on: CGRect(x: 532, y: 337, width: 176, height: 138), in: CGRect(x: 332, y: 321, width: 576, height: 170))
        XCTAssertEqual(picture, CGRect(x: 540, y: 345, width: 160, height: 99))
        XCTAssertEqual(PinchPath.between(place, picture, 0), place)
        XCTAssertEqual(PinchPath.between(place, picture, 1), picture)
        for step in 0...20 {
            XCTAssertTrue(PinchPath.between(place, picture, CGFloat(step) / 20).insetBy(dx: -0.01, dy: -0.01).contains(picture),
                          "the card's own picture is never seen under it")
        }
        XCTAssertEqual(PinchPath.empty(0), 1)
        XCTAssertGreaterThan(PinchPath.empty(0.6), 0.9, "seen twice, it showed through the cards")
        XCTAssertEqual(PinchPath.empty(1), 0, "the page is back under the grid, as Show All Tabs has it")
        XCTAssertEqual(PinchPath.lifted(0), 0)
        XCTAssertEqual(PinchPath.lifted(0.5), 1)
        XCTAssertEqual(PinchPath.lifted(1), 0)
        XCTAssertEqual(PinchPath.ring(0.5), 0)
        XCTAssertEqual(PinchPath.ring(1), 1, "as its card has it")
    }

    func testACardScrolledAwayIsMetAtThePanelsEdge() {
        let panel = CGRect(x: 100, y: 24, width: 900, height: 552)
        let above = PinchPath.picture(on: CGRect(x: 116, y: -300, width: 176, height: 138), in: panel)
        XCTAssertEqual(above.minY, panel.minY)
        XCTAssertEqual(above.size, CGSize(width: 160, height: 99))
        let below = PinchPath.picture(on: CGRect(x: 116, y: 900, width: 176, height: 138), in: panel)
        XCTAssertEqual(below.maxY, panel.maxY)
    }

    func testAPairIsOneCardWithItsTwoPages() {
        let picture = CGRect(x: 10, y: 20, width: 160, height: 99)
        let left = PinchPath.half(of: picture, first: true), right = PinchPath.half(of: picture, first: false)
        XCTAssertEqual(left, CGRect(x: 10, y: 20, width: 79, height: 99))
        XCTAssertEqual(right, CGRect(x: 91, y: 20, width: 79, height: 99))
        let area = CGRect(x: 100, y: 0, width: 1000, height: 600)
        XCTAssertEqual(PinchPath.panes([0.25, 0.75], .horizontal, in: area),
                       [CGRect(x: 100, y: 0, width: 250, height: 600), CGRect(x: 350, y: 0, width: 750, height: 600)])
        XCTAssertEqual(PinchPath.panes([0.5, 0.5], .vertical, in: area),
                       [CGRect(x: 100, y: 0, width: 1000, height: 300), CGRect(x: 100, y: 300, width: 1000, height: 300)])
    }

    // MARK: - in a window

    /// A window off every screen, a few tabs in it, the first one in front.
    private func window(_ then: (Browser, NSWindow) async throws -> Void) async throws {
        let browser = Browser(record: WindowRecord())
        browser.welcoming = false
        for number in 1...6 {
            if number > 1 { browser.newTab() }
            try XCTUnwrap(browser.tabs.last).restore(url: try XCTUnwrap(URL(string: "about:blank#\(number)")), title: "Tab \(number)")
        }
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 1000, height: 700),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ContentView(browser: browser))
        window.orderFrontRegardless()
        Browsers.register(browser)
        defer {
            ContentView.forget(browser)
            window.contentView = nil
            window.close()
            browser.closeAll()
            Browsers.discard(browser)
        }
        try await wait("the window is the browser's") { browser.window === window }
        try await then(browser, window)
    }

    private func wait(_ what: String, _ until: () -> Bool) async throws {
        for _ in 0..<200 where !until() { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(until(), what)
    }

    /// Handed back by the page or not, step by step: only both its beginning
    /// and the fingers coming together make it ours.
    func testAPageIsAskedAndHasItsWord() async throws {
        try await window { browser, window in
            browser.select(browser.tabs[0])
            try await wait("the page is in its window") { browser.active?.built?.window === window }
            let page = try XCTUnwrap(browser.active?.built), pinch = browser.pinch
            let middle = page.convert(NSPoint(x: page.bounds.midX, y: page.bounds.midY), to: nil)
            func step(_ part: NSEvent.Phase, _ by: CGFloat = 0) -> PinchStep { .make(part, by: by, at: middle, in: window) }

            // Kept: gesturestart prevented, so the beginning never comes back.
            XCTAssertFalse(PinchToTabs.keeps(step(.began), on: page), "the page has it first")
            for _ in 0..<4 {
                XCTAssertFalse(PinchToTabs.keeps(step(.changed, -0.1), on: page))
                XCTAssertTrue(PinchToTabs.takes(step(.changed, -0.1), from: page))
            }
            XCTAssertEqual(pinch.pinch?.owner, .asking)
            XCTAssertFalse(browser.tabSwitcher.overview)
            XCTAssertFalse(PinchToTabs.keeps(step(.ended), on: page))

            // Kept: only gesturechange prevented, so nothing but it does.
            XCTAssertFalse(PinchToTabs.keeps(step(.began), on: page))
            XCTAssertTrue(PinchToTabs.takes(step(.began), from: page), "kept from WebKit until it is known whose it is")
            for _ in 0..<4 { XCTAssertFalse(PinchToTabs.keeps(step(.changed, -0.1), on: page)) }
            XCTAssertFalse(browser.tabSwitcher.overview)
            XCTAssertFalse(PinchToTabs.keeps(step(.ended), on: page))
            XCTAssertTrue(PinchToTabs.takes(step(.changed, -0.1), from: page))
            XCTAssertFalse(browser.tabSwitcher.overview, "answered once the fingers were gone")

            // Spread: WebKit's, and all it hands back goes on to it.
            XCTAssertFalse(PinchToTabs.keeps(step(.began), on: page))
            XCTAssertFalse(PinchToTabs.keeps(step(.changed, 0.05), on: page))
            XCTAssertEqual(pinch.pinch?.owner, .webkit)
            XCTAssertFalse(PinchToTabs.keeps(step(.changed, -0.4), on: page), "whatever the fingers do after")
            XCTAssertEqual(pinch.pinch?.owner, .webkit)
            XCTAssertFalse(PinchToTabs.keeps(step(.cancelled), on: page))

            // Left alone.
            XCTAssertFalse(PinchToTabs.keeps(step(.began), on: page))
            XCTAssertTrue(PinchToTabs.takes(step(.began), from: page))
            XCTAssertFalse(PinchToTabs.keeps(step(.changed, -0.05), on: page))
            XCTAssertTrue(PinchToTabs.takes(step(.changed, -0.05), from: page))
            XCTAssertEqual(pinch.pinch?.owner, .ours)
            XCTAssertTrue(browser.tabSwitcher.overview, "the grid is there to go to")
            XCTAssertEqual(pinch.progress, 0, "and not seen yet")
            XCTAssertEqual(pinch.flight?.pages.map(\.id), [browser.tabs[0].id])
            try await wait("the card has a place") { browser.tabSwitcher.cardFrames[browser.tabs[0].id] != nil }
            XCTAssertTrue(pinch.hears(step(.changed, -0.01)))
            XCTAssertTrue(pinch.hears(step(.changed, -0.2)))
            XCTAssertGreaterThan(pinch.progress, 0.2)
            // Escape: the grid goes, and the fingers still down carry nothing.
            browser.tabSwitcher.cancel()
            XCTAssertNil(pinch.flight)
            XCTAssertEqual(pinch.progress, 1)
            XCTAssertTrue(pinch.hears(step(.changed, -0.2)))
            XCTAssertFalse(browser.tabSwitcher.overview)
            XCTAssertTrue(pinch.hears(step(.ended)))
            XCTAssertFalse(browser.tabSwitcher.overview)

            // Zoomed in, it is WebKit's whichever way the fingers go.
            page.magnification = 1.5
            XCTAssertFalse(PinchToTabs.keeps(step(.began), on: page))
            XCTAssertFalse(PinchToTabs.takes(step(.began), from: page))
        }
    }

    /// A new tab has no page to ask: in and back, and in for good.
    func testANewTabGoesToTheGridToo() async throws {
        try await window { browser, _ in
            browser.newTab()
            let blank = try XCTUnwrap(browser.active)
            XCTAssertTrue(blank.isBlank)
            let pinch = browser.pinch, middle = CGPoint(x: 700, y: 350)
            @MainActor func pinched(_ steps: [CGFloat], _ end: NSEvent.Phase) async throws {
                XCTAssertTrue(pinch.hears(.began, by: 0, at: middle))
                XCTAssertTrue(pinch.hears(.changed, by: steps[0], at: middle))
                try await self.wait("the card has a place") { browser.tabSwitcher.cardFrames[blank.id] != nil }
                for step in steps.dropFirst() { XCTAssertTrue(pinch.hears(.changed, by: step, at: middle)) }
                XCTAssertTrue(pinch.hears(end, by: 0, at: middle))
            }
            taps = []
            try await pinched([-0.05, -0.01, -0.1], .ended)
            try await wait("let go too soon: the page again") { !browser.tabSwitcher.overview }
            XCTAssertNil(pinch.flight)
            XCTAssertEqual(taps, [])

            // Taken hold of again on its way back, it stays under the fingers.
            try await pinched([-0.05, -0.01, -0.2], .ended)
            XCTAssertTrue(pinch.hears(.began, by: 0, at: middle))
            let caught = pinch.progress
            XCTAssertGreaterThan(caught, 0)
            for _ in 0..<10 {
                try await Task.sleep(for: .milliseconds(20))
                XCTAssertEqual(pinch.progress, caught)
            }
            XCTAssertTrue(pinch.hears(.changed, by: 0.01, at: middle))
            XCTAssertLessThan(pinch.progress, caught)
            XCTAssertTrue(pinch.hears(.ended, by: 0, at: middle))
            try await wait("the page again") { !browser.tabSwitcher.overview }

            try await pinched([-0.05, -0.01, -0.3, -0.1], .cancelled)
            try await wait("cancelled: the page again, however far") { !browser.tabSwitcher.overview }

            taps = []
            try await pinched([-0.05, -0.01, -0.3], .ended)
            try await wait("the grid, with nothing on its way") { pinch.flight == nil }
            XCTAssertEqual(taps, [.latch])
            let switcher = browser.tabSwitcher
            XCTAssertTrue(switcher.overview)
            XCTAssertEqual(pinch.progress, 1)
            XCTAssertEqual(switcher.selectedID, blank.id)
            XCTAssertNil(switcher.carriedID)
            // As Show All Tabs leaves it.
            let cards = switcher.candidates, frames = switcher.cardFrames
            switcher.cancel()
            browser.showAllTabs()
            try await wait("laid out") { switcher.cardFrames.count == frames.count }
            XCTAssertEqual(switcher.candidates, cards)
            XCTAssertEqual(switcher.cardFrames, frames)
            // The room for the picture is what PinchPath takes it to be.
            let card = try XCTUnwrap(frames[blank.id])
            XCTAssertEqual(card.height, (card.width - 2 * PinchPath.margin) * 0.62 + PinchPath.title, accuracy: 0.5)

            // Spread on the grid: the card under the pointer, its page.
            let other = browser.tabs[2]
            let over = try XCTUnwrap(switcher.cardFrames[other.id])
            let on = CGPoint(x: over.midX, y: over.midY)
            XCTAssertTrue(pinch.hears(.began, by: 0, at: on))
            for _ in 0..<8 { XCTAssertTrue(pinch.hears(.changed, by: 0.05, at: on)) }
            XCTAssertEqual(pinch.flight?.picked, other.id)
            XCTAssertEqual(switcher.carriedID, other.id, "its card is empty while it is away")
            XCTAssertTrue(pinch.hears(.ended, by: 0, at: on))
            try await wait("its page is in front") { browser.activeID == other.id && pinch.flight == nil }
            XCTAssertFalse(switcher.overview)
            XCTAssertEqual(pinch.progress, 1)
        }
    }

    /// With Reduce Motion nothing travels: the grid is there once the fingers
    /// let go where it counts.
    func testReduceMotionCarriesNothing() async throws {
        try await window { browser, _ in
            Motion.testReduceMotion = true
            browser.newTab()
            let pinch = browser.pinch, middle = CGPoint(x: 700, y: 350)
            XCTAssertTrue(pinch.hears(.began, by: 0, at: middle))
            for _ in 0..<8 { XCTAssertTrue(pinch.hears(.changed, by: -0.05, at: middle)) }
            XCTAssertNil(pinch.flight)
            XCTAssertFalse(browser.tabSwitcher.overview)
            XCTAssertTrue(pinch.hears(.ended, by: 0, at: middle))
            XCTAssertTrue(browser.tabSwitcher.overview)
            XCTAssertNil(pinch.flight)
            try await wait("all of it is seen") { pinch.progress == 1 }
        }
    }
}
