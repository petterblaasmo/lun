import AppKit
import SwiftUI
import WebKit
import XCTest
@testable import Search

/// A tab's menu says what its page holds in memory, under Put to Sleep, and
/// says nothing for a tab with no page. The menu is built, never shown.
@MainActor
final class TabMemoryLineTests: XCTestCase {
    private var browser: Browser!

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        browser = Browser(record: WindowRecord())
    }

    override func tearDown() {
        Heavy.weighs = nil
        browser.closeAll()
        browser = nil
    }

    private func tab(sharing opener: Search.Tab? = nil) -> Search.Tab {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = opener?.web.configuration.websiteDataStore ?? .nonPersistent()
        // One pool for both, or macOS 26's WebKit refuses with an exception.
        if let opener {
            configuration.processPool = opener.web.configuration.processPool
            configuration.setValue(opener.web, forKey: "relatedWebView")
        }
        let tab = Search.Tab(configuration: configuration)
        tab.setAddressOptimistically(URL(string: "https://example.com/")!)
        browser.prepare(tab)
        browser.insert(tab, at: browser.tabs.count)
        return tab
    }

    /// The tab's page, come in.
    private func load(_ tab: Search.Tab) async throws {
        tab.web.loadHTMLString("<title>Loaded</title>", baseURL: tab.address)
        for _ in 0..<100 where tab.web.isLoading || tab.web.title != "Loaded" { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertNotNil(Stuck.process(of: tab.web))
    }

    @available(macOS 14.4, *)
    private func items(for tab: Search.Tab) -> [NSMenuItem] {
        let menu = NSHostingMenu(rootView: TabMenu(browser: browser, tab: tab, close: {}))
        menu.update()
        return menu.items
    }

    func testWhatItSays() {
        let megabyte: UInt64 = 1 << 20
        XCTAssertEqual(Heavy.line(for: 640 * megabyte, others: 0), "Holds 640 MB")
        XCTAssertEqual(Heavy.line(for: 640 * megabyte + 300_000, others: 0), "Holds 640 MB", "whole megabytes")
        XCTAssertEqual(Heavy.line(for: 2048 * megabyte, others: 0), "Holds 2 GB")
        XCTAssertEqual(Heavy.line(for: 640 * megabyte, others: 1), "Holds 640 MB, shared with another tab")
        XCTAssertEqual(Heavy.line(for: 640 * megabyte, others: 2), "Holds 640 MB, shared with 2 tabs")
    }

    func testTheMenuSaysItUnderPutToSleep() throws {
        guard #available(macOS 14.4, *) else { throw XCTSkip("NSHostingMenu needs macOS 14.4") }
        Heavy.weighs = { _ in 640 << 20 }
        let page = tab()
        XCTAssertFalse(items(for: page).contains { $0.title.hasPrefix("Holds") }, "no page yet")
        _ = page.web
        for noisy in [false, true] {
            page.noisy = noisy
            let shown = items(for: page), titles = shown.map(\.title)
            let at = try XCTUnwrap(titles.firstIndex(of: "Put to Sleep"), "\(titles)")
            XCTAssertEqual(Array(titles[(at + 1)...].prefix(noisy ? 2 : 1)), (noisy ? ["Awake: playing sound"] : []) + ["Holds 640 MB"])
            XCTAssertEqual(shown.first { $0.title == "Holds 640 MB" }?.isEnabled, false, "a line to read, not to choose")
        }
        page.noisy = false
        // On screen as well: it holds what it holds.
        browser.select(page)
        XCTAssertTrue(items(for: page).contains { $0.title == "Holds 640 MB" })
    }

    func testNothingForATabWithNoPage() async throws {
        Heavy.weighs = { _ in 640 << 20 }
        let blank = Search.Tab(configuration: WKWebViewConfiguration())
        _ = blank.web
        XCTAssertNil(Heavy.menuLine(for: blank), "its view is only warm for where it goes")

        let page = tab()
        try await load(page)
        XCTAssertNotNil(Heavy.menuLine(for: page))
        page.sleep(picture: nil)
        XCTAssertTrue(page.asleep)
        XCTAssertNil(Heavy.menuLine(for: page))
    }

    /// Real pages: a process of its own, then one two pages share.
    func testAProcessSharedSaysSo() async throws {
        let page = tab()
        try await load(page)
        let alone = try XCTUnwrap(Heavy.menuLine(for: page))
        XCTAssertFalse(alone.contains("shared"), alone)

        let opened = tab(sharing: page)
        try await load(opened)
        XCTAssertEqual(Stuck.process(of: opened.web), Stuck.process(of: page.web))
        for one in [page, opened] {
            let line = try XCTUnwrap(Heavy.menuLine(for: one))
            XCTAssertTrue(line.hasSuffix(", shared with another tab"), line)
        }

        browser.close(opened)
        let left = try XCTUnwrap(Heavy.menuLine(for: page))
        XCTAssertFalse(left.contains("shared"), "closed, its view is still there a moment, and isn't counted: \(left)")
    }
}
