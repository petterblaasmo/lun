import AppKit
import SwiftUI
import XCTest
@testable import Search

/// #502 drawn: two windows side by side, one with its tabs down the side and
/// one, turned over with ⇧⌘S, with them across the top. In borderless
/// windows far off every screen. LUN_PICTURES keeps the pictures.
@MainActor
final class TabLayoutPerWindowDrawnTests: XCTestCase {
    private var windows: [NSWindow] = []
    private var browsers: [Browser] = []
    private var restore: () -> Void = {}

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() {
        super.setUp()
        let prefs = Shared.prefs
        let was = (prefs.defaultSidebar, prefs.sideIcons, prefs.sidePosition, prefs.addressLine, prefs.sideHides)
        restore = { (prefs.defaultSidebar, prefs.sideIcons, prefs.sidePosition, prefs.addressLine, prefs.sideHides) = was }
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.closeAll() }
        windows.removeAll()
        browsers.removeAll()
        restore()
        try await Task.sleep(for: .milliseconds(200))
        try await super.tearDown()
    }

    private func draw(_ browser: Browser, dark: Bool) async throws -> NSBitmapImageRep {
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 760, height: 480),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = NSHostingView(rootView: ContentView(browser: browser))
        browser.window = window
        window.orderFrontRegardless()
        XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "never on a screen")
        windows.append(window)
        try await Task.sleep(for: .milliseconds(700))
        let host = try XCTUnwrap(window.contentView)
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep
    }

    private func window(_ titles: [String]) -> Browser {
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.welcoming = false
        browser.newsShowing = false
        browser.folded = false
        for (n, title) in titles.enumerated() {
            if n > 0 { browser.newTab() }
            browser.tabs.last?.restore(url: URL(string: "about:blank#\(n)")!, title: title)
        }
        return browser
    }

    func testTwoWindowsSideBySide() async throws {
        _ = NSApplication.shared
        let prefs = Shared.prefs
        prefs.addressLine = true
        prefs.sideHides = false
        for dark in [false, true] {
            // Every window down the side to start, as Settings sets it.
            prefs.tabsLayout = .left
            let side = window(["Inbox", "Calendar", "Recipes"])
            let top = window(["Roadmap", "Design review", "Standup"])
            top.toggleSidebar()
            XCTAssertTrue(side.sidebar)
            XCTAssertFalse(top.sidebar)
            let left = try await draw(side, dark: dark)
            let right = try await draw(top, dark: dark)
            XCTAssertTrue(side.sidebar, "drawing one window leaves the other as it was")

            guard let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"] else { continue }
            let gap: CGFloat = 24
            let size = NSSize(width: left.size.width + gap + right.size.width, height: max(left.size.height, right.size.height))
            let sheet = NSImage(size: size)
            sheet.lockFocus()
            (dark ? NSColor(white: 0.08, alpha: 1) : NSColor(white: 0.82, alpha: 1)).setFill()
            NSRect(origin: .zero, size: size).fill()
            left.draw(in: NSRect(origin: .zero, size: left.size))
            right.draw(in: NSRect(origin: NSPoint(x: left.size.width + gap, y: 0), size: right.size))
            sheet.unlockFocus()
            let png = try XCTUnwrap(sheet.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?
                .representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("tab-layout-per-window-\(dark ? "dark" : "light").png"))
        }
    }
}
