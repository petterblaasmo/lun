import AppKit
import Combine
import XCTest
@testable import Search

/// A tab picked tells the window what changed and nothing else. Each time it
/// is told, everything that watches it is drawn again: a plain pick said it
/// nine times over, a click on the tab already in front seven.
@MainActor
final class BrowserSelectNotifyTests: XCTestCase {
    private var browsers: [Browser] = []
    private var restorePreferences: (() -> Void)?
    private var activationPolicy: NSApplication.ActivationPolicy?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for browser in browsers { browser.closeAll() }
        browsers.removeAll()
        restorePreferences?()
        if let activationPolicy { NSApp.setActivationPolicy(activationPolicy) }
        try await super.tearDown()
    }

    func testAPlainPickSaysOneThing() {
        let browser = makeBrowser()
        browser.select(browser.tabs[1])
        XCTAssertEqual(told(browser) { browser.select(browser.tabs[0]) }, 1, "the tab in front, and nothing else")
        XCTAssertEqual(browser.activeID, browser.tabs[0].id)
    }

    func testPickingTheTabInFrontSaysNothing() {
        let browser = makeBrowser()
        browser.select(browser.tabs[1])
        XCTAssertEqual(told(browser) { browser.select(browser.tabs[1]) }, 0)
    }

    func testTheOtherHalfOfAPairSaysNoMoreThanItsOwn() {
        let browser = makeBrowser(split: true)
        browser.pair(browser.tabs[1], with: browser.tabs[0], onLeft: false)
        browser.select(browser.tabs[0])
        // The half in front, and the pair's own note of which it is.
        XCTAssertLessThanOrEqual(told(browser) { browser.focusPane(browser.tabs[1]) }, 2)
        XCTAssertEqual(browser.activeID, browser.tabs[1].id)
        XCTAssertEqual(told(browser) { browser.focusPane(browser.tabs[1]) }, 0)
    }

    /// What is out is put away all the same.
    func testAPickPutsAwayWhatIsUp() {
        let browser = makeBrowser()
        let tabs = browser.tabs
        browser.select(tabs[1])
        browser.edit()
        XCTAssertTrue(browser.editing)
        browser.select(tabs[0])
        XCTAssertFalse(browser.editing, "the field over the page")
        XCTAssertEqual(browser.typed, "")

        browser.summon()
        XCTAssertTrue(browser.summoning)
        browser.select(tabs[1])
        XCTAssertFalse(browser.summoning, "the switcher")
        XCTAssertFalse(browser.editing)

        browser.beginTabEdit(tabs[1], card: false)
        XCTAssertEqual(browser.editingTab, tabs[1].id)
        browser.select(tabs[0])
        XCTAssertNil(browser.editingTab, "the address typed in a tab")
        XCTAssertEqual(browser.tabDraft, "")
    }

    /// A blank tab shows the field without `editing` ever being set: what
    /// goes with the field goes with it all the same.
    func testASiteInABlankTabsFieldGoesWithIt() {
        let browser = makeBrowser()
        browser.newTab()
        XCTAssertTrue(browser.active?.isBlank == true)
        XCTAssertFalse(browser.editing)
        browser.siteChip = SearchSite(name: "Reddit", host: "reddit.com", template: "https://www.reddit.com/search/?q=%s")
        browser.select(browser.tabs[0])
        XCTAssertNil(browser.siteChip, "the site is that field's, not the next one's")
    }

    // MARK: -

    /// How many times the window says it changes while `act` runs.
    private func told(_ browser: Browser, _ act: () -> Void) -> Int {
        var told = 0
        let watch = browser.objectWillChange.sink { _ in told += 1 }
        act()
        watch.cancel()
        return told
    }

    private func makeBrowser(split: Bool = false) -> Browser {
        _ = NSApplication.shared
        activationPolicy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let before = (prefs.usesTabGroups, prefs.splitView, prefs.addressLine)
        restorePreferences = { (prefs.usesTabGroups, prefs.splitView, prefs.addressLine) = before }
        prefs.usesTabGroups = false
        prefs.splitView = split
        prefs.addressLine = false
        let browser = Browser(record: WindowRecord())
        // Up in a world never used before, and nothing comes over it.
        browser.welcoming = false
        browsers.append(browser)
        for word in ["one", "two", "three"] {
            if browser.tabs.last?.isBlank != true { browser.newTab() }
            browser.tabs.last?.restore(url: URL(string: "https://example.invalid/\(word)")!, title: word)
        }
        return browser
    }
}
