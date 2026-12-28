import AppKit
import WebKit
import XCTest
@testable import Search

/// A tab of yours on a dev server, recorded as an agent's headless page is
/// (DevTabRecorder): from its first request, while agents may use Lun or
/// its site is in Developer Mode, and never any other site, a private tab
/// or the bench's.
@MainActor
final class DevTabRecorderTests: XCTestCase {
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
            "/logs": .init(type: "text/html; charset=utf-8", body: """
            <!doctype html><title>logs</title><script>
              console.log('dev server says %s', 'hello');
              fetch('/missing');
            </script>
            """),
        ])
    }

    override func tearDown() async throws {
        DevMode.shared.localOverride = false
        DevTabRecorder.shared.set(false, tabs: [])
        DevMode.shared.localOverride = nil
        server = nil
        try await super.tearDown()
    }

    func testOnlySitesOnThisMac() {
        for local in ["http://localhost:3000/", "http://127.0.0.1:5173/a", "http://[::1]:8080/", "http://app.localhost/",
                      "https://shop.test/", "http://0.0.0.0:3000/"] {
            XCTAssertTrue(DevServer.matches(URL(string: local)), local)
        }
        for other in ["https://example.com/", "http://192.168.1.4:3000/", "http://nas.local/", "file:///tmp/a.html",
                      "http://localhost.example.com/", "about:blank"] {
            XCTAssertFalse(DevServer.matches(URL(string: other)), other)
        }
        XCTAssertFalse(DevServer.matches(nil))
    }

    func testNeverPrivateOrTheBenchs() {
        let local = URL(string: "http://localhost:3000/")
        XCTAssertTrue(DevTabRecorder.records(Tab(), going: local))
        XCTAssertFalse(DevTabRecorder.records(Tab(shy: true), going: local))
        XCTAssertFalse(DevTabRecorder.records(Tab(bench: true), going: local))
        XCTAssertFalse(DevTabRecorder.records(Tab(), going: URL(string: "https://example.com/")))
    }

    func testOffWhileAgentsAndDeveloperModeAreOff() throws {
        let (browser, tab) = makeTab()
        defer { browser.closeAll() }
        DevMode.shared.localOverride = false
        DevTabRecorder.shared.set(false, tabs: [])
        DevTabRecorder.shared.going(tab, tab.web, to: URL(string: "http://localhost:3000/"))
        XCTAssertFalse(DevTabRecorder.shared.recording(tab.id))
    }

    func testRecordedFromTheFirstRequestAndLetGoForAnotherSite() async throws {
        let (browser, tab) = makeTab()
        defer { browser.closeAll() }
        DevTabRecorder.shared.set(true, tabs: [])
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(server.port)/logs"))
        tab.web.load(URLRequest(url: url))
        _ = try await until { DevTabRecorder.shared.recording(tab.id) ? true : nil }

        let messages = try await until { () -> [[String: Any]]? in
            guard let inspector = DevTabRecorder.shared.inspector(for: tab) else { return nil }
            let out = await Self.ask(inspector, "return await lunAgent.consoleMessages({});")
            let list = out?["messages"] as? [[String: Any]] ?? []
            return list.contains { ($0["text"] as? String)?.contains("dev server says hello") == true } ? list : nil
        }
        XCTAssertFalse(messages.isEmpty)

        let requests = try await until { () -> [[String: Any]]? in
            guard let inspector = DevTabRecorder.shared.inspector(for: tab) else { return nil }
            let out = await Self.ask(inspector, "return await lunAgent.networkRequests({});")
            let list = out?["requests"] as? [[String: Any]] ?? []
            let urls = list.compactMap { $0["url"] as? String }
            return urls.contains { $0.hasSuffix("/logs") } && urls.contains { $0.hasSuffix("/missing") } ? list : nil
        }
        XCTAssertFalse(requests.isEmpty, "the document itself is recorded")

        DevTabRecorder.shared.going(tab, tab.web, to: URL(string: "https://example.com/"))
        XCTAssertFalse(DevTabRecorder.shared.recording(tab.id), "another site is never recorded")
    }

    func testDeveloperModeRecordsWithoutAgents() async throws {
        let (browser, tab) = makeTab()
        defer { browser.closeAll() }
        let url = try XCTUnwrap(URL(string: "http://localhost:3000/"))
        DevMode.shared.localOverride = true
        DevTabRecorder.shared.set(false, tabs: [])
        DevTabRecorder.shared.going(tab, tab.web, to: url)
        XCTAssertTrue(DevTabRecorder.shared.recording(tab.id), "a site on this Mac, in Developer Mode")

        // Turned off for the site (the bar's ×, the site card): let go.
        tab.setAddressOptimistically(url)
        DevMode.shared.set(false, for: url, shy: false)
        defer { DevMode.shared.set(true, for: url, shy: false) }
        _ = try await until { DevTabRecorder.shared.recording(tab.id) ? nil : true }

        // With agents on, recorded all the same.
        DevTabRecorder.shared.set(true, tabs: [tab])
        XCTAssertTrue(DevTabRecorder.shared.recording(tab.id))
    }

    func testRecordedAgainAfterLettingGo() async throws {
        // WebKit makes the inspector's page afresh for a page it was
        // connected to before, a few seconds after: the new one records as
        // the first did, from the next load once it answers.
        let (browser, tab) = makeTab()
        defer { browser.closeAll() }
        DevTabRecorder.shared.set(true, tabs: [])
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(server.port)/logs"))
        tab.web.load(URLRequest(url: url))
        // The page waits a second at most for its recorder, which then counts
        // from the next load (DevTabRecorder.going): on a busy Mac it can miss
        // the first one, so the page is loaded again once it answers.
        var retry = Date().addingTimeInterval(4)
        guard (try? await until(within: 30, { () -> LabTally? in
            if let tally = await Self.tally(tab), tally.total > 0 { return tally }
            if Date() > retry, DevTabRecorder.shared.inspector(for: tab) != nil {
                retry = Date().addingTimeInterval(4)
                tab.web.reload()
            }
            return nil
        })) != nil else {
            return XCTFail("never recorded the first time")
        }

        DevTabRecorder.shared.going(tab, tab.web, to: URL(string: "https://example.com/"))
        XCTAssertFalse(DevTabRecorder.shared.recording(tab.id))
        try await Task.sleep(nanoseconds: 500_000_000)
        DevTabRecorder.shared.going(tab, tab.web, to: url)
        tab.web.load(URLRequest(url: url))
        guard (try? await until(within: 20, { DevTabRecorder.shared.inspector(for: tab) })) != nil else {
            return XCTFail("its inspector never answered again")
        }
        tab.web.reload()
        let again = try? await until { await Self.tally(tab).flatMap { $0.errors + $0.failed > 0 ? $0 : nil } }
        XCTAssertNotNil(again, "recorded again from its next load; recording: \(DevTabRecorder.shared.recording(tab.id)), ready: \(DevTabRecorder.shared.inspector(for: tab) != nil)")
    }

    func testWebInspectorOpenedOverAClosedOneIsLeftUp() async throws {
        // The status line asks the recorder each second. Finding an
        // inspector it wasn't in, it closed yours and connected its own,
        // which came up in its place (issue 1742).
        let (browser, tab) = makeTab()
        defer { browser.closeAll() }
        DevTabRecorder.shared.set(true, tabs: [])
        tab.web.load(URLRequest(url: try XCTUnwrap(URL(string: "http://127.0.0.1:\(server.port)/logs"))))
        let recorder = try await until(within: 30) { DevTabRecorder.shared.inspector(for: tab) }
        let link = try XCTUnwrap(DeveloperInspectorLink(tab.web))
        // Closed, as a developer tools package closes it on its way out.
        link.close()
        let frontend = try await openWebInspector(tab.web, link)
        defer { link.close() }

        for _ in 0..<10 {
            _ = await Self.ask(recorder, "return lunAgent.tally();")
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertTrue(link.visible, "still up")
        let kept = try? await frontend.evaluateJavaScript("window.openedByYou === true") as? Bool
        XCTAssertEqual(kept, true, "and the one that was opened, not another")
    }

    func testConnectingPutsWebInspectorAwayForGood() async throws {
        // What a developer tools package does as it opens over Web Inspector:
        // that closed, and came up again by itself (issue 1742).
        let (browser, tab) = makeTab()
        defer { browser.closeAll() }
        tab.web.load(URLRequest(url: try XCTUnwrap(URL(string: "http://127.0.0.1:\(server.port)/logs"))))
        let link = try XCTUnwrap(DeveloperInspectorLink(tab.web))
        _ = try await openWebInspector(tab.web, link)
        defer { link.close() }

        // Asked again a second later, as the tab's recorder asks.
        for _ in 0..<2 {
            link.connect()
            for _ in 0..<50 {
                XCTAssertFalse(link.visible, "Web Inspector came back up")
                try await Task.sleep(nanoseconds: 20_000_000)
            }
        }
        XCTAssertNotNil(link.frontend(besides: tab.web), "connected, without its window")
    }

    func testTurnedOffClosesEveryInspector() {
        let (browser, tab) = makeTab()
        defer { browser.closeAll() }
        DevTabRecorder.shared.set(true, tabs: [])
        DevTabRecorder.shared.going(tab, tab.web, to: URL(string: "http://localhost:3000/"))
        XCTAssertTrue(DevTabRecorder.shared.recording(tab.id))
        DevMode.shared.localOverride = false
        tab.setAddressOptimistically(URL(string: "http://localhost:3000/")!)
        DevTabRecorder.shared.set(false, tabs: [])
        XCTAssertFalse(DevTabRecorder.shared.recording(tab.id))
    }

    // MARK: -

    private func makeTab() -> (Browser, Tab) {
        let browser = Browser(record: WindowRecord())
        browser.welcoming = false
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let tab = Tab(configuration: configuration)
        browser.prepare(tab)
        browser.insert(tab, at: browser.tabs.count)
        _ = tab.web
        return (browser, tab)
    }

    /// Web Inspector opened on the page as View › Developer › Web Inspector does, its
    /// own page marked once it is up. Its window is never seen (NoWindows).
    private func openWebInspector(_ web: WKWebView, _ link: DeveloperInspectorLink) async throws -> WKWebView {
        let inspector = try XCTUnwrap(web.perform(NSSelectorFromString("_inspector"))?.takeUnretainedValue() as? NSObject)
        inspector.perform(NSSelectorFromString("show"))
        return try await until(within: 30) {
            guard link.visible, let page = link.frontend(besides: web),
                  (try? await page.evaluateJavaScript("window.openedByYou = true")) as? Bool == true else { return nil }
            return page
        }
    }

    /// What the Agent Lab's status line counts, from the tab's recorder.
    private static func tally(_ tab: Tab) async -> LabTally? {
        guard let inspector = DevTabRecorder.shared.inspector(for: tab),
              let counts = await ask(inspector, "return lunAgent.tally();") else { return nil }
        return LabTally(errors: counts["errors"] as? Int ?? 0, failed: counts["failed"] as? Int ?? 0, total: counts["total"] as? Int ?? 0)
    }

    private static func ask(_ inspector: AgentInspector, _ body: String) async -> [String: Any]? {
        await withCheckedContinuation { done in
            inspector.call(body) { result in done.resume(returning: (try? result.get()) as? [String: Any]) }
        }
    }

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
