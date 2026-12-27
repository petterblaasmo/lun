import AppKit
import WebKit
import XCTest
@testable import Search

/// What a page has up over the window goes with its tab, answered as
/// dismissed: closed with ⌘W, the tab went and its question stayed, a page
/// no longer there still asking. Every kind a page can put up, and another
/// tab's left where it is. A page's own handlers are WebKit's here, which
/// ends the test run if one is let go unanswered or answered twice.
@MainActor
final class ClosedTabQuestionTests: XCTestCase {
    private var kept: (asked: [String], last: Question?) = ([], nil)

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        kept = (Dialogs.askedInTest, Dialogs.lastInTest)
        Dialogs.askedInTest = []
        Dialogs.lastInTest = nil
        Dialogs.leavesUpInTest = true
    }

    override func tearDown() async throws {
        Dialogs.lastInTest?.dismiss()
        Dialogs.leavesUpInTest = false
        (Dialogs.askedInTest, Dialogs.lastInTest) = kept
        CertificateCheck.shared.look = CertificateCheck.system
        try await super.tearDown()
    }

    private func until(_ what: String, file: StaticString = #filePath, line: UInt = #line,
                       _ done: () async -> Bool) async throws {
        for _ in 0..<1000 {
            if await done() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("never: \(what)", file: file, line: line)
        throw CancellationError()
    }

    /// Kinds a page asks by itself.
    func testWhatAPageAsksGoesWithItsTab() async throws {
        let server = try LocalPageServer([
            "/": .init(type: "text/html; charset=utf-8", body: "<!doctype html><title>Form</title><input type=file id=file>"),
        ])
        defer { server.stop() }
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        // One that stays, so that no close is the window's last.
        browser.newTab()
        try XCTUnwrap(browser.active).go(to: server.url("/"))

        for script in ["setTimeout(() => alert('Saved'), 0); true",
                       "setTimeout(() => confirm('Leave?'), 0); true",
                       "setTimeout(() => prompt('Your name'), 0); true",
                       "document.getElementById('file').click(); true"] {
            browser.newTab()
            let tab = try XCTUnwrap(browser.active)
            window.contentView = tab.web
            tab.go(to: server.url("/"))
            try await until("the page loads") {
                (try? await tab.web.evaluateJavaScript("!!document.getElementById('file')")) as? Bool == true
            }
            Dialogs.lastInTest = nil
            tab.web.evaluateJavaScript(script) { _, _ in }
            try await until("the page asks: \(script)") { Dialogs.lastInTest != nil }
            let question = try XCTUnwrap(Dialogs.lastInTest)
            XCTAssertNil(question.answered)
            XCTAssertTrue(ShownQuestion.isUp(for: tab.id))
            XCTAssertEqual(browser.busy(tab), "a question waiting", "not put to sleep under its question")

            browser.dropQuestions(for: UUID())
            XCTAssertNil(question.answered, "another tab's page going leaves it")

            browser.close(tab)
            XCTAssertEqual(question.answered, false, script)
            XCTAssertFalse(ShownQuestion.isUp(for: tab.id))
        }
        XCTAssertEqual(Dialogs.askedInTest.count, 4)
    }

    /// Kinds WebKit asks for a site, whose answers can be counted.
    private func assertDropped(
        _ challenge: URLAuthenticationChallenge,
        file: StaticString = #filePath, line: UInt = #line,
        by going: (Browser, Search.Tab) -> Void
    ) async throws {
        CertificateCheck.shared.look = { _ in .untrusted(.selfMade) }
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        browser.newTab()
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let tab = Tab(configuration: configuration)
        browser.insert(tab, at: browser.tabs.count)
        browser.activeID = tab.id
        tab.web.navigationDelegate = browser
        tab.failed(at: URL(string: "https://staging.example/"))

        let told = ToldWebKit()
        Dialogs.lastInTest = nil
        browser.webView(tab.web, didReceive: challenge, completionHandler: told.handler)
        try await until("the site's question is up", file: file, line: line) { Dialogs.lastInTest != nil }
        let question = try XCTUnwrap(Dialogs.lastInTest)
        XCTAssertTrue(told.answers.isEmpty, file: file, line: line)
        XCTAssertTrue(ShownQuestion.isUp(for: tab.id), file: file, line: line)

        going(browser, tab)
        try await told.settled(file: file, line: line)
        XCTAssertEqual(told.answers, [.cancelAuthenticationChallenge], file: file, line: line)
        XCTAssertNil(told.credentials[0], file: file, line: line)
        XCTAssertEqual(question.answered, false, file: file, line: line)
        // Pressed after all, as the sheet went: nobody is told twice.
        question.answer(true)
        XCTAssertEqual(told.answers.count, 1, file: file, line: line)
    }

    func testACertificatesQuestionGoesWithItsTab() async throws {
        let excused = Dialogs.excused
        Dialogs.excused = []
        defer { Dialogs.excused = excused }
        let bad = { FakeSpace.certificate(FakeCertificate.selfMade.trust()).challenge() }
        try await assertDropped(bad()) { $0.close($1) }
        try await assertDropped(bad()) { $0.dropQuestions(for: $1.id) }
        try await assertDropped(bad()) { $1.close() }
        XCTAssertTrue(Dialogs.excused.isEmpty)
    }

    func testASignInGoesWithItsTab() async throws {
        let space = URLProtectionSpace(host: "staging.example", port: 443, protocol: "https", realm: "Fjord staging",
                                       authenticationMethod: NSURLAuthenticationMethodHTTPBasic)
        try await assertDropped(space.challenge()) { $0.close($1) }
        try await assertDropped(space.challenge()) { browser, _ in browser.closeAll() }
        // Whatever way its view goes, a space deleted among them.
        try await assertDropped(space.challenge()) { $1.close() }
    }

    /// On a real window, off the screen: the sheet up and the one waiting
    /// behind it both go, and each is answered once.
    func testTheSheetsGoToo() async throws {
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 640, height: 420),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderBack(nil)
        defer { window.close() }
        let tab = UUID()
        var answers: [String] = []
        for name in ["first", "second"] {
            let question = Question(name, confirm: "OK")
            let shown = ShownQuestion(by: tab) { [weak question] in question?.dismiss() }
            question.ask(over: window) { ok in
                shown.answered()
                answers.append("\(name) \(ok) \(shown.taken)")
            }
        }
        try await until("a sheet is up") { window.attachedSheet != nil }
        ShownQuestion.takeDown(for: tab)
        XCTAssertEqual(answers, ["second false true", "first false true"])
        try await until("no sheet is up") { window.attachedSheet == nil }
        XCTAssertFalse(ShownQuestion.isUp(for: tab))
    }

    func testAQuestionLetGoIsAnsweredAsDismissed() {
        var answers: [Bool] = []
        do {
            let question = Question("staging.example", confirm: "OK")
            question.wait { answers.append($0) }
        }
        XCTAssertEqual(answers, [false])
    }
}
