import AppKit
import Combine
import SwiftUI
import XCTest
@testable import Search

/// The column's edge and the side panel's handle, pulled: what they move
/// follows the pointer, and the setting is written once, when it is let go.
/// Written on every step, each one was a write to the settings and a change
/// heard by every window and everything in it.
@MainActor
final class ColumnDragTests: XCTestCase {
    private var browsers: [Browser] = []
    private var windows: [NSWindow] = []
    private var restorePreferences: (() -> Void)?
    private var activationPolicy: NSApplication.ActivationPolicy?
    private var bag: Set<AnyCancellable> = []
    private var published = 0
    private var heard = 0
    private var written = 0

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        bag.removeAll()
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.closeAll() }
        restorePreferences?()
        if let activationPolicy { NSApp.setActivationPolicy(activationPolicy) }
        windows.removeAll()
        browsers.removeAll()
        try await settle()
        try await super.tearDown()
    }

    func testColumnEdgeWritesItsWidthOnceAndThePageFollowsIt() async throws {
        let browser = makeBrowser()
        let prefs = browser.prefs
        prefs.sideWidth = Metrics.side
        let window = makeWindow(root: ContentView(browser: browser), width: 1000, height: 600)
        browser.window = window
        try await settle()
        let start = prefs.sideWidth
        XCTAssertEqual(try XCTUnwrap(pageFrame(in: window)).minX, start, accuracy: 1, "The page starts where the column ends")
        try await count(browser)

        let y = window.frame.height / 2
        let grab = NSPoint(x: start - 3, y: y)
        let steps = 12
        try await send(.leftMouseDown, at: grab, in: window)
        for step in 1...steps {
            try await send(.leftMouseDragged, at: NSPoint(x: grab.x + CGFloat(step) * 4, y: y), in: window)
        }
        let moved = CGFloat(steps) * 4
        let held = try XCTUnwrap(pageFrame(in: window))
        print("column edge, \(steps) steps held: \(published) settings published, \(heard) window changes, \(written) defaults written")
        XCTAssertEqual(held.minX, start + moved, accuracy: 1, "The page follows the edge while it is held")
        XCTAssertEqual(published, 0, "Nothing about the settings is published while the edge is held")
        XCTAssertEqual(heard, 0, "Nor is the window told")
        XCTAssertEqual(prefs.sideWidth, start, "The setting waits for the edge to be let go")

        try await send(.leftMouseUp, at: NSPoint(x: grab.x + moved, y: y), in: window)
        try await settle()
        XCTAssertEqual(prefs.sideWidth, start + moved, accuracy: 1, "Let go, the width is kept")
        XCTAssertEqual(published, 1, "and published once")
        XCTAssertEqual(try XCTUnwrap(pageFrame(in: window)).minX, start + moved, accuracy: 1,
                       "The page stays where the edge was let go")
    }

    func testSidePanelHandleWritesItsWidthOnce() async throws {
        let browser = makeBrowser()
        let prefs = browser.prefs
        prefs.sidePanelWidth = Preferences.sidePanelStart
        let start = prefs.sidePanelWidth
        var live: [CGFloat?] = []
        let panel = SidePanelBeside(browser: browser, prefs: prefs, onLeft: false, card: true, width: start,
                                    onDrag: { live.append($0) })
        let window = makeWindow(root: panel, width: Metrics.cardGap + start, height: 500)
        try await settle()
        try await count(browser)

        // The handle is the card's gap, on the panel's left: pulled left, the
        // panel is wider.
        let grab = NSPoint(x: Metrics.cardGap / 2, y: 250)
        let steps = 10
        try await send(.leftMouseDown, at: grab, in: window)
        for step in 1...steps {
            try await send(.leftMouseDragged, at: NSPoint(x: grab.x - CGFloat(step) * 4, y: 250), in: window)
        }
        let moved = CGFloat(steps) * 4
        print("side panel handle, \(steps) steps held: \(published) settings published, \(heard) window changes, \(written) defaults written")
        XCTAssertEqual(live.last ?? nil, start + moved, "The width as drawn follows the handle")
        XCTAssertEqual(published, 0, "Nothing about the settings is published while the handle is held")
        XCTAssertEqual(prefs.sidePanelWidth, start, "The setting waits for the handle to be let go")

        try await send(.leftMouseUp, at: NSPoint(x: grab.x - moved, y: 250), in: window)
        try await settle()
        XCTAssertEqual(prefs.sidePanelWidth, start + moved, "Let go, the width is kept")
        XCTAssertEqual(published, 1, "and published once")
        XCTAssertNil(live.last ?? nil, "and the window goes back to the setting")
    }

    /// On glass a column has no ground of its own. On the right, pulled
    /// wider, it comes over a page that stays where it is until the edge is
    /// let go, and its titles lay over what of the page was left under it:
    /// all of the pull with no card to cut the page to, half of it in Split
    /// View's stage, which cut a page in its middle. Narrower, the same,
    /// over the points the page is given to spare. The page is cut at the
    /// column's edge now, and laid out once as the edge is taken, as wide
    /// as the narrowest column leaves it, and not again at each step.
    func testNothingOfThePageShowsUnderAColumnOnTheRightHeldOnGlass() async throws {
        for (cards, split, pages) in [(false, false, 1), (false, true, 1), (true, true, 1), (true, true, 2)] {
            let layout = "cards \(cards), split \(split), \(pages) page(s)"
            let browser = makeBrowser()
            let prefs = browser.prefs
            let before = (prefs.cards, prefs.glass, prefs.sidePosition, prefs.splitView)
            defer { (prefs.cards, prefs.glass, prefs.sidePosition, prefs.splitView) = before }
            prefs.cards = cards
            prefs.glass = true
            prefs.sidePosition = .right
            prefs.splitView = split
            prefs.sideWidth = Metrics.side
            if pages == 2 {
                browser.newTab()
                browser.tabs.last?.restore(url: URL(string: "about:blank#two")!, title: "two")
                browser.pair(browser.tabs[1], with: browser.tabs[0], onLeft: false)
            }
            let window = makeWindow(root: ContentView(browser: browser), width: 1000, height: 600)
            browser.window = window
            try await settle()
            XCTAssertFalse(browser.columnGround, "on glass, the column lays no ground")
            let start = prefs.sideWidth
            let rest = stages(in: window).map(\.laid)
            XCTAssertEqual(rest.count, pages, layout)
            XCTAssertEqual(seenEnd(in: window), 1000 - start, accuracy: 1, "\(layout): at rest, as far as the column")

            let y = window.frame.height / 2
            let grab = NSPoint(x: 1000 - start + 3, y: y)
            try await send(.leftMouseDown, at: grab, in: window)
            // Past the few points the edge holds at its usual width.
            try await send(.leftMouseDragged, at: NSPoint(x: grab.x - 8, y: y), in: window)
            try await settle()
            let taken = stages(in: window).map(\.laid)
            XCTAssertEqual(span(taken), span(rest) + start - SideBar.leastDrawn(narrows: prefs.narrowsToIcons), accuracy: 1,
                           "\(layout): taken, the page is laid out as the narrowest column leaves it")
            for step in 3...12 {
                try await send(.leftMouseDragged, at: NSPoint(x: grab.x - CGFloat(step) * 4, y: y), in: window)
            }
            try await settle()
            XCTAssertEqual(stages(in: window).map(\.laid), taken, "\(layout): no page is laid out again as the edge goes")
            XCTAssertEqual(seenEnd(in: window), 1000 - start - 48, accuracy: 1,
                           "\(layout): wider, the page is seen as far as the column's edge")

            // Back past where it began: narrower, the page has points to spare.
            for step in 1...24 {
                try await send(.leftMouseDragged, at: NSPoint(x: grab.x - 48 + CGFloat(step) * 4, y: y), in: window)
            }
            try await settle()
            XCTAssertGreaterThan(stages(in: window).map(\.laid.maxX).max() ?? 0, 1000 - start + 48, "\(layout): to spare")
            XCTAssertEqual(seenEnd(in: window), 1000 - start + 48, accuracy: 1, "\(layout): narrower, the same")

            try await send(.leftMouseUp, at: NSPoint(x: grab.x + 48, y: y), in: window)
            try await settle()
            XCTAssertEqual(stages(in: window).map(\.laid.maxX).max() ?? 0, 1000 - start + 48, accuracy: 1,
                           "\(layout): let go, the page has its room")
            XCTAssertEqual(seenEnd(in: window), 1000 - start + 48, accuracy: 1, "\(layout): and all of it is seen")

            window.contentView = nil
            window.close()
            windows.removeAll { $0 === window }
            browser.closeAll()
            browsers.removeAll { $0 === browser }
            try await settle()
        }
    }

    /// The same cut with the column on the left, as it is unless moved, in
    /// Split View's stage: the page follows the edge, and lost half the pull
    /// there, a strip of the card bare beside the column.
    func testThePageKeepsToTheColumnsEdgeInSplitViewsStage() async throws {
        let browser = makeBrowser()
        let prefs = browser.prefs
        let before = (prefs.cards, prefs.splitView)
        defer { (prefs.cards, prefs.splitView) = before }
        prefs.cards = true
        prefs.splitView = true
        prefs.sideWidth = Metrics.side
        let window = makeWindow(root: ContentView(browser: browser), width: 1000, height: 600)
        browser.window = window
        try await settle()
        let start = prefs.sideWidth
        let y = window.frame.height / 2
        let grab = NSPoint(x: start - 3, y: y)
        try await send(.leftMouseDown, at: grab, in: window)
        for step in 1...12 {
            try await send(.leftMouseDragged, at: NSPoint(x: grab.x + CGFloat(step) * 4, y: y), in: window)
        }
        try await settle()
        let page = try XCTUnwrap(stages(in: window).first)
        XCTAssertEqual(page.laid.minX, start + 48, accuracy: 1, "The page follows the edge")
        XCTAssertEqual(page.seen.minX, start + 48, accuracy: 1, "and is seen from the edge on")
        XCTAssertEqual(page.seen.maxX, 1000 - Metrics.cardGap, accuracy: 1, "as far as the card goes")
        try await send(.leftMouseUp, at: NSPoint(x: grab.x + 48, y: y), in: window)
        try await settle()
    }

    /// Pulled past its widest, the edge gives a few points and the page goes
    /// along with it: it keeps the width it has, laid out not once, and is
    /// back where it was when the edge is let go, the limit kept. Past its
    /// narrowest the same, with the page laid out as the edge is taken, that
    /// much included, so no bare strip shows on its far side.
    func testPastItsLimitsTheEdgeGivesAndThePageGoesAlong() async throws {
        let prefs = Shared.prefs
        let before = (prefs.cards, prefs.narrowsToIcons, prefs.sidePosition, prefs.sideWidth, Motion.testReduceMotion)
        defer { (prefs.cards, prefs.narrowsToIcons, prefs.sidePosition, prefs.sideWidth, Motion.testReduceMotion) = before }
        (prefs.narrowsToIcons, prefs.sidePosition, Motion.testReduceMotion) = (false, .left, false)
        for cards in [true, false] {
            let browser = makeBrowser()
            prefs.cards = cards
            prefs.sideWidth = Metrics.sideMax
            let window = makeWindow(root: ContentView(browser: browser), width: 1200, height: 600)
            browser.window = window
            try await settle()
            let rest = try XCTUnwrap(pageFrame(in: window))
            XCTAssertEqual(rest.minX, Metrics.sideMax, accuracy: 1, "cards \(cards)")

            let y = window.frame.height / 2
            let grab = NSPoint(x: Metrics.sideMax - 3, y: y)
            try await send(.leftMouseDown, at: grab, in: window)
            for over in stride(from: CGFloat(10), through: 60, by: 10) {
                try await send(.leftMouseDragged, at: NSPoint(x: grab.x + over, y: y), in: window)
                let page = try XCTUnwrap(pageFrame(in: window))
                XCTAssertEqual(page.width, rest.width, "cards \(cards): not laid out again, \(over) past")
                XCTAssertEqual(page.minX, Metrics.sideMax + SideBar.give(Metrics.sideMax + over, narrows: false, reduced: false),
                               accuracy: 1, "cards \(cards): beside the edge, \(over) past")
            }
            try await send(.leftMouseUp, at: NSPoint(x: grab.x + 60, y: y), in: window)
            XCTAssertEqual(prefs.sideWidth, Metrics.sideMax, "the limit is what is kept")
            try await settle()
            try await settle()
            let back = try XCTUnwrap(pageFrame(in: window))
            XCTAssertEqual(back.minX, rest.minX, accuracy: 1, "cards \(cards): back at the limit")
            XCTAssertEqual(back.width, rest.width, accuracy: 1)

            // And the other way, sixty points under the narrowest.
            try await send(.leftMouseDown, at: grab, in: window)
            var held: [CGFloat] = []
            for wanted in [CGFloat(300), 200, 130, 110, 90, 60] {
                try await send(.leftMouseDragged, at: NSPoint(x: grab.x + wanted - Metrics.sideMax, y: y), in: window)
                try await Task.sleep(for: .milliseconds(60))
                held.append(try XCTUnwrap(pageFrame(in: window)).width)
            }
            let page = try XCTUnwrap(pageFrame(in: window))
            XCTAssertEqual(page.minX, Metrics.sideMin - 11, accuracy: 1, "cards \(cards): beside the edge, under the narrowest")
            XCTAssertEqual(Set(held).count, 1, "cards \(cards): laid out once, \(held)")
            XCTAssertGreaterThanOrEqual(page.maxX, 1200 - (cards ? Metrics.cardGap : 0) - 0.5, "cards \(cards): as far as the card goes")
            try await send(.leftMouseUp, at: NSPoint(x: grab.x + 60 - Metrics.sideMax, y: y), in: window)
            XCTAssertEqual(prefs.sideWidth, Metrics.sideMin)
            try await settle()
            try await settle()
            XCTAssertEqual(try XCTUnwrap(pageFrame(in: window)).minX, Metrics.sideMin, accuracy: 1)

            window.contentView = nil
            window.close()
            windows.removeAll { $0 === window }
            browser.closeAll()
            browsers.removeAll { $0 === browser }
            try await settle()
        }
    }

    // MARK: - helpers

    /// Each page's stage in the window: where it is laid out, and what is
    /// seen of it, less what the stage cuts off it (StageView.applyCard).
    private func stages(in window: NSWindow) -> [(laid: CGRect, seen: CGRect)] {
        window.contentView?.layoutSubtreeIfNeeded()
        var found: [NSView] = []
        func walk(_ view: NSView) {
            if view is StageView { found.append(view) }
            view.subviews.forEach(walk)
        }
        window.contentView.map(walk)
        return found.map { stage in
            (stage.convert(stage.bounds, to: nil), stage.convert(stage.layer?.mask?.frame ?? stage.bounds, to: nil))
        }
    }

    /// How far across the window the pages are laid out, end to end.
    private func span(_ laid: [CGRect]) -> CGFloat {
        (laid.map(\.maxX).max() ?? 0) - (laid.map(\.minX).min() ?? 0)
    }

    /// How far across the window anything of a page is seen.
    private func seenEnd(in window: NSWindow) -> CGFloat {
        stages(in: window).map(\.seen.maxX).max() ?? 0
    }

    private func makeBrowser() -> Browser {
        _ = NSApplication.shared
        activationPolicy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let previous = (prefs.defaultSidebar, prefs.splitView, prefs.sideWidth, prefs.sideHides, prefs.sidePanelWidth)
        restorePreferences = {
            (prefs.defaultSidebar, prefs.splitView, prefs.sideWidth, prefs.sideHides, prefs.sidePanelWidth) = previous
        }
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.prefs.defaultSidebar = true
        // The address bar above the rows would move every row this presses.
        browser.prefs.addressLine = false
        browser.prefs.splitView = false
        browser.prefs.sideHides = false
        browser.folded = false
        // The welcome would lie over the whole window.
        browser.welcoming = false
        // A tab with somewhere to be: a blank one stands the address field
        // over the page.
        browser.tabs.last?.restore(url: URL(string: "about:blank#one")!, title: "one")
        return browser
    }

    /// From here on, once the window has nothing left to say of its own: a
    /// busy Mac is still opening it after `settle`.
    private func count(_ browser: Browser) async throws {
        browser.prefs.objectWillChange.sink { [weak self] in self?.published += 1 }.store(in: &bag)
        browser.objectWillChange.sink { [weak self] in self?.heard += 1 }.store(in: &bag)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .sink { [weak self] _ in self?.written += 1 }.store(in: &bag)
        for _ in 0..<25 {
            (published, heard, written) = (0, 0, 0)
            try await settle()
            if published == 0, heard == 0 { break }
        }
        (published, heard, written) = (0, 0, 0)
    }

    private func makeWindow<V: View>(root: V, width: CGFloat, height: CGFloat) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: width, height: height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: root)
        window.orderFrontRegardless()
        windows.append(window)
        return window
    }

    /// Where the page's stage is, in the window.
    private func pageFrame(in window: NSWindow) -> CGRect? {
        func find(_ view: NSView) -> NSView? {
            if view is StageView { return view }
            for sub in view.subviews { if let found = find(sub) { return found } }
            return nil
        }
        window.contentView?.layoutSubtreeIfNeeded()
        guard let root = window.contentView, let stage = find(root) else { return nil }
        return stage.convert(stage.bounds, to: nil)
    }

    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(400))
    }

    private func send(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow) async throws {
        let event = try XCTUnwrap(NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
            pressure: type == .leftMouseUp ? 0 : 1
        ))
        window.sendEvent(event)
        try await Task.sleep(for: .milliseconds(20))
    }
}
