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

    /// The strip put away and out again follows it as well, so a press on a
    /// tab is the tab's and never the page's under it (#1713).
    func testTheFoldedStripLiesWhereTheMenuBarPushesIt() {
        let browser = Browser(record: WindowRecord())
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 1000, height: 600),
                              styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let was = browser.prefs.menuBarOverPage
        browser.sidebar = false
        browser.prefs.menuBarOverPage = false
        defer {
            browser.prefs.menuBarOverPage = was
            browser.window = nil
            browser.closeAll()
            window.close()
        }
        browser.window = window
        let strip = browser.layout.strip
        XCTAssertTrue(browser.columnLies(at: NSPoint(x: 400, y: 600 - strip + 2)))
        XCTAssertFalse(browser.columnLies(at: NSPoint(x: 400, y: 600 - strip - 2)))
        browser.revealInset = 60
        XCTAssertTrue(browser.columnLies(at: NSPoint(x: 400, y: 600 - 60 - strip + 2)))
        XCTAssertFalse(browser.columnLies(at: NSPoint(x: 400, y: 600 - 60 - strip - 2)))
        browser.prefs.menuBarOverPage = true
        XCTAssertFalse(browser.columnLies(at: NSPoint(x: 400, y: 600 - strip - 2)))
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
