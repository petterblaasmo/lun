import AppKit
import WebKit
import XCTest
@testable import Search

/// Developer Mode's panel (DevPanel): what went wrong in a dev tab since it
/// last loaded, its console and its requests, from the tab's recorder.
@MainActor
final class DevPanelTests: XCTestCase {
    private var server: LocalPageServer!

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        server = try LocalPageServer([
            "/app": .init(type: "text/html; charset=utf-8", body: """
            <!doctype html><title>app</title><script>
              console.log('hello from the app');
              console.warn('careful');
              console.error('chat config missing');
              fetch('/api/chat-config');
            </script>
            """),
        ])
    }

    override func tearDown() async throws {
        DevTabRecorder.shared.set(false, tabs: [])
        server = nil
        try await super.tearDown()
    }

    func testRowsSayWhatAndWhere() {
        let error = DevPanel.message(["n": 4, "level": "error", "text": "boom", "url": "http://localhost:3000/src/app.js", "line": 12])
        XCTAssertEqual(error, DevPanel.Row(id: 4, mark: "error", text: "boom", detail: "app.js:12", bad: true, warns: false))
        XCTAssertEqual(error?.copied, "error boom app.js:12")
        XCTAssertNil(DevPanel.message(["n": 5, "level": "info", "source": "navigation", "text": "Navigated to …"]),
                     "a navigation is the line between loads, not a message")
        let failed = DevPanel.request(["n": 6, "method": "GET", "url": "http://localhost:3000/api/me?x=1", "status": 404, "ms": 18.4,
                                       "state": "finished"])
        XCTAssertEqual(failed, DevPanel.Row(id: 6, mark: "GET", text: "/api/me?x=1", detail: "404 · 18 ms", bad: true, warns: false))
        let elsewhere = DevPanel.request(["n": 7, "method": "POST", "url": "https://api.example.com/v1", "state": "failed",
                                          "error": "cancelled"])
        XCTAssertEqual(elsewhere?.text, "api.example.com/v1", "another site's request keeps its host")
        XCTAssertEqual(elsewhere?.detail, "cancelled")
        XCTAssertEqual(elsewhere?.bad, true)
    }

    func testEachKindFromTheRecorder() async throws {
        let browser = Browser(record: WindowRecord())
        browser.welcoming = false
        defer { browser.closeAll() }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let tab = Tab(configuration: configuration)
        browser.prepare(tab)
        browser.insert(tab, at: browser.tabs.count)
        _ = tab.web
        DevTabRecorder.shared.set(true, tabs: [])
        tab.web.load(URLRequest(url: try XCTUnwrap(URL(string: "http://127.0.0.1:\(server.port)/app"))))

        let panel = DevPanel()
        // The page waits a second at most for its recorder, which then counts
        // from the next load (DevTabRecorder.going): on a busy Mac it can miss
        // the first one, so the page is loaded again once it answers.
        var again = Date().addingTimeInterval(4)
        let problems = try await until(within: 30) { () -> [DevPanel.Row]? in
            await panel.load(tab, .problems)
            if panel.rows.contains(where: { $0.mark == "GET" }), panel.rows.contains(where: { $0.text.contains("chat config missing") }) {
                return panel.rows
            }
            if Date() > again, DevTabRecorder.shared.inspector(for: tab) != nil {
                again = Date().addingTimeInterval(4)
                tab.web.reload()
            }
            return nil
        }
        XCTAssertTrue(problems.allSatisfy(\.bad), "only errors and failed requests: \(problems)")
        XCTAssertFalse(problems.contains { $0.text.contains("hello") || $0.text.contains("careful") })
        XCTAssertEqual(problems.map(\.id), problems.map(\.id).sorted(), "in the order they happened")

        await panel.load(tab, .console)
        XCTAssertTrue(panel.rows.contains { $0.text.contains("hello from the app") && !$0.bad })
        XCTAssertTrue(panel.rows.contains { $0.text.contains("careful") && $0.warns })
        XCTAssertFalse(panel.rows.contains { $0.mark == "GET" }, "no requests in the console")

        await panel.load(tab, .network)
        XCTAssertTrue(panel.rows.contains { $0.text == "/app" && !$0.bad }, "the document itself: \(panel.rows)")
        XCTAssertTrue(panel.rows.contains { $0.text == "/api/chat-config" && $0.bad })
        XCTAssertTrue(panel.rows.allSatisfy { $0.mark == "GET" })
    }

    func testNotRecordedSaysSo() async {
        let tab = Tab()
        let panel = DevPanel()
        await panel.load(tab, .problems)
        XCTAssertFalse(panel.recorded)
        XCTAssertTrue(panel.rows.isEmpty)
    }

    func testOpenedForOneTab() {
        let one = Tab(), other = Tab(), web = Tab()
        one.restore(url: URL(string: "http://localhost:3000/")!, title: "One")
        other.restore(url: URL(string: "http://localhost:3000/other")!, title: "Other")
        web.restore(url: URL(string: "https://example.com/")!, title: "Web")
        let before = DevMode.shared.localOverride
        DevMode.shared.localOverride = true
        defer {
            DevMode.shared.show(nil, for: one)
            DevMode.shared.localOverride = before
        }
        DevMode.shared.show(.network, for: one)
        XCTAssertEqual(DevMode.shared.panel(for: one), .network)
        XCTAssertNil(DevMode.shared.panel(for: other))
        XCTAssertEqual(DevFoot.room(one), DevStatusLine.height + DevPanel.height)
        XCTAssertEqual(DevFoot.room(other), DevStatusLine.height)
        XCTAssertEqual(DevFoot.room(web), 0, "no foot, no room")
    }

    // MARK: -

    private struct NeverCame: Error { let what: String }

    private func until<T>(within seconds: TimeInterval = 15, _ check: () async -> T?) async throws -> T {
        let limit = Date().addingTimeInterval(seconds)
        while Date() < limit {
            if let found = await check() { return found }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw NeverCame(what: "\(T.self)")
    }
}
