import AppKit
import WebKit
import XCTest
@testable import Search

/// What a page kept in sessionStorage, through sleep and back (KeptSession):
/// handed over whole by WebKit from macOS 26, by a script before it. Both
/// ways are walked on a later one. No window is shown.
@MainActor
final class KeptSessionTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        KeptSession.scriptOnly = false
        KeptSession.restoreInTest = nil
        try await super.tearDown()
    }

    /// Says what was there before any script of its own had run.
    private static let first = "<script>window.first = sessionStorage.getItem('step')</script>"
    private static let plain = LocalPageServer.Page(type: "text/html", body: "<!doctype html><title>Plain</title>" + first)
    /// With a frame of another site, which tells it what was there.
    private static let framed = LocalPageServer.Page(type: "text/html", body: """
        <!doctype html><title>Framed</title>\(first)
        <script>
          addEventListener('message', (e) => { window.framed = e.data });
          const frame = document.createElement('iframe');
          frame.src = 'http://localhost:' + location.port + '/frame';
          document.documentElement.append(frame);
        </script>
        """)
    private static let frame = LocalPageServer.Page(type: "text/html", body: """
        <!doctype html><script>
          parent.postMessage(sessionStorage.getItem('step') || 'nothing', '*');
          sessionStorage.setItem('step', 'framed');
        </script>
        """)

    private func string(_ script: String, in tab: Tab) async throws -> String? {
        try await tab.web.evaluateJavaScript(script) as? String
    }

    func testEverythingTheTabsSitesKeptComesBack() async throws {
        guard #available(macOS 26, *) else { throw XCTSkip("WebKit hands sessionStorage over from macOS 26") }
        _ = NSApplication.shared
        let server = try LocalPageServer(["/before": Self.plain, "/framed": Self.framed, "/frame": Self.frame])
        defer { server.stop() }
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        let tab = SleepFixture.tab(in: browser)
        // Another site first, then a page with a frame of that site: what
        // the site keeps there is apart from what it kept as the page.
        let before = try XCTUnwrap(URL(string: "http://localhost:\(server.port)/before"))
        try await SleepFixture.open(before, in: tab)
        _ = try await tab.web.evaluateJavaScript("sessionStorage.setItem('step', 'before')")
        try await SleepFixture.open(server.url("/framed"), in: tab)
        let atFirst = try await SleepFixture.value("window.framed", in: tab, until: "nothing")
        XCTAssertEqual(atFirst, "nothing")
        // More than the script's way keeps.
        let size = KeptSession.cap * 4
        _ = try await tab.web.evaluateJavaScript("""
            sessionStorage.setItem('step', 'here');
            sessionStorage.setItem('big', 'x'.repeat(\(size)));
            """)

        let outcome = await SleepFixture.sleep(tab, in: browser)
        XCTAssertEqual(outcome, "asleep")
        try await SleepFixture.wake(tab)

        let step = try await string("window.first", in: tab)
        XCTAssertEqual(step, "here", "there before the page's own first script")
        let big = try await tab.web.evaluateJavaScript("(sessionStorage.getItem('big') || '').length") as? Int
        XCTAssertEqual(big, size)
        let framed = try await SleepFixture.value("window.framed", in: tab, until: "framed")
        XCTAssertEqual(framed, "framed", "the frame of another site has its own back")
        try await SleepFixture.open(before, in: tab)
        let earlier = try await string("window.first", in: tab)
        XCTAssertEqual(earlier, "before", "and the site the tab came from")
        XCTAssertNil(tab.sleepingSession)
    }

    func testWhatThePageClearedLaterStaysCleared() async throws {
        _ = NSApplication.shared
        let server = try LocalPageServer(["/plain": Self.plain])
        defer { server.stop() }
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        for scriptOnly in [false, true] {
            KeptSession.scriptOnly = scriptOnly
            let tab = SleepFixture.tab(in: browser)
            try await SleepFixture.open(server.url("/plain"), in: tab)
            _ = try await tab.web.evaluateJavaScript("sessionStorage.setItem('step', 'draft')")
            let outcome = await SleepFixture.sleep(tab, in: browser)
            XCTAssertEqual(outcome, "asleep")
            XCTAssertEqual(tab.sleepingSession?.holds("draft"), true)
            try await SleepFixture.wake(tab)
            let back = try await string("window.first", in: tab)
            XCTAssertEqual(back, "draft", "by script: \(scriptOnly)")
            XCTAssertNil(tab.sleepingSession)

            _ = try await tab.web.evaluateJavaScript("sessionStorage.clear()")
            try await SleepFixture.open(server.url("/plain"), in: tab)
            let after = try await string("window.first", in: tab)
            XCTAssertNil(after, "by script: \(scriptOnly)")
        }
    }

    func testNothingOfAPrivateTabIsKept() async throws {
        _ = NSApplication.shared
        let server = try LocalPageServer(["/plain": Self.plain])
        defer { server.stop() }
        let browser = Browser(record: WindowRecord(), privately: true)
        defer { browser.closeAll() }
        let tab = Tab(shy: true)
        browser.prepare(tab)
        browser.insert(tab, at: browser.tabs.count)
        try await SleepFixture.open(server.url("/plain"), in: tab)
        _ = try await tab.web.evaluateJavaScript("sessionStorage.setItem('step', 'private')")
        for scriptOnly in [false, true] {
            KeptSession.scriptOnly = scriptOnly
            let kept = await withCheckedContinuation { c in
                KeptSession.capture(tab) { c.resume(returning: $0 != nil) }
            }
            XCTAssertFalse(kept, "by script: \(scriptOnly)")
        }
    }

    /// The page is what the tab was woken for: it loads without what it kept
    /// when WebKit can't take it back, or never says.
    func testThePageLoadsWhenWebKitRefusesOrNeverAnswers() async throws {
        guard #available(macOS 26, *) else { throw XCTSkip("WebKit hands sessionStorage over from macOS 26") }
        _ = NSApplication.shared
        let server = try LocalPageServer(["/plain": Self.plain])
        defer { server.stop() }
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        var asked = 0
        let answers: [(String, Int, ((Data, @escaping @MainActor (Error?) -> Void) -> Void)?)] = [
            ("not its data", 0, nil),
            ("refuses, twice", 2, { _, answer in asked += 1; answer(CocoaError(.coderInvalidValue)) }),
            ("never answers", 1, { _, _ in asked += 1 }),
        ]
        for (way, times, answer) in answers {
            asked = 0
            KeptSession.restoreInTest = answer
            let tab = SleepFixture.tab(in: browser)
            tab.restore(url: server.url("/plain"), title: "Plain", session: .whole(Data("nonsense".utf8)))
            try await SleepFixture.wake(tab)
            XCTAssertEqual(asked, times, way)
            let title = try await string("document.title", in: tab)
            XCTAssertEqual(title, "Plain", way)
            XCTAssertNil(tab.sleepingSession, way)
        }
        XCTAssertEqual(server.requests.filter { $0 == "/plain" }.count, answers.count, "each page asked for once")
    }
}
