import AppKit
import JavaScriptCore
import WebKit
import XCTest
@testable import Search

/// A page pulled past its top (PullToRefresh.swift): who gets one, what a
/// pull does, and when the spinner stops. The Mac's own controller needs
/// macOS 27, so one of the tests' own stands in for it.
@MainActor
final class PullToRefreshTests: XCTestCase {
    /// NSRefreshController, as far as Lun uses it.
    final class Stand: NSObject {
        @objc weak var target: AnyObject?
        @objc var action: Selector?
        private(set) var ended = 0
        @objc func endRefreshing() { ended += 1 }
        func pull() { _ = target?.perform(action) }
    }

    private var kept: (NSObject.Type?, (PageView, NSObject?) -> Void)?
    private var given: [NSObject?] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        kept = (PullToRefresh.kind, PullToRefresh.give)
        PullToRefresh.kind = Stand.self
        PullToRefresh.give = { [weak self] _, control in self?.given.append(control) }
    }

    override func tearDown() async throws {
        if let kept { (PullToRefresh.kind, PullToRefresh.give) = kept }
    }

    func testAWebPageOnShowGetsOne() {
        XCTAssertTrue(PullToRefresh.offered(onStage: true, web: true, own: false, pdf: false))
        XCTAssertFalse(PullToRefresh.offered(onStage: false, web: true, own: false, pdf: false), "a tab behind, an agent's page, the floating video")
        XCTAssertFalse(PullToRefresh.offered(onStage: true, web: false, own: false, pdf: false), "a new tab")
        XCTAssertFalse(PullToRefresh.offered(onStage: true, web: true, own: true, pdf: false), "Settings")
        XCTAssertFalse(PullToRefresh.offered(onStage: true, web: true, own: false, pdf: true))
    }

    /// On show it has one, with nothing on an older Mac; off show it has none.
    func testItComesAndGoesWithThePage() async throws {
        try await withPage("<p>page</p>") { tab, stage, _ in
            XCTAssertTrue(given[0] is Stand)
            tab.web.pullToRefresh.offer()
            XCTAssertEqual(given.count, 1, "asked twice, given once")
            let stand = try XCTUnwrap(given[0] as? Stand)
            stage.show(nil)
            XCTAssertEqual(given.count, 2)
            XCTAssertNil(given[1])
            XCTAssertEqual(stand.ended, 1, "and is left with no spinner turning")

            PullToRefresh.kind = nil
            stage.show(tab.web)
            XCTAssertNotNil(tab.web.window)
            XCTAssertEqual(given.count, 2, "before macOS 27 there is nothing to give")
        }
    }

    func testAPullReloadsAndTheSpinnerStopsWithTheLoad() async throws {
        try await withPage("<p>page</p>") { tab, _, server in
            let stand = try XCTUnwrap(given[0] as? Stand)
            let asked = server.requests.count
            stand.pull()
            try await until("asked for again") { server.requests.dropFirst(asked).contains("/page") }
            try await until("the spinner stopped") { stand.ended == 1 }
            XCTAssertFalse(tab.loading)
        }
    }

    /// Fingers that still pull as the page comes: stopped under them, the
    /// spinner would have the Mac ask for the page again.
    func testTheSpinnerWaitsForTheFingers() async throws {
        try await withPage("<p>page</p>") { tab, _, server in
            let stand = try XCTUnwrap(given[0] as? Stand), pull = tab.web.pullToRefresh
            let asked = server.requests.count
            pull.felt(.began)
            pull.felt(.changed)
            stand.pull()
            try await until("asked for again") { server.requests.dropFirst(asked).contains("/page") }
            try await until("the page came") { !tab.loading && !tab.web.isLoading }
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertEqual(stand.ended, 0)
            pull.felt(.ended)
            try await until("the spinner stopped") { stand.ended == 1 }
            pull.felt(.began)
            pull.felt(.ended)
            try await Task.sleep(for: .milliseconds(50))
            XCTAssertEqual(stand.ended, 1, "and only then")
        }
    }

    func testAPageThatKeepsItsPullIsLeftAlone() async throws {
        try await withPage("<style>html { overscroll-behavior-y: contain }</style><p>page</p>") { _, _, server in
            let stand = try XCTUnwrap(given[0] as? Stand)
            let asked = server.requests.count
            stand.pull()
            try await until("the spinner stopped") { stand.ended == 1 }
            // The page alone: WebKit may still be asking for its icon.
            XCTAssertFalse(server.requests.dropFirst(asked).contains("/page"))
        }
    }

    /// What counts as the page's own pull.
    func testWhosePullItIs() throws {
        func keeps(root: String = "auto", body: String = "auto", overflow: String = "visible", tall: Bool = true) throws -> Bool {
            let context = try XCTUnwrap(JSContext())
            context.exceptionHandler = { _, error in XCTFail(error?.toString() ?? "a script threw") }
            context.evaluateScript("""
            var root = { overscroll: '\(root)', overflow: 'visible' }, body = { overscroll: '\(body)', overflow: 'visible', parentElement: root };
            var box = { overscroll: 'auto', overflow: '\(overflow)', clientHeight: 600, scrollHeight: \(tall ? 4000 : 600), parentElement: body };
            var inside = { overscroll: 'auto', overflow: 'visible', parentElement: null, getRootNode: function () { return { host: box }; } };
            var document = { documentElement: root, body: body, elementFromPoint: function () { return inside; } };
            function getComputedStyle(el) { return { overscrollBehaviorY: el.overscroll, overflowY: el.overflow }; }
            """)
            return try XCTUnwrap(context.evaluateScript(PullToRefresh.keeps(x: 10, y: 10))).toBool()
        }
        XCTAssertFalse(try keeps())
        XCTAssertTrue(try keeps(root: "none"))
        XCTAssertTrue(try keeps(root: "contain"))
        XCTAssertTrue(try keeps(body: "contain"))
        XCTAssertTrue(try keeps(overflow: "auto"), "a list in the page, its row in a web component")
        XCTAssertFalse(try keeps(overflow: "auto", tall: false), "nothing in it to scroll")
        XCTAssertFalse(try keeps(overflow: "hidden"))
    }

    private func withPage(_ body: String, _ check: (Tab, StageView, LocalPageServer) async throws -> Void) async throws {
        let server = try LocalPageServer(["/page": .init(type: "text/html", body: "<!doctype html>" + body)])
        let browser = Browser(record: WindowRecord())
        defer {
            browser.closeAll()
            server.stop()
        }
        given = []
        let tab = browser.open(server.url("/page"), foreground: true)
        let stage = StageView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        PageRoom.headless.made().contentView?.addSubview(stage)
        defer { stage.removeFromSuperview() }
        stage.show(tab.web)
        XCTAssertEqual(given.count, 1, "given as it came on show")
        try await until("the page is there") { tab.web.url == server.url("/page") && !tab.web.isLoading && !tab.loading }
        try await check(tab, stage, server)
    }

    private func until(_ what: String, _ check: () -> Bool) async throws {
        for _ in 0..<750 {
            if check() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("never: \(what)")
    }
}
