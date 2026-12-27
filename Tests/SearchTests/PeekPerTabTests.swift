import AppKit
import SwiftUI
import WebKit
import XCTest
@testable import Search

/// Every tab keeps the peek opened from it: another tab's waits on its own
/// tab, comes back with it, sleeps there as a tab does, and goes with it.
@MainActor
final class PeekPerTabTests: XCTestCase {
    private var browser: Browser!
    private var window: NSWindow!
    private var host: NSView!
    private var server: LocalPageServer!
    private var first: Search.Tab!
    private var second: Search.Tab!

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
        browser.prefs.peekStays = true
        window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 1000, height: 700),
                          styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        host = NSHostingView(rootView: PeekLayer(browser: browser, corner: 0, squareTop: false, gap: 0, panel: 0, farLeft: false).frame(width: 1000, height: 700))
        window.contentView = host
        browser.window = window
        var pages = Dictionary(uniqueKeysWithValues: ["one", "two", "three", "peek-one", "peek-two"].map {
            ("/" + $0, LocalPageServer.Page(type: "text/html", body: "<!doctype html><title>\($0)</title><p>\($0)"))
        })
        pages["/peek-icon"] = LocalPageServer.Page(type: "text/html", body: "<!doctype html><title>icon</title><link rel=icon href='\(try icon())'>")
        server = try LocalPageServer(pages)
        first = try await tab("/one")
        second = try await tab("/two")
    }

    override func tearDown() async throws {
        window.contentView = nil
        window.close()
        browser.closeAll()
        server.stop()
        first = nil
        second = nil
        browser = nil
        Motion.testReduceMotion = nil
        Motion.testLowPower = nil
    }

    func testEachTabHasItsOwnBack() async throws {
        let (one, two) = try await twoPeeks()
        XCTAssertTrue(browser.peekTab === two)
        XCTAssertTrue(browser.peek(of: first) === one, "the first waits on its own tab, whose row says so")
        XCTAssertTrue(browser.peek(of: second) === two)
        XCTAssertEqual(browser.allPeekPages.count, 2)
        XCTAssertTrue(browser.peekPage(of: one.web) === one, "still found by its page")

        browser.select(first)
        XCTAssertTrue(browser.peekInFront)
        XCTAssertTrue(browser.peekTab === one)
        XCTAssertTrue(browser.peek(of: second) === two)
        try await until("the panel shows the first one's page") { self.pages(in: self.host) == [one.web] }

        browser.select(second)
        XCTAssertTrue(browser.peekTab === two)
        try await until("and the second one's") { self.pages(in: self.host) == [two.web] }

        // A tab with none has none, and leaves both waiting.
        let third = try await tab("/three")
        XCTAssertFalse(browser.peekInFront)
        XCTAssertNil(browser.peek(of: third))
        XCTAssertEqual(browser.allPeekPages.count, 2)
    }

    func testOneIsPutAwayAndTheOtherStays() async throws {
        let (one, two) = try await twoPeeks()
        browser.closePeek()
        XCTAssertNil(browser.peekTab)
        try await until("its page went with the panel") { two.built == nil }
        XCTAssertNil(browser.peek(of: second))
        browser.select(first)
        XCTAssertTrue(browser.peekTab === one)
        XCTAssertTrue(browser.peekInFront)
    }

    func testAnotherFromTheSameTabTakesItsPlace() async throws {
        let one = try await peek("/peek-one", from: first)
        let two = try await peek("/peek-two", from: first)
        try await until("the first one's page went") { one.built == nil }
        XCTAssertTrue(browser.peekTab === two)
        XCTAssertEqual(browser.allPeekPages.count, 1)
    }

    /// Each comes back to the link it came from, not to the last one pressed.
    func testEachGoesBackToItsOwnLink() async throws {
        browser.select(first)
        browser.peek(server.url("/peek-one"), from: first, at: CGPoint(x: 120, y: 90))
        let from = browser.peekOrigin
        browser.select(second)
        browser.peek(server.url("/peek-two"), from: second, at: CGPoint(x: 800, y: 500))
        XCTAssertNotEqual(browser.peekOrigin, from)
        browser.select(first)
        XCTAssertEqual(browser.peekOrigin, from)
    }

    /// Its tab's row wears it, so it is asked for as a tab's is, on a site
    /// never been to as well.
    func testItsIconIsAskedFor() async throws {
        Favicons.shared.forgetAll()
        let page = try await peek("/peek-icon", from: first)
        try await until("its own icon comes in") { page.icon != nil }
    }

    func testATabTakesItsWaitingPeekWithIt() async throws {
        let (one, two) = try await twoPeeks()
        browser.close(first)
        XCTAssertNil(one.built)
        XCTAssertTrue(browser.parkedPeeks.isEmpty)
        XCTAssertTrue(browser.peekTab === two, "the other's is untouched")
    }

    func testTurnedOffTheWaitingOnesGo() async throws {
        let (one, two) = try await twoPeeks()
        browser.prefs.peekStays = false
        XCTAssertNil(one.built)
        XCTAssertTrue(browser.parkedPeeks.isEmpty)
        XCTAssertTrue(browser.peekTab === two, "the one in front stays")
    }

    /// Waiting, it is left as a tab is: from when it was last in front, let
    /// go when its time is up, and loaded again as it comes back.
    func testAWaitingPeekSleepsAndWakes() async throws {
        let (one, two) = try await twoPeeks()
        XCTAssertEqual(browser.awake(because: two), "on screen")
        XCTAssertNil(browser.awake(because: one))
        XCTAssertTrue(browser.idleTabs(within: 60).isEmpty, "left only now")
        XCTAssertEqual(browser.idleTabs(within: 60, now: Date().addingTimeInterval(120)).map(\.tab.id), [one.id])

        browser.sleep(one)
        try await until("it is asleep") { one.asleep }
        XCTAssertNil(one.built)
        XCTAssertTrue(browser.peek(of: first) === one, "still its tab's")

        browser.select(first)
        XCTAssertTrue(browser.peekTab === one)
        XCTAssertFalse(one.asleep, "loading again at once")
        try await until("it is back") { !one.loading && one.built?.url?.path == "/peek-one" }
        try await until("in the panel") { self.pages(in: self.host) == [one.web] }
    }

    /// Kept, its own page is a tab, and the other still waits.
    func testKeepingOneLeavesTheOther() async throws {
        let (one, two) = try await twoPeeks()
        browser.keepPeek()
        try await until("the peek is a tab") { self.browser.tabs.contains { $0 === two } && self.browser.peekTab == nil }
        XCTAssertTrue(browser.peek(of: first) === one)
        browser.select(first)
        XCTAssertTrue(browser.peekTab === one)
        XCTAssertTrue(browser.peekInFront)
    }

    /// Gone from while it grew into its tab: it is one, behind, and the tab
    /// gone to has its own peek up.
    func testKeptAndGoneFromAtOnceShowsTheOther() async throws {
        let (one, two) = try await twoPeeks()
        browser.keepPeek()
        browser.select(first)
        try await until("both are where they belong") {
            self.browser.tabs.contains { $0 === two } && self.browser.peekTab === one
        }
        XCTAssertEqual(browser.activeID, first.id)
        XCTAssertTrue(browser.peekInFront)
        XCTAssertTrue(browser.parkedPeeks.isEmpty)
    }

    // MARK: -

    private func tab(_ path: String) async throws -> Search.Tab {
        let tab = browser.benchOpen(server.url(path))
        browser.select(tab)
        try await until("\(path) loads") { !tab.loading && tab.address?.path == path }
        return tab
    }

    private func peek(_ path: String, from tab: Search.Tab) async throws -> Search.Tab {
        browser.select(tab)
        browser.peek(server.url(path), from: tab)
        let page = try XCTUnwrap(browser.peekTab)
        try await until("\(path) loads") { !page.loading && page.address?.path == path }
        return page
    }

    /// One from each tab, the second's in front.
    private func twoPeeks() async throws -> (Search.Tab, Search.Tab) {
        (try await peek("/peek-one", from: first), try await peek("/peek-two", from: second))
    }

    /// A picture of a page's own, written into it.
    private func icon() throws -> String {
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32,
                                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                 isPlanar: false, colorSpaceName: .deviceRGB,
                                                 bytesPerRow: 0, bitsPerPixel: 0))
        for x in 0..<32 { for y in 0..<32 { rep.setColor(x > y ? .systemRed : .systemBlue, atX: x, y: y) } }
        return "data:image/png;base64," + (try XCTUnwrap(rep.representation(using: .png, properties: [:]))).base64EncodedString()
    }

    /// The web pages the peek's layer holds.
    private func pages(in view: NSView) -> [WKWebView] {
        if let page = view as? WKWebView { return [page] }
        return view.subviews.flatMap { pages(in: $0) }
    }

    private func until(_ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<400 {
            if done() { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTFail("waited for: \(what)")
        throw CancellationError()
    }
}
