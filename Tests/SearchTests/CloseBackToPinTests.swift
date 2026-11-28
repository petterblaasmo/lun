import AppKit
import WebKit
import XCTest
@testable import Search

/// #286: ⌘T over a pin, then ⌘W on the tab it gave, is back on that pin:
/// not the tab's neighbour in the row, another pin, or a new tab. Whatever
/// kind of pin, the tab empty or on a page, made as a tab or by the
/// floating field. Between ordinary tabs closing lands where it did.
@MainActor
final class CloseBackToPinTests: XCTestCase {
    private var browser: Browser!
    private var oldSplitView = false
    private var oldFloating = false
    private var oldNewTabAfterLast = false

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        browser = Browser(record: WindowRecord())
        oldSplitView = browser.prefs.splitView
        oldFloating = browser.prefs.floatingNewTab
        oldNewTabAfterLast = browser.prefs.newTabAfterLast
        browser.prefs.splitView = false
        browser.prefs.floatingNewTab = false
        browser.prefs.newTabAfterLast = false
        browser.closeAll()
    }

    override func tearDown() {
        for tab in browser?.tabs ?? [] where tab.pin != nil { browser.unpin(tab) }
        browser?.closeAll()
        browser?.prefs.splitView = oldSplitView
        browser?.prefs.floatingNewTab = oldFloating
        browser?.prefs.newTabAfterLast = oldNewTabAfterLast
        browser = nil
        super.tearDown()
    }

    private enum Kind: String, CaseIterable { case square, row, folder, everySpace }

    private func tab(_ name: String) -> Tab {
        let tab = Tab(configuration: Web.configuration(space: browser.spaceID))
        tab.restore(url: URL(string: "about:blank#\(name)")!, title: name)
        return tab
    }

    /// Two pins and `loose` ordinary tabs in the row, the first pin of
    /// `kind` and on screen, the second a row put down.
    private func row(_ kind: Kind, loose: Int) -> (pin: Tab, other: Tab, loose: [Tab]) {
        let (pin, other) = (tab("P"), tab("Q"))
        let rest = (0..<loose).map { tab("T\($0)") }
        // Not on the pin yet: going to it, below, is what opens it.
        browser.showRow([pin, other] + rest, active: rest.first?.id ?? other.id)
        browser.pin(pin, listed: kind == .row || kind == .folder)
        browser.pin(other, listed: true)
        if kind == .folder {
            browser.newPinFolder(holding: pin, rename: false)
            XCTAssertNotNil(pin.pinFolder, "the pin is in a folder")
        }
        if kind == .everySpace { pin.everywhere = true }
        for each in rest { browser.select(each) }
        browser.select(pin)
        XCTAssertNotNil(pin.pin)
        XCTAssertFalse(pin.asleep, "the pin is open")
        XCTAssertTrue(other.asleep, "the other pin is down")
        return (pin, other, rest)
    }

    /// ⌘T's tab over the tab on screen, empty or sent to a page.
    private func newTab(loaded: Bool) throws -> Tab {
        browser.newTab()
        let fresh = try XCTUnwrap(browser.active)
        XCTAssertTrue(fresh.isBlank)
        if loaded { fresh.go(to: URL(string: "about:blank#new")!) }
        XCTAssertEqual(fresh.isBlank, !loaded)
        return fresh
    }

    private func check(loose: Int, loaded: Bool, file: StaticString = #filePath, line: UInt = #line) throws {
        for kind in Kind.allCases {
            let (pin, other, _) = row(kind, loose: loose)
            let fresh = try newTab(loaded: loaded)
            browser.closeTab(fresh)
            XCTAssertEqual(browser.activeID, pin.id, "\(kind.rawValue): back on the pin", file: file, line: line)
            XCTAssertFalse(browser.tabs.contains { $0.id == fresh.id }, "\(kind.rawValue): the tab is gone", file: file, line: line)
            XCTAssertTrue(other.asleep, "\(kind.rawValue): the pin put down stays down", file: file, line: line)
            for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
            browser.closeAll()
        }
    }

    func testAnEmptyTabWithNothingElseOpenGoesBackToThePin() throws {
        try check(loose: 0, loaded: false)
    }

    func testAPageWithNothingElseOpenGoesBackToThePin() throws {
        try check(loose: 0, loaded: true)
    }

    func testAnEmptyTabBesideOrdinaryTabsGoesBackToThePin() throws {
        try check(loose: 2, loaded: false)
    }

    func testAPageBesideOrdinaryTabsGoesBackToThePin() throws {
        try check(loose: 2, loaded: true)
    }

    /// The floating field's tab is ⌘T's too: Return over a pin, then ⌘W.
    func testTheFloatingFieldsTabGoesBackToThePin() throws {
        browser.prefs.floatingNewTab = true
        for loose in [0, 2] {
            let (pin, other, _) = row(.square, loose: loose)
            browser.launch()
            XCTAssertEqual(browser.activeID, pin.id, "no tab until Return")
            browser.submit(address: URL(string: "about:blank#new")!)
            let fresh = try XCTUnwrap(browser.active)
            XCTAssertNotEqual(fresh.id, pin.id)
            browser.closeTab(fresh)
            XCTAssertEqual(browser.activeID, pin.id, "\(loose) beside: back on the pin")
            XCTAssertTrue(other.asleep)
            for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
            browser.closeAll()
        }
    }

    /// Beside a group the last loose tab closed leaves a new tab, and an
    /// empty one stays: not when it was raised over a pin still open.
    func testBesideAGroupItGoesBackToThePin() throws {
        for loaded in [false, true] {
            let (pin, _, loose) = row(.square, loose: 1)
            _ = browser.addTabGroup(containing: loose[0])
            XCTAssertNotNil(browser.group(of: loose[0]))
            browser.select(pin)
            let fresh = try newTab(loaded: loaded)
            browser.closeTab(fresh)
            XCTAssertEqual(browser.activeID, pin.id, loaded ? "a page" : "an empty tab")
            XCTAssertFalse(browser.tabs.contains { $0.id == fresh.id })
            for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
            browser.closeAll()
        }
    }

    /// With Leave a new tab when the last tab closes, too: the pin is where
    /// you were, as it already was for an empty tab (#1577).
    func testLeaveANewTabStillGoesBackToThePin() throws {
        browser.prefs.newTabAfterLast = true
        try check(loose: 0, loaded: true)
    }

    /// The pin put down since: closing never wakes it (#1656).
    func testAPinPutDownSinceIsNotWoken() throws {
        let (pin, _, loose) = row(.square, loose: 2)
        let fresh = try newTab(loaded: true)
        pin.rest()
        browser.closeTab(fresh)
        XCTAssertEqual(browser.activeID, loose[1].id, "the neighbour, as before")
        XCTAssertTrue(pin.asleep)
    }

    /// Another tab looked at since: the pin is no longer where you were.
    func testAnotherTabViewedSinceLandsWhereItDid() throws {
        let (pin, _, loose) = row(.square, loose: 2)
        let fresh = try newTab(loaded: true)
        browser.select(loose[0])
        browser.select(fresh)
        browser.closeTab(fresh)
        XCTAssertEqual(browser.activeID, loose[1].id, "the neighbour, as before")
        XCTAssertNotEqual(browser.activeID, pin.id)
    }

    /// Between ordinary tabs nothing changes: the neighbour, not the tab
    /// ⌘T was pressed on.
    func testFromAnOrdinaryTabTheNeighbourIsPicked() throws {
        let (_, _, loose) = row(.square, loose: 3)
        browser.select(loose[0])
        for loaded in [false, true] {
            let fresh = try newTab(loaded: loaded)
            browser.closeTab(fresh)
            XCTAssertEqual(browser.activeID, loose[2].id, loaded ? "a page" : "an empty tab")
            browser.select(loose[0])
        }
    }

    /// A pin unpinned since is an ordinary tab: the neighbour, as before.
    func testAPinUnpinnedSinceIsNotGoneBackTo() throws {
        let (pin, _, loose) = row(.square, loose: 2)
        let fresh = try newTab(loaded: true)
        browser.unpin(pin)
        browser.closeTab(fresh)
        XCTAssertEqual(browser.activeID, loose[1].id)
    }
}
