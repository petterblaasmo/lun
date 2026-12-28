import AppKit
import WebKit
import XCTest
@testable import Search

/// A website in the side panel is kept once the panel closes, and comes back
/// as it was left: until it has waited half an hour, memory is short, or what
/// it shows is cleared, and never let go of by itself with something typed in
/// it. From Search's SitePanelKeptTests (#2713).
@MainActor
final class SidePanelKeptTests: XCTestCase {
    private let pages = SidePanelPages.shared
    private var browser: Browser!
    private let site = URL(string: "https://panel.example/new")!
    private let chat = "https://panel.example/chat/1"

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        Store.settings.removeObject(forKey: "sleep.limit")
        // A page loads once Shield has its list: not over the one made here.
        await withCheckedContinuation { (ready: CheckedContinuation<Void, Never>) in
            Shield.shared.whenReady { ready.resume() }
        }
        browser = window()
    }

    override func tearDown() async throws {
        PageLimit.timer?.fireDate = Date().addingTimeInterval(60)
        for window in windows {
            window.downloading = []
            Browsers.discard(window)
        }
        windows = []
        browser = nil
        Shared.prefs.panelSite = ""
        Store.settings.removeObject(forKey: "sleep.limit")
    }

    private var windows: [Browser] = []

    /// A window whose own looks never run by themselves here.
    private func window(privately: Bool = false) -> Browser {
        let made = Browser(record: WindowRecord(), privately: privately)
        made.dozing?.fireDate = .distantFuture
        made.pressure?.cancel()
        PageLimit.timer?.fireDate = .distantFuture
        Browsers.register(made)
        windows.append(made)
        return made
    }

    /// The panel open on a page of the site, without a network.
    @discardableResult
    private func open(at place: String? = nil, in window: Browser? = nil) async throws -> WKWebView {
        let window = window ?? browser!, place = place ?? chat
        XCTAssertTrue(window.showSiteInPanel(site))
        let web = try XCTUnwrap(pages.web(in: window))
        web.stopLoading()
        web.loadHTMLString("<title>chat</title><textarea></textarea>", baseURL: URL(string: place))
        try await until("the page arrives") { pages.siteArrived(in: window)?.absoluteString == place && !web.isLoading }
        return web
    }

    private func until(_ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<200 where !done() { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(done(), what)
    }

    private func type(_ text: String, in web: WKWebView) async throws {
        _ = try await web.evaluateJavaScript(
            "const box = document.querySelector('textarea'); box.focus(); document.execCommand('insertText', false, '\(text)'); box.value",
            contentWorld: .page)
        for _ in 0..<50 {
            let held = await unsaved(web)
            if held { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("the page never said it held something typed")
    }

    private func unsaved(_ web: WKWebView) async -> Bool {
        await withCheckedContinuation { c in PageDrafts.unsaved(in: web as? any DraftHolder) { c.resume(returning: $0) } }
    }

    /// The look, with memory to spare unless said, and time for its question.
    private func look(_ pressure: Pressure = .normal) async throws {
        browser.letPanelPageGo(pressure: pressure)
        try await Task.sleep(for: .milliseconds(300))
    }

    // MARK: - kept

    func testClosedAndOpenedAgainIsTheSamePage() async throws {
        let web = try await open()
        try await type("half a thought", in: web)
        browser.closeSidePanel()
        XCTAssertNil(browser.sidePanel)
        XCTAssertNil(pages.web(in: browser))
        XCTAssertTrue(pages.kept(in: browser)?.web === web)
        XCTAssertNil(web.superview, "out of the window")

        browser.toggleSitePanel()
        XCTAssertTrue(browser.sidePanelShown)
        XCTAssertTrue(pages.web(in: browser) === web, "Show Side Panel")
        XCTAssertNil(pages.kept(in: browser))
        let text = try await web.evaluateJavaScript("document.querySelector('textarea').value") as? String
        XCTAssertEqual(text, "half a thought")

        browser.closeSidePanel()
        browser.showSiteInPanel(site, resuming: true)
        XCTAssertTrue(pages.web(in: browser) === web, "its name in View › Side Panel")

        browser.closeSidePanel()
        browser.showSiteInPanel(try XCTUnwrap(URL(string: chat)))
        XCTAssertTrue(pages.web(in: browser) === web, "Open in Side Panel, on the page it is at")
    }

    func testDownloadsInThePanelKeepTheWebsiteToo() async throws {
        let web = try await open()
        browser.toggleDownloadsPanel()
        XCTAssertEqual(browser.sidePanel, .downloads)
        XCTAssertTrue(pages.kept(in: browser)?.web === web)
        browser.closeSidePanel()
        browser.toggleSitePanel()
        XCTAssertTrue(pages.web(in: browser) === web)
    }

    func testAnotherPageOrSiteTakesItsPlace() async throws {
        let web = try await open()
        browser.closeSidePanel()
        browser.showSiteInPanel(site)
        XCTAssertFalse(pages.web(in: browser) === web, "a page asked for by its address is that page")
        XCTAssertNil(pages.kept(in: browser), "one website a window")
        browser.closeSidePanel()

        let again = try await open()
        browser.closeSidePanel()
        browser.showSiteInPanel(try XCTUnwrap(URL(string: "https://other.example/")), resuming: true)
        XCTAssertFalse(pages.web(in: browser) === again)
        XCTAssertNil(pages.kept(in: browser))
    }

    func testOnlyWithItsOwnSignIns() async throws {
        let web = try await open()
        browser.closeSidePanel()
        let fresh = Space(id: UUID(), name: "Fresh", colour: 0, sharesSignIns: false)
        let home = browser.spaceID
        browser.spaces.append(fresh)
        defer { browser.spaceID = home; browser.spaces.removeAll { $0.id == fresh.id } }
        browser.spaceID = fresh.id
        XCTAssertFalse(browser.panelStore(fresh.id) === web.configuration.websiteDataStore)
        browser.toggleSitePanel()
        XCTAssertFalse(pages.web(in: browser) === web)
        XCTAssertEqual(browser.sidePanel, .site(url: site, space: fresh.id), "nor the address it was at")
    }

    func testNothingToComeBackToIsNotKept() async throws {
        browser.showSiteInPanel(site)
        browser.closeSidePanel()
        XCTAssertNil(pages.kept(in: browser), "it never arrived")
        try await open()
        browser.sitePanelToTab()
        XCTAssertNil(pages.kept(in: browser), "it is a tab now")
    }

    func testNothingOfAPrivateWindowIsKept() async throws {
        let shy = window(privately: true)
        try await open(in: shy)
        shy.closeSidePanel()
        XCTAssertNil(pages.kept(in: shy))
        XCTAssertNil(pages.siteLeft(in: shy))
    }

    // MARK: - let go

    func testItGoesAfterHalfAnHourAndOpensWhereItWas() async throws {
        let web = try await open()
        browser.closeSidePanel()
        pages.age(29 * 60, in: browser)
        try await look()
        XCTAssertNotNil(pages.kept(in: browser))
        pages.age(60, in: browser)
        try await look()
        XCTAssertNil(pages.kept(in: browser))
        browser.toggleSitePanel()
        XCTAssertFalse(pages.web(in: browser) === web)
        XCTAssertEqual(browser.sidePanel, .site(url: try XCTUnwrap(URL(string: chat)), space: browser.spaceID))
    }

    func testItGoesSoonerWhenMemoryIsShort() async throws {
        try await open()
        browser.closeSidePanel()
        pages.age(4 * 60, in: browser)
        try await look(.warning)
        XCTAssertNotNil(pages.kept(in: browser))
        pages.age(60, in: browser)
        try await look(.warning)
        XCTAssertNil(pages.kept(in: browser), "a tab's five minutes")

        try await open()
        browser.closeSidePanel()
        try await look(.critical)
        XCTAssertNil(pages.kept(in: browser), "at once")
    }

    func testItGoesWithTheLastWindowClosed() async throws {
        try await open()
        browser.closeSidePanel()
        browser.shut = true
        try await look()
        XCTAssertNil(pages.kept(in: browser))
    }

    func testSomethingTypedStaysThroughAllOfIt() async throws {
        let web = try await open()
        try await type("half a thought", in: web)
        browser.closeSidePanel()
        pages.age(24 * 60 * 60, in: browser)
        try await look()
        try await look(.critical)
        browser.shut = true
        try await look()
        browser.shut = false
        limit(1)
        await PageLimit.look { _ in 100 << 20 }
        XCTAssertTrue(pages.kept(in: browser)?.web === web)

        // Sent, or taken out again: a page like any other.
        _ = try await web.evaluateJavaScript("document.querySelector('textarea').value = ''; 1", contentWorld: .page)
        try await look()
        XCTAssertNil(pages.kept(in: browser))
    }

    /// Not today: the panel's website starts no download and is given no
    /// camera. It is Browser.busy's answer all the same, as for a tab.
    func testAPageInTheMiddleOfSomethingStays() async throws {
        let web = try await open()
        browser.closeSidePanel()
        pages.age(60 * 60, in: browser)
        let download = await web.startDownload(using: URLRequest(url: try XCTUnwrap(URL(string: "http://127.0.0.1:9/file"))))
        browser.downloading.append(download)
        XCTAssertEqual(browser.busy(web), "downloading")
        try await look(.critical)
        XCTAssertNotNil(pages.kept(in: browser))
        browser.downloading = []
        try await look()
        XCTAssertNil(pages.kept(in: browser))
    }

    func testBackInThePanelBeforeItAnsweredItStays() async throws {
        let web = try await open()
        try await type("a", in: web)
        _ = try await web.evaluateJavaScript("document.querySelector('textarea').value = ''; 1", contentWorld: .page)
        browser.closeSidePanel()
        pages.age(60 * 60, in: browser)
        browser.letPanelPageGo(pressure: .normal)
        browser.toggleSitePanel()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(pages.web(in: browser) === web)
        XCTAssertTrue(web.navigationDelegate != nil, "not let go of under the panel")
    }

    /// What it shows cleared, it goes, typed in or not, and so does where it was.
    func testClearedWithHistoryAndSites() async throws {
        let clears: [@MainActor (Browser) -> Void] = [
            { $0.clearHistory() }, { $0.clearHistory(range: .lastHour) }, { $0.clearSites() },
            // A space deleted on another Mac, with no window showing it.
            { _ in Spaces.eraseStore(nil, id: UUID()) },
        ]
        for clear in clears {
            let web = try await open()
            try await type("half a thought", in: web)
            browser.closeSidePanel()
            clear(browser)
            XCTAssertNil(pages.kept(in: browser))

            try await open()
            browser.closeSidePanel()
            pages.age(60 * 60, in: browser)
            try await look()
            XCTAssertNotNil(pages.siteLeft(in: browser))
            clear(browser)
            XCTAssertNil(pages.siteLeft(in: browser))
        }
    }

    func testOneSitesDataClearedTakesOnlyThatSite() async throws {
        let web = try await open()
        browser.closeSidePanel()
        let store = web.configuration.websiteDataStore
        pages.forgetKept(on: ["other.example"], in: store)
        pages.forgetKept(on: ["panel.example"], in: .nonPersistent())
        XCTAssertNotNil(pages.kept(in: browser))
        pages.forgetKept(on: ["www.panel.example"], in: store)
        XCTAssertNil(pages.kept(in: browser), "the same site's")
    }

    func testItGoesWithItsWindow() async throws {
        try await open()
        browser.closeSidePanel()
        let other = window()
        try await open(in: other)
        other.closeSidePanel()
        browser.closeAll()
        XCTAssertNil(pages.kept(in: browser))
        XCTAssertNotNil(pages.kept(in: other), "another window keeps its own")
    }

    func testACrashWhileKeptEndsIt() async throws {
        let web = try await open()
        browser.closeSidePanel()
        web.navigationDelegate?.webViewWebContentProcessDidTerminate?(web)
        XCTAssertNil(pages.kept(in: browser))
        XCTAssertEqual(pages.siteLeft(in: browser)?.absoluteString, chat, "it loads there as the panel opens")
    }

    // MARK: - the ceiling

    private func limit(_ megabytes: Int) { Store.settings.set(megabytes, forKey: "sleep.limit") }

    /// PageLimit counts the website, up or kept, and lets a kept one go in
    /// its turn, five minutes after the panel closed at the soonest.
    func testTheCeilingCountsItAndLetsItGo() async throws {
        let web = try await open()
        let pid = try XCTUnwrap(Stuck.process(of: web))
        let weigh: @MainActor (pid_t) -> UInt64 = { $0 == pid ? 100 << 20 : 0 }
        limit(50)
        await PageLimit.look(weigh: weigh)
        XCTAssertTrue(pages.web(in: browser) === web, "up beside the page, it stays")

        browser.closeSidePanel()
        await PageLimit.look(weigh: weigh)
        XCTAssertNotNil(pages.kept(in: browser), "closed just now")
        pages.age(5 * 60, in: browser)
        limit(100)
        await PageLimit.look(weigh: weigh)
        XCTAssertNotNil(pages.kept(in: browser), "under the ceiling")
        limit(99)
        await PageLimit.look(weigh: weigh)
        XCTAssertNil(pages.kept(in: browser))
        XCTAssertEqual(pages.siteLeft(in: browser)?.absoluteString, chat)
    }

    func testSameSite() throws {
        func same(_ page: String, _ asked: String) throws -> Bool {
            PanelSites.same(try XCTUnwrap(URL(string: page)), as: try XCTUnwrap(URL(string: asked)))
        }
        XCTAssertTrue(try same("https://www.a.example/x", "https://a.example/"))
        XCTAssertTrue(try same("https://a.example/", "http://a.example/"))
        XCTAssertFalse(try same("http://a.example/", "https://a.example/"))
        XCTAssertFalse(try same("http://a.example:8000/", "http://a.example:9000/"))
        XCTAssertFalse(try same("https://b.a.example/", "https://a.example/"))
    }
}
