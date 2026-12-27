import AppKit
import SwiftUI
import WebKit
import XCTest
@testable import Search

/// Find on Page looks in the peek while one is over the page, goes back to
/// the page once it has gone, and stays where it was in one that is kept.
@MainActor
final class PeekFindTests: XCTestCase {
    private var browser: Browser!
    private var window: NSWindow!
    private var host: NSView!
    private var server: LocalPageServer!

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        Motion.testReduceMotion = false
        Motion.testLowPower = false
        browser = Browser(record: WindowRecord())
        browser.welcoming = false
        window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 1000, height: 700),
                          styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        host = NSHostingView(rootView: PeekLayer(browser: browser, corner: 0, squareTop: false, gap: 0, panel: 0, farLeft: false).frame(width: 1000, height: 700))
        window.contentView = host
        browser.window = window
        server = try LocalPageServer([
            "/page": .init(type: "text/html", body: "<!doctype html><title>page</title><p>orchid"),
            "/peek": .init(type: "text/html", body: "<!doctype html><title>peek</title><p>orchid orchid orchid"),
            "/next": .init(type: "text/html", body: "<!doctype html><title>next</title><p>orchid orchid"),
        ])
    }

    override func tearDown() async throws {
        browser.closeFind()
        browser.closePeek()
        window.contentView = nil
        window.close()
        browser.closeAll()
        server.stop()
        browser = nil
        Motion.testReduceMotion = nil
        Motion.testLowPower = nil
    }

    /// A page in front with its words looked for.
    private func pageWithFind() async throws -> Search.Tab {
        let tab = browser.benchOpen(server.url("/page"))
        browser.activeID = tab.id
        try await until("the page loads") { !tab.loading && tab.address?.path == "/page" }
        browser.openFind()
        browser.needle = "orchid"
        try await until("the page answers") { browser.findStatus == "1 of 1" }
        return tab
    }

    private func peek(from tab: Search.Tab) async throws -> Search.Tab {
        browser.peek(server.url("/peek"), from: tab)
        let peek = try XCTUnwrap(browser.peekTab)
        try await until("the peek loads") { !peek.loading && peek.address?.path == "/peek" }
        return peek
    }

    func testFindLooksInThePeekInFrontAndGoesBackToThePage() async throws {
        let tab = try await pageWithFind()
        XCTAssertNil(field(in: host), "no peek: the bar is the page's")

        // Over the page, the peek is what the words are looked for in, by
        // itself once it is in.
        let peek = try await peek(from: tab)
        try await until("the peek answers") { browser.findStatus == "1 of 3" }
        browser.look(forward: true)
        try await until("the next one in the peek") { browser.findStatus == "2 of 3" }
        try await until("the bar is over the peek") { field(in: host) != nil }

        // A link followed in it is another page to look through.
        peek.go(to: server.url("/next"))
        try await until("the page it went to answers") { browser.findStatus == "1 of 2" }

        // Put away, the words are the page's again.
        browser.closePeek()
        try await until("the page answers again") { browser.findStatus == "1 of 1" }
        XCTAssertTrue(browser.finding)
        try await until("the bar went with the peek") { field(in: host) == nil }
    }

    func testAskedForOverAPeekItIsThePeeksFromTheStart() async throws {
        let tab = browser.benchOpen(server.url("/page"))
        browser.activeID = tab.id
        try await until("the page loads") { !tab.loading && tab.address?.path == "/page" }
        _ = try await peek(from: tab)
        browser.openFind()
        XCTAssertTrue(browser.finding)
        browser.needle = "orchid"
        try await until("the peek answers") { browser.findStatus == "1 of 3" }
        browser.closeFind()
        XCTAssertFalse(browser.finding)
        XCTAssertNotNil(browser.peekTab, "closing find leaves the peek")
        try await until("the bar has faded") { field(in: host) == nil }
    }

    /// Kept, the peek's page is the tab's: the same match, not the first
    /// one again.
    func testAPeekKeptKeepsItsMatch() async throws {
        let tab = try await pageWithFind()
        let page = try await peek(from: tab)
        try await until("the peek answers") { browser.findStatus == "1 of 3" }
        browser.look(forward: true)
        browser.look(forward: true)
        try await until("the last one in the peek") { browser.findStatus == "3 of 3" }

        let asked = browser.seeking
        browser.keepPeek()
        try await until("the peek is a tab") { browser.peekTab == nil }
        XCTAssertEqual(browser.activeID, page.id)
        XCTAssertTrue(browser.seeking === asked)
        XCTAssertEqual(browser.findStatus, "3 of 3")
        XCTAssertFalse(browser.findBusy, "nothing asked again")
        browser.look(forward: true)
        try await until("and on from there") { browser.findStatus == "1 of 3" }
    }

    /// The bar over a peek is another bar than the page's: it has the keys
    /// if that one had them, and leaves them in the page if not.
    func testTheKeysStayWhereTheyAre() async throws {
        let tab = try await pageWithFind()
        browser.seeking.hasKeys = false
        browser.peek(server.url("/peek"), from: tab)
        XCTAssertFalse(browser.seeking.takesKeys)
        browser.seeking.hasKeys = true
        browser.closePeek()
        XCTAssertTrue(browser.seeking.takesKeys)
    }

    /// The find bar's text field, the only one the peek's layer draws.
    private func field(in view: NSView) -> NSTextField? {
        if view is WKWebView { return nil }
        if let field = view as? NSTextField, field.isEditable { return field }
        return view.subviews.lazy.compactMap { self.field(in: $0) }.first
    }

    private func until(_ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<400 {
            if done() { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTFail("waited for: \(what); find says \(browser.findStatus ?? "nothing")")
        throw CancellationError()
    }
}
