import AppKit
import XCTest
@testable import Search

/// ⌥ held as a tab or a group's heading is let go (#1487): a copy lands
/// where it was carried, and what was carried stays where it was.
@MainActor
final class DragCopyTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func browser(tabs count: Int) -> Browser {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        let grouped = browser.prefs.usesTabGroups
        addTeardownBlock { browser.prefs.usesTabGroups = grouped }
        browser.prefs.usesTabGroups = true
        for number in 0..<count {
            if number > 0 { browser.newTab() }
            browser.tabs.last?.restore(url: URL(string: "https://\(number).example/")!, title: "\(number)")
        }
        return browser
    }

    /// Where `tab` stands now, as Browser.dragCopy reads it as it is picked up.
    private func picked(_ tab: Tab, in browser: Browser) -> Browser.DragCopy {
        let index = browser.tabs.firstIndex { $0.id == tab.id }!
        return Browser.DragCopy(tab: tab.id, index: index,
                                before: browser.tabs.indices.contains(index + 1) ? browser.tabs[index + 1].id : nil,
                                group: tab.groupID)
    }

    func testATabCarriedIntoAGroupLeavesACopyThereAndStays() {
        let browser = browser(tabs: 4)
        let tabs = browser.tabs
        let group = browser.addTabGroup(containing: tabs[0])
        browser.move(tabs[1], toGroup: group)
        let copy = picked(tabs[3], in: browser)
        browser.move(tabs[3], toGroup: GroupDropTarget(group: group, member: tabs[1].id))
        browser.letGo(copy)
        XCTAssertEqual(browser.tabs.count, 5)
        XCTAssertNil(tabs[3].groupID, "the tab stays out of the group")
        XCTAssertEqual(browser.tabs.last?.id, tabs[3].id, "and where it was")
        let members = browser.tabs(in: group)
        XCTAssertEqual(members.count, 3)
        XCTAssertEqual(members[0].id, tabs[0].id)
        XCTAssertEqual(members[1].address, tabs[3].address, "the copy where it was let go")
        XCTAssertEqual(members[2].id, tabs[1].id)
    }

    func testATabLetGoWhereItWasIsNotCopied() {
        let browser = browser(tabs: 3)
        let copy = picked(browser.tabs[1], in: browser)
        browser.letGo(copy)
        XCTAssertEqual(browser.tabs.count, 3)
    }

    func testAGroupLetGoWithOptionIsCopiedWithItsTabs() {
        let browser = browser(tabs: 4)
        let tabs = browser.tabs
        let reading = browser.addTabGroup(containing: tabs[0])
        browser.move(tabs[1], toGroup: reading)
        browser.renameTabGroup(reading, to: "Reading")
        browser.setTabGroupColour(reading, to: 3)
        let work = browser.addTabGroup(containing: tabs[2])
        browser.copyTabGroup(reading, into: nil, before: nil)
        XCTAssertEqual(browser.tabGroups.count, 3)
        XCTAssertEqual(browser.tabGroups.map(\.id).prefix(2), [reading, work], "the group stays where it was")
        let made = browser.tabGroups[2]
        XCTAssertEqual(made.name, "Reading")
        XCTAssertEqual(made.colour, 3)
        XCTAssertEqual(browser.tabs(in: reading).map(\.id), [tabs[0].id, tabs[1].id])
        XCTAssertEqual(browser.tabs(in: made.id).map(\.address), [tabs[0].address, tabs[1].address])
    }
}
