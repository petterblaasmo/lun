import AppKit
import WebKit
import XCTest
@testable import Search

/// A page whose connection drops halfway through its document: WebKit shows
/// and runs what came, then calls didFail (not didFailProvisional) with
/// -1005. With something on it, the page stays, rather than going on under
/// "No connection."; a blank one, and one that never came, say what happened.
@MainActor
final class CutShortTests: XCTestCase {
    private var browser: Browser!
    private var servers: [LocalPageServer] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        browser = Browser(record: WindowRecord())
        browser.welcoming = false
    }

    override func tearDown() async throws {
        servers.forEach { $0.stop() }
        servers = []
        browser.closeAll()
        browser = nil
    }

    func testOnlyAPlainYesKeepsThePage() {
        XCTAssertTrue(CutShort.keepsPage(true))
        XCTAssertTrue(CutShort.keepsPage(NSNumber(value: true)))
        XCTAssertFalse(CutShort.keepsPage(false))
        XCTAssertFalse(CutShort.keepsPage(nil))
        XCTAssertFalse(CutShort.keepsPage("true"))
    }

    /// `head` and then more than is ever sent: the connection drops halfway
    /// through the rest. The second time it is asked for, a whole page.
    private func cut(_ head: String, _ rest: String) -> LocalPageServer.Page {
        let more = String(repeating: rest, count: 4000)
        return .init(type: "text/html", body: "<!doctype html><title>Cut</title>" + head + more, once: true,
                     breaksOff: head.utf8.count + more.utf8.count / 2, holds: 0.3)
    }

    private func open(_ page: LocalPageServer.Page) throws -> Search.Tab {
        let server = try LocalPageServer(["/": page])
        servers.append(server)
        let tab = browser.open(server.url("/"), foreground: true)
        tab.web.frame = NSRect(x: 0, y: 0, width: 700, height: 500)
        return tab
    }

    private func until(_ what: String, seconds: Double = 20, _ done: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !done() {
            guard Date() < end else {
                throw NSError(domain: "CutShortTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "never: \(what)"])
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// A page that stays is written down in History, as one that came whole:
    /// how the tests know it was asked, and what it answered.
    private func visits() -> Int { browser.history.visits(to: ["127.0.0.1"])["127.0.0.1"] ?? 0 }

    func testAPageWithTextStaysAndIsAPageLikeAnyOther() async throws {
        let before = visits()
        let tab = try open(cut("<h1>Here already</h1>", "<p>more</p>"))
        try await until("dropped") { tab.brokeOff }
        try await until("kept") { self.visits() > before || tab.failure != nil }
        XCTAssertNil(tab.failure)
        XCTAssertEqual(tab.failureCode, 0)
        let words = try await tab.web.evaluateJavaScript("document.body.innerText")
        XCTAssertTrue((words as? String)?.contains("Here already") == true)
        XCTAssertGreaterThan(visits(), before)

        // Reloaded, it is asked for again, and this time comes whole.
        tab.reload()
        try await until("loaded again") { tab.title == "Not found" && !tab.loading }
        XCTAssertFalse(tab.brokeOff)
        XCTAssertNil(tab.failure)
    }

    func testAPageKeptWakesAsAnyOtherDoes() async throws {
        let before = visits()
        let tab = try open(cut("<h1>Here already</h1>", "<p>more</p>"))
        try await until("dropped") { tab.brokeOff }
        try await until("kept") { self.visits() > before || tab.failure != nil }
        browser.newTab()
        tab.sleep(picture: nil)
        XCTAssertTrue(tab.asleep)
        XCTAssertTrue(tab.wake())
        try await until("awake") { tab.title == "Not found" && !tab.loading }
        XCTAssertFalse(tab.brokeOff)
        XCTAssertNil(tab.failure)
    }

    /// No words yet, but a picture, a video or a drawing in sight.
    func testAPageWithSomethingDrawnStays() async throws {
        let before = visits()
        let tab = try open(cut("<canvas width=300 height=200></canvas>", "<!-- more -->"))
        try await until("dropped") { tab.brokeOff }
        try await until("answered") { self.visits() > before || tab.failure != nil }
        XCTAssertNil(tab.failure)
    }

    /// The shell of an app whose scripts never came: nothing to see, however
    /// much there is in it.
    func testABlankPageSaysWhatHappened() async throws {
        let before = visits()
        for head in ["", "<svg style='display:none'><path d='M0 0h9'/></svg><canvas width=1 height=1></canvas><div id=app></div>"] {
            let tab = try open(cut(head, "<!-- more -->"))
            try await until("covered") { tab.failure != nil }
            XCTAssertEqual(tab.failure, "No connection.", head)
            XCTAssertEqual(tab.failureCode, NSURLErrorNetworkConnectionLost, head)
            XCTAssertNil(tab.failedAt, "it did arrive: the address is its own")
            // Try again, on it, is a reload.
            tab.reload()
            try await until("loaded again") { tab.title == "Not found" && !tab.loading }
            XCTAssertNil(tab.failure, head)
        }
        XCTAssertGreaterThan(visits(), before, "the pages that came")
    }

    func testAPageThatNeverCameSaysWhatHappened() async throws {
        let gone = try LocalPageServer([:])
        let url = gone.url("/")
        gone.stop()
        let tab = browser.open(url, foreground: true)
        try await until("covered") { tab.failure != nil }
        XCTAssertEqual(tab.failureCode, NSURLErrorCannotConnectToHost)
        XCTAssertEqual(tab.failedAt, url)
        XCTAssertFalse(tab.brokeOff, "nothing came to break off")
    }
}
