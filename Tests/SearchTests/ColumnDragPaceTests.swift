import AppKit
import Combine
import SwiftUI
import XCTest
@testable import Search

/// A row carried down the column: the tabs stay where they are until it is
/// let go, and the place it would take is shown by a ghost (SideBar's
/// columnPlan). Moved on every step, each crossing published the whole
/// window and laid it out again. Nothing is published now. Hosted as
/// RowCarryTests does, in a borderless window far off every screen.
@MainActor
final class ColumnDragPaceTests: XCTestCase {
    private var browsers: [Browser] = []
    private var windows: [NSWindow] = []
    private var restorePreferences: (() -> Void)?
    private var activationPolicy: NSApplication.ActivationPolicy?
    private var bag: Set<AnyCancellable> = []
    private var published = 0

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
        try await Task.sleep(for: .milliseconds(250))
        try await super.tearDown()
    }

    func testCarryingARowPublishesNothingUntilItIsLetGo() async throws {
        let browser = makeBrowser(tabs: 25)
        browser.select(browser.tabs[0])
        let window = makeWindow(browser, height: 900)
        try await settle()
        let order = browser.tabs.map(\.id)
        let step = browser.layout.sideRow + 2  // and the gap under it (SideBar.gap)
        // The middle of the twenty-first row, carried up ten rows.
        var y = step * 20 + step / 2
        try await send(.leftMouseDown, at: point(y: y, in: window), in: window)
        // Picking it up selects it, which is the window's business, not the
        // carry's: from here the count is the carry's alone.
        try await settle()
        published = 0
        let moves = 60
        for _ in 0..<moves {
            y -= step * 10 / CGFloat(moves)
            try await send(.leftMouseDragged, at: point(y: y, in: window), in: window, pause: 5)
        }
        XCTAssertEqual(published, 0, "The tabs are not told where the row is going, nor moved for it")
        XCTAssertEqual(browser.tabs.map(\.id), order, "They stay where they are while it is carried")

        try await send(.leftMouseUp, at: point(y: y, in: window), in: window)
        try await settle()
        XCTAssertGreaterThan(published, 0, "Moved when the hand lets go")
        var after = order
        after.remove(at: 20)
        after.insert(order[20], at: 10)
        XCTAssertEqual(browser.tabs.map(\.id), after, "It lands where it was shown it would")
    }

    func testCarryingAPairPublishesNothingEither() async throws {
        let browser = makeBrowser(tabs: 6)
        let t = browser.tabs
        browser.pair(t[3], with: t[2], onLeft: false)
        browser.select(t[0])
        let window = makeWindow(browser, height: 400)
        try await settle()
        let order = browser.tabs.map(\.id)
        let step = browser.layout.sideRow + 2  // and the gap under it (SideBar.gap)
        // Two single rows, then the pair, two lines tall: its top line.
        var y = step * 2 + step / 2
        try await send(.leftMouseDown, at: point(y: y, in: window), in: window)
        try await settle()
        published = 0
        // Down past the row under it, to the place after it: not lying
        // across it, where letting go would make a split of the two.
        for _ in 0..<6 {
            y += step / 6
            try await send(.leftMouseDragged, at: point(y: y, in: window), in: window, pause: 5)
        }
        XCTAssertEqual(published, 0, "A pair is carried the same way, and moves nothing")
        XCTAssertEqual(browser.tabs.map(\.id), order, "Its tabs stay where they are while it is carried")
        try await send(.leftMouseUp, at: point(y: y, in: window), in: window)
        try await settle()
        XCTAssertEqual(Array(browser.tabs.map(\.id).prefix(5)), [order[0], order[1], order[4], order[2], order[3]],
                       "It lands a place on, both its tabs together")
        XCTAssertNotNil(browser.split(for: t[2]), "the pair stays a pair")
    }

    private func makeBrowser(tabs: Int) -> Browser {
        _ = NSApplication.shared
        activationPolicy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let previous = (prefs.defaultSidebar, prefs.usesTabGroups, prefs.splitView, prefs.listsPins, prefs.roomyTabs)
        restorePreferences = {
            (prefs.defaultSidebar, prefs.usesTabGroups, prefs.splitView, prefs.listsPins, prefs.roomyTabs) = previous
        }
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.prefs.defaultSidebar = true
        browser.prefs.addressLine = false
        browser.prefs.usesTabGroups = false
        browser.prefs.splitView = true
        browser.prefs.listsPins = false
        browser.prefs.roomyTabs = false
        for n in 0..<tabs {
            if browser.tabs.last?.isBlank == false { browser.newTab() }
            browser.tabs.last?.restore(url: URL(string: "about:blank#\(n)")!, title: "tab\(n)")
        }
        browser.objectWillChange.sink { [weak self] in self?.published += 1 }.store(in: &bag)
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

    /// A point down the rows, from their top, in the window's terms.
    private func point(y: CGFloat, in window: NSWindow) -> NSPoint {
        NSPoint(x: 70, y: window.frame.height - Shared.prefs.defaultLayout.strip - y)
    }

    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(250))
    }

    private func send(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow, pause: Int = 30) async throws {
        let event = try XCTUnwrap(NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
            pressure: type == .leftMouseUp ? 0 : 1
        ))
        window.sendEvent(event)
        try await Task.sleep(for: .milliseconds(pause))
    }
}
