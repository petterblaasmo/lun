import AppKit
import XCTest
@testable import Search

/// View › Side Panel's list: the last sites you put there, newest first, five
/// at most and each once; never from a private window, gone with the history,
/// and with the site an older Lun kept as its first line.
@MainActor
final class PanelSitesTests: XCTestCase {
    private var made: [Browser] = []
    private var prefs: Preferences { Shared.prefs }

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        // Put back by TestWorld (KeptSettings).
        prefs.keepsHistory = true
        prefs.panelRecent = []
        prefs.panelSite = ""
    }

    override func tearDown() async throws {
        for browser in made {
            browser.closeSidePanel()
            if Browsers.all.contains(where: { $0 === browser }) { Browsers.discard(browser) }
            browser.closeAll()
        }
        made.removeAll()
        try await super.tearDown()
    }

    /// Hosts nobody has, so nothing is ever loaded.
    private func site(_ name: String, _ path: String = "") -> URL { URL(string: "https://\(name).invalid/\(path)")! }

    private func window(privately: Bool = false) -> Browser {
        let browser = Browser(record: WindowRecord(), privately: privately)
        Browsers.register(browser)
        made.append(browser)
        return browser
    }

    private func front(_ url: URL, title: String, in browser: Browser) throws -> Tab {
        browser.newTab()
        let tab = try XCTUnwrap(browser.tabs.last)
        browser.select(tab)
        tab.restore(url: url, title: title)
        return tab
    }

    // MARK: - the list

    func testNewestFirstAndFiveAtMost() {
        var list: [PanelSites.Site] = []
        for name in ["a", "b", "c", "d", "e", "f"] { list = PanelSites.putting(site(name), title: name, in: list) }
        XCTAssertEqual(list.map(\.name), ["f", "e", "d", "c", "b"])
        XCTAssertEqual(list.first?.url, site("f"))
    }

    func testASiteIsThereOnceWithItsLastAddress() {
        var list = PanelSites.putting(site("a", "one"), title: "One", in: [])
        list = PanelSites.putting(site("b"), title: "B", in: list)
        list = PanelSites.putting(site("www.a", "two"), title: "Two", in: list)
        XCTAssertEqual(list, [PanelSites.Site(name: "Two", url: site("www.a", "two")), PanelSites.Site(name: "B", url: site("b"))])

        // Picked from the menu, which has no title to give: its name stays.
        list = PanelSites.putting(site("b"), in: list)
        XCTAssertEqual(list.map(\.name), ["B", "Two"])
    }

    func testOnlyTheWeb() {
        for address in ["file:///etc/hosts", "about:blank", "javascript:alert(1)", "\(InternalPage.scheme)://settings"] {
            XCTAssertEqual(PanelSites.putting(URL(string: address), title: "No", in: []), [], address)
        }
        XCTAssertEqual(PanelSites.putting(nil, in: []), [])
        XCTAssertEqual(PanelSites.putting(URL(string: "http://localhost:3000/"), in: []).map(\.name), ["localhost:3000"])
    }

    func testTheNameIsTheSitesElseThePagesElseTheHost() {
        XCTAssertEqual(PanelSites.name(for: URL(string: "https://www.claude.ai/chat/1")!, title: "A long letter"), "Claude")
        XCTAssertEqual(PanelSites.name(for: site("a"), title: "  Notes\nof mine "), "Notes of mine")
        XCTAssertEqual(PanelSites.name(for: site("www.a"), title: " "), "a.invalid")
        let long = PanelSites.name(for: site("a"), title: String(repeating: "x", count: 200))
        XCTAssertEqual(long.count, PanelSites.longest)
        XCTAssertTrue(long.hasSuffix("…"))
    }

    // MARK: - what is kept

    func testKeptAcrossLaunchesAndWhatIsNoSiteIsPassedOver() {
        prefs.panelRecent = PanelSites.putting(site("a"), title: "A", in: [])
        XCTAssertEqual(Preferences().panelRecent, [PanelSites.Site(name: "A", url: site("a"))])

        Store.settings.set([["name": "File", "url": "file:///etc/hosts"], ["name": "", "url": "https://a.invalid/"], 3], forKey: "panel.recent")
        XCTAssertEqual(Preferences().panelRecent, [])
        prefs.panelRecent = []
    }

    /// A Lun from before the list kept only the last site.
    func testTheSiteAnOlderLunKeptIsTheFirstLine() throws {
        prefs.panelSite = "https://claude.ai/new"
        XCTAssertEqual(prefs.panelSites, [PanelSites.Site(name: "Claude", url: URL(string: "https://claude.ai/new")!)])

        let browser = window()
        XCTAssertTrue(browser.showSiteInPanel(site("a"), title: "A"))
        XCTAssertEqual(prefs.panelSites.map(\.name), ["A", "Claude"], "and it stays, under the next one")
        XCTAssertEqual(prefs.panelSite, site("a").absoluteString)
    }

    func testNothingFromAPrivateWindowOrAPrivateTab() throws {
        prefs.panelSite = site("a").absoluteString
        let shy = window(privately: true)
        XCTAssertTrue(shy.showSiteInPanel(site("secret"), title: "Secret"))
        XCTAssertEqual(prefs.panelSites.map(\.url), [site("a")])
        XCTAssertEqual(prefs.panelSite, site("a").absoluteString)

        let tab = try XCTUnwrap(shy.active)
        tab.restore(url: site("other"), title: "Other")
        XCTAssertFalse(shy.canPanelPage)
        shy.closeSidePanel()
        shy.openInSidePanel(tab)
        XCTAssertFalse(shy.sidePanelShown)
    }

    func testWithNoHistoryKeptOnlyTheLastSiteIs() {
        prefs.keepsHistory = false
        let browser = window()
        browser.showSiteInPanel(site("a"), title: "A")
        browser.showSiteInPanel(site("b"), title: "B")
        XCTAssertEqual(prefs.panelRecent, [])
        XCTAssertEqual(prefs.panelSites.map(\.url), [site("b")])
    }

    // MARK: - forgotten

    func testClearListAndAllHistoryForgetIt() {
        let browser = window()
        browser.showSiteInPanel(site("a"), title: "A")
        browser.showSiteInPanel(site("b"), title: "B")
        XCTAssertEqual(prefs.panelSites.count, 2)

        // It has no times of its own, so a part of the history leaves it.
        browser.clearHistory(range: .lastHour)
        XCTAssertEqual(prefs.panelSites.count, 2)

        browser.clearHistory()
        XCTAssertEqual(prefs.panelSites, [])
        XCTAssertEqual(prefs.panelSite, "", "nor does Show Side Panel bring it back")

        browser.showSiteInPanel(site("c"), title: "C")
        prefs.forgetPanelSites()
        XCTAssertEqual(prefs.panelSites, [])
        XCTAssertEqual(Preferences().panelSites, [])
    }

    // MARK: - the first time

    func testShowSidePanelWithNothingKeptIsThePageYouAreOn() throws {
        let browser = window()
        let show = AddressCommand.menu("view.sitePanel")
        let tab = try front(URL(string: "about:blank")!, title: "", in: browser)
        XCTAssertFalse(browser.canToggleSitePanel, "nothing to show: greyed out")
        XCTAssertFalse(show.available(in: browser))
        browser.toggleSitePanel()
        XCTAssertFalse(browser.sidePanelShown)

        tab.restore(url: site("a", "page"), title: "A page")
        XCTAssertTrue(browser.canToggleSitePanel)
        XCTAssertTrue(show.available(in: browser))
        browser.toggleSitePanel()
        XCTAssertEqual(browser.sidePanel, SidePanelContent.site(url: site("a", "page"), space: browser.spaceID))
        XCTAssertEqual(prefs.panelSites, [PanelSites.Site(name: "A page", url: site("a", "page"))])

        XCTAssertTrue(browser.canToggleSitePanel, "to close it")
        browser.toggleSitePanel()
        XCTAssertFalse(browser.sidePanelShown)

        // From then on, the last one, whatever is in front.
        tab.restore(url: site("b"), title: "B")
        browser.toggleSitePanel()
        XCTAssertEqual(browser.sidePanel, SidePanelContent.site(url: site("a", "page"), space: browser.spaceID))
    }

    func testAPopupWindowHasNothingToShow() {
        prefs.panelSite = site("a").absoluteString
        let popup = Browser(record: WindowRecord(), websitePopup: true)
        made.append(popup)
        XCTAssertFalse(popup.canToggleSitePanel)
        XCTAssertFalse(popup.canPanelPage)
    }

    func testTheOldNamesStillFindTheRowInSettings() {
        for words in ["side panel", "claude", "chatgpt"] {
            XCTAssertTrue(SettingsIndex.find(words).contains { $0.id == "note.panel" }, words)
        }
    }
}
