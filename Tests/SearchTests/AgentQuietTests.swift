import WebKit
import XCTest
@testable import Search

/// When an agent has its answer (PageQuiet), what the page says of itself
/// for it (PageScripts.watched), and what else keeps a call short: whose
/// requests are paced, how big a picture is, how far an outline opens.
@MainActor
final class AgentQuietTests: XCTestCase {
    private var web: WKWebView?

    override func tearDown() async throws {
        web?.removeFromSuperview()
        web = nil
        try await super.tearDown()
    }

    private func over(_ page: PageQuiet?, _ after: PageQuiet.After = .act, loading: Bool = false, pending: Int? = 0,
                      waited: TimeInterval) -> Bool {
        PageQuiet.over(page, after: after, loading: loading, pending: pending, waited: waited)
    }

    func testAPageThatAnsweredIsNotWaitedFor() {
        XCTAssertFalse(over(PageQuiet(changes: 3, quiet: 0.05), waited: 0.05), "still changing")
        XCTAssertTrue(over(PageQuiet(changes: 3, quiet: 0.1), waited: 0.12))
        XCTAssertFalse(over(PageQuiet(changes: 3, quiet: 0.2, moving: true), waited: 0.25), "a transition is on its way")
    }

    func testAPageThatHasNotBegunIsGivenAMoment() {
        XCTAssertFalse(over(PageQuiet(quiet: 0.2), waited: 0.2))
        XCTAssertTrue(over(PageQuiet(quiet: 0.3), waited: 0.3))
        XCTAssertTrue(over(PageQuiet(quiet: 0.1), .load, waited: 0.1), "a loaded page has begun already")
    }

    func testWhatItFetchesIsWaitedForButNotForEver() {
        let shown = PageQuiet(changes: 1, quiet: 0.6)
        XCTAssertFalse(over(shown, pending: 1, waited: 0.7))
        XCTAssertTrue(over(shown, pending: 1, waited: PageQuiet.mostFetching))
        XCTAssertTrue(over(PageQuiet(changes: 900, quiet: 0), waited: PageQuiet.most), "a page that never stops changing")
        XCTAssertFalse(over(nil, waited: 0.5), "a page that doesn't answer")
        XCTAssertTrue(over(nil, waited: PageQuiet.mute))
    }

    func testAPageIsUsableBeforeItsLastPicture() {
        let here = PageQuiet(arrived: true, parsed: true, quiet: 0.5)
        XCTAssertTrue(over(here, .load, loading: true, waited: 1))
        XCTAssertFalse(over(here, .load, loading: true, pending: 2, waited: 1), "its scripts are still coming")
        XCTAssertFalse(over(here, .load, loading: true, pending: nil, waited: 1), "nothing says what it fetches: longer")
        var old = here
        old.arrived = false
        XCTAssertFalse(over(old, .load, loading: true, waited: 9), "the page being left")
        var blank = here
        blank.blank = true
        XCTAssertFalse(over(blank, .load, loading: true, waited: 9), "the empty page before the first")
    }

    func testOnlyWhatIsDoneAsYouIsPaced() {
        XCTAssertTrue(AgentRules.paced("click", asYou: true))
        XCTAssertFalse(AgentRules.paced("click", asYou: false))
        XCTAssertFalse(AgentRules.paced("read", asYou: true))
        XCTAssertFalse(AgentRules.paced("console", asYou: true))
    }

    func testAPictureToLookAtIsNoBiggerThanItIsSeen() {
        XCTAssertEqual(AgentRules.pictureWidth(NSSize(width: 1280, height: 800), scale: 2), 700)
        XCTAssertNil(AgentRules.pictureWidth(NSSize(width: 393, height: 600), scale: 2))
        // A whole page keeps its width, so its words can be read.
        XCTAssertEqual(AgentRules.pictureWidth(NSSize(width: 1280, height: 3000), scale: 2), 700)
        let tallest = AgentRules.pictureWidth(NSSize(width: 1280, height: 8000), scale: 2)!
        XCTAssertLessThanOrEqual(tallest / 1280 * 8000 * 2, 7900.0 + 8)
    }

    // MARK: - the page

    private func page(_ html: String) async throws -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        self.web = web
        PageRoom.shared.made().contentView?.addSubview(web)
        web.loadHTMLString(html, baseURL: URL(string: "https://agent-test.invalid/"))
        for _ in 0..<100 where web.isLoading || web.url == nil { try await Task.sleep(nanoseconds: 50_000_000) }
        return web
    }

    private func run(_ web: WKWebView, _ script: String) async throws -> [String: Any] {
        let said = try await web.evaluateJavaScript(script, in: nil, contentWorld: Web.world) as? String
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(XCTUnwrap(said).utf8)) as? [String: Any])
    }

    func testWhatThePageSays() async throws {
        let web = try await page("<p id=out>before</p>")
        _ = try await run(web, PageScripts.watch(key: "quietTest"))
        var seen = PageQuiet(try await run(web, PageScripts.watched(key: "quietTest")))
        XCTAssertFalse(seen.arrived, "watched from before")
        XCTAssertTrue(seen.parsed)
        XCTAssertEqual(seen.changes, 0)
        _ = try await web.evaluateJavaScript("document.getElementById('out').textContent = 'after'; 1")
        seen = PageQuiet(try await run(web, PageScripts.watched(key: "quietTest")))
        XCTAssertGreaterThan(seen.changes, 0)
        XCTAssertLessThan(seen.quiet, 1)
        web.loadHTMLString("<p>next</p>", baseURL: URL(string: "https://agent-test.invalid/next"))
        for _ in 0..<100 where web.isLoading || web.url?.path != "/next" { try await Task.sleep(nanoseconds: 50_000_000) }
        seen = PageQuiet(try await run(web, PageScripts.watched(key: "quietTest")))
        XCTAssertTrue(seen.arrived, "a page nobody was watching came since")
    }

    func testAnEndlessAnimationIsNotWaitedFor() async throws {
        let web = try await page("""
            <style>@keyframes a { to { opacity: .5 } } #spin { animation: a 1s infinite } #once { animation: a .9s }</style>
            <p id=spin>spin</p>
            """)
        var seen = PageQuiet(try await run(web, PageScripts.watched(key: "quietTest")))
        XCTAssertFalse(seen.moving)
        _ = try await web.evaluateJavaScript("document.body.insertAdjacentHTML('beforeend', '<p id=once>once</p>'); document.getAnimations().length")
        seen = PageQuiet(try await run(web, PageScripts.watched(key: "quietTest")))
        XCTAssertTrue(seen.moving)
    }

    func testAPageThatIsOneMainOpensByItself() async throws {
        let sections = (1...6).map { n in
            "<h2>Part \(n)</h2><p>" + (1...20).map { "<a href='/\(n)/\($0)'>link \(n) \($0)</a>" }.joined(separator: " words between ") + "</p>"
        }.joined()
        let web = try await page("<title>one</title><main><h1>All of it</h1>\(sections)</main>")
        let options: [String: Any] = ["mode": "see", "open": [String](), "want": "", "most": 60, "depth": 1, "chars": 4000, "mark": "m:"]
        let text = try await run(web, PageScripts.outline(key: "outlineTest", snap: 1, options: options))["text"] as? String ?? ""
        for n in 1...6 { XCTAssertTrue(text.contains("§part-\(n) "), text) }
        let exact = try await run(web, PageScripts.outline(key: "outlineTest", snap: 2, options: options.merging(["exact": true]) { $1 }))["text"] as? String ?? ""
        XCTAssertFalse(exact.contains("§part-1 "), "asked for one level, one it is")
    }
}
