import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The bookmarks bar in the column scrolls with the tabs under it once the
/// two don't fit (#1706): held still over the scroll, a long list of them
/// left the tabs a few lines at the foot. Hosted as ColumnDragPaceTests
/// does, in a borderless window far off every screen.
@MainActor
final class SideBookmarksScrollTests: XCTestCase {
    private var browsers: [Browser] = []
    private var windows: [NSWindow] = []
    private var restorePreferences: (() -> Void)?
    private var activationPolicy: NSApplication.ActivationPolicy?
    private var kept: [Bookmark.ID] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        for id in kept { browsers.first?.bookmarks.remove(id) }
        for browser in browsers { browser.closeAll() }
        restorePreferences?()
        if let activationPolicy { NSApp.setActivationPolicy(activationPolicy) }
        windows.removeAll()
        browsers.removeAll()
        kept.removeAll()
        try await Task.sleep(for: .milliseconds(250))
        try await super.tearDown()
    }

    func testWhileEverythingFitsNothingScrolls() async throws {
        let browser = try makeBrowser(tabs: 4, bookmarks: 5)
        let window = makeWindow(browser, height: 700)
        try await settle()
        XCTAssertNil(scroll(in: window), "a plain stack, the bookmarks over the tabs")
        // Under the lights' row, the bookmarks and their line, the live tab.
        let live = try XCTUnwrap(SideBar.liveRows[browser.tabs[0].id])
        XCTAssertEqual(live.minY, top(browser) + marks(browser), accuracy: 1)
    }

    func testTheBookmarksScrollWithTheTabs() async throws {
        let browser = try makeBrowser(tabs: 20, bookmarks: 25)
        let window = makeWindow(browser, height: 500)
        try await settle()
        let scroll = try XCTUnwrap(scroll(in: window), "more than fits: one scroll")
        let content = try XCTUnwrap(scroll.documentView).frame.height
        let rows = CGFloat(20) * (browser.layout.sideRow + 2)
        XCTAssertGreaterThanOrEqual(content, marks(browser) + rows - 2, "the bookmarks are in it, not over it")
        XCTAssertGreaterThan(scroll.frame.height, 300, "it has all the room under the lights, not what the bookmarks left")
    }

    func testTheTabGoneToIsScrolledIntoSight() async throws {
        let browser = try makeBrowser(tabs: 20, bookmarks: 25)
        let window = makeWindow(browser, height: 500)
        try await settle()
        let scroll = try XCTUnwrap(scroll(in: window))
        let room = scroll.convert(scroll.bounds, to: nil)
        for index in [19, 0, 10] {
            let tab = browser.tabs[index]
            browser.select(tab)
            try await settle()
            let live = try XCTUnwrap(SideBar.liveRows[tab.id], "tab \(index) is drawn")
            XCTAssertGreaterThanOrEqual(live.minY, window.frame.height - room.maxY - 1, "tab \(index)")
            XCTAssertLessThanOrEqual(live.maxY, window.frame.height - room.minY + 1, "tab \(index)")
        }
    }

    /// Carried where the list is scrolled down past the bookmarks: a tab
    /// lands where the hand let it go, not a bookmark's height off.
    func testATabCarriedInTheScrolledListLandsUnderTheHand() async throws {
        let browser = try makeBrowser(tabs: 20, bookmarks: 25)
        let window = makeWindow(browser, height: 500)
        try await settle()
        browser.select(browser.tabs[15])
        try await settle()
        let order = browser.tabs.map(\.id)
        let live = try XCTUnwrap(SideBar.liveRows[order[15]])
        let step = browser.layout.sideRow + 2
        var y = live.midY
        try await send(.leftMouseDown, y: y, in: window)
        for _ in 0..<24 {
            y -= step * 3 / 24
            try await send(.leftMouseDragged, y: y, in: window)
        }
        try await send(.leftMouseUp, y: y, in: window)
        try await settle()
        var after = order
        after.insert(after.remove(at: 15), at: 12)
        XCTAssertEqual(browser.tabs.map(\.id), after)
    }

    /// The swipe between spaces draws a space scrolled where the column
    /// will be once it lands, the bookmarks over its rows counted.
    func testTheMapCentresTheTabInFrontUnderTheBookmarks() {
        // All of it fits: at its top, the bookmarks in sight.
        XCTAssertEqual(SideBar.centred((y: 60, height: 28), of: 90, under: 200, room: 400), 0)
        // The tab in the middle of the room: 700 + 300 + 15 - 200.
        XCTAssertEqual(SideBar.centred((y: 300, height: 30), of: 900, under: 700, room: 400), 815)
        // The last tab: never past the end.
        XCTAssertEqual(SideBar.centred((y: 870, height: 30), of: 900, under: 700, room: 400), 1200)
        // The bookmarks alone longer than the room, the first tab in front.
        XCTAssertEqual(SideBar.centred((y: 0, height: 30), of: 90, under: 700, room: 400), 390)
        XCTAssertEqual(SideBar.centred(nil, of: 900, under: 700, room: 400), 0, "no tab in front: from the top")
    }

    // MARK: - the column

    private func makeBrowser(tabs: Int, bookmarks: Int) throws -> Browser {
        _ = NSApplication.shared
        activationPolicy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let previous = (prefs.defaultSidebar, prefs.usesTabGroups, prefs.splitView, prefs.listsPins, prefs.roomyTabs,
                        prefs.addressLine, prefs.bookmarksBar, prefs.bookmarksInSidebar)
        restorePreferences = {
            (prefs.defaultSidebar, prefs.usesTabGroups, prefs.splitView, prefs.listsPins, prefs.roomyTabs,
             prefs.addressLine, prefs.bookmarksBar, prefs.bookmarksInSidebar) = previous
        }
        prefs.defaultSidebar = true
        prefs.addressLine = false
        prefs.usesTabGroups = false
        prefs.splitView = false
        prefs.listsPins = false
        prefs.roomyTabs = false
        prefs.bookmarksBar = true
        prefs.bookmarksInSidebar = true
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.bookmarks.roots.map(\.id).forEach(browser.bookmarks.remove)
        for n in 0..<bookmarks {
            let node = n % 5 == 4 ? Bookmark.folder("Folder \(n)", [])
                : Bookmark.site("Site \(n)", try XCTUnwrap(URL(string: "https://s\(n).example/")))
            kept.append(browser.bookmarks.insert(node, into: nil).id)
        }
        for n in 0..<tabs {
            if browser.tabs.last?.isBlank == false { browser.newTab() }
            browser.tabs.last?.restore(url: try XCTUnwrap(URL(string: "about:blank#\(n)")), title: "tab\(n)")
        }
        browser.select(browser.tabs[0])
        return browser
    }

    private func makeWindow(_ browser: Browser, height: CGFloat) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: browser.prefs.sideWidth, height: height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SideBar(browser: browser, prefs: browser.prefs))
        window.orderFrontRegardless()
        XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "never on a screen")
        windows.append(window)
        return window
    }

    private func top(_ browser: Browser) -> CGFloat { browser.layout.strip }

    private func marks(_ browser: Browser) -> CGFloat {
        SideBookmarks.height(browser.bookmarks.roots.count, row: browser.layout.sideRow)
    }

    private func scroll(in window: NSWindow) -> NSScrollView? {
        func scrolls(_ view: NSView) -> [NSScrollView] {
            (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrolls)
        }
        return window.contentView.flatMap { scrolls($0).first }
    }

    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(400))
    }

    private func send(_ type: NSEvent.EventType, y: CGFloat, in window: NSWindow) async throws {
        let event = try XCTUnwrap(NSEvent.mouseEvent(
            with: type, location: NSPoint(x: 70, y: window.frame.height - y), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
        ))
        window.sendEvent(event)
        try await Task.sleep(for: .milliseconds(30))
    }
}
