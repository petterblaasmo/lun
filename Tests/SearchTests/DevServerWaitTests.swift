import Foundation
import XCTest
import WebKit
@testable import Search

/// A dev server on this Mac that isn't answering is waited for: its page
/// says so, its server is asked each second, and the page loads by itself
/// once it answers. Only for a site in Developer Mode on this Mac, only for
/// a server not there, and never for a form.
@MainActor
final class DevServerWaitTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private let app = URL(string: "http://localhost:3000/chat")!

    // MARK: the policy

    func testWaitsForALocalServerThatIsNotThere() {
        for code in [NSURLErrorCannotConnectToHost, NSURLErrorNetworkConnectionLost, NSURLErrorTimedOut] {
            XCTAssertTrue(DevServerWaitPolicy.waits(code, app, devMode: true, method: "GET", form: false), "\(code)")
        }
        XCTAssertTrue(DevServerWaitPolicy.waits(NSURLErrorCannotConnectToHost, URL(string: "http://127.0.0.1:5173/")!,
                                                devMode: true, method: nil, form: false))
        XCTAssertTrue(DevServerWaitPolicy.waits(NSURLErrorCannotConnectToHost, URL(string: "https://shop.test/")!,
                                                devMode: true, method: "GET", form: false))
    }

    func testOtherFailuresAndSitesAreNotWaitedFor() {
        // Not a server that isn't there.
        XCTAssertFalse(DevServerWaitPolicy.waits(NSURLErrorCannotFindHost, app, devMode: true, method: "GET", form: false))
        XCTAssertFalse(DevServerWaitPolicy.waits(NSURLErrorSecureConnectionFailed, app, devMode: true, method: "GET", form: false))
        // Developer Mode off for the site.
        XCTAssertFalse(DevServerWaitPolicy.waits(NSURLErrorCannotConnectToHost, app, devMode: false, method: "GET", form: false))
        // A site on the web, even in Developer Mode.
        XCTAssertFalse(DevServerWaitPolicy.waits(NSURLErrorCannotConnectToHost, URL(string: "https://example.com/")!,
                                                 devMode: true, method: "GET", form: false))
        // A form, sent or sent again: never sent once more by itself.
        XCTAssertFalse(DevServerWaitPolicy.waits(NSURLErrorCannotConnectToHost, app, devMode: true, method: "POST", form: false))
        XCTAssertFalse(DevServerWaitPolicy.waits(NSURLErrorCannotConnectToHost, app, devMode: true, method: "GET", form: true))
    }

    // MARK: a tab's wait

    final class Server: @unchecked Sendable {
        private let lock = NSLock()
        private var isUp = false
        private var count = 0
        var up: Bool {
            get { lock.withLock { isUp } }
            set { lock.withLock { isUp = newValue } }
        }
        var asked: Int { lock.withLock { count } }
        func ask() -> Bool { lock.withLock { count += 1; return isUp } }
    }

    final class Loads { var count = 0 }

    private func tab() -> (Tab, DevServerWait, Server, Loads) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let tab = Tab(shy: true, configuration: configuration)
        let wait = tab.devWait
        let server = Server()
        let loads = Loads()
        wait.answers = { _ in server.ask() }
        wait.load = { _ in loads.count += 1 }
        return (tab, wait, server, loads)
    }

    /// What Browser.fail does with a refused connection to a dev server.
    private func fail(_ tab: Tab, _ url: URL) {
        tab.failed(at: url)
        tab.failureCode = NSURLErrorCannotConnectToHost
        tab.failure = tab.devWait.failed(url)
    }

    private func run(_ seconds: TimeInterval) {
        let done = expectation(description: "time")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { done.fulfill() }
        wait(for: [done], timeout: seconds + 5)
    }

    func testAsksEachSecondAndLoadsOnceItAnswers() {
        let (tab, wait, server, loads) = tab()
        wait.going(to: app, method: "GET", form: false)
        XCTAssertTrue(wait.takes(NSURLErrorCannotConnectToHost, app, devMode: true))
        fail(tab, app)
        XCTAssertEqual(tab.failure, DevServerWaitPolicy.waiting)
        XCTAssertTrue(wait.waiting)
        run(2.5)
        XCTAssertGreaterThanOrEqual(server.asked, 2)
        XCTAssertEqual(loads.count, 0, "not loaded while nothing answers")
        server.up = true
        run(1.5)
        XCTAssertEqual(loads.count, 1)
        XCTAssertFalse(wait.waiting)
        let asked = server.asked
        run(1.5)
        XCTAssertEqual(server.asked, asked, "no more asks once loaded")
    }

    func testAPageThatArrivesEndsTheWait() {
        let (tab, wait, server, loads) = tab()
        fail(tab, app)
        tab.failure = nil   // the page came (Browser's didCommit)
        XCTAssertFalse(wait.waiting)
        server.up = true
        run(1.5)
        XCTAssertEqual(server.asked, 0)
        XCTAssertEqual(loads.count, 0)
    }

    func testGoingElsewhereEndsTheWait() {
        let (tab, wait, server, loads) = tab()
        fail(tab, app)
        wait.going(to: URL(string: "http://localhost:3000/other")!, method: "GET", form: false)
        XCTAssertFalse(wait.waiting)
        server.up = true
        run(1.5)
        XCTAssertEqual(loads.count, 0)
    }

    func testAnotherFailureEndsTheWait() {
        let (tab, wait, server, loads) = tab()
        fail(tab, app)
        tab.failure = "The connection isn't secure."
        server.up = true
        run(1.5)
        XCTAssertEqual(loads.count, 0)
        XCTAssertFalse(wait.waiting)
    }

    func testAFormIsNotWaitedFor() {
        let (_, wait, _, _) = tab()
        wait.going(to: app, method: "POST", form: true)
        XCTAssertFalse(wait.takes(NSURLErrorCannotConnectToHost, app, devMode: true))
    }

    func testNothingListeningIsNoAnswer() async throws {
        // Nothing listens on port 9 of this Mac's loopback (discard, never served).
        let none = await DevServerWait.answers(URL(string: "http://127.0.0.1:9/")!)
        XCTAssertFalse(none)
    }

    /// A server that sends its visitors to sign in elsewhere has answered,
    /// and the elsewhere is never asked: this session goes past any proxy.
    func testARedirectIsAnAnswerAndIsNotFollowed() async throws {
        let elsewhere = try LocalPageServer(["/signin": .init(type: "text/html", body: "sign in")])
        defer { elsewhere.stop() }
        let server = try LocalPageServer(["/": .init(status: "302 Found", type: "text/html", body: "",
                                                     headers: ["Location": elsewhere.url("/signin").absoluteString])])
        defer { server.stop() }
        let answered = await DevServerWait.answers(server.url("/"))
        XCTAssertTrue(answered)
        XCTAssertEqual(server.requests, ["/"])
        XCTAssertEqual(elsewhere.requests, [])
    }
}
