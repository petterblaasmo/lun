import AppKit
import XCTest
@testable import Search

/// ⌘T and ⌘K come up over the page after the address line was clicked
/// into (#1374). The click marks the field as the line's (inlineEdit), and
/// nothing put that mark away: the next ⌘T came up in the line instead of
/// floating, and with Always show the address bar turned off, nowhere.
@MainActor
final class AddressLineLaunchTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func page() throws -> (Browser, () -> Void) {
        _ = NSApplication.shared
        let prefs = Shared.prefs
        let before = (prefs.floatingNewTab, prefs.addressLine)
        prefs.floatingNewTab = true
        prefs.addressLine = true
        let browser = Browser(record: WindowRecord())
        browser.welcoming = false
        browser.newsShowing = false
        browser.newTab()
        let tab = try XCTUnwrap(browser.active)
        tab.go(to: URL(string: "about:blank")!)
        XCTAssertFalse(browser.fieldShowing)
        return (browser, {
            browser.closeAll()
            (prefs.floatingNewTab, prefs.addressLine) = before
        })
    }

    /// The line's field, as a click on it raises it (AddressLine).
    private func clickLine(_ browser: Browser) {
        browser.edit()
        browser.inlineEdit = true
        XCTAssertTrue(browser.editingInline)
    }

    func testCommandTFloatsAfterTheLineWasClicked() throws {
        let (browser, done) = try page()
        defer { done() }
        clickLine(browser)
        // Put away (Escape, a click on the page), then ⌘T.
        browser.editing = false
        XCTAssertFalse(browser.inlineEdit, "the field put away is no longer the line's")
        browser.launch()
        XCTAssertTrue(browser.launching)
        XCTAssertFalse(browser.editingInline, "⌘T's field floats over the page")

        // With the line turned off, ⌘T still brings its field.
        browser.launch()
        XCTAssertFalse(browser.launching)
        browser.prefs.addressLine = false
        browser.launch()
        XCTAssertTrue(browser.launching)
        XCTAssertFalse(browser.editingInline)
    }

    func testCommandTAndKFromTheLinesFieldFloat() throws {
        let (browser, done) = try page()
        defer { done() }
        clickLine(browser)
        browser.launch()
        XCTAssertTrue(browser.launching)
        XCTAssertFalse(browser.editingInline)

        browser.editing = false
        clickLine(browser)
        browser.summon()
        XCTAssertTrue(browser.editing)
        XCTAssertFalse(browser.editingInline, "⌘K's switcher floats over the page")
    }

    /// A page in front, another open at `host`, and ⌘T's field listing open
    /// tabs, as Lun has it for everyone (RetiredSettings).
    private func besideAnOpenTab(_ body: (_ browser: Browser, _ below: Tab, _ open: Tab, _ host: String) throws -> Void) throws {
        let (browser, done) = try page()
        let prefs = browser.prefs
        let before = (prefs.arcTabPopup, prefs.returnTakesTop)
        defer {
            (prefs.arcTabPopup, prefs.returnTakesTop) = before
            done()
        }
        prefs.arcTabPopup = true
        prefs.returnTakesTop = true
        let host = "tube-\(UUID().uuidString.prefix(8).lowercased()).example.com"
        let below = try XCTUnwrap(browser.active)
        let open = browser.open(URL(string: "https://\(host)/watch?v=1")!, foreground: false)
        open.restore(url: URL(string: "https://\(host)/watch?v=1")!, title: "a video")
        XCTAssertEqual(browser.active?.id, below.id)
        try body(browser, below, open, host)
    }

    /// ⌘Return in ⌘T's floating field opens exactly what is in the field,
    /// in a tab of its own: not the open tab picked for it as it was typed
    /// (#1355, upstream Search #2308). Return still goes to that tab.
    func testCommandReturnInTheFloatingFieldTakesTheFieldAsItIs() throws {
        try besideAnOpenTab { browser, below, open, host in
            let count = browser.tabs.count
            browser.launch()
            XCTAssertTrue(browser.launching)
            browser.typed = host
            let picked = try XCTUnwrap(browser.picked)
            XCTAssertEqual(browser.offers[picked].tab, open.id, "the open tab is what Return takes")
            browser.submit(aside: true)
            XCTAssertEqual(browser.tabs.count, count + 1, "a tab of its own")
            let made = try XCTUnwrap(browser.active)
            XCTAssertNotEqual(made.id, open.id, "not the open tab")
            XCTAssertNotEqual(made.id, below.id, "in front, not behind the page")
            XCTAssertEqual(made.address?.host(), host)
            XCTAssertNotEqual(made.address?.path(), "/watch")
            XCTAssertFalse(browser.launching)
            browser.close(made)

            // Words that are no address: searched for as they are.
            browser.select(below)
            browser.launch()
            browser.typed = "\(host) home page"
            browser.submit(aside: true)
            XCTAssertEqual(browser.tabs.count, count + 1)
            XCTAssertEqual(browser.active?.address, browser.searchURL(for: "\(host) home page"))

            browser.select(below)
            browser.launch()
            browser.typed = host
            browser.submit()
            XCTAssertEqual(browser.active?.id, open.id, "Return is as it was")
            XCTAssertEqual(browser.tabs.count, count + 1)
        }
    }

    /// The start of an address, with its ending in grey: ⌘Return leaves the
    /// ending, and takes the address once Tab has put it in the field.
    func testCommandReturnTakesAnAddressFinishedWithTabOnly() throws {
        try besideAnOpenTab { browser, below, open, host in
            let count = browser.tabs.count
            let start = String(host.prefix(9))
            browser.launch()
            browser.typed = start
            XCTAssertNotNil(browser.ending)
            browser.submit(aside: true)
            XCTAssertEqual(browser.tabs.count, count + 1)
            XCTAssertEqual(browser.active?.address, browser.searchURL(for: start))

            browser.select(below)
            browser.launch()
            browser.typed = start
            // Walked to, as Tab does it: the field shows the row.
            browser.picked = try XCTUnwrap(browser.offers.firstIndex { $0.tab == open.id })
            XCTAssertEqual(browser.completed, open.label)
            browser.submit(aside: true)
            XCTAssertEqual(browser.tabs.count, count + 2, "a tab of its own")
            XCTAssertNotEqual(browser.active?.id, open.id)
            XCTAssertEqual(browser.active?.address, open.address)
        }
    }

    /// The empty field's New Tab row (#1353) is still what ⌘Return takes:
    /// with nothing typed there is nothing of the field's to open instead.
    func testCommandReturnInTheEmptyFloatingFieldStillOpensANewTab() throws {
        let (browser, done) = try page()
        defer { done() }
        let below = try XCTUnwrap(browser.active)
        let count = browser.tabs.count
        browser.launch()
        XCTAssertTrue(browser.launching)
        XCTAssertEqual(browser.picked, 0)
        browser.submit(aside: true)
        XCTAssertEqual(browser.tabs.count, count + 1)
        XCTAssertNotEqual(browser.active?.id, below.id)
        XCTAssertEqual(browser.active?.isBlank, true)
        XCTAssertFalse(browser.launching)
    }
}
