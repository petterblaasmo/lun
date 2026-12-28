import AppKit
import SwiftUI
import XCTest
@testable import Search

/// A click on the speaker in the corner of a pinned square, or of a tile of
/// the column of icons, mutes the page and does nothing else: it used to be
/// the square's press as well, and took you to that page. Hosted far off
/// every screen, as OptionClickTests does, the clicks sent through NSApp.
@MainActor
final class PinSpeakerClickTests: XCTestCase {
    private var browsers: [Browser] = []
    private var windows: [NSWindow] = []
    private var restorePreferences: (() -> Void)?
    private var activationPolicy: NSApplication.ActivationPolicy?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        TabClick.forget()
        TabBar.drawnItems = [:]
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers {
            browser.window = nil
            // Pins are the space's: left, the next suite's window has them.
            for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
            browser.closeAll()
        }
        restorePreferences?()
        if let activationPolicy { NSApp.setActivationPolicy(activationPolicy) }
        windows.removeAll()
        browsers.removeAll()
        try await settle()
        try await super.tearDown()
    }

    func testInTheGridOfPins() async throws {
        let (browser, playing) = makeBrowser(.left, pinned: true)
        let window = makeWindow(browser, SideBar(browser: browser, prefs: browser.prefs), width: browser.layout.columnWidth, height: 500)
        try await settle()
        try await check(playing, in: browser, window) { try self.square(playing, in: window) }
    }

    func testAcrossTheTop() async throws {
        let (browser, playing) = makeBrowser(.top, pinned: true)
        TabBar.drawnItems = [:]
        let window = makeWindow(browser, TabBar(browser: browser).environment(\.recordsBands, true),
                                width: 900, height: browser.prefs.defaultLayout.strip)
        try await settle()
        // The strip says where a pill is along it; it stands in its middle.
        try await check(playing, in: browser, window) {
            let pill = try XCTUnwrap(TabBar.drawnItems[playing.id], "the pin laid out")
            return NSRect(x: pill.minX, y: window.frame.height / 2 - pill.height / 2, width: pill.width, height: pill.height)
        }
    }

    func testInTheColumnOfIcons() async throws {
        let (browser, playing) = makeBrowser(.icons, pinned: false)
        let window = makeWindow(browser, SideBar(browser: browser, prefs: browser.prefs), width: browser.layout.columnWidth, height: 500)
        try await settle()
        try await check(playing, in: browser, window) { try self.square(playing, in: window) }
    }

    // MARK: -

    /// `square`: where the tab is in the window, from the bottom left.
    private func check(_ playing: Search.Tab, in browser: Browser, _ window: NSWindow, square: () throws -> NSRect) async throws {
        let here = browser.activeID
        XCTAssertNotEqual(here, playing.id)
        // The speaker's middle: 13 points, 3 of them past the corner.
        let frame = try square()
        let speaker = NSPoint(x: frame.maxX - 3.5, y: frame.minY + 3.5)
        try await click(speaker, in: window)
        XCTAssertTrue(playing.muted, "a click on the speaker mutes the page")
        XCTAssertEqual(browser.activeID, here, "and leaves you on the page you are on")
        try await click(speaker, in: window, clicks: 2)
        XCTAssertFalse(playing.muted, "the next one lets it be heard")
        XCTAssertEqual(browser.activeID, here)
        XCTAssertTrue(browser.selectedTabIDs.isEmpty)

        // The rest of the square is the tab's, as before.
        try await click(NSPoint(x: frame.midX, y: frame.midY), in: window)
        XCTAssertEqual(browser.activeID, playing.id, "a click beside the speaker goes to the page")
        XCTAssertFalse(playing.muted)
    }

    /// Three tabs, the second playing, the first on screen.
    private func makeBrowser(_ layout: TabsLayout, pinned: Bool) -> (Browser, Search.Tab) {
        _ = NSApplication.shared
        activationPolicy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let layoutBefore = (prefs.defaultSidebar, prefs.sideIcons, prefs.sidePosition, prefs.addressLine)
        let before = (prefs.usesTabGroups, prefs.splitView, prefs.listsPins, prefs.sharesPins)
        restorePreferences = {
            (prefs.defaultSidebar, prefs.sideIcons, prefs.sidePosition, prefs.addressLine) = layoutBefore
            (prefs.usesTabGroups, prefs.splitView, prefs.listsPins, prefs.sharesPins) = before
        }
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        prefs.tabsLayout = layout
        prefs.addressLine = false
        prefs.usesTabGroups = false
        prefs.splitView = false
        prefs.listsPins = false
        prefs.sharesPins = false
        for word in ["one", "two", "three"] {
            if browser.tabs.last?.isBlank == false { browser.newTab() }
            browser.tabs.last?.restore(url: URL(string: "https://example.invalid/\(word)")!, title: word)
        }
        let made = Array(browser.tabs.suffix(3))
        if pinned {
            browser.pin(made[1])
            // Its letter isn't being typed: the field has the square then.
            browser.editingPin = nil
        }
        browser.select(made[0])
        made[1].noisy = true
        return (browser, made[1])
    }

    private func makeWindow<V: View>(_ browser: Browser, _ root: V, width: CGFloat, height: CGFloat) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: width, height: height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: root)
        window.orderFrontRegardless()
        XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "never on a screen")
        windows.append(window)
        browser.window = window
        return window
    }

    /// Where a pin's square or a tile says it is, for its site card.
    private func square(_ tab: Search.Tab, in window: NSWindow) throws -> NSRect {
        let spot = try XCTUnwrap(SiteCardPanel.square(for: tab.id, in: window), "the square drawn")
        return spot.convert(spot.bounds, to: nil)
    }

    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(400))
    }

    private func click(_ point: NSPoint, in window: NSWindow, clicks: Int = 1) async throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks,
                pressure: type == .leftMouseUp ? 0 : 1
            ))
            NSApp.sendEvent(event)
            try await Task.sleep(for: .milliseconds(40))
        }
        try await settle()
    }
}
