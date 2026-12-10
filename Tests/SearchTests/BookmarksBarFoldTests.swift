import AppKit
import XCTest
@testable import Search

/// The bookmarks bar with the sidebar hidden (⌘S): it goes with the tabs,
/// unless the address has its row above the page. That row stays, and the
/// bar under it (#1399). Tests/bookmarks_bar_folded.py has where it is drawn.
@MainActor
final class BookmarksBarFoldTests: XCTestCase {
    private var browser: Browser?
    private var restore: (() -> Void)?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        browser?.closeAll()
        browser = nil
        restore?()
        restore = nil
        try await super.tearDown()
    }

    func testTheBarStaysUnderTheAddressRow() {
        let (browser, prefs) = open()
        for side in [SidebarPosition.left, .right] {
            prefs.sidePosition = side
            browser.folded = false
            XCTAssertTrue(browser.bookmarksBarForTab, "\(side): shown")
            browser.folded = true
            XCTAssertTrue(browser.layout.toolbar, "\(side): the row stays")
            XCTAssertTrue(browser.bookmarksBarForTab, "\(side): hidden, the bar stays under the row")
        }
        prefs.bookmarksBar = false
        XCTAssertFalse(browser.bookmarksBarForTab, "switched off, it is off")
    }

    func testWithoutTheRowTheBarGoesWithTheTabs() {
        let (browser, prefs) = open()
        browser.folded = true
        prefs.addressPlace = .side
        XCTAssertFalse(browser.bookmarksBarForTab, "the address in the sidebar")
        prefs.addressPlace = .page
        prefs.addressLine = false
        XCTAssertFalse(browser.bookmarksBarForTab, "no address")
        prefs.addressLine = true
        prefs.defaultSidebar = false
        XCTAssertFalse(browser.bookmarksBarForTab, "tabs across the top, whose address row goes with them")
    }

    func testOnlyOnNewTabsIsStillOnlyThere() {
        let (browser, prefs) = open()
        prefs.bookmarksNewTabOnly = true
        browser.folded = true
        XCTAssertTrue(browser.bookmarksBarForTab, "a new tab")
        browser.tabs.last?.restore(url: URL(string: "about:blank#one")!, title: "one")
        XCTAssertFalse(browser.bookmarksBarForTab, "a page")
    }

    private func open() -> (Browser, Preferences) {
        _ = NSApplication.shared
        let prefs = Shared.prefs
        let was = (prefs.bookmarksBar, prefs.bookmarksNewTabOnly, prefs.addressLine, prefs.addressPlace,
                   prefs.defaultSidebar, prefs.sidePosition)
        restore = {
            (prefs.bookmarksBar, prefs.bookmarksNewTabOnly, prefs.addressLine, prefs.addressPlace,
             prefs.defaultSidebar, prefs.sidePosition) = was
        }
        (prefs.bookmarksBar, prefs.bookmarksNewTabOnly, prefs.addressLine, prefs.addressPlace,
         prefs.defaultSidebar, prefs.sidePosition) = (true, false, true, .page, true, .left)
        let browser = Browser(record: WindowRecord())
        self.browser = browser
        return (browser, prefs)
    }
}
