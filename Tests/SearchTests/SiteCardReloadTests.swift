import AppKit
import WebKit
import XCTest
@testable import Search

/// Site Information's lines that load the page again, Block Ads and Trackers
/// and Clear Cookies and Site Data, ask first when something was typed in it
/// and not sent, as moving the tab to another space does. Nothing typed:
/// at once, as before. No window is put up, and Ask answers for itself.
@MainActor
final class SiteCardReloadTests: XCTestCase {
    private var browser: Browser!
    private var server: LocalPageServer!
    private let host = "127.0.0.1"

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        browser = Browser(record: WindowRecord())
        browser.welcoming = false
        server = try LocalPageServer(["/": .init(type: "text/html", body: """
            <!doctype html><title>Form</title><form><textarea></textarea></form>
            <script>document.cookie = 'fixture=1; max-age=600'</script>
            """)])
        Ask.testing = false
        Ask.asked = []
    }

    override func tearDown() async throws {
        Shield.shared.pause(host, false)
        Ask.testing = nil
        Ask.asked = []
        server.stop()
        browser.closeAll()
        browser = nil
    }

    private var loads: Int { server.requests.filter { $0 == "/" }.count }

    private func until(_ what: String, _ done: () -> Bool) async throws {
        let end = Date().addingTimeInterval(20)
        while !done() {
            guard Date() < end else {
                throw NSError(domain: "SiteCardReloadTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "never: \(what)"])
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func form(typed: Bool) async throws -> Search.Tab {
        let tab = browser.open(server.url("/"), foreground: true)
        try await until("the form") { tab.title == "Form" && !tab.loading }
        if typed {
            _ = try await tab.web.evaluateJavaScript("""
                document.querySelector('textarea').focus();
                document.execCommand('insertText', false, 'half an answer'); 0
                """)
            // The page says so on its own; asked too soon, it has no draft.
            try await until("a draft") { !tab.web.draftFrames.isEmpty }
        }
        return tab
    }

    private func words(_ tab: Search.Tab) async throws -> String? {
        try await tab.web.evaluateJavaScript("document.querySelector('textarea').value") as? String
    }

    func testNothingTypedTurnsTheBlockerAtOnce() async throws {
        let tab = try await form(typed: false)
        var turned = false
        browser.block(false, on: host, reloading: tab, then: { turned = true })
        XCTAssertTrue(turned, "in the same turn: the switch moves under the press")
        XCTAssertTrue(Shield.shared.isPaused(on: host))
        try await until("loaded again") { self.loads == 2 }
        XCTAssertEqual(Ask.asked, [])
    }

    func testCancelLeavesTheBlockerThePageAndTheWords() async throws {
        let tab = try await form(typed: true)
        var turned = false, asking = false
        browser.block(false, on: host, reloading: tab, asking: { asking = true }, then: { turned = true })
        try await until("asked") { !Ask.asked.isEmpty }
        XCTAssertEqual(Ask.asked, ["Reload Page?"])
        XCTAssertTrue(asking, "the card goes before the question")
        XCTAssertFalse(turned, "the switch stays where it was")
        XCTAssertFalse(Shield.shared.isPaused(on: host))
        let kept = try await words(tab)
        XCTAssertEqual(kept, "half an answer")
        XCTAssertEqual(loads, 1)
    }

    func testReloadTurnsItAndLoadsThePageAgain() async throws {
        let tab = try await form(typed: true)
        Ask.testing = true
        var turned = false
        browser.block(false, on: host, reloading: tab, then: { turned = true })
        try await until("loaded again") { self.loads == 2 }
        XCTAssertEqual(Ask.asked, ["Reload Page?"], "asked once")
        XCTAssertTrue(turned)
        XCTAssertTrue(Shield.shared.isPaused(on: host))
    }

    /// Sent, and its form taken off the page: nothing left to lose.
    func testAFormSentAndGoneIsNotAskedAbout() async throws {
        let tab = try await form(typed: true)
        _ = try await tab.web.evaluateJavaScript("document.querySelector('form').remove(); 0")
        browser.block(false, on: host, reloading: tab)
        try await until("loaded again") { self.loads == 2 }
        XCTAssertEqual(Ask.asked, [])
    }

    func testClearingTheSitesDataAsksBeforeAnythingIsCleared() async throws {
        let tab = try await form(typed: true)
        browser.clearSiteData(of: tab)
        try await until("asked") { !Ask.asked.isEmpty }
        XCTAssertEqual(Ask.asked, ["Clear Site Data?"])
        // Long enough for what it would have done to show.
        try await Task.sleep(for: .milliseconds(300))
        let cookie = try await tab.web.evaluateJavaScript("document.cookie") as? String
        XCTAssertEqual(cookie, "fixture=1", "still signed in")
        let kept = try await words(tab)
        XCTAssertEqual(kept, "half an answer")
        XCTAssertEqual(loads, 1)

        Ask.testing = true
        browser.clearSiteData(of: tab)
        try await until("loaded again") { self.loads == 2 }
    }
}
