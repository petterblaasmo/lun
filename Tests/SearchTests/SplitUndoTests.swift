import AppKit
import XCTest
@testable import Search

/// ⌘Z right after tabs are put side by side, however it was done, takes
/// them apart again where they were, every one still open; right after the
/// divider is let go, it puts the sizes back (#1569). The key itself, and
/// a text field's own undo, are in Tests/undo_split.py.
@MainActor
final class SplitUndoTests: XCTestCase {
    private var browsers: [Browser] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for browser in browsers {
            for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
            browser.closeAll()
        }
        browsers.removeAll()
        Browser.lastMove = nil
        Browser.lastClose = nil
        try await Task.sleep(for: .milliseconds(100))
        try await super.tearDown()
    }

    /// Five tabs, the first in front.
    private func setUpRow(_ count: Int = 5) -> (Browser, [Tab]) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        let prefs = browser.prefs
        let saved = (prefs.usesTabGroups, prefs.splitView)
        addTeardownBlock { (prefs.usesTabGroups, prefs.splitView) = saved }
        prefs.usesTabGroups = true
        prefs.splitView = true
        let row = (0..<count).map { number -> Tab in
            let tab = Tab(configuration: Web.configuration(space: browser.spaceID))
            browser.prepare(tab)
            tab.restore(url: URL(string: "about:blank#\(number)")!, title: "\(number)")
            return tab
        }
        let old = browser.tabs
        browser.showRow(row, active: row[0].id)
        for tab in old { tab.close() }
        browser.tabGroups = []
        Browser.lastMove = nil
        Browser.lastClose = nil
        return (browser, row)
    }

    /// Everything a split changes: the row, its groups and pins, the splits
    /// and the tab in front.
    private func state(_ browser: Browser) -> [String] {
        browser.tabs.map { tab in
            let group = tab.groupID?.uuidString ?? "", folder = tab.pinFolder?.uuidString ?? ""
            return "\(tab.id) \(group) \(tab.pin ?? "-") \(tab.pinID?.uuidString ?? "") \(tab.listed) \(folder) \(tab.home?.absoluteString ?? "")"
        }
            + browser.tabGroups.map { "\($0.id) \($0.name) \($0.collapsed)" }
            + browser.splits.map { "\($0.id) \($0.tabs) \($0.sizes)" }
            + ["front \(browser.activeID?.uuidString ?? "")"]
    }

    /// `split` makes one, and one ⌘Z leaves everything as it was.
    private func check(_ what: String, in browser: Browser, _ split: () -> Void,
                       file: StaticString = #filePath, line: UInt = #line) {
        let before = state(browser)
        split()
        XCTAssertNotEqual(state(browser), before, "\(what): nothing was split", file: file, line: line)
        XCTAssertTrue(browser.canUndoMove, "\(what): can't be undone", file: file, line: line)
        browser.undoMove()
        XCTAssertEqual(state(browser), before, what, file: file, line: line)
        XCTAssertFalse(browser.canUndoMove, "\(what): undone once", file: file, line: line)
    }

    // MARK: - every way a split is made

    func testEveryWayToPutTwoTabsSideBySideIsUndone() {
        let (browser, t) = setUpRow()
        let work = browser.addTabGroup(containing: t[3])
        browser.editingGroupID = nil
        Browser.lastMove = nil
        check("a drag onto the page's left", in: browser) { browser.pair(t[2], with: t[0], onLeft: true) }
        check("a drag onto the page's right", in: browser) { browser.pair(t[2], with: t[0], onLeft: false) }
        check("a drag of two that aren't in front", in: browser) { browser.pair(t[4], with: t[1], onLeft: false) }
        check("a drag of a group's only tab", in: browser) { browser.pair(t[3], with: t[0], onLeft: false) }
        check("a drag into a group", in: browser) { browser.pair(t[0], with: t[3], onLeft: false) }
        check("Open in Split View", in: browser) { browser.openInSplit(t[4]) }
        check("⌥-click", in: browser) { browser.optionClick(t[4]) }
        check("three picked tabs", in: browser) {
            for tab in [t[1], t[2]] { browser.extendTabSelection(to: tab, modifiers: .command) }
            browser.pairPickedTabs()
            XCTAssertEqual(browser.splits.first?.tabs.count, 3)
        }
        XCTAssertEqual(browser.tabGroups.map(\.id), [work])
    }

    func testTheKeysEmptyPageGoesAgain() {
        let (browser, t) = setUpRow()
        check("⌥⌘N", in: browser) { browser.splitKey() }
        XCTAssertFalse(browser.editing)
        browser.pair(t[1], with: t[0], onLeft: false)
        check("Add Page to Split View", in: browser) { browser.addPaneToSplit() }
        XCTAssertEqual(browser.splits.first?.tabs, [t[0].id, t[1].id])
    }

    func testAPageMoreLeavesTheSplitItJoinedAsItWas() {
        let (browser, t) = setUpRow()
        browser.pair(t[1], with: t[0], onLeft: false)
        browser.setSplitFraction(browser.splits[0].id, fraction: 0.3)
        browser.pair(t[3], with: t[2], onLeft: false)
        check("out of one split, into another", in: browser) { browser.pair(t[3], with: t[1], onLeft: false) }
        XCTAssertEqual(browser.splits.map(\.tabs), [[t[0].id, t[1].id], [t[2].id, t[3].id]])
    }

    func testALinkOpenedInASplitStaysAsATabOfItsOwn() {
        let (browser, t) = setUpRow(2)
        let url = URL(string: "about:blank#link")!
        for (what, open) in [("⌥-click on a link", { browser.openLinkBeside(url, from: t[0]) }),
                             ("a bookmark's Open in Split View", { browser.openInSplit(url) })] {
            open()
            let pair = browser.activeSplit
            XCTAssertEqual(pair?.left, t[0].id, what)
            browser.undoMove()
            XCTAssertTrue(browser.splits.isEmpty, what)
            XCTAssertEqual(browser.activeID, t[0].id, what)
            guard let made = browser.tabs.first(where: { $0.id == pair?.right }) else { return XCTFail("\(what): the link's tab went") }
            XCTAssertEqual(browser.tabs.map(\.id), [t[0].id, made.id, t[1].id], "\(what): beside the page it came from")
            browser.close(made)
        }
    }

    /// The empty page is gone once a tab has its place: the page it was
    /// beside is alone again, and the tab back where it was.
    func testATabGivenToTheEmptyPageGoesBack() throws {
        let (browser, t) = setUpRow()
        let before = state(browser)
        browser.startSplit()
        browser.fill(try XCTUnwrap(browser.active), with: t[3])
        XCTAssertEqual(browser.activeSplit?.tabs, [t[0].id, t[3].id])
        XCTAssertTrue(browser.canUndoMove)
        browser.undoMove()
        XCTAssertEqual(state(browser), before)
    }

    /// A pin's page goes into the split and a fresh tab stands in for it.
    func testAPinsPageIsThePinAgain() {
        let (browser, t) = setUpRow()
        browser.pin(t[1])
        browser.pin(t[2], listed: true)
        // A pin takes its title for good the first time its page is awake
        // (settlePinTitle), which a split wakes it for and no undo takes back.
        t[1].pinTitle = "1"
        t[2].pinTitle = "2"
        browser.select(t[0])
        Browser.lastMove = nil
        browser.writeSession(now: true)
        let pins = Pins.defs(browser.spaceID)
        check("a pin beside the page", in: browser) { browser.openInSplit(t[1]) }
        check("the page beside a pin", in: browser) { browser.pair(t[0], with: t[2], onLeft: false) }
        // Two pins stay pins, both as rows.
        check("a pin beside a pin", in: browser) { browser.pair(t[1], with: t[2], onLeft: false) }
        browser.select(t[1])
        check("⌥⌘N on a pin", in: browser) { browser.splitKey() }
        XCTAssertEqual(Pins.defs(browser.spaceID), pins, "and in every other window")
    }

    // MARK: - the divider

    func testTheDividersSizesComeBack() {
        let (browser, t) = setUpRow()
        browser.pair(t[1], with: t[0], onLeft: false)
        let id = browser.splits[0].id
        check("dragged", in: browser) { browser.setSplitFraction(id, fraction: 0.7) }
        browser.setSplitFraction(id, fraction: 0.7)
        check("Even Out", in: browser) { browser.evenSplit() }
        browser.pair(t[2], with: t[1], onLeft: false)
        check("of three", in: browser) { browser.setSplitSizes(id, [0.5, 0.3, 0.2]) }
        browser.setSplitSizes(id, browser.splits[0].sizes)
        XCTAssertFalse(browser.canUndoMove, "let go where it was: nothing to undo")
    }

    // MARK: - what else happened

    func testTheLastThingDoneIsUndoneFirst() {
        let (browser, t) = setUpRow()
        // Closed, then split: the split.
        browser.close(t[4])
        XCTAssertTrue(browser.canUndoClose)
        browser.pair(t[1], with: t[0], onLeft: false)
        XCTAssertFalse(browser.canUndoClose)
        browser.undoMove()
        XCTAssertTrue(browser.splits.isEmpty)
        XCTAssertEqual(browser.tabs.map(\.id), t.dropLast().map(\.id), "the closed one stays closed")
    }

    func testOneOfTheTwoClosedSinceComesBackBesideTheOther() throws {
        let (browser, t) = setUpRow()
        browser.pair(t[1], with: t[0], onLeft: false)
        browser.close(t[1])
        XCTAssertFalse(browser.canUndoMove, "the close is the last thing done")
        XCTAssertTrue(browser.canUndoClose)
        browser.undoClose()
        let pair = try XCTUnwrap(browser.activeSplit, "back in the split")
        XCTAssertEqual(pair.left, t[0].id)
        XCTAssertFalse(browser.canUndoMove, "coming back is no split of its own to undo")
    }

    func testOneOfTheTwoMovedSinceIsLeftAlone() {
        let (browser, t) = setUpRow()
        browser.pair(t[1], with: t[0], onLeft: false)
        browser.leaveSplit(t[1])
        browser.moveDisplayedTab(t[1], to: 4)
        let after = state(browser)
        XCTAssertFalse(browser.canUndoMove)
        browser.undoMove()
        XCTAssertEqual(state(browser), after)
    }

    /// An empty new tab in front goes by itself once it is left, a moment
    /// after the split: the split is still the last thing done.
    func testAnEmptyTabLeftForTheSplitDoesNotKeepItFromBeingUndone() async throws {
        let (browser, t) = setUpRow(3)
        browser.newTab()
        let blank = try XCTUnwrap(browser.active)
        XCTAssertTrue(blank.isBlank)
        browser.pair(t[2], with: t[0], onLeft: false)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(browser.tabs.contains { $0.id == blank.id }, "gone, as any empty tab left")
        XCTAssertTrue(browser.canUndoMove)
        browser.undoMove()
        XCTAssertTrue(browser.splits.isEmpty)
        XCTAssertEqual(browser.tabs.map(\.id), t.map(\.id))
    }
}
