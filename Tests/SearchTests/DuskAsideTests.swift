import AppKit
import WebKit
import XCTest
@testable import Search

/// Dark pages in a Peek and in Little Lun (#1439). Neither's page is in the
/// row, so nothing looked at it: a site not seen yet this session stayed
/// light there, and ⇧⌘D left a small window open on the site as it was.
/// Every site here is a name of its own, since what a site measured is kept
/// for as long as the process runs.
@MainActor
final class DuskAsideTests: XCTestCase {
    private var windows: [NSWindow] = []
    private var browser: Browser!
    private var appearance: NSAppearance?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        browser = Browser(record: WindowRecord())
        // Dark, as the frame is while Lun darkens pages.
        appearance = NSApp.appearance
        NSApp.appearance = NSAppearance(named: .darkAqua)
    }

    override func tearDown() async throws {
        browser.prefs.darkensPages = false
        for little in LittleWindow.all { little.close() }
        browser.closePeek()
        for window in windows { window.contentView = nil; window.close() }
        windows.removeAll()
        browser.closeAll()
        browser = nil
        NSApp.appearance = appearance
        try await super.tearDown()
    }

    func testAPeekAtASiteNotSeenYetIsDarkened() async throws {
        browser.prefs.darkensPages = true
        let peek = try peek(from: blank())
        try await show("peek-first.example", in: peek)
        let dark = await darkened(peek)
        try await picture(peek, "peek-first")
        XCTAssertTrue(dark, "the page in the peek stayed light")
        XCTAssertFalse(Dusk.shared.unsure("peek-first.example"), "the next page of the site is dark from its first frame")
        XCTAssertFalse(browser.tabs.contains { $0 === peek }, "still in no row")
    }

    func testASmallWindowAtASiteNotSeenYetIsDarkened() async throws {
        browser.prefs.darkensPages = true
        let little = try little()
        try await show("little-first.example", in: little)
        let dark = await darkened(little)
        try await picture(little, "little-first")
        XCTAssertTrue(dark, "the page in the small window stayed light")
    }

    /// Darkening turned on, off and paused with them already open.
    func testAPeekAndASmallWindowFollowTheSetting() async throws {
        let peek = try peek(from: blank()), little = try little()
        try await show("peek-follows.example", in: peek)
        try await show("little-follows.example", in: little)
        XCTAssertFalse(peek.dusked || little.dusked, "off, pages get nothing")
        browser.prefs.darkensPages = true
        let on = await (darkened(peek), darkened(little))
        XCTAssertTrue(on.0, "the peek, turned on")
        XCTAssertTrue(on.1, "the small window, turned on")
        browser.prefs.darkensPages = false
        let off = await (darkened(peek, false), darkened(little, false))
        XCTAssertTrue(off.0, "the peek, turned off")
        XCTAssertTrue(off.1, "the small window, turned off")
    }

    /// ⇧⌘D as Lun has it, dark pages off (RetiredSettings): the site's Boost
    /// is dark, and every page open on the site with it.
    func testDarkenThisSiteReachesAPeekAndASmallWindow() async throws {
        let host = "boosted-aside.example"
        defer { SiteStyles.shared.remove(on: host) }
        XCTAssertFalse(browser.prefs.darkensPages)
        let tab = blank()
        try await show(host, in: tab)
        let peek = try peek(from: tab), little = try little()
        try await show(host, in: peek)
        try await show(host, in: little)

        browser.toggleDusk()
        let on = await (darkened(tab), darkened(peek), darkened(little))
        try await picture(little, "little-boosted")
        XCTAssertTrue(on.0, "the tab")
        XCTAssertTrue(on.1, "the peek")
        XCTAssertTrue(on.2, "the small window")
        browser.toggleDusk()
        let off = await (darkened(tab, false), darkened(peek, false), darkened(little, false))
        XCTAssertTrue(off.0, "the tab, let go")
        XCTAssertTrue(off.1, "the peek, let go")
        XCTAssertTrue(off.2, "the small window, let go")
    }

    func testAPrivatePeekIsDarkenedAndRemembersNothing() async throws {
        let host = "peek-private.example"
        browser.prefs.darkensPages = true
        let source = Tab(shy: true, configuration: Web.configuration(shy: true))
        browser.prepare(source)
        browser.insert(source, at: browser.tabs.count)
        let peek = try peek(from: source)
        XCTAssertTrue(peek.shy)
        try await show(host, in: peek)
        let dark = await darkened(peek)
        XCTAssertTrue(dark, "the private page stayed light")
        XCTAssertTrue(Dusk.shared.unsure(host), "what it measured is kept nowhere")
        XCTAssertFalse(Dusk.shared.wanted(host))
        XCTAssertNil(Dusk.shared.sites[host])
    }

    // MARK: -

    private static let html = """
    <!doctype html><title>A light site</title>
    <style>body{background:#fff;color:#222;font:15px -apple-system;margin:24px}a{color:#06c}</style>
    <h2>A light site</h2><p>It has no dark look of its own. <a href="#">A link</a>.</p>
    """

    private func blank() -> Search.Tab {
        let tab = browser.benchOpen(URL(string: "about:blank")!)
        browser.activeID = tab.id
        return tab
    }

    private func peek(from tab: Search.Tab) throws -> Search.Tab {
        browser.peek(URL(string: "about:blank")!, from: tab)
        return try XCTUnwrap(browser.peekTab)
    }

    private func little() throws -> Search.Tab {
        LittleWindow.show(URL(string: "about:blank")!, for: browser, front: false)
        return try XCTUnwrap(LittleWindow.all.last).tab
    }

    /// The light page, as `host`'s, in a window off every screen that nobody
    /// sees or can press.
    private func show(_ host: String, in tab: Search.Tab) async throws {
        let web = tab.web
        web.frame = NSRect(x: 0, y: 0, width: 480, height: 320)
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 480, height: 320),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.contentView = web
        window.orderFrontRegardless()
        windows.append(window)
        web.loadHTMLString(Self.html, baseURL: URL(string: "https://\(host)/"))
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            if !web.isLoading, web.url?.host() == host { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("\(host) did not load")
    }

    /// Whether the page comes to say it is darkened, or let go.
    private func darkened(_ tab: Search.Tab, _ wanted: Bool = true) async -> Bool {
        let deadline = Date().addingTimeInterval(6)
        while Date() < deadline {
            if tab.dusked == wanted { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return false
    }

    /// LUN_PICTURES keeps what the page shows.
    private func picture(_ tab: Search.Tab, _ name: String) async throws {
        guard let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"] else { return }
        try await Task.sleep(for: .seconds(1))
        let image = try await tab.web.takeSnapshot(configuration: nil)
        let data = try XCTUnwrap(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:]))
        try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }
}
