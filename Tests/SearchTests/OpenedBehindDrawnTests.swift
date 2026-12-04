import AppKit
import SwiftUI
import XCTest
@testable import Search

/// "Opened in a new tab" as the window draws it, the column folded away:
/// the bare line, as any other line is, and the line about a tab, which
/// goes to it. In a borderless window far off every screen. LUN_PICTURES
/// keeps the pictures.
@MainActor
final class OpenedBehindDrawnTests: XCTestCase {
    private var windows: [NSWindow] = []
    private var browsers: [Browser] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.closeAll() }
        windows.removeAll()
        browsers.removeAll()
        try await Task.sleep(for: .milliseconds(200))
        try await super.tearDown()
    }

    private func draw(_ browser: Browser, name: String, dark: Bool) async throws -> NSBitmapImageRep {
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 900, height: 560),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = NSHostingView(rootView: ContentView(browser: browser))
        browser.window = window
        window.orderFrontRegardless()
        windows.append(window)
        try await Task.sleep(for: .milliseconds(900))
        let host = try XCTUnwrap(window.contentView)
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        if let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
           let png = rep.representation(using: .png, properties: [:]) {
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        }
        return rep
    }

    /// A window with its column folded away, a link just opened behind the
    /// page in front; the line said about it, or, `bare`, the same words
    /// with no tab to go to.
    private func window(bare: Bool) throws -> Browser {
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.prefs.glass = false
        browser.prefs.defaultSidebar = true
        browser.prefs.lazyTabs = true
        browser.welcoming = false
        browser.newsShowing = false
        browser.folded = true
        let page = try XCTUnwrap(browser.active ?? browser.tabs.last)
        page.restore(url: URL(string: "about:blank#fjords")!, title: "Seven fjords worth the ferry")
        let behind = browser.open(URL(string: "https://ferries.example/")!, foreground: false, from: page, mayWait: true, link: true)
        if bare { browser.announce(Browser.openedBehind) } else { browser.sayOpenedBehind(behind) }
        XCTAssertEqual(browser.announcement, Browser.openedBehind)
        XCTAssertEqual(browser.announcedTab, bare ? nil : behind.id)
        return browser
    }

    func testTheLineWithAndWithoutItsTab() async throws {
        _ = NSApplication.shared
        let was = (Shared.prefs.glass, Shared.prefs.defaultSidebar, Shared.prefs.lazyTabs)
        defer { (Shared.prefs.glass, Shared.prefs.defaultSidebar, Shared.prefs.lazyTabs) = was }
        for dark in [false, true] {
            for bare in [true, false] {
                let rep = try await draw(try window(bare: bare), name: bare ? "opened-behind-bare" : "opened-behind-tab", dark: dark)
                XCTAssertGreaterThan(rep.size.width, 0)
            }
        }
    }
}
