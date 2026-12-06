import XCTest
@testable import Search

/// Settings' menu bar over the page in full screen (#2112): off unless
/// turned on, the bars come down by what the menu bar brings down, over the
/// page, which stays where it is (FullScreenReveal, #449); on, nothing
/// moves and the menu bar lies over the bars as well.
@MainActor
final class MenuBarOverPageTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testOffByDefaultTheBarsComeDownAndOnTheyStay() {
        let saved = Store.settings.object(forKey: "window.menuBarOver")
        defer { Store.settings.set(saved, forKey: "window.menuBarOver") }
        Store.settings.removeObject(forKey: "window.menuBarOver")

        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        let was = browser.prefs.menuBarOverPage
        defer { browser.prefs.menuBarOverPage = was }
        XCTAssertFalse(Preferences().menuBarOverPage, "off unless turned on")
        browser.prefs.menuBarOverPage = false
        browser.revealInset = 24
        XCTAssertEqual(browser.revealPush, 24, "off, the bars come down with the menu bar")

        XCTAssertTrue(SettingsIndex.apply("window.menuBarOver", true, to: browser.prefs))
        XCTAssertTrue(Preferences().menuBarOverPage, "kept")
        XCTAssertEqual(browser.revealPush, 0, "on, nothing moves")
        XCTAssertEqual(browser.revealInset, 24, "the reveal is still measured, only not followed")

        XCTAssertTrue(SettingsIndex.apply("window.menuBarOver", false, to: browser.prefs))
        XCTAssertEqual(browser.revealPush, 24)
    }

    /// Found, with its switch, but not a row of its own: Settings has no
    /// room for one more (RetiredSettingsTests.testRowsLeft).
    func testFoundOnlyByTheFindField() {
        let row = SettingsIndex.item("window.menuBarOver")
        XCTAssertEqual(row?.findOnly, true)
        XCTAssertEqual(row?.page, .appearance)
        XCTAssertEqual(row?.kind, .control)
        XCTAssertFalse(RetiredSettings.rows.contains("window.menuBarOver"))
        XCTAssertTrue(SettingsIndex.find("full screen menu bar").contains { $0.id == "window.menuBarOver" })
        XCTAssertTrue(SettingsIndex.find("overlay").contains { $0.id == "window.menuBarOver" })
    }
}
