import AppKit
import XCTest
@testable import Search

/// ⌘T always opens another tab (#1945 upstream; idea 1638): off, ⌘T goes to
/// the empty new tab already open; on, each ⌘T opens one more, as in
/// Safari. Found in Settings' find field. No window is shown.
@MainActor
final class NewTabEveryTimeTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func window(everyTime: Bool, privately: Bool = false) -> (Browser, () -> Void) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let before = (prefs.newTabEveryTime, prefs.floatingNewTab)
        prefs.newTabEveryTime = everyTime
        prefs.floatingNewTab = false
        let browser = Browser(record: WindowRecord(), privately: privately)
        browser.welcoming = false
        browser.newsShowing = false
        return (browser, {
            browser.closeAll()
            (prefs.newTabEveryTime, prefs.floatingNewTab) = before
        })
    }

    private func blanks(_ browser: Browser) -> [Tab] {
        browser.tabs.filter { $0.pin == nil && $0.isBlank }
    }

    func testOffByDefault() {
        Store.settings.removeObject(forKey: "tabs.newEveryTime")
        XCTAssertFalse(Preferences().newTabEveryTime)
    }

    func testOffCommandTStaysOnTheEmptyTab() {
        let (browser, done) = window(everyTime: false)
        defer { done() }
        let before = blanks(browser).count
        let first = browser.activeID
        browser.launch()
        browser.launch()
        XCTAssertEqual(blanks(browser).count, before, "no row of empty tabs")
        XCTAssertEqual(browser.activeID, first)
    }

    func testOnEachCommandTOpensAnotherTabBesideAnEmptyOne() {
        let (browser, done) = window(everyTime: true)
        defer { done() }
        // A window opens with an empty tab of its own: each ⌘T adds one
        // beside it, none is reused.
        let before = blanks(browser).count
        var seen = Set(blanks(browser).map(\.id))
        for _ in 0..<3 {
            browser.launch()
            XCTAssertTrue(seen.insert(browser.activeID ?? UUID()).inserted, "⌘T opened another tab")
        }
        XCTAssertEqual(blanks(browser).count, before + 3)
    }

    func testOnInAPrivateWindowToo() {
        let (browser, done) = window(everyTime: true, privately: true)
        defer { done() }
        browser.launch()
        let before = blanks(browser).count
        browser.launch()
        browser.launch()
        XCTAssertEqual(blanks(browser).count, before + 2)
        XCTAssertTrue(blanks(browser).allSatisfy(\.shy))
    }

    func testFoundInSettingsWithoutARowOfItsOwn() throws {
        let item = try XCTUnwrap(SettingsIndex.item("tabs.newEveryTime"))
        XCTAssertTrue(item.findOnly)
        XCTAssertFalse(SettingsIndex.items(in: item.group).contains { $0.id == item.id })
        for words in ["cmd t", "empty tab", "another tab"] {
            XCTAssertTrue(SettingsIndex.find(words).contains { $0.id == "tabs.newEveryTime" }, words)
        }
        XCTAssertTrue(SettingsFile.keys.contains("tabs.newEveryTime"))
    }
}
