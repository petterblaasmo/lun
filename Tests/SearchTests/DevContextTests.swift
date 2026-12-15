import AppKit
import WebKit
import XCTest
@testable import Search

/// What dev_context and `lun context` say (AgentControl.devContext): your
/// dev tabs, the one you are looking at first, and what went wrong in each
/// since its last load — never another site's tab or a private one.
@MainActor
final class DevContextTests: XCTestCase {
    private var server: LocalPageServer!
    private var browser: Browser?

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
            <!doctype html><title>The app</title><script>
              console.error('chat config missing');
              fetch('/api/chat-config');
            </script>
            """),
        ])
    }

    override func tearDown() async throws {
        DevTabRecorder.shared.set(false, tabs: [])
        if let browser {
            browser.closeAll()
            if Browsers.all.contains(where: { $0 === browser }) { Browsers.discard(browser) }
        }
        browser = nil
        server = nil
        try await super.tearDown()
    }

    func testYourDevTabsAndWhatWentWrongInThem() async throws {
        let browser = Browser(record: WindowRecord())
        self.browser = browser
        browser.welcoming = false
        Browsers.register(browser)
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        func tab() -> Tab {
            let tab = Tab(configuration: configuration)
            browser.prepare(tab)
            browser.insert(tab, at: browser.tabs.count)
            _ = tab.web
            return tab
        }
        let dev = tab()
        let other = tab()
        other.setAddressOptimistically(URL(string: "https://example.com/")!)
        DevTabRecorder.shared.set(true, tabs: [])
        dev.web.load(URLRequest(url: try XCTUnwrap(URL(string: "http://127.0.0.1:\(server.port)/app"))))

        // The page waits a second at most for its recorder, which then counts
        // from the next load (DevTabRecorder.going): on a busy Mac it can miss
        // the first one, so the page is loaded again once it answers.
        var again = Date().addingTimeInterval(4)
        let row = try await until(within: 30) { () -> [String: Any]? in
            if Date() > again, DevTabRecorder.shared.inspector(for: dev) != nil {
                again = Date().addingTimeInterval(4)
                dev.web.reload()
            }
            let out = await Self.context()
            // Its title can come after what went wrong in it.
            guard let rows = out["devTabs"] as? [[String: Any]], rows.count == 1, let row = rows.first,
                  (row["errors"] as? [[String: Any]])?.isEmpty == false, (row["failed"] as? [[String: Any]])?.isEmpty == false,
                  row["title"] as? String == "The app"
            else { return nil }
            return row
        }
        XCTAssertEqual(row["url"] as? String, "http://127.0.0.1:\(server.port)/app")
        XCTAssertEqual(row["title"] as? String, "The app")
        XCTAssertNil(row["page"], "no handle without a session")
        let errors = try XCTUnwrap(row["errors"] as? [[String: Any]])
        XCTAssertTrue(errors.contains { ($0["text"] as? String)?.contains("chat config missing") == true }, "\(errors)")
        XCTAssertTrue(errors.allSatisfy { Set($0.keys).isSubset(of: ["text", "url", "line", "column"]) }, "only what says where")
        let failed = try XCTUnwrap(row["failed"] as? [[String: Any]])
        XCTAssertTrue(failed.contains { ($0["url"] as? String)?.hasSuffix("/api/chat-config") == true && $0["status"] as? Int == 404 },
                      "\(failed)")
        XCTAssertTrue(failed.allSatisfy { Set($0.keys).isSubset(of: ["method", "url", "status", "error"]) })
    }

    func testNothingWithoutADevTab() async {
        let out = await Self.context()
        XCTAssertEqual((out["devTabs"] as? [[String: Any]])?.count, 0)
    }

    // MARK: -

    private static func context() async -> [String: Any] {
        await withCheckedContinuation { done in AgentControl.shared.devContext(nil) { done.resume(returning: $0) } }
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
