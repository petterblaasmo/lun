import AppKit
import SwiftUI
import XCTest
@testable import Search

/// A menu opened from the folded column opens beside it, and going to it
/// leaves the column. The pointer leaving used to fold the column away under
/// the menu (Fold.holding). Menus are told of here as macOS tells of them,
/// never opened: one on the screen would wait for a hand.
@MainActor
final class OpenMenusTests: XCTestCase {
    private var browsers: [Browser] = []
    private var windows: [NSWindow] = []
    private var restorePreferences: (() -> Void)?
    private var activationPolicy: NSApplication.ActivationPolicy?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        say(NSApplication.didResignActiveNotification)
        BenchSeams.pointer = nil
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.window = nil; browser.closeAll() }
        restorePreferences?()
        if let activationPolicy { NSApp.setActivationPolicy(activationPolicy) }
        windows.removeAll()
        browsers.removeAll()
        try await super.tearDown()
    }

    /// A submenu is a menu of its own: something is open until it and its
    /// menu are both done, and where the first of them came up is what counts.
    func testMenusOpenAndCloseInTurn() {
        _ = NSApplication.shared
        OpenMenus.watch()
        XCTAssertNil(OpenMenus.from)
        BenchSeams.pointer = NSPoint(x: 40, y: 300)
        say(NSMenu.didBeginTrackingNotification)
        BenchSeams.pointer = NSPoint(x: 200, y: 280)
        say(NSMenu.didBeginTrackingNotification)
        XCTAssertEqual(OpenMenus.from, NSPoint(x: 40, y: 300), "where the menu came up, not its submenu")
        say(NSMenu.didEndTrackingNotification)
        XCTAssertTrue(OpenMenus.isOpen, "the submenu's own menu is still open")
        XCTAssertNotNil(OpenMenus.from)
        say(NSMenu.didEndTrackingNotification)
        XCTAssertFalse(OpenMenus.isOpen)
        XCTAssertNil(OpenMenus.from)
        say(NSMenu.didEndTrackingNotification)
        say(NSMenu.didBeginTrackingNotification)
        XCTAssertTrue(OpenMenus.isOpen, "an end with nothing open is not owed")
    }

    /// One that never said it ended is let go as the app goes behind.
    func testNothingIsLeftOpenBehind() {
        _ = NSApplication.shared
        OpenMenus.watch()
        say(NSMenu.didBeginTrackingNotification)
        say(NSApplication.didResignActiveNotification)
        XCTAssertFalse(OpenMenus.isOpen)
        XCTAssertNil(OpenMenus.from)
    }

    func testAMenuFromTheColumnHoldsItOutUntilItIsPutAway() async throws {
        let (browser, window) = try await folded()
        BenchSeams.pointer = window.convertPoint(toScreen: NSPoint(x: 60, y: 200))
        say(NSMenu.didBeginTrackingNotification)
        say(NSMenu.didBeginTrackingNotification)
        BenchSeams.pointer = window.convertPoint(toScreen: NSPoint(x: 700, y: 200))
        say(NSMenu.didEndTrackingNotification)
        try await rest()
        XCTAssertTrue(browser.peeking, "the pointer off the column, its menu open")
        say(NSMenu.didEndTrackingNotification)
        try await rest()
        XCTAssertFalse(browser.peeking, "put away: gone, without a move of the pointer")
    }

    func testAMenuFromThePageHoldsNothing() async throws {
        let (browser, window) = try await folded()
        BenchSeams.pointer = window.convertPoint(toScreen: NSPoint(x: 700, y: 200))
        say(NSMenu.didBeginTrackingNotification)
        say(NSMenu.didBeginTrackingNotification)
        say(NSMenu.didEndTrackingNotification)
        try await rest()
        XCTAssertFalse(browser.peeking)
    }

    // MARK: - helpers

    private func say(_ name: Notification.Name) {
        NotificationCenter.default.post(name: name, object: name == NSApplication.didResignActiveNotification ? NSApp : NSMenu())
    }

    private func rest() async throws {
        try await Task.sleep(for: .milliseconds(400))
    }

    /// The real Fold with its column out over a page, far off every screen.
    private func folded() async throws -> (Browser, NSWindow) {
        _ = NSApplication.shared
        activationPolicy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let previous = (prefs.defaultSidebar, prefs.sidePosition)
        restorePreferences = { (prefs.defaultSidebar, prefs.sidePosition) = previous }
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.prefs.defaultSidebar = true
        browser.prefs.sidePosition = .left
        browser.folded = true
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 1000, height: 400),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Fold(browser: browser, prefs: browser.prefs)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading))
        window.orderFrontRegardless()
        XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "never on a screen")
        windows.append(window)
        browser.window = window
        try await rest()
        browser.peeking = true
        try await rest()
        XCTAssertTrue(browser.peeking)
        return (browser, window)
    }
}
