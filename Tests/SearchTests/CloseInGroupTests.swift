import AppKit
import XCTest
@testable import Search

/// ⌘W and a row's cross close a tab in a group as they close any other
/// (#1360 had it put away first), and ⇧⌘T and ⌘Z bring it back into its
/// group, and the group with it when it was the last tab there.
@MainActor
final class CloseInGroupTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    // MARK: - closed, and back in its place

    func testCommandWClosesItAndReopenPutsItBackInItsPlace() {
        withBrowser { browser, tabs in
            let work = group("Work", [tabs[0], tabs[1], tabs[2]], in: browser)
            browser.select(tabs[3])
            browser.select(tabs[1])
            XCTAssertFalse(tabs[1].asleep, "its page is open")

            browser.closeFront()
            XCTAssertEqual(browser.tabs.map(\.id), [tabs[0].id, tabs[2].id, tabs[3].id, tabs[4].id], "the row goes")
            XCTAssertEqual(browser.activeID, tabs[3].id, "on the tab viewed before it, as any close")

            browser.reopen()
            XCTAssertEqual(browser.tabs.compactMap(\.address), tabs.compactMap(\.address))
            XCTAssertEqual(browser.tabs(in: work).compactMap(\.address), tabs.prefix(3).compactMap(\.address))
            XCTAssertEqual(browser.active?.address, tabs[1].address)
        }
    }

    /// Asleep, not opened since launch say: one ask, and you stay where you are.
    func testARowAsleepBehindClosesAtOnce() {
        withBrowser { browser, tabs in
            let work = group("Work", [tabs[0], tabs[1]], in: browser)
            browser.select(tabs[3])
            XCTAssertTrue(tabs[0].asleep)
            browser.closeTab(tabs[0])
            XCTAssertEqual(browser.tabs(in: work).map(\.id), [tabs[1].id])
            XCTAssertEqual(browser.activeID, tabs[3].id)
            XCTAssertEqual(browser.ghosts.count, 1)
        }
    }

    func testOnePageOfAPairComesBackBesideTheOther() throws {
        try withBrowser { browser, tabs in
            let work = group("Work", [tabs[0], tabs[1]], in: browser)
            browser.pair(tabs[1], with: tabs[0], onLeft: false)
            browser.closeTab(tabs[1])
            XCTAssertNil(browser.split(for: tabs[0]))
            XCTAssertEqual(browser.activeID, tabs[0].id, "its other page, as for any pair")
            XCTAssertEqual(browser.tabs(in: work).map(\.id), [tabs[0].id])

            browser.reopen()
            let pair = try XCTUnwrap(browser.split(for: tabs[0]), "a pair again")
            XCTAssertEqual(pair.tabs.first, tabs[0].id)
            XCTAssertEqual(browser.tabs(in: work).compactMap(\.address), tabs.prefix(2).compactMap(\.address))
        }
    }

    // MARK: - the group's last tab

    func testTheLastTabBringsItsGroupBackAsItWas() throws {
        try withBrowser { browser, tabs in
            let first = group("First", [tabs[0]], in: browser)
            let work = group("Work", [tabs[1], tabs[2]], in: browser)
            let last = group("Last", [tabs[3]], in: browser)
            browser.setTabGroupColour(work, to: 3)
            browser.select(tabs[4])
            browser.closeTab(tabs[2])
            browser.closeTab(tabs[1])
            XCTAssertEqual(browser.tabGroups.map(\.id), [first, last], "gone with its last tab")

            XCTAssertTrue(browser.canUndoClose)
            browser.undoClose()
            XCTAssertEqual(browser.tabGroups.map(\.id), [first, work, last], "⌘Z: where it was")
            let back = try XCTUnwrap(browser.tabGroups.first { $0.id == work })
            XCTAssertEqual(back.name, "Work")
            XCTAssertEqual(back.colour, 3)
            XCTAssertEqual(browser.tabs(in: work).compactMap(\.address), [tabs[1]].compactMap(\.address))

            browser.reopen()
            XCTAssertEqual(browser.tabs(in: work).compactMap(\.address), [tabs[1], tabs[2]].compactMap(\.address))
            XCTAssertEqual(browser.tabs.compactMap(\.address), tabs.compactMap(\.address))
        }
    }

    func testTheGroupsAroundItComeBackToo() {
        withBrowser { browser, tabs in
            let outer = group("Outer", [tabs[0]], in: browser)
            let inner = group("Inner", [tabs[1]], in: browser)
            browser.nestTabGroup(inner, into: outer)
            browser.closeTab(tabs[0])
            XCTAssertEqual(browser.tabGroups.map(\.id), [outer, inner], "it still holds Inner")
            browser.closeTab(tabs[1])
            XCTAssertTrue(browser.tabGroups.isEmpty)

            browser.reopen()
            XCTAssertEqual(browser.tabGroups.map(\.id), [outer, inner])
            XCTAssertEqual(browser.tabGroups.last?.parent, outer)
            browser.reopen()
            XCTAssertEqual(browser.tabs(in: outer).compactMap(\.address), [tabs[0]].compactMap(\.address))
            XCTAssertEqual(browser.tabs(in: inner).compactMap(\.address), [tabs[1]].compactMap(\.address))
        }
    }

    /// An empty tab has nothing for ⇧⌘T, but the group it was the last of
    /// is still where the page closed before it goes back to.
    func testAnEmptyTabClosedLastDoesNotLoseTheGroup() throws {
        try withBrowser { browser, tabs in
            let work = group("Work", [tabs[0]], in: browser)
            browser.newTab()
            let empty = try XCTUnwrap(browser.active)
            XCTAssertTrue(empty.isBlank)
            browser.move(empty, toGroup: work)
            browser.closeTab(tabs[0])
            browser.closeTab(empty)
            XCTAssertTrue(browser.tabGroups.isEmpty)

            browser.reopen()
            XCTAssertEqual(browser.tabGroups.map(\.name), ["Work"])
            XCTAssertEqual(browser.tabs(in: work).compactMap(\.address), [tabs[0]].compactMap(\.address))
        }
    }

    func testPickedTabsCloseWithTheirGroupAndComeBackAsOne() {
        withBrowser { browser, tabs in
            let work = group("Work", [tabs[0], tabs[1]], in: browser)
            browser.select(tabs[0])
            browser.extendTabSelection(to: tabs[1], modifiers: .command)
            XCTAssertEqual(browser.pickedTabs.map(\.id), [tabs[0].id, tabs[1].id])
            browser.closeFront()
            XCTAssertTrue(browser.tabGroups.isEmpty)
            XCTAssertEqual(browser.reopenTitle, "Reopen 2 Closed Tabs")

            browser.reopen()
            XCTAssertEqual(browser.tabGroups.map(\.id), [work])
            XCTAssertEqual(browser.tabs.compactMap(\.address), tabs.compactMap(\.address))
        }
    }

    // MARK: - where you land

    /// Nothing viewed before it, as after a launch: the last of a group goes
    /// to the one before it there, not into the next group.
    func testWithNothingViewedBeforeYouStayInTheGroup() {
        withBrowser { browser, tabs in
            group("Work", [tabs[0], tabs[1]], in: browser)
            let home = group("Home", [tabs[2]], in: browser)
            browser.toggleTabGroup(home)
            browser.select(tabs[1])
            browser.tabSwitcher.reset()
            browser.closeFront()
            XCTAssertEqual(browser.activeID, tabs[0].id)
            XCTAssertEqual(browser.tabGroups.map(\.collapsed), [false, true], "Home stays folded")
        }
    }

    // MARK: - set up

    /// A group of these, in their order, its name not being typed.
    @discardableResult
    private func group(_ name: String, _ tabs: [Search.Tab], in browser: Browser) -> UUID {
        let id = browser.addTabGroup(containing: tabs[0])
        for tab in tabs.dropFirst() { browser.move(tab, toGroup: id) }
        browser.renameTabGroup(id, to: name)
        browser.editingGroupID = nil
        return id
    }

    /// Five tabs, asleep, the last in front.
    private func withBrowser(_ body: (Browser, [Search.Tab]) throws -> Void) rethrows {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        let prefs = browser.prefs
        let saved = (prefs.usesTabGroups, prefs.splitView, prefs.closeGoesBack)
        defer {
            browser.closeAll()
            (prefs.usesTabGroups, prefs.splitView, prefs.closeGoesBack) = saved
        }
        (prefs.usesTabGroups, prefs.splitView, prefs.closeGoesBack) = (true, true, true)
        for number in 1...5 {
            if number > 1 { browser.newTab() }
            // As a website's: about:blank#1 closed is brought back as
            // about:blank%231.
            browser.tabs.last?.restore(url: URL(string: "https://page.test/\(number)")!, title: "Tab \(number)")
        }
        try body(browser, browser.tabs)
    }
}
