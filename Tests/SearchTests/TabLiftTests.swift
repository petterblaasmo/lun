import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The card a tab off its row is carried as (TabLift): its size and where
/// the hand has it (LiftCard), and what becomes of it once it is let go:
/// back to its row's place, or faded, and never left on the screen however
/// the carry ends. RowCarryTests has when it comes and goes along the row.
@MainActor
final class TabLiftTests: XCTestCase {
    private var browsers: [Browser] = []
    private var windows: [NSWindow] = []
    private var restorePreferences: (() -> Void)?
    private var activationPolicy: NSApplication.ActivationPolicy?
    private var lift: TabLift { .shared }

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        try await super.setUp()
        // Whatever this Mac has on: what moves, moves.
        Motion.testReduceMotion = false
    }

    override func tearDown() async throws {
        lift.put(flying: true)
        lift.pressed = { NSEvent.pressedMouseButtons & 1 != 0 }
        Motion.testReduceMotion = nil
        TabDrag.testPointer = nil
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.window = nil; browser.closeAll() }
        restorePreferences?()
        if let activationPolicy { NSApp.setActivationPolicy(activationPolicy) }
        windows.removeAll()
        browsers.removeAll()
        try await Task.sleep(for: .milliseconds(250))
        try await super.tearDown()
    }

    // MARK: - the card

    func testTheCardIsTheRowInTheHand() {
        // A row 200 wide, taken 30 in and 12 down.
        let row = CGRect(x: 100, y: 500, width: 200, height: 32)
        let taken = CGPoint(x: 130, y: 520)
        let card = LiftCard(row: row, taken: taken)
        XCTAssertEqual(card.size, row.size)
        XCTAssertEqual(card.hold, CGPoint(x: 30, y: 12))
        XCTAssertEqual(card.frame(at: taken), row, "picked up, it lies on its row")
        XCTAssertEqual(card.frame(at: CGPoint(x: 700, y: 300)).origin, CGPoint(x: 670, y: 280), "and goes with the hand")
    }

    func testTheCardIsNeverNarrowerOrWiderThanItReads() {
        // A tab in a full row across the top, 60 wide, taken near its end.
        let narrow = LiftCard(row: CGRect(x: 0, y: 0, width: 60, height: 28), taken: CGPoint(x: 50, y: 14))
        XCTAssertEqual(narrow.size, CGSize(width: 140, height: 28))
        XCTAssertEqual(narrow.hold, CGPoint(x: 50, y: 14), "its start where the tab's was")
        // A wide column's row, taken three quarters along.
        let wide = LiftCard(row: CGRect(x: 0, y: 0, width: 400, height: 32), taken: CGPoint(x: 300, y: 16))
        XCTAssertEqual(wide.size, CGSize(width: 240, height: 32))
        XCTAssertEqual(wide.hold.x, 180, accuracy: 0.01, "three quarters along the card")
        // Taken, as far as anyone can tell, off the row: still under the hand.
        let off = LiftCard(row: CGRect(x: 0, y: 0, width: 200, height: 32), taken: CGPoint(x: -40, y: 90))
        XCTAssertEqual(off.hold, .zero)
        // No row to go by.
        let none = LiftCard(row: nil, taken: .zero)
        XCTAssertEqual(none.size, CGSize(width: 180, height: 30))
        XCTAssertEqual(none.hold, CGPoint(x: 30, y: 15))
    }

    // MARK: - let go

    func testLetGoOverNothingItGoesHome() async throws {
        let browser = makeBrowser()
        carry(browser.tabs[0], in: browser)
        XCTAssertEqual(lift.doing, .carried)
        XCTAssertEqual(lift.frame, CGRect(x: -9_030, y: -8_998, width: 200, height: 32))
        let home = CGRect(x: -9_500, y: -9_200, width: 220, height: 32)
        var landed = 0
        lift.goHome({ _ in home }) { landed += 1 }
        XCTAssertFalse(lift.carrying, "out of the hand")
        XCTAssertEqual(lift.doing, .home)
        XCTAssertEqual(lift.going, home)
        XCTAssertEqual(landed, 0, "its row is kept empty on the way")
        let window = try XCTUnwrap(lift.content?.window)
        XCTAssertTrue(window.isVisible)
        try await Task.sleep(for: .milliseconds(1000))
        XCTAssertEqual(landed, 1)
        XCTAssertEqual(lift.doing, .nothing)
        XCTAssertFalse(window.isVisible, "nothing left on the screen")
        // Its card's corner a margin in from its own, whatever size it grew to.
        XCTAssertEqual(window.frame.minX + 32, home.minX, accuracy: 1, "it got there")
        XCTAssertEqual(window.frame.maxY - 32, home.maxY, accuracy: 1)
    }

    func testWithItsPlaceOutOfSightItFades() async throws {
        let browser = makeBrowser()
        carry(browser.tabs[0], in: browser)
        let window = try XCTUnwrap(lift.content?.window)
        let at = window.frame
        var landed = 0
        lift.goHome({ _ in nil }) { landed += 1 }
        XCTAssertEqual(landed, 1, "its row is there at once")
        XCTAssertEqual(lift.doing, .fading)
        XCTAssertEqual(window.frame, at, "it goes nowhere")
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(landed, 1)
    }

    /// Reduce Motion: no travel, only the fade.
    func testWithReduceMotionItFades() async throws {
        Motion.testReduceMotion = true
        let browser = makeBrowser()
        carry(browser.tabs[0], in: browser)
        let window = try XCTUnwrap(lift.content?.window)
        let at = window.frame
        var landed = 0
        lift.goHome({ _ in CGRect(x: 0, y: 0, width: 220, height: 32) }) { landed += 1 }
        XCTAssertEqual(landed, 1)
        XCTAssertEqual(lift.doing, .fading)
        XCTAssertEqual(window.frame, at, "it goes nowhere")
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertFalse(window.isVisible)
    }

    func testTakenElsewhereItFades() async throws {
        let browser = makeBrowser()
        carry(browser.tabs[0], in: browser)
        let window = try XCTUnwrap(lift.content?.window)
        lift.leave()
        XCTAssertEqual(lift.doing, .fading)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(lift.doing, .nothing)
    }

    /// Another tab picked up while one is on its way home: that one's row
    /// shows at once, and only the new one is on the screen.
    func testAnotherPickedUpMeanwhile() throws {
        let browser = makeBrowser()
        carry(browser.tabs[0], in: browser)
        let first = try XCTUnwrap(lift.content?.window)
        var landed = 0
        lift.goHome({ _ in CGRect(x: -9_500, y: -9_200, width: 200, height: 32) }) { landed += 1 }
        carry(browser.tabs[1], in: browser)
        XCTAssertEqual(landed, 1)
        XCTAssertFalse(first.isVisible)
        XCTAssertEqual(lift.shown, browser.tabs[1].id)
        XCTAssertEqual(lift.doing, .carried)
        XCTAssertEqual(lift.content?.window?.alphaValue, 1)
    }

    // MARK: - never left behind

    func testItsWindowClosingTakesItAway() throws {
        let browser = makeBrowser()
        let window = makeWindow(Color.clear, width: 100, height: 100)
        browser.window = window
        carry(browser.tabs[0], in: browser)
        let card = try XCTUnwrap(lift.content?.window)
        window.close()
        XCTAssertFalse(lift.carrying)
        XCTAssertFalse(card.isVisible)
    }

    /// The button came up and nobody was told: the carry ends as CarryGuard
    /// ends one, by itself.
    func testTheButtonFoundUpEndsTheCarry() async throws {
        let browser = makeBrowser()
        var down = true, ended = 0
        lift.pressed = { down }
        CarryGuard.open(UUID()) { ended += 1 }
        carry(browser.tabs[0], in: browser)
        let card = try XCTUnwrap(lift.content?.window)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertTrue(lift.carrying, "for as long as it is held")
        down = false
        try await Task.sleep(for: .milliseconds(900))
        XCTAssertEqual(ended, 1)
        XCTAssertFalse(lift.carrying)
        XCTAssertFalse(card.isVisible)
    }

    // MARK: - by hand

    /// Out to the side of the column, and Escape: back to the row it came
    /// off, which is where the card is going, and as wide as the row was.
    func testEscapeTakesItBackToItsRowDownTheColumn() async throws {
        let browser = makeBrowser()
        let window = makeWindow(SideBar(browser: browser, prefs: browser.prefs), width: browser.prefs.sideWidth, height: 400)
        browser.window = window
        browser.select(browser.tabs[4])
        try await settle()
        let tab = browser.tabs[1]
        let row = try XCTUnwrap(place(tab.id, in: window))
        let start = NSPoint(x: row.minX + 40, y: row.midY)
        try await drag(from: start, to: NSPoint(x: browser.layout.columnWidth + 60, y: row.midY - 6), in: window)
        XCTAssertEqual(lift.shown, tab.id)
        let card = try XCTUnwrap(lift.frame)
        XCTAssertEqual(card.width, min(max(row.width, 140), 240), accuracy: 0.5, "as wide as its row")
        XCTAssertEqual(card.height, row.height, accuracy: 0.5)
        let hand = try XCTUnwrap(TabDrag.testPointer)
        XCTAssertEqual(card.maxY - hand.y, row.height / 2, accuracy: 0.5, "held where it was taken")
        TabDrag.shared.cancel()
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(lift.doing, .home)
        let going = try XCTUnwrap(lift.going)
        let home = window.convertToScreen(row)
        XCTAssertEqual(going.minX, home.minX, accuracy: 0.5)
        XCTAssertEqual(going.midY, home.midY, accuracy: 0.5)
        XCTAssertEqual(going.width, home.width, accuracy: 0.5)
        try await send(.leftMouseUp, at: NSPoint(x: browser.layout.columnWidth + 60, y: row.midY), in: window)
        try await Task.sleep(for: .milliseconds(900))
        XCTAssertEqual(lift.doing, .nothing)
        XCTAssertEqual(browser.tabs[1].id, tab.id, "where it was")
    }

    /// The same across the top, from a group and from none.
    func testEscapeTakesItBackToItsPlaceAcrossTheTop() async throws {
        let browser = makeBrowser()
        browser.prefs.defaultSidebar = false
        let group = browser.addTabGroup(containing: browser.tabs[0])
        browser.move(browser.tabs[1], toGroup: group)
        browser.editingGroupID = nil
        browser.select(browser.tabs[4])
        let strip = Shared.prefs.defaultLayout.strip
        let window = makeWindow(TabBar(browser: browser), width: 1200, height: strip)
        browser.window = window
        try await settle()
        for tab in [browser.tabs[1], browser.tabs[3]] {
            let row = try XCTUnwrap(place(tab.id, in: window))
            try await drag(from: NSPoint(x: row.midX, y: strip / 2), to: NSPoint(x: row.midX, y: -60), in: window)
            XCTAssertEqual(lift.shown, tab.id)
            TabDrag.shared.cancel()
            try await Task.sleep(for: .milliseconds(40))
            let going = try XCTUnwrap(lift.going), home = window.convertToScreen(row)
            XCTAssertEqual(going.midX, home.midX, accuracy: 1)
            XCTAssertEqual(going.width, home.width, accuracy: 1)
            try await send(.leftMouseUp, at: NSPoint(x: row.midX, y: -60), in: window)
            try await Task.sleep(for: .milliseconds(900))
            XCTAssertEqual(lift.doing, .nothing)
        }
    }

    // MARK: - helpers

    /// `tab` in the hand at (-9000, -8986): a row 200 by 32, taken 30 in
    /// and 20 down.
    private func carry(_ tab: Search.Tab, in browser: Browser) {
        lift.carry(tab, browser: browser, at: NSPoint(x: -9_000, y: -8_986), across: false) {
            LiftCard(row: CGRect(x: 0, y: 0, width: 200, height: 32), taken: CGPoint(x: 30, y: 12))
        }
    }

    private func makeBrowser() -> Browser {
        _ = NSApplication.shared
        activationPolicy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let previous = (prefs.defaultSidebar, prefs.usesTabGroups, prefs.splitView, prefs.listsPins, prefs.roomyTabs, prefs.sideIcons, prefs.addressLine)
        restorePreferences = {
            (prefs.defaultSidebar, prefs.usesTabGroups, prefs.splitView, prefs.listsPins, prefs.roomyTabs, prefs.sideIcons, prefs.addressLine) = previous
        }
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.prefs.defaultSidebar = true
        browser.prefs.addressLine = false
        browser.prefs.usesTabGroups = true
        browser.prefs.splitView = true
        browser.prefs.listsPins = false
        browser.prefs.roomyTabs = false
        browser.prefs.sideIcons = false
        for word in ["one", "two", "three", "four", "five"] {
            if browser.tabs.last?.isBlank == false { browser.newTab() }
            browser.tabs.last?.restore(url: URL(string: "about:blank#\(word)")!, title: word)
        }
        return browser
    }

    private func makeWindow(_ view: some View, width: CGFloat, height: CGFloat) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: width, height: height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.orderFrontRegardless()
        XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "never on a screen")
        windows.append(window)
        return window
    }

    /// Where `tab`'s row is drawn in the window: a view of AppKit's own in
    /// it says whose it is (TabDropTarget).
    private func place(_ tab: UUID, in window: NSWindow) -> NSRect? {
        func find(_ view: NSView) -> NSView? {
            if let row = view as? any TabDropTarget, row.kind == .strip, row.tab?.id == tab { return row }
            for child in view.subviews { if let found = find(child) { return found } }
            return nil
        }
        return window.contentView.flatMap(find).map { $0.convert($0.bounds, to: nil) }
    }

    /// Pressed at `start` and carried to `end`, still held; the pointer the
    /// app asks after goes with it.
    private func drag(from start: NSPoint, to end: NSPoint, in window: NSWindow) async throws {
        try await send(.leftMouseDown, at: start, in: window)
        for step in 1...12 {
            let part = CGFloat(step) / 12
            try await send(.leftMouseDragged, at: NSPoint(x: start.x + (end.x - start.x) * part, y: start.y + (end.y - start.y) * part), in: window)
        }
    }

    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(300))
    }

    private func send(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow) async throws {
        TabDrag.testPointer = window.convertPoint(toScreen: point)
        let event = try XCTUnwrap(NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
            pressure: type == .leftMouseUp ? 0 : 1
        ))
        window.sendEvent(event)
        try await Task.sleep(for: .milliseconds(30))
    }
}
