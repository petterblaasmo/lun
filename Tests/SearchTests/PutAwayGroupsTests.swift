import AppKit
import XCTest
@testable import Search

/// Archive Group (#1407): a group and the groups inside it leave the row
/// with their pages let go, are kept in a list that survives a relaunch,
/// and come back whole, asleep, from that list — never from ⇧⌘T as well.
@MainActor
final class PutAwayGroupsTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func withBrowser(_ body: (Browser, [Search.Tab]) throws -> Void) rethrows {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        let prefs = browser.prefs
        let saved = (prefs.usesTabGroups, prefs.splitView)
        defer {
            browser.closeAll()
            prefs.usesTabGroups = saved.0
            prefs.splitView = saved.1
            for kept in PutAwayGroups.shared.kept(in: browser.spaceID) { _ = PutAwayGroups.shared.take(kept.id) }
        }
        prefs.usesTabGroups = true
        prefs.splitView = false
        for number in 1...5 {
            if number > 1 { browser.newTab() }
            browser.tabs.last?.restore(url: URL(string: "https://\(number).example/")!, title: "Tab \(number)")
        }
        try body(browser, browser.tabs)
    }

    /// Outer holding tabs 1 and 2 and Inner, Inner holding 3 and 4; 5 in none.
    private func nest(_ browser: Browser, _ tabs: [Search.Tab]) -> (outer: UUID, inner: UUID) {
        let outer = browser.addTabGroup(containing: tabs[0])
        browser.move(tabs[1], toGroup: outer)
        let inner = browser.addTabGroup(containing: tabs[2])
        browser.move(tabs[3], toGroup: inner)
        browser.renameTabGroup(outer, to: "Outer")
        browser.renameTabGroup(inner, to: "Inner")
        browser.nestTabGroup(inner, into: outer)
        return (outer, inner)
    }

    func testAGroupPutAwayLeavesTheRowAndIsListedButNotForReopen() throws {
        try withBrowser { browser, tabs in
            let (outer, _) = nest(browser, tabs)
            browser.select(tabs[4])
            let ghosts = browser.ghosts.count
            browser.putGroupAway(outer)
            XCTAssertTrue(browser.tabGroups.isEmpty)
            XCTAssertEqual(browser.tabs.compactMap(\.address), [tabs[4].address].compactMap { $0 })
            XCTAssertEqual(browser.ghosts.count, ghosts, "nothing for ⇧⌘T: the list holds it")
            let kept = PutAwayGroups.shared.kept(in: browser.spaceID)
            XCTAssertEqual(kept.map(\.name), ["Outer"])
            XCTAssertEqual(kept.first?.shape.tabs.count, 4)
            XCTAssertEqual(kept.first?.shape.groups?.count, 2)
        }
    }

    /// A tab closed before its group was put away comes back on its own: the
    /// group is in the list, not here a second time.
    func testATabClosedBeforeItsGroupWasPutAwayComesBackLoose() throws {
        try withBrowser { browser, tabs in
            let (outer, _) = nest(browser, tabs)
            browser.select(tabs[4])
            browser.close(tabs[0])
            browser.putGroupAway(outer)
            browser.reopen()
            XCTAssertTrue(browser.tabGroups.isEmpty)
            XCTAssertEqual(browser.tabs.first { $0.address == tabs[0].address }.map { $0.groupID == nil }, true)
        }
    }

    func testAGroupBroughtBackIsWholeAsleepAndOffTheList() throws {
        try withBrowser { browser, tabs in
            let (outer, inner) = nest(browser, tabs)
            browser.toggleTabGroup(outer)
            browser.select(tabs[4])
            browser.putGroupAway(outer)
            browser.bringBack(outer)
            XCTAssertTrue(PutAwayGroups.shared.kept(in: browser.spaceID).isEmpty)
            XCTAssertEqual(browser.tabGroups.map(\.id), [outer, inner])
            XCTAssertEqual(browser.tabGroups.first?.collapsed, false, "back open")
            XCTAssertEqual(browser.tabGroups.last?.parent, outer)
            XCTAssertEqual(browser.tabs(in: outer).compactMap(\.address), [tabs[0], tabs[1]].compactMap(\.address))
            XCTAssertEqual(browser.tabs(in: inner).compactMap(\.address), [tabs[2], tabs[3]].compactMap(\.address))
            let back = browser.tabs(in: outer) + browser.tabs(in: inner)
            XCTAssertEqual(back.filter { $0.id != browser.activeID }.filter(\.asleep).count, 3, "only the one in front wakes")
            // A second time does nothing: it was taken off the list.
            browser.bringBack(outer)
            XCTAssertEqual(browser.tabs.count, 5)
        }
    }

    /// One of its tabs closed before the group was put away: ⇧⌘T brings
    /// that page back alone, not a second group beside the one on the list.
    func testATabClosedBeforeItsGroupWasPutAwayDoesNotMakeTheGroupAgain() throws {
        try withBrowser { browser, tabs in
            let group = browser.addTabGroup(containing: tabs[0])
            browser.move(tabs[1], toGroup: group)
            browser.select(tabs[4])
            browser.closeTab(tabs[1])
            browser.putGroupAway(group)

            browser.reopen()
            XCTAssertEqual(browser.active?.address, tabs[1].address)
            XCTAssertTrue(browser.tabGroups.isEmpty, "the list still holds it")
            browser.bringBack(group)
            XCTAssertEqual(browser.tabGroups.map(\.id), [group])
        }
    }

    func testTheListIsReadBackFromItsFile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("put-away-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let space = UUID()
        let group = TabGroup(id: UUID(), name: "Trip", collapsed: true)
        let shape = Session.Shape(tabs: [Session.Entry(url: "https://a.example/", title: "A", pin: nil, groupID: group.id)],
                                  active: -1, groups: [group])
        let list = PutAwayGroups(file: file)
        list.add(.init(id: group.id, name: group.name, space: space, at: Date(), shape: shape))
        Disk.settle(file)
        let read = PutAwayGroups(file: file)
        XCTAssertEqual(read.kept(in: space).map(\.name), ["Trip"])
        XCTAssertEqual(read.kept(in: space).first?.shape.tabs.first?.groupID, group.id)
        XCTAssertTrue(read.kept(in: UUID()).isEmpty, "only its own space offers it")
    }
}
