import AppKit
import XCTest
@testable import Search

/// View › Clear Site Data and Reload (#1302): Site Information's Clear
/// Cookies and Site Data from the menu, a key of your own or the address
/// field. No key until you give one, and only with a web site in front.
@MainActor
final class ClearSiteDataCommandTests: XCTestCase {
    private let id = "view.clearSiteData"

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testIsAViewCommandWithNoKeyUntilYouGiveIt() throws {
        let command = try XCTUnwrap(Command.named(id))
        XCTAssertEqual(command.section, .view)
        XCTAssertEqual(command.title, "Clear Site Data and Reload")
        XCTAssertNil(command.baseKey, "it signs you out of the site")
        XCTAssertNil(command.defaultKey)
    }

    func testOnlyAWebSiteHasDataToClear() {
        XCTAssertTrue(Browser.hasSiteData(URL(string: "https://example.com/a")))
        XCTAssertTrue(Browser.hasSiteData(URL(string: "http://127.0.0.1:8080/")))
        XCTAssertFalse(Browser.hasSiteData(nil))
        XCTAssertFalse(Browser.hasSiteData(URL(string: "about:blank")))
        XCTAssertFalse(Browser.hasSiteData(URL(string: "file:///tmp/a.html")))
        XCTAssertFalse(Browser.hasSiteData(URL(string: "\(InternalPage.scheme)://settings")))
        XCTAssertFalse(Browser.hasSiteData(URL(string: "data:text/html,hi")))
    }

    func testEnabledOnlyWithAWebSiteInFront() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        browser.newTab()
        let tab = try XCTUnwrap(browser.tabs.last)
        browser.select(tab)
        let offered = AddressCommand.menu(id)

        tab.restore(url: URL(string: "about:blank")!, title: "Blank")
        XCTAssertFalse(browser.canClearSiteData, "blank")
        XCTAssertFalse(offered.available(in: browser))
        XCTAssertFalse(AddressCommand.listed("clear site data", in: browser).contains(offered))

        tab.restore(url: URL(string: "\(InternalPage.scheme)://settings")!, title: "Settings")
        XCTAssertFalse(browser.canClearSiteData, "Settings")
        XCTAssertFalse(offered.available(in: browser))

        tab.restore(url: URL(string: "https://example.com/account")!, title: "Example")
        XCTAssertTrue(browser.canClearSiteData, "a web site")
        XCTAssertTrue(browser.siteDataTab === tab)
        XCTAssertTrue(offered.available(in: browser))
        XCTAssertTrue(AddressCommand.listed("clear site data", in: browser).contains(offered))
        XCTAssertTrue(AddressCommand.listed("cookies", in: browser).contains(offered), "found by what it clears")
    }
}
