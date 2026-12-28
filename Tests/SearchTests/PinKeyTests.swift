import AppKit
import XCTest
@testable import Search

/// Pin Tab and Pin Tab as Row on keys of your own: each pins the tab on
/// screen, and on a pinned tab unpins it. With the rows off, the row's
/// pins a square.
@MainActor
final class PinKeyTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testPinTabPinsASquareAndUnpins() throws {
        try withBrowser(rows: true) { browser, tab in
            press("tabs.pin", browser)
            XCTAssertNotNil(tab.pin)
            XCTAssertFalse(tab.listed, "a square")
            press("tabs.pin", browser)
            XCTAssertNil(tab.pin, "the same key unpins it")
        }
    }

    func testPinTabAsRowPinsARowAndUnpins() throws {
        try withBrowser(rows: true) { browser, tab in
            press("tabs.pinRow", browser)
            XCTAssertNotNil(tab.pin)
            XCTAssertTrue(tab.listed, "a row")
            press("tabs.pinRow", browser)
            XCTAssertNil(tab.pin, "the same key unpins it")
        }
    }

    func testWithRowsOffTheRowsKeyPinsASquare() throws {
        try withBrowser(rows: false) { browser, tab in
            press("tabs.pinRow", browser)
            XCTAssertNotNil(tab.pin)
            XCTAssertFalse(tab.listed, "a square, as every pin is with the rows off")
        }
    }

    /// Back to Pinned Page (#1790): a pin that wandered goes home, square
    /// or row; one at its page stays, its letter let be; no other tab moves.
    func testBackToPinnedPageTakesAPinHome() throws {
        for rows in [true, false] {
            // Sites, the page it is pinned at as well: WebKit spells
            // about:blank's # as %23 once it goes there.
            let start = URL(string: "https://pin.invalid/home#part")!
            try withBrowser(rows: rows, at: start) { browser, tab in
                let away = URL(string: "https://pin.invalid/away#part")!
                tab.setAddressOptimistically(away)
                press("tabs.pinHome", browser)
                XCTAssertEqual(tab.address, away, "a tab that is no pin has no page to go back to")

                browser.pin(tab, listed: rows)
                let home = try XCTUnwrap(tab.home)
                tab.setAddressOptimistically(URL(string: "https://pin.invalid/further")!)
                press("tabs.pinHome", browser)
                XCTAssertEqual(tab.address, home, rows ? "a row" : "a square")

                press("tabs.pinHome", browser)
                XCTAssertEqual(tab.address, home)
                XCTAssertNil(browser.editingPin, "at home, the letter isn't changed as a double-click's is")
            }
        }
    }

    func testBackToPinnedPageHasNoKeyUntilYouGiveItOne() throws {
        XCTAssertNil(try XCTUnwrap(Command.named("tabs.pinHome")).defaultKey)
    }

    /// As a key of your own runs it, through its command.
    private func press(_ id: String, _ browser: Browser) {
        guard let command = Command.named(id) else { return XCTFail("no \(id) command") }
        command.run(browser)
    }

    private func withBrowser(rows: Bool, at start: URL = URL(string: "about:blank#pin")!,
                             _ body: (Browser, Tab) throws -> Void) throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        let prefs = browser.prefs
        let saved = (prefs.defaultSidebar, prefs.usesTabGroups, prefs.listsPins)
        defer {
            for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
            browser.closeAll()
            (prefs.defaultSidebar, prefs.usesTabGroups, prefs.listsPins) = saved
        }
        prefs.defaultSidebar = true
        prefs.usesTabGroups = false
        prefs.listsPins = rows
        browser.newTab()
        let tab = try XCTUnwrap(browser.tabs.last)
        tab.restore(url: start, title: "Pin")
        browser.select(tab)
        try body(browser, tab)
    }
}
