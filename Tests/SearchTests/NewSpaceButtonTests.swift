import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The + at the column's foot (#1344): after the spaces in the column of
/// icons, as large as their buttons and squeezed with them, and at the far
/// end of the foot's row, where it isn't counted among them. A click on it
/// brings a menu of what can be made, a space, a folder or a tab, whose
/// New Space… brings the card for one. In windows far off every screen.
@MainActor
final class NewSpaceButtonTests: XCTestCase {
    private var windows: [NSWindow] = []
    private var browsers: [Browser] = []
    private var restore: [() -> Void] = []
    private let present = NewSpaceButton.present

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let spaces = prefs.usesSpaces, buttons = prefs.spaceButtons
        restore.append { prefs.usesSpaces = spaces; prefs.spaceButtons = buttons }
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        windows.removeAll()
        for browser in browsers {
            browser.cancelSpaceCreation()
            browser.makingSpace = false
            browser.closeAll()
        }
        browsers.removeAll()
        NewSpaceButton.present = present
        for undo in restore.reversed() { undo() }
        restore.removeAll()
        try await super.tearDown()
    }

    // MARK: - where it shows

    func testThePlusComesWithTheSpacesButtonsAndNowhereElse() {
        let browser = make()
        let prefs = browser.prefs
        prefs.usesSpaces = true
        prefs.spaceButtons = true
        while browser.spaces.count < 3 { browser.addSpace(named: "Space \(browser.spaces.count)") }
        let spaces = browser.everySpace
        XCTAssertTrue(SpaceButtons.makesSpace(prefs, spaces), "a regular window with a button per space")
        XCTAssertEqual(SpaceButtons.count(prefs, spaces), spaces.count + 1, "the column of icons makes room for the + too")
        XCTAssertEqual(SpaceButtons.count(prefs, spaces, plus: false), spaces.count, "the row has it at its far end instead")

        prefs.spaceButtons = false
        XCTAssertFalse(SpaceButtons.makesSpace(prefs, spaces), "the single dot: its menu has New Space…")
        XCTAssertEqual(SpaceButtons.count(prefs, spaces), 0)

        prefs.spaceButtons = true
        prefs.usesSpaces = false
        XCTAssertFalse(SpaceButtons.makesSpace(prefs, spaces), "spaces off")
        XCTAssertEqual(SpaceButtons.count(prefs, spaces), 0)

        prefs.usesSpaces = true
        let shy = make(privately: true)
        XCTAssertFalse(SpaceButtons.makesSpace(shy.prefs, shy.everySpace), "a private window has no spaces")
        XCTAssertEqual(SpaceButtons.count(shy.prefs, shy.everySpace), 0)
    }

    // MARK: - drawn

    func testItIsDrawnAfterTheLastSpaceAsLargeAsTheirButtons() async throws {
        let (browser, window) = try await row { _ in 600 }
        let plus = try XCTUnwrap(SpaceButtons.drawnNew, "the + is drawn")
        let buttons = try catchers(in: window)
        XCTAssertEqual(buttons.count, browser.everySpace.count, "a button for each space, the + not among them")
        let last = try XCTUnwrap(buttons.map(\.maxX).max())
        XCTAssertEqual(plus.minX, last + SpaceButtons.gap, accuracy: 0.5, "right after the last space")
        XCTAssertEqual(plus.width, 26, accuracy: 0.5)
        XCTAssertEqual(plus.height, 26, accuracy: 0.5)
        XCTAssertTrue(buttons.allSatisfy { abs($0.midY - (window.frame.height - plus.midY)) < 0.5 }, "on the same line")
    }

    func testSqueezedItNarrowsWithTheSpacesAndStaysInTheRow() async throws {
        // Room for every button at 22 each, short of 26: each is squeezed.
        var width: CGFloat = 0
        let (browser, window) = try await row(spaces: 5, squeezes: true) { spaces in
            width = CGFloat(spaces + 1) * 22 - SpaceButtons.gap
            return width
        }
        let plus = try XCTUnwrap(SpaceButtons.drawnNew)
        let buttons = try catchers(in: window)
        XCTAssertEqual(buttons.count, browser.everySpace.count)
        for button in buttons {
            XCTAssertEqual(plus.width, button.width, accuracy: 0.5, "as wide as a space's button")
        }
        XCTAssertLessThan(plus.width, 26, "squeezed")
        XCTAssertLessThanOrEqual(plus.maxX, width + 0.5, "inside the row")
        let last = try XCTUnwrap(buttons.map(\.maxX).max())
        XCTAssertGreaterThanOrEqual(plus.minX, last, "clear of the last space")
    }

    func testTheColumnOfIconsHasItUnderTheLastSpace() async throws {
        let (_, window) = try await row(height: 400, vertical: true) { _ in 60 }
        let plus = try XCTUnwrap(SpaceButtons.drawnNew)
        let buttons = try catchers(in: window)
        // The window's coordinates run up; the drawn frame's, down.
        let lowest = try XCTUnwrap(buttons.map { window.frame.height - $0.minY }.max())
        XCTAssertEqual(plus.minY, lowest + SpaceButtons.gap, accuracy: 0.5, "under the last space")
    }

    // MARK: - a click

    func testAClickBringsTheMenuAndNewSpaceItsCardWithNothingMadeYet() async throws {
        var shown: NSMenu?
        NewSpaceButton.present = { menu, _ in shown = menu }
        let (browser, window) = try await row { _ in 600 }
        let before = browser.spaces.map(\.id)
        let plus = try XCTUnwrap(SpaceButtons.drawnNew)
        let at = NSPoint(x: plus.midX, y: window.frame.height - plus.midY)
        try await send(.leftMouseDown, at: at, in: window)
        try await send(.leftMouseUp, at: at, in: window)
        let menu = try XCTUnwrap(shown, "the menu comes up")
        XCTAssertFalse(browser.makingSpace, "nothing until a line is chosen")
        menu.performActionForItem(at: menu.indexOfItem(withTitle: "New Space…"))
        let deadline = Date().addingTimeInterval(3)
        while !browser.makingSpace, Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(browser.makingSpace, "the new space's card comes in")
        XCTAssertEqual(browser.spaces.map(\.id), before, "nothing made until it is named")
    }

    func testTheMenuHasWhatTheWindowHas() {
        let browser = make()
        let prefs = browser.prefs
        prefs.usesSpaces = true
        func titles(_ browser: Browser) -> [String] {
            ColumnMenu.making(for: browser).items.filter { !$0.isSeparatorItem }.map(\.title)
        }
        let folder = browser.layout.showsPinFolders ? ["New Folder"] : []
        XCTAssertEqual(titles(browser), ["New Space…"] + folder + ["New Tab"])
        prefs.usesSpaces = false
        XCTAssertEqual(titles(browser), ["New Space…"] + folder + ["New Tab"], "spaces off: the space made turns them on")
        prefs.usesSpaces = true
        XCTAssertEqual(titles(make(privately: true)), ["New Tab"], "a private window has no spaces and no folders")
    }

    // MARK: - helpers

    private func make(privately: Bool = false) -> Browser {
        let browser = Browser(record: WindowRecord(), privately: privately)
        browsers.append(browser)
        return browser
    }

    /// Spaces on, a button each, and their row in a window of its own, as
    /// wide as `width` makes it for the spaces there are (the test world
    /// may hold more than asked for).
    private func row(height: CGFloat = 200, spaces: Int = 3, vertical: Bool = false, squeezes: Bool = false,
                     width: (Int) -> CGFloat) async throws -> (Browser, NSWindow) {
        let browser = make()
        browser.prefs.usesSpaces = true
        browser.prefs.spaceButtons = true
        while browser.spaces.count < spaces { browser.addSpace(named: "Space \(browser.spaces.count)") }
        browser.switchSpace(to: browser.spaces[0].id)
        let width = width(browser.everySpace.count)
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: NSSize(width: width, height: height)),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        // At the row's leading edge, as wide as it is offered and no wider.
        window.contentView = NSHostingView(rootView: SpaceButtons(browser: browser, vertical: vertical, squeezes: squeezes)
            .frame(maxWidth: vertical ? .infinity : width, alignment: vertical ? .top : .leading)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading))
        window.orderFrontRegardless()
        XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "never on a screen")
        windows.append(window)
        try await Task.sleep(for: .milliseconds(300))
        return (browser, window)
    }

    /// Each space's button, by the right-click catcher over it, in the
    /// window's coordinates.
    private func catchers(in window: NSWindow) throws -> [NSRect] {
        func catchers(in view: NSView) -> [RightClick.Catcher] {
            (view as? RightClick.Catcher).map { [$0] } ?? [] + view.subviews.flatMap(catchers(in:))
        }
        return catchers(in: try XCTUnwrap(window.contentView)).map { $0.convert($0.bounds, to: nil) }
    }

    private func send(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow) async throws {
        NSApp.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
            pressure: type == .leftMouseUp ? 0 : 1
        )))
        try await Task.sleep(for: .milliseconds(30))
    }
}
