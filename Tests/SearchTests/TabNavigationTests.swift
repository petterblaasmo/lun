import AppKit
import WebKit
import XCTest
@testable import Search

/// A swipe back over a page a link has just been followed from, whose next
/// page hasn't come yet: it stops the load and stays where you are, on a
/// tab's first page too. WebKit's back would step past it.
@MainActor
final class TabNavigationTests: XCTestCase {
    private var oldTesting: Bool?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        oldTesting = Swipe.testing
        Swipe.testing = true
    }

    override func tearDown() async throws {
        Swipe.testing = oldTesting
        XCTAssertTrue(NSApp.windows.allSatisfy { !$0.isVisible }, "a window was shown")
    }

    func testSwipeBackWhileWaitingForTheNextPage() async throws {
        let gate = DispatchSemaphore(value: 0)
        let server = try LocalPageServer([
            "/first": .init(type: "text/html", body: "<p>First</p>"),
            "/second": .init(type: "text/html", body: "<p>Second</p>"),
            "/third": .init(type: "text/html", body: "<p>Third</p>"),
            "/pending": .init(type: "text/html", body: "<p>Pending</p>", beforeHeaders: gate),
        ])
        let browser = Browser(record: WindowRecord())
        defer {
            browser.closeAll()
            server.stop()
        }
        let tab = browser.open(server.url("/first"), foreground: true)
        let page = tab.web
        page.frame = NSRect(x: 0, y: 0, width: 700, height: 500)

        // Nothing behind it the first time. The second time, /first is, and
        // isn't gone to. The third answer comes as the page is being asked
        // whether the swipe was its own: then it is an ordinary way back.
        for path in ["/first", "/second", "/third"] {
            let answersAtLift = path == "/third"
            defer { if !answersAtLift { gate.signal() } }
            let url = server.url(path)
            if path != "/first" { tab.go(to: url) }
            try await waitUntil("\(path) is there") { page.url == url && !page.isLoading && page.pendingPage == nil }
            let item = try XCTUnwrap(page.backForwardList.currentItem)
            XCTAssertEqual(page.canGoBack, path != "/first")

            let asked = server.requests.count
            tab.go(to: server.url("/pending"))
            try await waitUntil("the next page is asked for from \(path)") {
                page.pendingPage != nil && server.requests.dropFirst(asked).contains("/pending")
            }
            try swipeBack(page)
            if answersAtLift { gate.signal() }
            try await waitUntil("back on \(path)") { !page.isLoading && page.url == url && page.pendingPage == nil }
            XCTAssertTrue(page.backForwardList.currentItem === item, "the page that was on screen, on \(path)")
            XCTAssertEqual(page.canGoBack, path != "/first")
        }
    }

    /// Fetched again, or stepped to through the history, a page on its way
    /// is left as it was: a swipe back goes back.
    func testOnlyANewPageIsStopped() async throws {
        let server = try LocalPageServer([
            "/first": .init(type: "text/html", body: "<p>First</p>"),
            "/second": .init(type: "text/html", body: "<p>Second</p>"),
        ])
        let browser = Browser(record: WindowRecord())
        defer {
            browser.closeAll()
            server.stop()
        }
        let tab = browser.open(server.url("/first"), foreground: true)
        let page = tab.web
        try await waitUntil("the first page") { page.url == server.url("/first") && !page.isLoading }
        tab.go(to: server.url("/second"))
        try await waitUntil("the second page") { page.url == server.url("/second") && !page.isLoading }
        XCTAssertTrue(page.startsNewPage)
        page.reload()
        try await waitUntil("the second page again") { server.requests.filter { $0 == "/second" }.count == 2 && !page.isLoading }
        XCTAssertFalse(page.startsNewPage)
        XCTAssertNil(page.pendingPage)
        tab.back()
        try await waitUntil("the first page again") { page.url == server.url("/first") && !page.isLoading }
        XCTAssertFalse(page.startsNewPage)
        XCTAssertNil(page.pendingPage)
    }

    private func swipeBack(_ page: PageView) throws {
        func send(_ phase: Int64, _ dx: Int32 = 0) throws {
            let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: dx, wheel3: 0))
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            event.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: Int64(dx))
            page.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: event)))
        }
        try send(1)
        for _ in 0..<6 { try send(2, 18) }
        try send(4)
    }

    private func waitUntil(_ what: String, _ done: () async -> Bool) async throws {
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            if await done() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("never: \(what)")
        throw NSError(domain: "TabNavigationTests", code: 1)
    }
}
