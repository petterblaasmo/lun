import AppKit
import WebKit
import XCTest
@testable import Search

/// An address typed into the field is kept in History beside the page it
/// sent you to, and only that one: a page opened after an address that
/// failed was kept as if the address had led there (upstream Search #2596).
@MainActor
final class TypedAddressHistoryTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
    }

    // MARK: - in a window

    func testAnAddressThatFailedIsNotKeptForThePageOpenedNext() async throws {
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        let tab = try XCTUnwrap(browser.active)
        let target = try LocalPageServer(["/done": done])
        defer { target.stop() }
        let dead = try LocalPageServer([:])
        let failed = dead.url("/missing")
        dead.stop()

        try enter(failed, in: browser)
        try await wait { tab.failure != nil }
        let next = try elsewhere(target.url("/done"))
        tab.go(to: next)
        try await wait { self.kept(next, in: browser, tab) }
        XCTAssertFalse(kept(failed, in: browser, tab), "it never led there")
    }

    func testARedirectIsStillTheAddressTyped() async throws {
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        let tab = try XCTUnwrap(browser.active)
        let target = try LocalPageServer(["/done": done])
        defer { target.stop() }
        let to = try elsewhere(target.url("/done"))
        let moved = LocalPageServer.Page(status: "302 Found", type: "text/html", body: "",
                                         headers: ["Location": to.absoluteString])
        let server = try LocalPageServer(["/redirect": moved, "/": moved])
        defer { server.stop() }

        try enter(server.url("/redirect"), in: browser)
        try await wait { self.kept(server.url("/redirect"), in: browser, tab) }
        XCTAssertEqual(tab.committed, to)

        // A bare host, which WebKit loads as ".../": one visit more to it.
        let bare = server.url("")
        XCTAssertFalse(bare.absoluteString.hasSuffix("/"))
        let history = browser.history(of: tab)
        func visits() -> Int { history.visits(to: ["127.0.0.1"])["127.0.0.1"] ?? 0 }
        let before = visits()
        try enter(bare, in: browser)
        try await wait { visits() > before }
    }

    // MARK: - by itself

    private let typed = URL(string: "https://short.example/a")!
    private let other = URL(string: "https://elsewhere.example/")!

    func testARedirectStaysInItsLoad() {
        var visit = TypedVisit(typed)
        let load = NSObject()
        XCTAssertTrue(visit.began(load, to: typed))
        visit.came(load)
        XCTAssertTrue(visit.led(to: load))
        XCTAssertFalse(visit.led(to: NSObject()))
        XCTAssertFalse(visit.led(to: nil))
    }

    func testAnotherPageAfterAFailureIsNotIts() {
        var visit = TypedVisit(typed)
        XCTAssertTrue(visit.began(NSObject(), to: typed))
        let next = NSObject()
        XCTAssertFalse(visit.began(next, to: other))
        XCTAssertFalse(visit.led(to: next))
    }

    /// DNSRetry, HTTPS first's http:// and Try again: new loads to WebKit.
    func testTheSameSiteTriedAgainIsStillIts() {
        var visit = TypedVisit(typed)
        XCTAssertTrue(visit.began(NSObject(), to: typed))
        XCTAssertTrue(visit.began(NSObject(), to: typed))
        let plain = NSObject()
        XCTAssertTrue(visit.began(plain, to: URL(string: "http://www.short.example/a")!))
        XCTAssertTrue(visit.led(to: plain))
    }

    func testAPageThatCameMaySendYouOnByScript() {
        var visit = TypedVisit(typed)
        let first = NSObject(), second = NSObject()
        XCTAssertTrue(visit.began(first, to: typed))
        visit.came(first)
        XCTAssertTrue(visit.began(second, to: other))
        XCTAssertFalse(visit.led(to: first))
        XCTAssertTrue(visit.led(to: second))
    }

    /// The load the address took over from says it began only afterwards.
    func testALoadAlreadyUnderWayIsPassedOver() {
        var visit = TypedVisit(typed)
        let late = NSObject(), own = NSObject()
        XCTAssertTrue(visit.began(late, to: other))
        visit.came(late)
        XCTAssertFalse(visit.led(to: late))
        XCTAssertTrue(visit.began(own, to: typed))
        XCTAssertTrue(visit.led(to: own))
    }

    // MARK: -

    private let done = LocalPageServer.Page(type: "text/html", body: "<title>Done</title>")

    /// The same page under this Mac's other name: another site to History.
    private func elsewhere(_ url: URL) throws -> URL {
        try XCTUnwrap(URL(string: url.absoluteString.replacingOccurrences(of: "127.0.0.1", with: "localhost")))
    }

    /// The address typed in full, and Return: nothing picked or finished
    /// from History.
    private func enter(_ url: URL, in browser: Browser) throws {
        browser.edit()
        browser.typed = url.absoluteString
        browser.picked = nil
        XCTAssertNil(browser.ending)
        browser.submit()
    }

    private func kept(_ url: URL, in browser: Browser, _ tab: Tab) -> Bool {
        browser.history(of: tab).everything().contains { $0.url == url }
    }

    private func wait(until ready: () -> Bool) async throws {
        for _ in 0..<250 {
            if ready() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("The navigation did not settle")
    }
}
