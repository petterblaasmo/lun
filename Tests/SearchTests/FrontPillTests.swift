import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The tab you're on, scrolled out of the column's list, leaves a pill with
/// its icon at the end it went past, and a click on it brings it back
/// (FrontPill). Hosted as SideBookmarksScrollTests does, in a borderless
/// window far off every screen.
@MainActor
final class FrontPillTests: XCTestCase {
    private var browsers: [Browser] = []
    private var windows: [NSWindow] = []
    private var restorePreferences: (() -> Void)?
    private var activationPolicy: NSApplication.ActivationPolicy?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.closeAll() }
        restorePreferences?()
        if let activationPolicy { NSApp.setActivationPolicy(activationPolicy) }
        windows.removeAll()
        browsers.removeAll()
        try await Task.sleep(for: .milliseconds(250))
        try await super.tearDown()
    }

    // MARK: - where it is

    private typealias Span = FrontSign.Span

    private func places(front: CGFloat, newTab: CGFloat? = nil) -> FrontSign.Places {
        FrontSign.Places(row: Span(y: front, height: 30), newTab: newTab.map { Span(y: $0, height: 30) })
    }

    func testOnlyWithAllOfTheRowOutOfSight() {
        let row = places(front: 300)
        XCTAssertNil(FrontSign.edge(row, top: 0, room: 400))
        XCTAssertNil(FrontSign.edge(row, top: 320, room: 400), "part of it in sight is in sight")
        XCTAssertEqual(FrontSign.edge(row, top: 330, room: 400), .top)
        XCTAssertNil(FrontSign.edge(row, top: 0, room: 310))
        XCTAssertEqual(FrontSign.edge(row, top: 0, room: 300), .bottom)
        XCTAssertNil(FrontSign.edge(FrontSign.Places(), top: 0, room: 300), "no row of its own: a square, or in no list")
        XCTAssertNil(FrontSign.edge(row, top: 330, room: 80), "a list of three rows gives none of them up")
    }

    func testThePinnedRowsAndTheBookmarksCount() {
        var pinned = FrontSign.Places(marks: 100, pins: 640, pin: Span(y: 32, height: 30))
        XCTAssertNil(FrontSign.edge(pinned, top: 161, room: 400))
        XCTAssertEqual(FrontSign.edge(pinned, top: 162, room: 400), .top)
        pinned.pin = nil
        pinned.row = Span(y: 32, height: 30)
        XCTAssertNil(FrontSign.edge(pinned, top: 373, room: 400))
        XCTAssertEqual(FrontSign.edge(pinned, top: 372, room: 400), .bottom)
    }

    func testNeverOverTheNewTabRow() {
        XCTAssertEqual(FrontSign.edge(places(front: 900, newTab: 200), top: 0, room: 400), .bottom)
        XCTAssertNil(FrontSign.edge(places(front: 900, newTab: 360), top: 0, room: 400))
        XCTAssertNil(FrontSign.edge(places(front: 0, newTab: 520), top: 510, room: 400))
    }

    /// The column's own scroll to the tab passes it by; the hand, moving
    /// away from it meanwhile, brings the pill.
    func testTheColumnsOwnScrollBringsNothing() {
        let sign = FrontSign()
        let space = UUID()
        sign.places = places(front: 3000)
        sign.scrolled(to: 0, room: 400, in: space, now: 100)
        XCTAssertNil(sign.edge, "a space just come in")
        sign.scrolled(to: 10, room: 400, in: space, now: 100)
        XCTAssertEqual(sign.edge, .bottom)
        sign.sent(now: 100)
        XCTAssertNil(sign.edge)
        for top in stride(from: CGFloat(100), through: 2500, by: 300) {
            sign.scrolled(to: top, room: 400, in: space, now: 100.1)
            XCTAssertNil(sign.edge, "on its way there, \(top)")
        }
        sign.scrolled(to: 2400, room: 400, in: space, now: 100.2)
        XCTAssertEqual(sign.edge, .bottom, "turned back by the hand")
        sign.scrolled(to: 2700, room: 400, in: space, now: 100.3)
        XCTAssertNil(sign.edge)
        // The rows changing move it, or end it, and never bring it.
        sign.places = places(front: 5000)
        sign.settle()
        XCTAssertNil(sign.edge)
        sign.scrolled(to: 2701, room: 400, in: space, now: 102)
        XCTAssertEqual(sign.edge, .bottom)
        sign.places = places(front: 100)
        sign.settle()
        XCTAssertEqual(sign.edge, .top)
        sign.places = places(front: 2800)
        sign.settle()
        XCTAssertNil(sign.edge)
    }

    // MARK: - in the column

    func testItComesAsTheRowGoesAndAClickBringsTheRowBack() async throws {
        let (browser, window, scroll) = try await column()
        let tab = browser.tabs[5]
        browser.select(tab)
        try await settle()
        XCTAssertNil(FrontPill.drawn)
        let room = scroll.convert(scroll.bounds, to: nil)
        let top = window.frame.height - room.maxY
        // Down past it, a little at a time: there once none of it is.
        for y in stride(from: scroll.contentView.bounds.minY, through: 400, by: 10) {
            try await self.scroll(scroll, to: y)
            guard let live = SideBar.liveRows[tab.id], abs(live.maxY - top) > 3 else { continue }
            XCTAssertEqual(FrontPill.drawn != nil, live.maxY <= top, "scrolled to \(y), the row ends at \(live.maxY) of \(top)")
        }
        try await settle()
        let pill = try XCTUnwrap(FrontPill.drawn)
        XCTAssertEqual(pill.edge, .top)
        XCTAssertGreaterThanOrEqual(pill.rect.minY, top, "in the list, under what stands over it")
        let point = NSPoint(x: pill.rect.midX, y: window.frame.height - pill.rect.midY)
        try await send(.leftMouseDown, at: point, in: window)
        try await send(.leftMouseUp, at: point, in: window)
        try await settle()
        let live = try XCTUnwrap(SideBar.liveRows[tab.id])
        XCTAssertGreaterThanOrEqual(live.minY, top - 1)
        XCTAssertLessThanOrEqual(live.maxY, window.frame.height - room.minY + 1)
        XCTAssertNil(FrontPill.drawn, "in sight again")
        XCTAssertEqual(browser.activeID, tab.id)
    }

    func testARowPickedUpSendsItAway() async throws {
        let (browser, window, scroll) = try await column(splits: true)
        browser.select(browser.tabs[0])
        try await settle()
        try await self.scroll(scroll, to: 300)
        try await settle()
        XCTAssertNotNil(FrontPill.drawn)
        let room = scroll.convert(scroll.bounds, to: nil)
        // A row says where it is drawn with Split View on (MiddleClick.drop).
        // The one in the middle, by where it is drawn: between two of them
        // the hand would take nothing.
        let row = try XCTUnwrap(browser.tabs.compactMap { window.drawnRow($0.id) }
            .min { abs($0.midY - room.midY) < abs($1.midY - room.midY) })
        let start = NSPoint(x: 60, y: row.midY)
        try await send(.leftMouseDown, at: start, in: window)
        for step in 1...6 { try await send(.leftMouseDragged, at: NSPoint(x: start.x, y: start.y - CGFloat(step) * 3), in: window) }
        try await settle()
        XCTAssertGreaterThan(CarryGuard.count, 0, "a row is in the hand")
        XCTAssertNil(FrontPill.drawn)
        try await send(.leftMouseUp, at: start, in: window)
        try await settle()
    }

    private func column(splits: Bool = false) async throws -> (Browser, NSWindow, NSScrollView) {
        _ = NSApplication.shared
        activationPolicy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let previous = (prefs.defaultSidebar, prefs.usesTabGroups, prefs.splitView, prefs.listsPins, prefs.roomyTabs,
                        prefs.addressLine, prefs.bookmarksBar)
        restorePreferences = {
            (prefs.defaultSidebar, prefs.usesTabGroups, prefs.splitView, prefs.listsPins, prefs.roomyTabs,
             prefs.addressLine, prefs.bookmarksBar) = previous
        }
        prefs.defaultSidebar = true
        prefs.addressLine = false
        prefs.usesTabGroups = false
        prefs.splitView = splits
        prefs.listsPins = false
        prefs.roomyTabs = false
        prefs.bookmarksBar = false
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        for n in 0..<40 {
            if browser.tabs.last?.isBlank == false { browser.newTab() }
            browser.tabs.last?.restore(url: try XCTUnwrap(URL(string: "about:blank#\(n)")), title: "Tab \(n)")
        }
        let width = browser.layout.columnWidth
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: width, height: 500),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SideBar(browser: browser, prefs: browser.prefs)
            .frame(width: width, height: 500))
        window.orderFrontRegardless()
        XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "never on a screen")
        browser.window = window
        windows.append(window)
        try await settle()
        return (browser, window, try XCTUnwrap(scrollView(in: window.contentView)))
    }

    private func scrollView(in view: NSView?) -> NSScrollView? {
        guard let view else { return nil }
        if let scroll = view as? NSScrollView, let document = scroll.documentView, document.frame.height > scroll.frame.height { return scroll }
        for child in view.subviews { if let found = scrollView(in: child) { return found } }
        return nil
    }

    private func scroll(_ scroll: NSScrollView, to y: CGFloat) async throws {
        scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
        scroll.reflectScrolledClipView(scroll.contentView)
        try await Task.sleep(for: .milliseconds(60))
    }

    private func settle() async throws {
        // Past the time the column's own scroll is given (Motion.glideRested).
        try await Task.sleep(for: .milliseconds(700))
    }

    private func send(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow) async throws {
        let event = try XCTUnwrap(NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
            pressure: type == .leftMouseUp ? 0 : 1
        ))
        window.sendEvent(event)
        try await Task.sleep(for: .milliseconds(30))
    }
}
