import AppKit
import XCTest
@testable import Search

/// #302: a pinned row put down has a cross under the pointer that takes the
/// pin away in one click, as Delete does; ⌘Z just after puts it back as it
/// was, asleep, in its place and its folder. An open pin keeps its minus.
@MainActor
final class RemovePinTests: XCTestCase {
    private var browser: Browser!
    private var oldSplitView = false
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
        oldNewTabAfterLast = browser.prefs.newTabAfterLast
        browser.prefs.splitView = false
        browser.prefs.newTabAfterLast = false
        browser.closeAll()
        Browser.lastClose = nil
        Browser.removedPin = nil
    }

    override func tearDown() {
        for tab in browser?.tabs ?? [] where tab.pin != nil { browser.unpin(tab) }
        for folder in browser?.pinFolders ?? [] { browser.deletePinFolder(folder.id) }
        browser?.closeAll()
        browser?.prefs.splitView = oldSplitView
        browser?.prefs.newTabAfterLast = oldNewTabAfterLast
        Browser.lastClose = nil
        Browser.removedPin = nil
        browser = nil
        super.tearDown()
    }

    private func tab(_ name: String) -> Tab {
        let tab = Tab(configuration: Web.configuration(space: browser.spaceID))
        tab.restore(url: URL(string: "about:blank#\(name)")!, title: name)
        return tab
    }

    /// Two pinned rows put down, P and Q, and a tab on screen after them.
    private func row(folder: Bool = false) -> (p: Tab, q: Tab, loose: Tab) {
        let (p, q, loose) = (tab("P"), tab("Q"), tab("T"))
        browser.showRow([p, q, loose], active: loose.id)
        browser.pin(p, listed: true)
        browser.pin(q, listed: true)
        if folder { browser.newPinFolder(named: "F", holding: p, rename: false) }
        browser.select(loose)
        XCTAssertTrue(p.asleep && q.asleep, "both pins are down")
        return (p, q, loose)
    }

    // MARK: - which rows get which button

    func testAnOpenPinIsPutDownWithAMinus() {
        XCTAssertEqual(RowEnd.of(pinned: true, asleep: false, paired: false, putsAway: false), .putDown)
        XCTAssertEqual(RowEnd.of(pinned: true, asleep: false, paired: true, putsAway: false), .putDown)
        XCTAssertEqual(RowEnd.putDown.symbol, "minus")
    }

    func testAPinPutDownIsRemovedWithACross() {
        XCTAssertEqual(RowEnd.of(pinned: true, asleep: true, paired: false, putsAway: false), .removePin)
        XCTAssertEqual(RowEnd.removePin.symbol, "xmark")
    }

    func testAPairPinnedTogetherAndPutDownHasNoButton() {
        XCTAssertEqual(RowEnd.of(pinned: true, asleep: true, paired: true, putsAway: false), .none)
    }

    func testOtherRowsAreAsTheyWere() {
        XCTAssertEqual(RowEnd.of(pinned: false, asleep: false, paired: false, putsAway: false), .close)
        XCTAssertEqual(RowEnd.of(pinned: false, asleep: true, paired: false, putsAway: false), .close)
        // A grouped tab's page open: put away with a minus; put away, gone
        // for good with a cross.
        XCTAssertEqual(RowEnd.of(pinned: false, asleep: false, paired: false, putsAway: true), .putDown)
        XCTAssertEqual(RowEnd.of(pinned: false, asleep: true, paired: false, putsAway: true), .close)
        XCTAssertEqual(RowEnd.close.symbol, "xmark")
    }

    // MARK: - removing, and ⌘Z

    func testTheCrossTakesThePinAwayAndLeavesYouWhereYouWere() {
        let (p, q, loose) = row()
        browser.removePin(p)
        XCTAssertFalse(browser.tabs.contains { $0 === p }, "the pin is gone from the row")
        XCTAssertEqual(browser.tabs.map(\.id), [q.id, loose.id])
        XCTAssertEqual(browser.activeID, loose.id, "still on the tab you were on")
        XCTAssertTrue(browser.canUndoClose)
        XCTAssertEqual(browser.announcement, "Pin removed · ⌘Z")
    }

    func testUndoPutsThePinBackAsItWas() throws {
        let (p, q, loose) = row()
        let (letter, home, pinID) = (p.pin, p.home, p.pinID)
        browser.removePin(p)
        let ghosts = browser.ghosts.count
        browser.undoClose()
        XCTAssertEqual(browser.tabs.count, 3)
        let back = browser.tabs[0]
        XCTAssertEqual(back.pin, letter)
        XCTAssertEqual(back.home, home)
        XCTAssertEqual(back.pinID, pinID, "the same pin, for the other windows and sync")
        XCTAssertTrue(back.listed, "a row, as it was")
        XCTAssertTrue(back.asleep, "put back down, not opened")
        XCTAssertEqual(browser.tabs.map(\.id).suffix(2), [q.id, loose.id])
        XCTAssertEqual(browser.activeID, loose.id, "you stay on the tab you were on")
        XCTAssertEqual(browser.ghosts.count, ghosts - 1, "⇧⌘T no longer brings it back as a tab too")
        XCTAssertFalse(browser.canUndoClose)
    }

    func testUndoPutsAPinInAFolderBackInIt() throws {
        let (p, _, _) = row(folder: true)
        let folder = try XCTUnwrap(p.pinFolder)
        let at = try XCTUnwrap(browser.tabs.firstIndex { $0 === p })
        browser.removePin(p)
        browser.undoClose()
        let back = browser.tabs[at]
        XCTAssertEqual(back.pinFolder, folder)
        XCTAssertNotNil(back.pin)
    }

    func testAnOpenPinIsNotTakenAway() {
        let (p, _, _) = row()
        browser.select(p)
        XCTAssertFalse(p.asleep)
        browser.removePin(p)
        XCTAssertTrue(browser.tabs.contains { $0 === p })
        XCTAssertNotNil(p.pin, "only a pin put down goes with one click")
    }

    func testAnotherCloseSinceIsWhatUndoBringsBack() {
        let (p, q, loose) = row()
        browser.removePin(p)
        let other = tab("U")
        browser.insert(other, at: browser.tabs.count)
        browser.close(other)
        browser.undoClose()
        XCTAssertNil(browser.tabs.first { $0.pin != nil && $0.id != q.id }, "the pin stays gone")
        XCTAssertTrue(browser.tabs.contains { $0.id != loose.id && $0.id != q.id && $0.pin == nil },
                      "the tab closed last is back")
    }
}
