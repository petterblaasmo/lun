import AppKit
import WebKit
import XCTest
@testable import Search

/// A feed and JSON in a tab (DataPages.swift): only their documents get the
/// script, Reading Mode leaves them alone, the box is remembered, and Save
/// Page As… keeps the file itself.
@MainActor
final class DataPagesTabTests: XCTestCase {
    private var server: LocalPageServer!
    private var browser: Browser?

    private static let answer = "{\"id\":12345678901234567890,\"items\":[1.0,\"two\"]}"
    private static let feed = "<rss version=\"2.0\"><channel><title>Made up</title></channel></rss>"

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        server = try LocalPageServer([
            "/answer.json": .init(type: "application/json", body: Self.answer),
            "/feed": .init(type: "application/rss+xml", body: Self.feed),
            "/page": .init(type: "text/html; charset=utf-8", body: "<!doctype html><title>A page</title><p>Words</p>"),
        ])
    }

    override func tearDown() async throws {
        Store.settings.removeObject(forKey: "data.pretty.near")
        if let browser {
            browser.closeAll()
            if Browsers.all.contains(where: { $0 === browser }) { Browsers.discard(browser) }
        }
        browser = nil
        server.stop()
        server = nil
        try await super.tearDown()
    }

    func testOnlyAFileOfDataIsDrawnAndSavedAsItself() async throws {
        let tab = makeTab()

        // This Mac's: set out from the start.
        try await go(tab, "/answer.json")
        XCTAssertEqual(tab.showsData, .json)
        let text = try await string(tab, "document.querySelector('.tree').textContent")
        XCTAssertEqual(text.filter { !$0.isWhitespace }, Self.answer)
        let json = try await saved(tab)
        XCTAssertEqual(json.name, "answer.json")
        XCTAssertEqual(json.text, Self.answer)
        let read = await withCheckedContinuation { done in tab.toggleReader { done.resume(returning: $0) } }
        XCTAssertFalse(read, "nothing for Reading Mode")
        XCTAssertFalse(tab.reader)

        // Unticked, and the next one starts so too.
        _ = try await string(tab, "(document.querySelector('input').click(), '')")
        try await until { !DataPages.startsPretty(self.server.url("/answer.json"), shy: false) }
        try await go(tab, "/feed")
        XCTAssertEqual(tab.showsData, .xml)
        XCTAssertFalse(SiteCard.reads(tab), "no Reading Mode in the site card: there is no article to find")
        let feed = try await saved(tab)
        XCTAssertEqual(feed.name, "feed.xml")
        XCTAssertEqual(feed.text, Self.feed)
        try await go(tab, "/answer.json")
        let ticked = try await string(tab, "String(document.querySelector('input').checked)")
        XCTAssertEqual(ticked, "false")

        // An ordinary page is given nothing.
        try await go(tab, "/page")
        XCTAssertNil(tab.showsData)
        XCTAssertTrue(SiteCard.reads(tab))
        let own = try await string(tab, "typeof window.__lunData + document.adoptedStyleSheets.length")
        XCTAssertEqual(own, "undefined0")
        let scripts = tab.web.configuration.userContentController.userScripts
        XCTAssertFalse(scripts.contains { $0.source.contains("__lunData.draw") })

        // Back to the file, which WebKit may keep as it was drawn.
        tab.web.goBack()
        try await until { tab.showsData == .json }
        let back = try await string(tab, "document.querySelector('pre').textContent")
        XCTAssertEqual(back, Self.answer)
    }

    // MARK: -

    private func makeTab() -> Search.Tab {
        let browser = Browser(record: WindowRecord())
        self.browser = browser
        browser.welcoming = false
        Browsers.register(browser)
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let tab = Search.Tab(configuration: configuration)
        browser.prepare(tab)
        browser.insert(tab, at: browser.tabs.count)
        tab.web.frame = NSRect(x: 0, y: 0, width: 700, height: 500)
        return tab
    }

    private func go(_ tab: Search.Tab, _ path: String) async throws {
        let url = server.url(path)
        tab.web.load(URLRequest(url: url))
        try await until {
            guard tab.web.url == url, !tab.web.isLoading,
                  let busy = try? await self.string(tab, "String(!!(window.__lunData && window.__lunData.busy))") else { return false }
            return busy == "false"
        }
    }

    /// Saved as from the panel of a page that was still to become this one:
    /// the name changes with it.
    private func saved(_ tab: Search.Tab) async throws -> (name: String, text: String) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Search-Data-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let browser = try XCTUnwrap(self.browser)
        let worked = await withCheckedContinuation { done in
            browser.savePage(tab, to: folder.appendingPathComponent("Page.webarchive")) { done.resume(returning: $0) }
        }
        XCTAssertTrue(worked)
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
        return (file.lastPathComponent, try String(contentsOf: file, encoding: .utf8))
    }

    private func string(_ tab: Search.Tab, _ js: String) async throws -> String {
        let value = try await tab.web.callAsyncJavaScript("return (\(js));", arguments: [:], in: nil, contentWorld: Web.world)
        return try XCTUnwrap(value as? String)
    }

    private func until(_ check: () async -> Bool) async throws {
        let limit = Date().addingTimeInterval(20)
        while Date() < limit {
            if await check() { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        throw NSError(domain: "DataPagesTabTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "never came"])
    }
}
