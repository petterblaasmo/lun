import AppKit
import XCTest
@testable import Search

/// Reload Page with tabs picked in the column (⌘- or ⇧-click) reloads each
/// of them once, in place, and the tab you're on only if it is one of them
/// (#1313, upstream Search #2282).
@MainActor
final class ReloadPickedTabsTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testReloadWithNothingPickedReloadsTheTabYoureOn() {
        withBrowser { browser, tabs in
            browser.select(tabs[2])
            XCTAssertEqual(reloaded(by: browser, in: tabs), [tabs[2].id])
        }
    }

    func testReloadReloadsARangePickedWithShiftClickInPlace() {
        withBrowser { browser, tabs in
            browser.select(tabs[0])
            browser.extendTabSelection(to: tabs[2], modifiers: .shift)

            XCTAssertEqual(reloaded(by: browser, in: tabs), [tabs[0].id, tabs[1].id, tabs[2].id])
            XCTAssertEqual(browser.activeID, tabs[0].id, "No tab comes forward")
            XCTAssertEqual(browser.pickedTabs.map(\.id), [tabs[0].id, tabs[1].id, tabs[2].id], "The pick stays")
        }
    }

    func testReloadLeavesTheTabYoureOnWhenCommandClickTookItOut() {
        withBrowser { browser, tabs in
            browser.select(tabs[0])
            browser.extendTabSelection(to: tabs[1], modifiers: .command)
            browser.extendTabSelection(to: tabs[3], modifiers: .command)
            browser.extendTabSelection(to: tabs[0], modifiers: .command)
            XCTAssertEqual(browser.pickedTabs.map(\.id), [tabs[1].id, tabs[3].id])

            XCTAssertEqual(reloaded(by: browser, in: tabs), [tabs[1].id, tabs[3].id])
            XCTAssertEqual(browser.activeID, tabs[0].id)
        }
    }

    func testReloadWithOnlyTheTabYoureOnPickedReloadsIt() {
        withBrowser { browser, tabs in
            browser.select(tabs[1])
            browser.extendTabSelection(to: tabs[2], modifiers: .command)
            browser.extendTabSelection(to: tabs[2], modifiers: .command)
            XCTAssertEqual(browser.pickedTabs.map(\.id), [tabs[1].id])
            XCTAssertEqual(reloaded(by: browser, in: tabs), [tabs[1].id])
        }
    }

    func testReloadFromOriginKeepsToTheTabYoureOn() {
        withBrowser { browser, tabs in
            browser.select(tabs[0])
            browser.extendTabSelection(to: tabs[3], modifiers: .shift)
            XCTAssertEqual(browser.reloadTargets(fromOrigin: true).map(\.id), [tabs[0].id])
        }
    }

    func testReloadLeavesAPickedTabAsleep() {
        withBrowser(awake: false) { browser, tabs in
            tabs[0].wake()
            tabs[2].wake()
            browser.select(tabs[0])
            browser.extendTabSelection(to: tabs[2], modifiers: .shift)
            XCTAssertTrue(tabs[1].asleep)

            XCTAssertEqual(reloaded(by: browser, in: tabs), [tabs[0].id, tabs[2].id])
            XCTAssertTrue(tabs[1].asleep, "Not woken: it loads when it's shown")
        }
    }

    /// Which tabs `browser.reload()` reached, as Tab.reload says: each one
    /// reloaded forgets a certificate turned down for it.
    private func reloaded(by browser: Browser, in tabs: [Tab]) -> [Tab.ID] {
        browser.certificateDeclined = Set(tabs.map(\.id))
        browser.reload()
        return tabs.map(\.id).filter { !browser.certificateDeclined.contains($0) }
    }

    private func withBrowser(count: Int = 4, awake: Bool = true, _ body: (Browser, [Tab]) throws -> Void) rethrows {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        let prefs = browser.prefs
        let saved = (prefs.usesTabGroups, prefs.splitView)
        defer {
            browser.closeAll()
            prefs.usesTabGroups = saved.0
            prefs.splitView = saved.1
        }
        prefs.usesTabGroups = false
        prefs.splitView = false
        for number in 1...count {
            if number > 1 { browser.newTab() }
            browser.tabs.last?.restore(url: URL(string: "about:blank#\(number)")!, title: "Tab \(number)")
            if awake { browser.tabs.last?.wake() }
        }
        try body(browser, browser.tabs)
    }
}
