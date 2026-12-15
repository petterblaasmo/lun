import AppKit
import XCTest
@testable import Search

/// ⌥ held as a tab or a group's heading is let go (#1487): a copy lands
/// where it was carried, and what was carried stays as it was. A copied
/// group's tabs are in the group's own order, wherever new tabs go and
/// whatever is in front (they came out the other way round in #1509).
@MainActor
final class DragCopyTests: XCTestCase {
    private var browsers: [Browser] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for browser in browsers { browser.closeAll() }
        browsers.removeAll()
        Browser.lastMove = nil
        try await super.tearDown()
    }

    /// Tabs asleep, as last session's are, so nothing here loads.
    private func browser(tabs count: Int) -> Browser {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        let prefs = browser.prefs
        let (grouped, split, place) = (prefs.usesTabGroups, prefs.splitView, prefs.newTabPlace)
        addTeardownBlock { (prefs.usesTabGroups, prefs.splitView, prefs.newTabPlace) = (grouped, split, place) }
        prefs.usesTabGroups = true
        prefs.splitView = true
        // A row of this test's own: a window may open with what another left.
        let row = (0..<count).map { number -> Tab in
            let tab = Tab(configuration: Web.configuration(space: browser.spaceID))
            browser.prepare(tab)
            tab.restore(url: URL(string: "about:blank#\(number)")!, title: "\(number)")
            return tab
        }
        let old = browser.tabs
        browser.showRow(row, active: row.last?.id)
        for tab in old { tab.close() }
        browser.tabGroups = []
        return browser
    }

    /// A group holding `tabs`, named, in their order.
    private func group(_ name: String, of tabs: [Tab], in browser: Browser) -> UUID {
        let id = browser.addTabGroup(containing: tabs[0])
        for tab in tabs.dropFirst() { browser.move(tab, toGroup: id) }
        browser.renameTabGroup(id, to: name)
        return id
    }

    /// Where `tab` stands now, as Browser.dragCopy reads it as it is let go.
    private func picked(_ tab: Tab, in browser: Browser) -> Browser.DragCopy {
        let index = browser.tabs.firstIndex { $0.id == tab.id }!
        return Browser.DragCopy(tab: tab.id, index: index,
                                before: browser.tabs.indices.contains(index + 1) ? browser.tabs[index + 1].id : nil,
                                group: tab.groupID, groups: browser.tabGroups)
    }

    /// Which page each is on, by the number after its "#". Awake, WebKit
    /// says about:blank#1 as about:blank%231; a web address keeps its "#".
    private func pages(_ tabs: [Tab]) -> [String] {
        tabs.map { tab in
            let parts = (tab.address?.absoluteString ?? "").replacingOccurrences(of: "%23", with: "#").split(separator: "#")
            return parts.count == 2 ? String(parts[1]) : ""
        }
    }

    // MARK: - a tab

    func testATabCarriedIntoAGroupLeavesACopyThereAndStays() {
        let browser = browser(tabs: 4)
        let tabs = browser.tabs
        let group = group("Reading", of: [tabs[0], tabs[1]], in: browser)
        let copy = picked(tabs[3], in: browser)
        browser.move(tabs[3], toGroup: GroupDropTarget(group: group, member: tabs[1].id))
        browser.letGo(copy)
        XCTAssertEqual(browser.tabs.count, 5)
        XCTAssertNil(tabs[3].groupID, "the tab stays out of the group")
        XCTAssertEqual(browser.tabs.last?.id, tabs[3].id, "and where it was")
        let members = browser.tabs(in: group)
        XCTAssertEqual(pages(members), ["0", "3", "1"], "the copy where it was let go")
        XCTAssertNotEqual(members[1].id, tabs[3].id)
    }

    func testATabLetGoWhereItWasIsNotCopied() {
        let browser = browser(tabs: 3)
        let copy = picked(browser.tabs[1], in: browser)
        browser.letGo(copy)
        XCTAssertEqual(browser.tabs.count, 3)
    }

    /// Carried out, the only tab of a group took the group with it.
    func testAGroupsOnlyTabCopiedOutOfItLeavesTheGroupAsItWas() {
        let browser = browser(tabs: 3)
        let tabs = browser.tabs
        let outer = group("Outer", of: [tabs[0]], in: browser)
        let inner = group("Inner", of: [tabs[1]], in: browser)
        browser.nestTabGroup(inner, into: outer)
        browser.setTabGroupColour(inner, to: 4)
        let groups = browser.tabGroups
        let copy = picked(tabs[1], in: browser)
        browser.move(tabs[1], outOfGroupBefore: nil)
        XCTAssertEqual(browser.tabGroups.map(\.id), [outer])
        browser.letGo(copy)
        XCTAssertEqual(browser.tabGroups, groups)
        XCTAssertEqual(browser.tabs(in: inner).map(\.id), [tabs[1].id])
        XCTAssertEqual(pages(browser.tabs), ["0", "1", "2", "1"])
    }

    /// Let go on a page's edge it makes a split, ⌥ or not.
    func testATabPutBesideAPageIsNotCopied() {
        let browser = browser(tabs: 3)
        let tabs = browser.tabs
        let copy = picked(tabs[0], in: browser)
        browser.pair(tabs[0], with: tabs[2], onLeft: false)
        browser.letGo(copy)
        XCTAssertEqual(browser.tabs.count, 3)
        XCTAssertEqual(browser.split(for: tabs[0])?.tabs, [tabs[2].id, tabs[0].id])
    }

    // MARK: - a group

    func testACopiedGroupsTabsKeepTheirOrder() {
        for count in [1, 2, 3, 5] {
            for place in [NewTabPlace.next, .top, .end] {
                let browser = browser(tabs: count + 2)
                let tabs = browser.tabs
                let members = Array(tabs.prefix(count))
                let reading = group("Reading", of: members, in: browser)
                browser.setTabGroupColour(reading, to: 3)
                let work = group("Work", of: [tabs[count]], in: browser)
                browser.prefs.newTabPlace = place
                // In front: a tab in the group, then one in none.
                for front in [tabs[0], tabs[count + 1]] {
                    browser.select(front)
                    let row = browser.tabs.map(\.id)
                    let groups = browser.tabGroups
                    browser.copyTabGroup(reading, into: nil, before: nil)
                    let what = "\(count) tabs, \(place), \(front.title) in front"
                    let made = browser.tabGroups.last!
                    XCTAssertEqual(browser.tabGroups.dropLast(), groups[...], "\(what): the groups stay as they were")
                    XCTAssertEqual(made.name, "Reading", what)
                    XCTAssertEqual(made.colour, 3, what)
                    XCTAssertEqual(pages(browser.tabs(in: made.id)), (0..<count).map(String.init), what)
                    XCTAssertEqual(browser.tabs(in: reading).map(\.id), members.map(\.id), "\(what): the group stays as it was")
                    XCTAssertEqual(browser.tabs(in: work).map(\.id), [tabs[count].id], what)
                    XCTAssertEqual(browser.activeID, front.id, "\(what): the tab in front stays")
                    let copies = Set(browser.tabs(in: made.id).map(\.id))
                    XCTAssertEqual(browser.tabs.map(\.id).filter { !copies.contains($0) }, row, what)
                    // Gone again for the next.
                    browser.closeTabGroup(made.id)
                }
                browser.closeAll()
            }
        }
    }

    func testACopyLandsBeforeTheGroupItIsLetGoOver() {
        let browser = browser(tabs: 5)
        let tabs = browser.tabs
        let reading = group("Reading", of: Array(tabs[0...2]), in: browser)
        let work = group("Work", of: [tabs[3]], in: browser)
        browser.copyTabGroup(reading, into: nil, before: work)
        XCTAssertEqual(browser.tabGroups.map(\.name), ["Reading", "Reading", "Work"])
        XCTAssertEqual(browser.tabGroups.first?.id, reading)
        XCTAssertEqual(pages(browser.tabs), ["0", "1", "2", "0", "1", "2", "3", "4"])
    }

    func testTheCopyOfATabAsleepIsAsleepAndOfOneAwakeIsNot() {
        let browser = browser(tabs: 4)
        let tabs = browser.tabs
        let reading = group("Reading", of: Array(tabs[0...2]), in: browser)
        _ = tabs[1].wake()
        browser.copyTabGroup(reading, into: nil, before: nil)
        let made = browser.tabs(in: browser.tabGroups[1].id)
        XCTAssertEqual(made.map(\.asleep), [true, false, true])
        XCTAssertEqual(pages(made), ["0", "1", "2"])
        XCTAssertEqual(made[0].title, "0")
        XCTAssertTrue(tabs[0].asleep && tabs[2].asleep, "copying wakes neither")
    }

    func testAPairInAGroupIsAPairInTheCopy() {
        let browser = browser(tabs: 5)
        let tabs = browser.tabs
        let reading = group("Reading", of: Array(tabs[0...3]), in: browser)
        browser.pair(tabs[2], with: tabs[1], onLeft: false)
        browser.setSplitFraction(browser.splits[0].id, fraction: 0.3)
        let pair = browser.splits[0]
        browser.copyTabGroup(reading, into: nil, before: nil)
        let made = browser.tabs(in: browser.tabGroups[1].id)
        XCTAssertEqual(pages(made), ["0", "1", "2", "3"])
        XCTAssertEqual(browser.splits.count, 2)
        XCTAssertEqual(browser.splits.first, pair, "the pair itself as it was")
        XCTAssertEqual(browser.splits.last?.tabs, [made[1].id, made[2].id])
        XCTAssertEqual(browser.splits.last?.sizes, pair.sizes)
    }

    func testAGroupWithGroupsInsideIsCopiedWhole() {
        let browser = browser(tabs: 6)
        let tabs = browser.tabs
        let outer = group("Outer", of: [tabs[0], tabs[1]], in: browser)
        let inner = group("Inner", of: Array(tabs[2...4]), in: browser)
        browser.nestTabGroup(inner, into: outer)
        browser.copyTabGroup(outer, into: nil, before: nil)
        XCTAssertEqual(browser.tabGroups.map(\.name), ["Outer", "Inner", "Outer", "Inner"])
        XCTAssertEqual(browser.tabGroups[3].parent, browser.tabGroups[2].id)
        XCTAssertEqual(pages(browser.tabs), ["0", "1", "2", "3", "4", "0", "1", "2", "3", "4", "5"])
        // Never into itself or a group inside it.
        browser.copyTabGroup(outer, into: inner, before: nil)
        XCTAssertEqual(browser.tabGroups.count, 4)
    }

    /// Moved to where it stands, a group goes nowhere and no line shows; a
    /// copy lands beside it, so there is one.
    func testTheLineShowsWhereACopyLandsBesideItsOwnGroup() {
        let a = TabGroup(id: UUID(), name: "A", collapsed: false)
        let b = TabGroup(id: UUID(), name: "B", collapsed: false)
        let all = [a, b]
        XCTAssertNil(GroupTree.landingLine(of: b.id, parent: nil, before: nil, shown: all, in: all))
        let line = GroupTree.landingLine(of: b.id, parent: nil, before: nil, shown: all, in: all, copying: true)
        XCTAssertEqual(line?.group, b.id)
        XCTAssertEqual(line?.below, true)
    }
}
