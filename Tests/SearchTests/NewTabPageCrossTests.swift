import AppKit
import WebKit
import XCTest
@testable import Search

/// An extension's new tab page that sends the tab straight on to a website,
/// as "new tab opens my page" extensions do (#451). The extension's view is
/// swapped for a website's a moment after ⌘T made it (Browser.replace), on
/// screen, round after round.
@available(macOS 15.4, *)
@MainActor
final class NewTabPageCrossTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testANewTabPageThatGoesStraightToASiteLandsThere() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let server = try LocalPageServer([
            "/": .init(type: "text/html; charset=utf-8",
                       body: "<!doctype html><title>Landed</title><p>landed</p><script>requestAnimationFrame(function f() { requestAnimationFrame(f); });</script>"),
        ])
        defer { server.stop() }
        let site = server.url("/")

        let extensions = Extensions.shared
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("newtab-cross-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: source) }
        try Data(#"{"manifest_version": 3, "name": "New tab to a page", "version": "1.0", "chrome_url_overrides": {"newtab": "newtab.html"}}"#.utf8)
            .write(to: source.appendingPathComponent("manifest.json"))
        try Data(#"<!doctype html><html><head><meta charset="utf-8"><script src="newtab.js"></script></head><body></body></html>"#.utf8)
            .write(to: source.appendingPathComponent("newtab.html"))
        try Data("location.replace(\"\(site.absoluteString)\");".utf8)
            .write(to: source.appendingPathComponent("newtab.js"))
        let id = Crx.unpackedID(for: URL(fileURLWithPath: Crx.realPath(of: source), isDirectory: true))
        defer {
            extensions.setNewTabPage(nil)
            extensions.remove(id)
        }
        extensions.installFolder(at: source, confirm: false)
        // An install waits out WebKit's first 5.5 s (Extensions.install).
        try await until("the extension loads", timeout: 20) { extensions.contexts[id]?.overrideNewTabPageURL != nil }
        extensions.setNewTabPage(id)
        XCTAssertEqual(extensions.newTabPageID, id)

        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        // On screen, as a window's page is: what draws there is what WebKit's
        // display link serves.
        let screen = try XCTUnwrap(NSScreen.screens.first).visibleFrame
        let window = NSWindow(contentRect: NSRect(x: screen.minX, y: screen.minY, width: 320, height: 240),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.orderFrontRegardless()

        for round in 1...20 {
            browser.newTab()
            let opened = try XCTUnwrap(browser.active)
            XCTAssertNotNil(opened.address.flatMap(Browser.extensionHost(of:)), "round \(round): ⌘T shows the extension's page")
            window.contentView = opened.web
            try await until("round \(round): the tab goes on to the site") {
                guard let tab = browser.active, tab !== opened else { return false }
                return tab.built?.url?.host == site.host && tab.built?.isLoading == false
            }
            let landed = try XCTUnwrap(browser.active)
            window.contentView = landed.web
            XCTAssertNil(landed.address.flatMap(Browser.extensionHost(of:)))
            // A few frames of the site, then ⌘W, as a person would.
            try await Task.sleep(for: .milliseconds(150))
            browser.close(landed)
        }
        // ⌘T and ⌘W again at once, closing the tab at any moment of the swap.
        for _ in 1...30 {
            browser.newTab()
            window.contentView = browser.active?.web
            try await Task.sleep(for: .milliseconds(Int.random(in: 0...80)))
            window.contentView = browser.active?.web
            try await Task.sleep(for: .milliseconds(Int.random(in: 0...40)))
            if let tab = browser.active { browser.close(tab) }
        }
        // The display link keeps firing after the last swap.
        try await Task.sleep(for: .seconds(1))
    }

    /// The view a swap let go of stays until the grace is up and is let go
    /// of then, by Lun: never freed inside one of WebKit's own callbacks
    /// that held it last, which is where the process died (#451).
    func testAViewASwapLetGoOfIsHeldThroughTheGrace() async throws {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        let tab = Tab(configuration: Web.configuration(space: browser.spaceID))
        browser.prepare(tab)
        browser.insert(tab, at: browser.tabs.count)
        weak let old = tab.web
        XCTAssertNotNil(old)
        browser.replace(tab, going: URL(string: "https://signin.example/")!)
        XCTAssertFalse(browser.tabs.contains { $0 === tab }, "The tab should have been swapped for a new one")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNotNil(old, "Let go of at once, whatever held it last would free it")
        try await Task.sleep(for: .seconds(Web.heldGrace + 0.5))
        if let old { XCTAssertTrue(Web.closed(old), "Still held after the grace, its page is closed") }
    }

    private func until(_ what: String, timeout: TimeInterval = 15, _ check: () async -> Bool) async throws {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if await check() { return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTFail("timed out waiting: \(what)")
        throw CancellationError()
    }
}
