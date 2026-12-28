import AppKit
import SwiftUI
import XCTest
@testable import Search

/// A group's heading dragged and let go among the tabs, not on another
/// heading: it carries "search-group:<id>", which also loads as an address,
/// so Browser.take opened it as a tab and the group never moved (Search
/// #2698). Now the group goes where the hand is among the groups
/// (GroupTree.landing, TabsDrop), and take refuses Lun's own drags however
/// they load. The drops are made on the drawn column and row, in a window
/// far off every screen, by a drag made up for it (DragOver).
@MainActor
final class GroupHeadingDropTests: XCTestCase {
    private var browsers: [Browser] = []
    private var windows: [NSWindow] = []
    private var restorePreferences: (() -> Void)?
    private var activationPolicy: NSApplication.ActivationPolicy?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        GroupLanding.shared.carried = nil
        GroupLanding.shared.show(nil)
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.closeAll() }
        restorePreferences?()
        if let activationPolicy { NSApp.setActivationPolicy(activationPolicy) }
        windows.removeAll()
        browsers.removeAll()
        try await Task.sleep(for: .milliseconds(250))
        try await super.tearDown()
    }

    // MARK: - where it lands

    func testWhereAGroupLetGoAmongTheTabsLands() {
        let a = TabGroup(id: UUID(), name: "A", collapsed: false)
        let b = TabGroup(id: UUID(), name: "B", collapsed: false)
        let inner = TabGroup(id: UUID(), name: "Inner", collapsed: false, parent: b.id)
        let c = TabGroup(id: UUID(), name: "C", collapsed: false)
        let groups = [a, b, inner, c]
        // A 0–100, B 102–160 and what it holds, 162–200, C 202–300.
        let spans: [(group: UUID, run: ClosedRange<CGFloat>)] = [(a.id, 0...100), (b.id, 102...160), (inner.id, 162...200), (c.id, 202...300)]
        let landing = { (group: TabGroup, at: CGFloat) in GroupTree.landing(of: group.id, at: at, spans: spans, in: groups) }
        func check(_ place: GroupPlace?, _ parent: UUID?, _ before: UUID?, _ why: String, line: UInt = #line) {
            guard let place else { return XCTFail("nowhere: \(why)", line: line) }
            XCTAssertEqual(place.parent, parent, why, line: line)
            XCTAssertEqual(place.before, before, why, line: line)
        }
        check(landing(c, -40), nil, a.id, "over them all: first")
        check(landing(c, 20), nil, a.id, "the upper half of A: before it")
        check(landing(c, 80), nil, b.id, "the lower half of A: after it")
        check(landing(c, 101), nil, b.id, "the gap under A: after it")
        check(landing(c, 110), nil, b.id, "B with what it holds, its upper half")
        check(landing(a, 155), nil, c.id, "its lower half, past all it holds")
        check(landing(a, 165), b.id, inner.id, "over the group inside B: beside that one")
        check(landing(a, 195), b.id, nil, "and after it, the last in B")
        check(landing(a, 500), nil, nil, "past them all, among the loose tabs: last")
        XCTAssertNil(landing(a, 50), "over itself it stays")
        XCTAssertNil(landing(b, 180), "and over a group inside it")
        XCTAssertNil(landing(a, -40), "first already")
        XCTAssertNil(GroupTree.landing(of: a.id, at: 5, spans: [], in: groups), "no group drawn")
    }

    // MARK: - what take opens

    /// What a heading carries is an address to NSItemProvider as well as
    /// words: let go over the tabs, it opens nothing. Nor does any other of
    /// Lun's own.
    func testLunsOwnDragsOpenNoTab() async throws {
        let browser = makeBrowser()
        let group = browser.tabGroups[0].id
        XCTAssertEqual(GroupLanding.group(in: GroupLanding.mark(group)), group)
        XCTAssertNil(GroupLanding.group(in: "search-group:nope"))
        XCTAssertNil(GroupLanding.group(in: "https://example.com/"))
        let before = browser.tabs.map(\.id), groups = browser.tabGroups
        let heading = NSItemProvider(object: GroupLanding.mark(group) as NSString)
        XCTAssertTrue(heading.canLoadObject(ofClass: URL.self), "the case that slipped through")
        _ = browser.take([heading])
        _ = browser.take([NSItemProvider(object: UUID().uuidString as NSString)])
        try await settle()
        XCTAssertEqual(browser.tabs.map(\.id), before, "no tab opened")
        XCTAssertEqual(browser.tabGroups, groups)
        XCTAssertFalse(Browser.opens(URL(string: GroupLanding.mark(group))!))
        XCTAssertFalse(Browser.opens(URL(string: "javascript:alert(1)")!))
        XCTAssertTrue(Browser.opens(URL(string: "https://example.com/")!))
        // An address that only ends in an id is a page's.
        XCTAssertFalse(Browser.ownDrag("https://example.com/\(UUID().uuidString)"))
    }

    // MARK: - by hand

    func testLetGoDownTheColumn() async throws {
        let browser = makeBrowser()
        let ids = browser.tabGroups.map(\.id)
        let loose = browser.tabs.filter { $0.groupID == nil }
        let window = makeWindow(SideBar(browser: browser, prefs: browser.prefs), width: browser.prefs.sideWidth, height: 500)
        try await settle()
        let count = browser.tabs.count

        // The first, over the last loose tab: last of the groups.
        var drag = carry(ids[0], in: window)
        try drag.move(to: XCTUnwrap(window.drawnRow(loose[1].id)).middle)
        XCTAssertEqual(GroupLanding.shared.line, GroupLanding.Line(group: ids[2], below: true), "the line under them all")
        XCTAssertTrue(drag.drop())
        XCTAssertNil(GroupLanding.shared.line, "the line goes with the drag")
        try await settle()
        XCTAssertEqual(browser.tabGroups.map(\.id), [ids[1], ids[2], ids[0]])

        // Over a tab of a group, its last: after that group, not into it.
        let second = try XCTUnwrap(browser.tabs(in: ids[1]).last)
        drag = carry(ids[0], in: window)
        try drag.move(to: XCTUnwrap(window.drawnRow(second.id)).middle)
        drag.drop()
        try await settle()
        XCTAssertEqual(browser.tabGroups.map(\.id), [ids[1], ids[0], ids[2]])

        // At the top of the column, over the groups: first.
        drag = carry(ids[2], in: window)
        drag.move(to: NSPoint(x: 90, y: window.frame.height - 12))
        XCTAssertEqual(GroupLanding.shared.line, GroupLanding.Line(group: ids[1], below: false))
        drag.drop()
        try await settle()
        XCTAssertEqual(browser.tabGroups.map(\.id), [ids[2], ids[1], ids[0]])
        XCTAssertEqual(browser.tabs.count, count, "no tab opened for any of it")

        // Carried off again, nothing is left of it.
        drag = carry(ids[2], in: window)
        try drag.move(to: XCTUnwrap(window.drawnRow(loose[1].id)).middle)
        XCTAssertNotNil(GroupLanding.shared.line)
        drag.leave()
        XCTAssertNil(GroupLanding.shared.line)
        XCTAssertEqual(browser.tabGroups.map(\.id), [ids[2], ids[1], ids[0]])
    }

    func testLetGoAcrossTheTop() async throws {
        let browser = makeBrowser()
        browser.prefs.defaultSidebar = false
        let ids = browser.tabGroups.map(\.id)
        let strip = Shared.prefs.defaultLayout.strip
        let window = makeWindow(TabBar(browser: browser), width: 1300, height: strip)
        try await settle()
        let count = browser.tabs.count
        let drag = carry(ids[0], in: window)
        // Past the last tab, over the empty end of the row.
        drag.move(to: NSPoint(x: 1150, y: strip / 2))
        XCTAssertEqual(GroupLanding.shared.line, GroupLanding.Line(group: ids[2], below: true))
        XCTAssertTrue(drag.drop())
        try await settle()
        XCTAssertEqual(browser.tabGroups.map(\.id), [ids[1], ids[2], ids[0]])
        // And in the corner before them all.
        let back = carry(ids[0], in: window)
        back.move(to: NSPoint(x: 6, y: strip / 2))
        back.drop()
        try await settle()
        XCTAssertEqual(browser.tabGroups.map(\.id), ids)
        XCTAssertEqual(browser.tabs.count, count, "no tab opened")
    }

    /// A link let go on a group's heading goes in that group; before, the
    /// heading took no link and it was refused.
    func testALinkLetGoOnAHeadingGoesInTheGroup() async throws {
        let browser = makeBrowser()
        let window = makeWindow(SideBar(browser: browser, prefs: browser.prefs), width: browser.prefs.sideWidth, height: 500)
        try await settle()
        let group = browser.tabGroups[1].id
        XCTAssertEqual(window.drawnHeadings.count, 3)
        let drag = DragOver(window, carrying: [NSURL(string: "https://example.com/")!])
        drag.move(to: window.drawnHeadings[1].middle)
        XCTAssertTrue(drag.drop())
        try await settle()
        XCTAssertEqual(browser.tabs(in: group).count, 3)
        XCTAssertEqual(browser.tabs(in: group).last?.id, browser.activeID)
    }

    /// A link still opens where it is let go, a heading's drag from before
    /// it or not.
    func testALinkStillOpens() async throws {
        let browser = makeBrowser()
        let loose = browser.tabs.filter { $0.groupID == nil }
        let window = makeWindow(SideBar(browser: browser, prefs: browser.prefs), width: browser.prefs.sideWidth, height: 500)
        try await settle()
        for stale in [nil, browser.tabGroups[0].id] {
            GroupLanding.shared.carried = stale
            let count = browser.tabs.count, groups = browser.tabGroups
            let drag = DragOver(window, carrying: [NSURL(string: "https://example.com/")!])
            try drag.move(to: XCTUnwrap(window.drawnRow(loose[1].id)).middle)
            XCTAssertTrue(drag.drop())
            try await settle()
            XCTAssertEqual(browser.tabs.count, count + 1)
            XCTAssertEqual(browser.tabGroups, groups)
        }
    }

    // MARK: - helpers

    /// What GroupHeading's drag sets off with (GroupHeadingShared).
    private func carry(_ group: UUID, in window: NSWindow) -> DragOver {
        GroupLanding.shared.carried = group
        return DragOver(window, carrying: [GroupLanding.mark(group) as NSString])
    }

    /// Three groups of two and two loose tabs.
    private func makeBrowser() -> Browser {
        _ = NSApplication.shared
        activationPolicy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let previous = (prefs.defaultSidebar, prefs.usesTabGroups, prefs.splitView, prefs.listsPins, prefs.roomyTabs, prefs.sideIcons, prefs.addressLine)
        restorePreferences = {
            (prefs.defaultSidebar, prefs.usesTabGroups, prefs.splitView, prefs.listsPins, prefs.roomyTabs, prefs.sideIcons, prefs.addressLine) = previous
        }
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.prefs.defaultSidebar = true
        browser.prefs.addressLine = false
        browser.prefs.usesTabGroups = true
        browser.prefs.splitView = true
        browser.prefs.listsPins = false
        browser.prefs.roomyTabs = false
        browser.prefs.sideIcons = false
        for word in ["one", "two", "three", "four", "five", "six", "seven", "eight"] {
            if browser.tabs.last?.isBlank == false { browser.newTab() }
            browser.tabs.last?.restore(url: URL(string: "about:blank#\(word)")!, title: word)
        }
        let tabs = browser.tabs
        for at in [0, 2, 4] {
            let group = browser.addTabGroup(containing: tabs[at])
            browser.move(tabs[at + 1], toGroup: group)
        }
        browser.editingGroupID = nil
        browser.select(tabs[7])
        return browser
    }

    private func makeWindow(_ view: some View, width: CGFloat, height: CGFloat) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: width, height: height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.orderFrontRegardless()
        XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "never on a screen")
        windows.append(window)
        return window
    }

    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(300))
    }
}
