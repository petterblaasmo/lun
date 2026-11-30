import AppKit
import WebKit
import XCTest
@testable import Search

/// #348: Settings › Tabs › Switching tabs by key leaves out pinned tabs. On,
/// Next and Previous Tab and ⌘1–8 move among regular tabs only, as the ⌃Tab
/// switcher does; from a pin, Next goes to the first regular tab and
/// Previous to the last. Off, pins come first, as before.
@MainActor
final class TabKeysSkipPinsTests: XCTestCase {
    private var browser: Browser!
    private var was = false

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
        was = browser.prefs.switcherLeavesOutPins
        browser.closeAll()
    }

    override func tearDown() {
        browser?.closeAll()
        browser?.prefs.switcherLeavesOutPins = was
        browser = nil
        super.tearDown()
    }

    /// Two pins, then three regular tabs, the first regular one in front.
    private func row() -> (pins: [Tab], loose: [Tab]) {
        let made = ["p1", "p2", "a", "b", "c"].map { name in
            let tab = Tab(configuration: Web.configuration(space: browser.spaceID))
            tab.restore(url: URL(string: "https://example.com/\(name)")!, title: name)
            return tab
        }
        browser.showRow(made, active: made[2].id)
        browser.pin(made[0])
        browser.pin(made[1])
        browser.select(made[2])
        let pins = browser.tabs.filter { $0.pin != nil }
        let loose = browser.tabs.filter { $0.pin == nil }
        XCTAssertEqual(pins.count, 2)
        XCTAssertEqual(loose.map(\.title), ["a", "b", "c"])
        return (pins, loose)
    }

    func testOffPinsComeFirst() {
        browser.prefs.switcherLeavesOutPins = false
        let (pins, loose) = row()
        browser.select(index: 0)
        XCTAssertEqual(browser.activeID, pins[0].id)
        browser.select(loose[0])
        browser.step(-1)
        XCTAssertEqual(browser.activeID, pins[1].id)
    }

    func testOnNumbersCountRegularTabsOnly() {
        browser.prefs.switcherLeavesOutPins = true
        let (pins, loose) = row()
        XCTAssertFalse(browser.tabShortcutTargets.contains { target in pins.contains { $0.id == target.id } })
        browser.select(index: 0)
        XCTAssertEqual(browser.activeID, loose[0].id)
        browser.select(index: 2)
        XCTAssertEqual(browser.activeID, loose[2].id)
    }

    func testOnNextAndPreviousGoRoundTheRegularTabs() {
        browser.prefs.switcherLeavesOutPins = true
        let (_, loose) = row()
        browser.step(-1)
        XCTAssertEqual(browser.activeID, loose[2].id)
        browser.step(1)
        XCTAssertEqual(browser.activeID, loose[0].id)
        browser.step(1)
        XCTAssertEqual(browser.activeID, loose[1].id)
    }

    func testOnFromAPinNextIsTheFirstAndPreviousTheLast() {
        browser.prefs.switcherLeavesOutPins = true
        let (pins, loose) = row()
        browser.select(pins[1])
        browser.step(1)
        XCTAssertEqual(browser.activeID, loose[0].id)
        browser.select(pins[0])
        browser.step(-1)
        XCTAssertEqual(browser.activeID, loose[2].id)
    }

    func testItsRowIsBack() throws {
        let row = try XCTUnwrap(SettingsIndex.item("tabs.switcherLeavesOutPins"))
        XCTAssertEqual(row.page, .tabs)
        XCTAssertTrue(SettingsIndex.find("next tab").contains { $0.id == row.id })
    }
}
