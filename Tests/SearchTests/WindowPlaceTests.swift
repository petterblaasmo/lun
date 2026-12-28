import WebKit
import XCTest
@testable import Search

/// The window's own scroll, on a page that draws its list after it has
/// loaded: put back once the list is long enough, and not over a place the
/// page chose itself (KeptPlace). The script a woken page gets is run in a
/// page of each kind; Tests/sleep_inner_scroll.py wakes real tabs.
@MainActor
final class WindowPlaceTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private let url = URL(string: "https://feed.invalid/list")!

    func testTheWindowsPlaceIsReadWhenNothingInsideThePageIsScrolled() async throws {
        _ = NSApplication.shared
        let tab = Tab(configuration: configuration())
        defer { tab.close() }
        tab.web.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        try await load("<body style='margin:0'><div style='height:9000px'></div>", in: tab.web)
        let still = await place(of: tab)
        XCTAssertNil(still, "at its top: nothing to bring back")
        _ = try await tab.web.evaluateJavaScript("scrollTo(0, 4000)")
        let moved = await place(of: tab)
        XCTAssertEqual(moved, #"["https://feed.invalid/list","","",4000,0]"#)
    }

    func testAListDrawnLateWakesAtItsPlace() async throws {
        let web = try await waking()
        try await Task.sleep(for: .milliseconds(350))
        let early = try await top(web)
        XCTAssertEqual(early, 0, "too short still")
        try await draw(9000, in: web)
        let after = try await settled(web, at: 4000)
        XCTAssertEqual(after, 4000)
    }

    /// WebKit puts a page too short as far down as it goes, before its list
    /// is there: that foot is nobody's choice.
    func testTheFootOfThePageWhileItWasShortIsLeft() async throws {
        let web = try await waking(height: 1000, then: "scrollTo(0, 400)")
        try await Task.sleep(for: .milliseconds(350))
        let foot = try await top(web)
        XCTAssertEqual(foot, 400)
        try await draw(9000, in: web)
        let after = try await settled(web, at: 4000)
        XCTAssertEqual(after, 4000)
    }

    func testAPlaceThePageChoosesStands() async throws {
        // Its own place once drawn, and its foot, as a chat goes to.
        for own in [700, 8400] {
            let web = try await waking()
            try await draw(9000, in: web, then: "scrollTo(0, \(own))")
            try await Task.sleep(for: .milliseconds(600))
            let after = try await top(web)
            XCTAssertEqual(after, own)
        }
    }

    func testThePartTheAddressNamesStands() async throws {
        let web = try await waking(at: "#part", height: 1000)
        try await Task.sleep(for: .milliseconds(350))
        let there = try await top(web)
        XCTAssertEqual(there, 400, "the page went to the part its address names, as far as it goes")
        try await draw(9000, in: web)
        try await Task.sleep(for: .milliseconds(600))
        let after = try await top(web)
        XCTAssertEqual(after, 400)
    }

    // MARK: -

    private func configuration() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        // In no window, the page's timers would be slowed.
        configuration.preferences.inactiveSchedulingPolicy = .none
        return configuration
    }

    private func load(_ body: String, in web: WKWebView) async throws {
        web.loadHTMLString("<!doctype html><title>Ready</title>" + body, baseURL: url)
        for _ in 0..<250 where web.title != "Ready" || web.isLoading {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(web.title, "Ready")
    }

    /// What a tab that sleeps now keeps.
    private func place(of tab: Tab) async -> String? {
        await withCheckedContinuation { c in KeptPlace.capture(tab) { c.resume(returning: $0) } }
    }

    /// A page `height` tall, 600 of it seen, given the script of one that
    /// slept at 4000.
    private func waking(at part: String = "", height: Int = 600, then script: String = "0") async throws -> WKWebView {
        _ = NSApplication.shared
        let tab = Tab(configuration: configuration())
        defer { tab.close() }
        tab.sleepingPlace = "[\"\(url.absoluteString)\(part)\",\"\",\"\",4000,0]"
        let restore = try XCTUnwrap(KeptPlace.script(for: tab))
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration())
        try await load("""
            <body style="margin:0"><div id="list" style="height:\(height)px;position:relative">
              <p id="part" style="position:absolute;top:700px;margin:0">Part</p>
            </div>
            """, in: web)
        if !part.isEmpty { _ = try await web.evaluateJavaScript("location.hash = '\(part)'") }
        _ = try await web.evaluateJavaScript("\(script); 0")
        _ = try await web.evaluateJavaScript(restore)
        return web
    }

    private func draw(_ height: Int, in web: WKWebView, then script: String = "0") async throws {
        _ = try await web.evaluateJavaScript("document.querySelector('#list').style.height = '\(height)px'; \(script); 0")
    }

    private func top(_ web: WKWebView) async throws -> Int? {
        try await web.evaluateJavaScript("Math.round(scrollY)") as? Int
    }

    private func settled(_ web: WKWebView, at wanted: Int) async throws -> Int? {
        var now: Int?
        for _ in 0..<40 where now != wanted {
            try await Task.sleep(for: .milliseconds(100))
            now = try await top(web)
        }
        return now
    }
}
