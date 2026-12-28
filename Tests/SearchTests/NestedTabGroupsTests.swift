import AppKit
import XCTest
@testable import Search

/// Tab groups inside tab groups (TabGroup.parent, GroupTree): the tree's
/// order and what may go where, in memory; then a window's own groups
/// nested, folded, ungrouped, closed and brought back, and its row saved
/// and read back nested.
@MainActor
final class NestedTabGroupsTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func group(_ name: String, in parent: UUID? = nil, collapsed: Bool = false) -> TabGroup {
        TabGroup(id: UUID(), name: name, collapsed: collapsed, parent: parent)
    }

    // MARK: - the tree

    func testGroupsComeInDrawnOrderEachAfterTheOneHoldingIt() {
        let work = group("Work"), home = group("Home")
        let docs = group("Docs", in: work.id), old = group("Old", in: docs.id), mail = group("Mail", in: work.id)
        let ordered = GroupTree.ordered([old, home, mail, docs, work])
        XCTAssertEqual(ordered.map(\.name), ["Home", "Work", "Mail", "Docs", "Old"])
        XCTAssertEqual(GroupTree.depth(of: old.id, in: ordered), 2)
        XCTAssertEqual(GroupTree.subtree(of: work.id, in: ordered), [work.id, mail.id, docs.id, old.id])
    }

    func testAGroupWhoseParentIsGoneOrThatHoldsItselfIsAtTheTop() {
        var x = group("X"), y = group("Y")
        x.parent = y.id
        y.parent = x.id
        let lost = group("Lost", in: UUID())
        let ordered = GroupTree.ordered([x, y, lost])
        XCTAssertEqual(ordered.count, 3)
        XCTAssertNil(ordered.first { $0.id == lost.id }?.parent)
        XCTAssertTrue(ordered.contains { $0.parent == nil && ($0.id == x.id || $0.id == y.id) })
    }

    func testAGroupNeverGoesIntoItselfOrAGroupInsideIt() {
        let a = group("A"), b = group("B", in: a.id), c = group("C", in: b.id), d = group("D")
        let all = [a, b, c, d]
        XCTAssertFalse(GroupTree.canNest(a.id, into: a.id, in: all))
        XCTAssertFalse(GroupTree.canNest(a.id, into: c.id, in: all))
        XCTAssertTrue(GroupTree.canNest(d.id, into: c.id, in: all))
        XCTAssertTrue(GroupTree.canNest(c.id, into: nil, in: all))
        XCTAssertEqual(GroupTree.nesting(a.id, into: c.id, in: all), GroupTree.ordered(all), "nothing moves")
        let nested = GroupTree.nesting(d.id, into: c.id, in: all)
        XCTAssertEqual(nested.map(\.name), ["A", "B", "C", "D"])
        XCTAssertEqual(GroupTree.depth(of: d.id, in: nested), 3)
    }

    func testAHeadingLetGoOnAnotherGoesBeforeIntoOrAfterIt() {
        let a = group("A"), b = group("B"), c = group("C")
        let all = [a, b, c]
        let height: CGFloat = 24
        XCTAssertEqual(GroupTree.dropPlace(of: c.id, at: 2, height: height, on: b, in: all)?.before, b.id)
        let into = GroupTree.dropPlace(of: c.id, at: 12, height: height, on: b, in: all)
        XCTAssertEqual(into?.parent, b.id)
        XCTAssertNil(into?.before)
        let after = GroupTree.dropPlace(of: a.id, at: 22, height: height, on: b, in: all)
        XCTAssertNil(after?.parent ?? nil)
        XCTAssertEqual(after?.before, c.id)
        // Onto itself, or onto a group inside it: nothing.
        let inner = group("Inner", in: a.id)
        XCTAssertNil(GroupTree.dropPlace(of: a.id, at: 12, height: height, on: a, in: all + [inner]))
        XCTAssertNil(GroupTree.dropPlace(of: a.id, at: 12, height: height, on: inner, in: all + [inner]))
    }

    func testTheLandingLineStandsWhereAHeadingLetGoWouldGo() {
        let a = group("A"), b = group("B"), inner = group("Inner", in: b.id), c = group("C")
        let all = GroupTree.ordered([a, b, inner, c])
        // Before B: over B.
        let before = GroupTree.landingLine(of: c.id, parent: nil, before: b.id, shown: all, in: all)
        XCTAssertEqual(before?.group, b.id)
        XCTAssertEqual(before?.below, false)
        // After C, the last at the top: under C.
        let last = GroupTree.landingLine(of: a.id, parent: nil, before: nil, shown: all, in: all)
        XCTAssertEqual(last?.group, c.id)
        XCTAssertEqual(last?.below, true)
        // Where it already is: nothing to show.
        XCTAssertNil(GroupTree.landingLine(of: a.id, parent: nil, before: b.id, shown: all, in: all))
        XCTAssertNil(GroupTree.landingLine(of: c.id, parent: nil, before: nil, shown: all, in: all))
        // After B, which holds Inner, with nothing after it: under Inner.
        let folded = [a, b, inner]
        let under = GroupTree.landingLine(of: a.id, parent: nil, before: nil, shown: folded, in: folded)
        XCTAssertEqual(under?.group, inner.id)
        XCTAssertEqual(under?.below, true)
        // Inner out of sight, B folded: under B.
        let hidden = GroupTree.landingLine(of: a.id, parent: nil, before: nil, shown: [a, b], in: folded)
        XCTAssertEqual(hidden?.group, b.id)
    }

    func testAGroupAroundAGroupIsKeptWhileWhatItHoldsIs() {
        let outer = group("Outer"), inner = group("Inner", in: outer.id), empty = group("Empty")
        XCTAssertEqual(GroupTree.holding([outer, inner, empty], named: [inner.id]).map(\.id), [outer.id, inner.id])
    }

    func testUngroupingLiftsWhatItHeldIntoTheGroupAroundIt() {
        let a = group("A"), b = group("B", in: a.id), c = group("C", in: b.id)
        let after = GroupTree.removing(b.id, from: [a, b, c])
        XCTAssertEqual(after.map(\.id), [a.id, c.id])
        XCTAssertEqual(after.last?.parent, a.id)
    }

    func testAThousandDeepFileIsReadWithoutRecursion() {
        var deep: [TabGroup] = []
        for level in 0..<1000 { deep.append(group("\(level)", in: deep.last?.id)) }
        let ordered = GroupTree.ordered(deep.reversed())
        XCTAssertEqual(ordered.map(\.id), deep.map(\.id))
    }

    // MARK: - the files

    func testAGroupsParentIsWrittenOnlyWhenItHasOneAndReadsBack() throws {
        let outer = group("Outer"), inner = group("Inner", in: outer.id)
        let top = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(outer)) as? [String: Any])
        XCTAssertNil(top["parent"], "an older version reads the same file")
        XCTAssertEqual(try JSONDecoder().decode([TabGroup].self, from: JSONEncoder().encode([outer, inner])), [outer, inner])
        let old = #"{"id":"\#(UUID().uuidString)","name":"Old","collapsed":true}"#
        XCTAssertNil(try JSONDecoder().decode(TabGroup.self, from: Data(old.utf8)).parent)
    }

    func testAFreshStartKeepsAGroupHoldingOnlyAGroup() {
        let outer = group("Outer"), inner = group("Inner", in: outer.id)
        var entry = Session.Entry(url: "https://a.example/", title: "A", pin: nil)
        entry.groupID = inner.id
        let fresh = Session.fresh(Session.Shape(tabs: [entry], active: 0, groups: [outer, inner]))
        XCTAssertEqual(fresh.groups?.map(\.id), [outer.id, inner.id])
    }

    func testTwinsKeepTheGroupsAroundTheirGroups() {
        let outer = group("Outer"), inner = group("Inner", in: outer.id)
        let def = TwinDef(id: UUID(), url: "https://a.example/", title: "A", name: nil, group: inner.id)
        XCTAssertEqual(Twins.sharedGroups([def], given: [outer, inner], before: []).map(\.id), [outer.id, inner.id])
        XCTAssertEqual(Twins.merge([], into: [outer, inner], holding: [inner.id]).map(\.id), [outer.id, inner.id])
    }

    func testAnotherDeviceSeesTheWholeTree() throws {
        let outer = group("Outer", collapsed: true), inner = group("Inner", in: outer.id)
        let pages = [DeviceTabs.Page(url: "https://a.example/", title: "A", group: inner.id)]
        let groups = try XCTUnwrap(ICloudMerge.groups([outer, inner], for: pages))
        XCTAssertEqual(groups.map(\.id), [inner.id, outer.id])
        XCTAssertEqual(groups.first?.parent, outer.id)
        let device = DeviceTabs(name: "Mac", platform: "macos", at: Date(timeIntervalSince1970: 0), tabs: pages, groups: groups)
        XCTAssertEqual(try JSONDecoder().decode(DeviceTabs.self, from: JSONEncoder().encode(device)), device)
    }

    // MARK: - a window's groups

    private func withBrowser(count: Int = 5, _ body: (Browser, [Search.Tab]) throws -> Void) rethrows {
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
        prefs.usesTabGroups = true
        prefs.splitView = false
        for number in 1...count {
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

    func testAGroupGoesInsideAnotherAndTheRowFollows() throws {
        try withBrowser { browser, tabs in
            let (outer, inner) = nest(browser, tabs)
            XCTAssertEqual(browser.tabGroups.map(\.id), [outer, inner])
            XCTAssertEqual(browser.groupDepth(inner), 1)
            XCTAssertEqual(browser.tabs.map(\.id), tabs.map(\.id), "outer's tabs, then inner's, then the rest")
            // Not into itself, nor into a group inside it.
            browser.nestTabGroup(outer, into: inner)
            XCTAssertNil(browser.tabGroups.first { $0.id == outer }?.parent)
            // Out again, after the group it was in.
            browser.moveTabGroupOut(inner)
            XCTAssertNil(browser.tabGroups.first { $0.id == inner }?.parent)
            XCTAssertEqual(browser.tabGroups.map(\.id), [outer, inner])
        }
    }

    func testFoldingTheOuterGroupHidesTheInnerOneButNotTheTabInFront() throws {
        try withBrowser { browser, tabs in
            let (outer, inner) = nest(browser, tabs)
            browser.select(tabs[4])
            browser.toggleTabGroup(outer)
            XCTAssertEqual(browser.shownTabGroups.map(\.id), [outer])
            XCTAssertEqual(browser.shownTabs.map(\.id), [tabs[4].id])
            // The inner group's own fold is kept for when the outer opens.
            XCTAssertFalse(browser.tabGroups.first { $0.id == inner }?.collapsed ?? true)
            // A tab inside the inner group in front: shown under the folded outer.
            browser.select(tabs[3], unfoldGroup: false)
            let folded = try XCTUnwrap(browser.tabGroups.first { $0.id == outer })
            XCTAssertEqual(browser.visibleTabs(in: folded).map(\.id), [tabs[3].id])
            // Gone to as a click goes to it: every group around it opens.
            browser.toggleTabGroup(inner)
            browser.select(tabs[2])
            XCTAssertFalse(browser.tabGroups.contains { $0.collapsed })
            XCTAssertEqual(browser.shownTabGroups.map(\.id), [outer, inner])
        }
    }

    func testAGroupHoldingOnlyAGroupStaysAndUngroupingLiftsWhatItHeld() throws {
        try withBrowser { browser, tabs in
            let (outer, inner) = nest(browser, tabs)
            browser.move(tabs[0], toGroup: nil)
            browser.move(tabs[1], toGroup: nil)
            XCTAssertEqual(browser.tabGroups.map(\.id), [outer, inner], "it still holds Inner")
            browser.move(tabs[0], toGroup: outer)
            browser.removeTabGroup(outer)
            XCTAssertEqual(browser.tabGroups.map(\.id), [inner])
            XCTAssertNil(browser.tabGroups.first?.parent)
            XCTAssertNil(tabs[0].groupID)
            // Inner's last tab gone, and with it the group around it.
            let again = browser.addTabGroup(containing: tabs[0])
            browser.nestTabGroup(inner, into: again)
            browser.move(tabs[2], toGroup: nil)
            browser.move(tabs[3], toGroup: nil)
            browser.move(tabs[0], toGroup: nil)
            XCTAssertTrue(browser.tabGroups.isEmpty)
        }
    }

    func testClosingTheOuterGroupClosesBothAndOneReopenBringsTheTreeBack() throws {
        try withBrowser { browser, tabs in
            let (outer, inner) = nest(browser, tabs)
            browser.select(tabs[4])
            browser.closeTabGroup(outer)
            XCTAssertTrue(browser.tabGroups.isEmpty)
            XCTAssertEqual(browser.tabs.filter { !$0.isBlank }.compactMap(\.address), [tabs[4].address].compactMap { $0 })
            browser.reopen()
            XCTAssertEqual(browser.tabGroups.map(\.id), [outer, inner])
            XCTAssertEqual(browser.tabGroups.last?.parent, outer)
            XCTAssertEqual(browser.tabs(in: inner).count, 2)
            XCTAssertEqual(browser.tabs(in: outer).count, 2)
        }
    }

    func testTheRowIsSavedAndReadBackNestedAndFolded() throws {
        try withBrowser { browser, tabs in
            let (outer, inner) = nest(browser, tabs)
            browser.toggleTabGroup(inner)
            browser.writeSession(now: true)
            let saved = browser.readRow(browser.spaceID)
            XCTAssertEqual(saved.groups?.map(\.id), [outer, inner])
            var record = browser.record
            record.rows[browser.spaceID.uuidString] = saved
            let restored = Browser(record: record)
            defer { restored.closeAll() }
            XCTAssertEqual(restored.tabGroups.map(\.id), [outer, inner])
            XCTAssertEqual(restored.tabGroups.last?.parent, outer)
            XCTAssertEqual(restored.tabGroups.map(\.collapsed), [false, true])
            XCTAssertEqual(restored.tabs.map(\.groupID), saved.tabs.map(\.groupID))
        }
    }

    /// One with no tab of its own was left out of the file: gone after a
    /// relaunch, and the group in it at the top. One left with nothing at all
    /// still is.
    func testAGroupHoldingOnlyAGroupIsSavedToo() throws {
        try withBrowser { browser, tabs in
            let (outer, inner) = nest(browser, tabs)
            browser.move(tabs[0], toGroup: nil)
            browser.move(tabs[1], toGroup: nil)
            browser.writeSession(now: true)
            let saved = browser.readRow(browser.spaceID)
            XCTAssertEqual(saved.groups?.map(\.name), ["Outer", "Inner"])
            XCTAssertEqual(saved.groups?.last?.parent, outer)
            var record = browser.record
            record.rows[browser.spaceID.uuidString] = saved
            let restored = Browser(record: record)
            defer { restored.closeAll() }
            XCTAssertEqual(restored.tabGroups.map(\.id), [outer, inner])

            let loose = tabs.filter { $0.groupID == nil }
            XCTAssertEqual(browser.session(loose, active: nil, groups: browser.tabGroups).groups, [])
        }
    }
}
