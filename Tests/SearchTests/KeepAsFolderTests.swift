import AppKit
import XCTest
@testable import Search

/// Keep as Folder, in a tab group's menu: the group's pages pinned rows in
/// a folder of its name, the groups inside it folders inside that one, no
/// tab replaced by another; what can't be a pin left behind; and one ⌘Z for
/// all of it. That an open page isn't loaded again is seen in a hidden
/// probe, Tests/keep_as_folder.py.
@MainActor
final class KeepAsFolderTests: XCTestCase {
    private var browsers: [Browser] = []
    private var restore: (() -> Void)?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for browser in browsers {
            for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
            // The folders stay without their pins: not for the next test.
            PinFolders.set(browser.spaceID, [], from: nil)
            browser.closeAll()
        }
        browsers.removeAll()
        restore?()
        Browser.lastMove = nil
        Browser.lastClose = nil
        try await Task.sleep(for: .milliseconds(100))
        try await super.tearDown()
    }

    /// A window with its tabs down the side and folders in the pinned rows,
    /// and `count` pages asleep in it but the first, which is in front.
    private func setUpRow(_ count: Int = 6) -> (Browser, [Tab]) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        let prefs = browser.prefs
        if restore == nil {
            let saved = (prefs.usesTabGroups, prefs.splitView, prefs.listsPins, prefs.pinFolders, prefs.favorites)
            restore = { (prefs.usesTabGroups, prefs.splitView, prefs.listsPins, prefs.pinFolders, prefs.favorites) = saved }
        }
        prefs.usesTabGroups = true
        prefs.splitView = true
        prefs.listsPins = true
        prefs.pinFolders = true
        prefs.favorites = false
        browser.sidebar = true
        let row = (0..<count).map { page("\($0)", in: browser) }
        let old = browser.tabs
        browser.showRow(row, active: row[0].id)
        for tab in old { tab.close() }
        browser.tabGroups = []
        Browser.lastMove = nil
        Browser.lastClose = nil
        return (browser, row)
    }

    private func page(_ name: String, in browser: Browser) -> Tab {
        let tab = Tab(configuration: Web.configuration(space: browser.spaceID))
        browser.prepare(tab)
        tab.restore(url: URL(string: Self.address(name))!, title: name)
        return tab
    }

    /// A page as a website's: a row's about:blank isn't saved (Browser.kept).
    private static func address(_ name: String) -> String { "https://page.test/\(name)" }

    /// Open, as a group a tab goes into is: folded once they are all made.
    private func group(_ name: String, _ tabs: [Tab], in parent: UUID? = nil, colour: Int = 0,
                       of browser: Browser) -> UUID {
        let id = browser.addTabGroup(containing: tabs[0])
        for tab in tabs.dropFirst() { browser.move(tab, toGroup: id) }
        browser.renameTabGroup(id, to: name)
        browser.editingGroupID = nil
        if colour > 0 { browser.setTabGroupColour(id, to: colour) }
        if let parent { browser.nestTabGroup(id, into: parent) }
        return id
    }

    /// What the pinned rows draw: each folder's name and each page's title,
    /// one line a string, two spaces a level in, as if every folder were open.
    private func rows(_ browser: Browser) -> [String] {
        let open = browser.pinFolders.map { folder -> PinFolder in
            var folder = folder
            folder.collapsed = false
            return folder
        }
        return Browser.pinRowLines(browser.listedPins, folders: open, showing: nil).map { line in
            switch line {
            case .folder(let folder, let depth): return String(repeating: "  ", count: depth) + folder.name + "/"
            case .pin(let tab, let depth): return String(repeating: "  ", count: depth) + tab.title
            case .item(let item, _, let depth): return String(repeating: "  ", count: depth) + item.title
            }
        }
    }

    private func loose(_ browser: Browser) -> [Tab.ID] { browser.tabs.filter { $0.pin == nil }.map(\.id) }

    /// All that Keep as Folder touches: the row, its pins, groups, folders
    /// and splits, and the tab in front.
    private func state(_ browser: Browser) -> [String] {
        browser.tabs.map { tab in
            let group = tab.groupID?.uuidString ?? "", folder = tab.pinFolder?.uuidString ?? ""
            return "\(tab.id) \(tab.title) \(group) \(tab.pin ?? "-") \(tab.pinID?.uuidString ?? "") \(tab.pinTitle ?? "") \(tab.listed) \(folder) \(tab.home?.absoluteString ?? "") \(tab.asleep)"
        }
            + browser.tabGroups.map { "\($0.id) \($0.name) \($0.collapsed) \($0.colour ?? 0) \($0.parent?.uuidString ?? "")" }
            + browser.pinFolders.map { "\($0.id) \($0.name) \($0.collapsed) \($0.parent?.uuidString ?? "")" }
            + browser.splits.map { "\($0.id) \($0.tabs) \($0.sizes)" }
            + ["front \(browser.activeID?.uuidString ?? "")"]
    }

    // MARK: - kept

    func testItsPagesArePinnedInAFolderOfItsNameInTheirOrder() {
        let (browser, t) = setUpRow()
        let work = group("Work", [t[1], t[2], t[3]], colour: 3, of: browser)
        browser.select(t[2])
        let asleep = t.map(\.asleep)
        XCTAssertTrue(asleep[1] && !asleep[2], "one page in it open, the others asleep")
        XCTAssertTrue(browser.canKeepAsFolder(work))
        browser.keepAsFolder(work)

        XCTAssertEqual(rows(browser), ["Work/", "  1", "  2", "  3"])
        XCTAssertEqual(browser.listedPins.map(\.id), [t[1], t[2], t[3]].map(\.id), "the same tabs, not new ones")
        XCTAssertEqual(browser.listedPins.map { $0.home?.absoluteString }, (1...3).map { Self.address("\($0)") })
        XCTAssertEqual(browser.pinFolders.map(\.collapsed), [false], "open, as the group was")
        XCTAssertTrue(browser.tabGroups.isEmpty)
        XCTAssertNil(browser.editingPinFolder, "it has its name")
        XCTAssertEqual(loose(browser), [t[0], t[4], t[5]].map(\.id))
        XCTAssertEqual(browser.activeID, t[2].id, "and the page in front still is")
        XCTAssertEqual(t.map(\.asleep), asleep, "none woken, none put to sleep")
    }

    func testAFoldedOneIsFoldedAndGroupsInsideItAreFoldersInsideIt() {
        let (browser, t) = setUpRow(7)
        let outer = group("Outer", [t[1], t[2]], of: browser)
        let inner = group("Inner", [t[3], t[4]], in: outer, colour: 2, of: browser)
        let deep = group("Deep", [t[5]], in: inner, of: browser)
        for id in [outer, deep] { browser.toggleTabGroup(id) }
        browser.keepAsFolder(outer)

        XCTAssertEqual(rows(browser), ["Outer/", "  Inner/", "    Deep/", "      5", "    3", "    4", "  1", "  2"])
        XCTAssertEqual(browser.pinFolders.map(\.name), ["Outer", "Inner", "Deep"])
        XCTAssertEqual(browser.pinFolders.map(\.collapsed), [true, false, true])
        XCTAssertTrue(browser.tabGroups.isEmpty)
        XCTAssertEqual(loose(browser), [t[0], t[6]].map(\.id))
    }

    func testOneInsideAnotherGroupAloneLeavesThatOneAsItIs() {
        let (browser, t) = setUpRow()
        let outer = group("Outer", [t[1]], colour: 1, of: browser)
        let inner = group("Inner", [t[2], t[3]], in: outer, of: browser)
        browser.keepAsFolder(inner)
        XCTAssertEqual(rows(browser), ["Inner/", "  2", "  3"])
        XCTAssertEqual(browser.tabGroups.map(\.id), [outer])
        XCTAssertEqual(browser.tabs(in: outer).map(\.id), [t[1].id])
    }

    func testItComesAfterTheFoldersThereAreAndTheirPinsStay() {
        let (browser, t) = setUpRow()
        browser.pin(t[4], listed: true)
        _ = browser.newPinFolder(named: "Old", holding: t[4], rename: false)
        browser.pin(t[5], listed: true)
        browser.keepAsFolder(group("Work", [t[1], t[2]], of: browser))
        XCTAssertEqual(rows(browser), ["Old/", "  4", "Work/", "  1", "  2", "5"])
    }

    func testWhatCannotBeAPinStaysBehindInThisWindow() {
        let (browser, t) = setUpRow(4)
        let blank = Tab(configuration: Web.configuration(space: browser.spaceID))
        browser.prepare(blank)
        let later = Tab(configuration: Web.configuration(space: browser.spaceID))
        browser.prepare(later)
        browser.showRow(t + [blank, later], active: t[0].id)
        let outer = group("Outer", [t[3]], of: browser)
        let work = group("Work", [t[1], blank, t[2]], in: outer, of: browser)
        // A group in it with nothing to keep becomes no folder.
        _ = group("Later", [later], in: work, of: browser)
        var row = browser.tabs.map(\.id)

        browser.keepAsFolder(work)
        XCTAssertEqual(rows(browser), ["Work/", "  1", "  2"])
        XCTAssertEqual(browser.tabGroups.map(\.id), [outer], "Work and Later are gone")
        row.removeAll { [t[1].id, t[2].id].contains($0) }
        XCTAssertEqual(loose(browser), row, "nothing is lost, and all in the order it had")
        XCTAssertEqual([blank.groupID, later.groupID], [outer, outer], "in the group that held them")

        browser.keepAsFolder(outer)
        XCTAssertTrue(browser.tabGroups.isEmpty)
        row.removeAll { $0 == t[3].id }
        XCTAssertEqual(loose(browser), row)
        XCTAssertEqual([blank.groupID, later.groupID], [nil, nil], "and loose, once there is none")
    }

    /// A group is only ever a person's, or an extension's: an agent's tab
    /// goes in none, so none is turned into a folder under an agent.
    func testAnAgentsTabIsInNoGroup() {
        let (browser, t) = setUpRow(3)
        let agents = Tab(bench: true)
        agents.restore(url: URL(string: Self.address("agents"))!, title: "agents")
        browser.showRow(t + [agents], active: t[0].id)
        let work = group("Work", [t[1]], of: browser)
        browser.move(agents, toGroup: work)
        XCTAssertNil(agents.groupID)
        browser.keepAsFolder(work)
        XCTAssertNil(agents.pin)
        XCTAssertTrue(browser.tabs.contains { $0 === agents })
    }

    /// A folder's lines hold one page each (Browser.takesFolder), so a pair
    /// comes apart, both pages in the folder, next to each other.
    func testPagesSideBySideComeApartInTheFolder() {
        let (browser, t) = setUpRow()
        let work = group("Work", [t[1], t[2], t[3]], of: browser)
        browser.pair(t[3], with: t[2], onLeft: false)
        XCTAssertEqual(browser.splits.map(\.tabs), [[t[2].id, t[3].id]])
        browser.keepAsFolder(work)
        XCTAssertTrue(browser.splits.isEmpty)
        XCTAssertEqual(rows(browser), ["Work/", "  1", "  2", "  3"])
    }

    // MARK: - ⌘Z

    func testOneUndoPutsEverythingBackAsItWas() {
        let (browser, t) = setUpRow(9)
        browser.pin(t[7], listed: true)
        _ = browser.newPinFolder(named: "Old", holding: t[7], rename: false)
        browser.pin(t[8], listed: false)
        let blank = Tab(configuration: Web.configuration(space: browser.spaceID))
        browser.prepare(blank)
        browser.showRow(browser.tabs + [blank], active: t[0].id)
        let outer = group("Outer", [t[1], t[2], blank], colour: 4, of: browser)
        let inner = group("Inner", [t[3], t[4]], in: outer, colour: 2, of: browser)
        browser.pair(t[4], with: t[3], onLeft: false)
        browser.setSplitFraction(browser.splits[0].id, fraction: 0.3)
        browser.select(t[1])
        browser.toggleTabGroup(inner)
        Browser.lastMove = nil
        let before = state(browser)
        XCTAssertEqual(browser.tabGroups.map(\.id), [outer, inner])

        browser.keepAsFolder(outer)
        XCTAssertNotEqual(state(browser), before)
        XCTAssertTrue(browser.canUndoMove)
        browser.undoMove()
        XCTAssertEqual(state(browser), before, "group, colour, nesting, fold, pair, order and pins")
        XCTAssertFalse(browser.canUndoMove, "in one step")
        XCTAssertEqual(Pins.defs(browser.spaceID).count, 2, "and pins.json has only the pins there were")
    }

    // MARK: - saved

    func testTheRowIsReadBackWithTheFolder() {
        let (browser, t) = setUpRow(5)
        let work = group("Work", [t[1], t[2]], colour: 3, of: browser)
        _ = group("Notes", [t[3]], in: work, of: browser)
        browser.toggleTabGroup(work)
        browser.keepAsFolder(work)
        XCTAssertNil(browser.readRow(browser.spaceID).groups?.first)

        var record = browser.record
        record.rows = browser.allRows()
        let kept = Browser(record: record)
        browsers.append(kept)
        kept.sidebar = true
        XCTAssertTrue(kept.tabGroups.isEmpty)
        XCTAssertEqual(kept.pinFolders.map(\.name), ["Work", "Notes"])
        XCTAssertEqual(kept.pinFolders.map(\.collapsed), [true, false])
        XCTAssertEqual(kept.pinFolders.last?.parent, kept.pinFolders.first?.id)
        XCTAssertEqual(rows(kept), rows(browser))
        XCTAssertEqual(kept.listedPins.count, 3)
    }

    func testUndoneTheRowIsSavedWithTheGroup() {
        let (browser, t) = setUpRow(5)
        let work = group("Work", [t[1], t[2]], colour: 3, of: browser)
        _ = group("Notes", [t[3]], in: work, of: browser)
        browser.keepAsFolder(work)
        browser.undoMove()
        let saved = browser.readRow(browser.spaceID)
        XCTAssertEqual(saved.groups?.map(\.name), ["Work", "Notes"])
        XCTAssertEqual(saved.groups?.first?.colour, 3)
        XCTAssertFalse(saved.tabs.contains { $0.pin != nil })
        XCTAssertTrue(PinFolders.folders(browser.spaceID).isEmpty)
        XCTAssertTrue(Pins.defs(browser.spaceID).isEmpty)
    }

    // MARK: - where it is offered

    func testOnlyWhereFoldersAreAndWithSomethingToKeep() {
        let (browser, t) = setUpRow()
        let work = group("Work", [t[1]], of: browser)
        XCTAssertTrue(browser.canKeepAsFolder(work))
        browser.sidebar = false
        XCTAssertFalse(browser.canKeepAsFolder(work), "the tabs across the top show no folders")
        browser.sidebar = true
        browser.prefs.pinFolders = false
        XCTAssertFalse(browser.canKeepAsFolder(work), "folders off")
        browser.keepAsFolder(work)
        XCTAssertEqual(browser.tabGroups.map(\.id), [work], "and nothing done")
        browser.prefs.pinFolders = true

        let blank = Tab(configuration: Web.configuration(space: browser.spaceID))
        browser.prepare(blank)
        browser.showRow(browser.tabs + [blank], active: t[0].id)
        XCTAssertFalse(browser.canKeepAsFolder(group("Empty", [blank], of: browser)), "only an empty tab in it")

        for other in [Browser(record: WindowRecord(), privately: true), Browser(record: WindowRecord(), websitePopup: true)] {
            browsers.append(other)
            other.sidebar = true
            let tab = page("other", in: other)
            other.showRow([tab], active: tab.id)
            let made = TabGroup(id: UUID(), name: "Theirs", collapsed: false)
            other.tabGroups = [made]
            tab.groupID = made.id
            XCTAssertFalse(other.canKeepAsFolder(made.id), other.isPrivate ? "a private window" : "a website's popup")
        }
    }
}
