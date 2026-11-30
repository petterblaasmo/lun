import AppKit
import WebKit
import XCTest
@testable import Search

/// #355: Settings › Tabs › ⌘W closes the tab under the address field. On,
/// ⌘W with the field raised over a page by ⌘L or ⌘K closes the tab and puts
/// the field away with it; off, it only puts the field away, as before.
/// ⌘T's floating new tab is only put away either way.
@MainActor
final class CloseUnderFieldTests: XCTestCase {
    private var browser: Browser!
    private var was = false
    private var floated = false

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        browser = Browser(record: WindowRecord())
        browser.welcoming = false
        was = browser.prefs.closesTabUnderField
        floated = browser.prefs.floatingNewTab
        browser.closeAll()
    }

    override func tearDown() {
        browser?.closeAll()
        browser?.prefs.closesTabUnderField = was
        browser?.prefs.floatingNewTab = floated
        browser = nil
        super.tearDown()
    }

    /// Two pages, the second in front.
    private func twoPages() -> (one: Tab, two: Tab) {
        let pages = ["one", "two"].map { name in
            let tab = Tab(configuration: Web.configuration(space: browser.spaceID))
            tab.restore(url: URL(string: "https://example.com/\(name)")!, title: name)
            return tab
        }
        browser.showRow(pages, active: pages[1].id)
        return (pages[0], pages[1])
    }

    func testOffByDefault() {
        let store = Store.settings
        let kept = store.object(forKey: "field.closesTab")
        defer {
            if let kept { store.set(kept, forKey: "field.closesTab") } else { store.removeObject(forKey: "field.closesTab") }
        }
        store.removeObject(forKey: "field.closesTab")
        XCTAssertFalse(Preferences().closesTabUnderField)
    }

    func testOffCommandLThenWPutsTheFieldAway() {
        browser.prefs.closesTabUnderField = false
        let (one, two) = twoPages()
        browser.edit()
        XCTAssertTrue(browser.editing)
        browser.closeFront()
        XCTAssertFalse(browser.editing)
        XCTAssertEqual(browser.tabs.map(\.id), [one.id, two.id])
    }

    func testOnCommandLThenWClosesTheTab() {
        browser.prefs.closesTabUnderField = true
        let (one, _) = twoPages()
        browser.edit()
        XCTAssertTrue(browser.editing)
        browser.closeFront()
        XCTAssertFalse(browser.editing)
        XCTAssertEqual(browser.tabs.map(\.id), [one.id])
    }

    func testOnCommandKThenWClosesTheTab() {
        browser.prefs.closesTabUnderField = true
        let (one, _) = twoPages()
        browser.summon()
        XCTAssertTrue(browser.editing)
        browser.closeFront()
        XCTAssertFalse(browser.editing)
        XCTAssertEqual(browser.tabs.map(\.id), [one.id])
    }

    func testOnCommandTThenWOnlyPutsTheNewTabAway() {
        browser.prefs.closesTabUnderField = true
        browser.prefs.floatingNewTab = true
        let (one, two) = twoPages()
        browser.launch()
        XCTAssertTrue(browser.launching)
        browser.closeFront()
        XCTAssertFalse(browser.launching)
        XCTAssertEqual(browser.tabs.map(\.id), [one.id, two.id])
    }
}
