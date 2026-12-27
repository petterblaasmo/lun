import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The ground of the tab in front as another tab is picked (LiveTurn): there
/// under the new one from the first frame, faded where it was, and never on
/// a tab between. Down the side, across the top and among pinned squares,
/// drawn in a window far off every screen.
@MainActor
final class LiveTurnTests: XCTestCase {
    private var windows: [NSWindow] = []
    private var browsers: [Browser] = []
    private var was = (liquid: false, sidebar: false, glass: false, reading: false, cards: false)
    private var reduce: Bool?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        let prefs = Shared.prefs
        was = (prefs.liquidTabs, prefs.defaultSidebar, prefs.glass, prefs.showsReading, prefs.cards)
        reduce = Motion.testReduceMotion
        Motion.testReduceMotion = false
        prefs.liquidTabs = false
        prefs.glass = false
        prefs.showsReading = false
        prefs.cards = false
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.closeAll() }
        windows.removeAll()
        browsers.removeAll()
        Motion.testReduceMotion = reduce
        let prefs = Shared.prefs
        (prefs.liquidTabs, prefs.defaultSidebar, prefs.glass, prefs.showsReading, prefs.cards) = was
        try await super.tearDown()
    }

    func testTheGroundIsThereAtOnceAndCrossesNothing() async throws {
        for (name, sidebar, pinned) in [("down the side", true, false), ("across the top", false, false), ("pinned", false, true)] {
            Shared.prefs.defaultSidebar = sidebar
            let browser = try await window()
            if pinned {
                for tab in browser.tabs { browser.pin(tab) }
                try await Task.sleep(for: .milliseconds(500))
            }
            let tabs = browser.tabs
            // Where each tab's ground goes, and how it looks there and away.
            var spots: [CGPoint] = []
            for tab in tabs {
                browser.select(tab)
                try await Task.sleep(for: .milliseconds(500))
                let frame = try XCTUnwrap(sidebar ? SideBar.liveRows[tab.id] : TabBar.liveItems[tab.id], "\(name): \(tab.title) laid out")
                // Near its end, past any title, short of the cross; beside
                // the mark of a pin.
                spots.append(pinned ? CGPoint(x: frame.minX + 4, y: frame.midY) : CGPoint(x: frame.maxX - 34, y: frame.minY + 5))
            }
            let first = try XCTUnwrap(tabs.first), last = try XCTUnwrap(tabs.last)
            browser.select(first)
            try await Task.sleep(for: .milliseconds(500))
            let before = try grounds(browser, spots)
            browser.select(last)
            var film: [[CGFloat]] = []
            for _ in 0..<40 {
                try await Task.sleep(for: .milliseconds(8))
                film.append(try grounds(browser, spots))
            }
            try await Task.sleep(for: .milliseconds(500))
            let after = try grounds(browser, spots)
            let depth = abs(before[0] - after[0])
            XCTAssertGreaterThan(depth, 0.015, "\(name): a live ground can be told from none")

            // The first frame drawn since: what came before it is the wait for
            // a busy Mac to draw at all.
            let opening = try XCTUnwrap(film.first { zip($0, before).contains { abs($0 - $1) > 0.004 } }, "\(name): drawn again")
            XCTAssertEqual(opening[spots.count - 1], after[spots.count - 1], accuracy: depth / 4,
                           "\(name): the tab picked has its ground at once")
            for (at, frame) in film.enumerated() {
                // Two see-through greys at once are darker than either: the
                // tab left went dark for a moment on its way out.
                for end in [0, spots.count - 1] {
                    let (low, high) = (min(before[end], after[end]), max(before[end], after[end]))
                    XCTAssertGreaterThanOrEqual(frame[end], low - depth / 4, "\(name): frame \(at), tab \(end) no darker than in front")
                    XCTAssertLessThanOrEqual(frame[end], high + depth / 4, "\(name): frame \(at), tab \(end) no paler than at rest")
                }
                for between in 1..<(spots.count - 1) {
                    XCTAssertEqual(frame[between], before[between], accuracy: depth / 4,
                                   "\(name): frame \(at), nothing on tab \(between)")
                }
            }
            print("LIVETURN \(name): last tab's ground", film.map { String(format: "%.3f", $0[0]) }.joined(separator: " "))
        }
    }

    /// What a pick still moves: the row a folded group, or a folded folder of
    /// pins, shows the tab in front in.
    func testOnlyAFoldedAwayTabMovesTheRows() throws {
        let prefs = Shared.prefs
        let groups = prefs.usesTabGroups
        prefs.usesTabGroups = true
        defer { prefs.usesTabGroups = groups }
        let browser = filled()
        let tabs = browser.tabs
        XCTAssertNil(browser.frontFoldedAway, "a loose tab is always shown")

        var group = TabGroup(id: UUID(), name: "Work", collapsed: false)
        browser.tabGroups = [group]
        tabs[1].groupID = group.id
        browser.select(tabs[1])
        XCTAssertNil(browser.frontFoldedAway, "an open group shows its tabs")
        group.collapsed = true
        browser.tabGroups = [group]
        XCTAssertEqual(browser.frontFoldedAway, tabs[1].id, "a folded one shows it for being in front")
        browser.select(tabs[2])
        XCTAssertNil(browser.frontFoldedAway)
    }

    // MARK: -

    private func filled() -> Browser {
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.welcoming = false
        for word in ["One", "Two", "Three", "Four", "Five"] {
            if browser.tabs.last?.isBlank == false { browser.newTab() }
            browser.tabs.last?.restore(url: URL(string: "about:blank#\(word)")!, title: word)
        }
        return browser
    }

    private func window() async throws -> Browser {
        let browser = filled()
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 1000, height: 420),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = NSHostingView(rootView: ContentView(browser: browser))
        browser.window = window
        window.orderFrontRegardless()
        windows.append(window)
        try await Task.sleep(for: .milliseconds(1200))
        return browser
    }

    /// How light the window is at each spot, 0 to 1, as it is drawn now.
    private func grounds(_ browser: Browser, _ spots: [CGPoint]) throws -> [CGFloat] {
        let host = try XCTUnwrap(browser.window?.contentView)
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / host.bounds.width
        return try spots.map { spot in
            let colour = try XCTUnwrap(rep.colorAt(x: Int(spot.x * scale), y: Int(spot.y * scale))?.usingColorSpace(.sRGB))
            return (colour.redComponent + colour.greenComponent + colour.blueComponent) / 3
        }
    }
}
