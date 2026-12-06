import AppKit
import WebKit
import XCTest
@testable import Search

/// #348: Next and Previous Tab and ⌘1–8 can leave out pinned tabs
/// (`tabs.keysPins` None, found in Settings): they move among regular tabs
/// only; from a pin, Next goes to the first regular tab and Previous to the
/// last. All, the default, puts pins first, as before.
@MainActor
final class TabKeysSkipPinsTests: XCTestCase {
    private var browser: Browser!
    private var was = TabKeyPins.all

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
        was = browser.prefs.tabKeyPins
        browser.closeAll()
    }

    override func tearDown() {
        browser?.closeAll()
        browser?.prefs.tabKeyPins = was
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
        browser.prefs.tabKeyPins = .all
        let (pins, loose) = row()
        browser.select(index: 0)
        XCTAssertEqual(browser.activeID, pins[0].id)
        browser.select(loose[0])
        browser.step(-1)
        XCTAssertEqual(browser.activeID, pins[1].id)
    }

    func testOnNumbersCountRegularTabsOnly() {
        browser.prefs.tabKeyPins = .none
        let (pins, loose) = row()
        XCTAssertFalse(browser.tabShortcutTargets.contains { target in pins.contains { $0.id == target.id } })
        browser.select(index: 0)
        XCTAssertEqual(browser.activeID, loose[0].id)
        browser.select(index: 2)
        XCTAssertEqual(browser.activeID, loose[2].id)
    }

    func testOnNextAndPreviousGoRoundTheRegularTabs() {
        browser.prefs.tabKeyPins = .none
        let (_, loose) = row()
        browser.step(-1)
        XCTAssertEqual(browser.activeID, loose[2].id)
        browser.step(1)
        XCTAssertEqual(browser.activeID, loose[0].id)
        browser.step(1)
        XCTAssertEqual(browser.activeID, loose[1].id)
    }

    func testOnFromAPinNextIsTheFirstAndPreviousTheLast() {
        browser.prefs.tabKeyPins = .none
        let (pins, loose) = row()
        browser.select(pins[1])
        browser.step(1)
        XCTAssertEqual(browser.activeID, loose[0].id)
        browser.select(pins[0])
        browser.step(-1)
        XCTAssertEqual(browser.activeID, loose[2].id)
    }

    /// Lun's call: the switcher's own switch off, with no row
    /// (RetiredSettings); the keys' choice found in Settings, with no row
    /// of its own, and no longer following the switcher's.
    func testTheSwitcherIsOffWithNoRowAndTheKeysAreFound() throws {
        XCTAssertNil(SettingsIndex.item("tabs.switcherLeavesOutPins"))
        XCTAssertTrue(RetiredSettings.keys.contains("tabs.switcherLeavesOutPins"))
        let keys = try XCTUnwrap(SettingsIndex.item(TabKeyPins.key))
        XCTAssertTrue(keys.findOnly)
        XCTAssertTrue(SettingsIndex.find("next tab pinned").contains { $0.id == TabKeyPins.key })
        browser.prefs.tabKeyPins = .all
        browser.prefs.switcherLeavesOutPins = true
        defer { browser.prefs.switcherLeavesOutPins = false }
        let (pins, _) = row()
        browser.select(index: 0)
        XCTAssertEqual(browser.activeID, pins[0].id, "the switcher's switch is the switcher's alone")
    }
}
