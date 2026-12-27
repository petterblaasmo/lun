import AppKit
import XCTest
@testable import Search

/// Many tabs closed by one act are said with how many went and, only where
/// one ⌘Z brings back every one of them, the key: "12 tabs cleared · ⌘Z"
/// (dia-18). Each promise made here is kept here.
@MainActor
final class ClosedManySaidTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() {
        Browser.lastClose = nil
        Browser.removedPin = nil
        super.tearDown()
    }

    /// ⌘Z, as the line says: the row as it was, and the line gone with what
    /// it said.
    private func undo(_ browser: Browser, brings before: [URL?], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(browser.offersUndo, "the page isn't given ⌘Z first", file: file, line: line)
        browser.undoClose()
        XCTAssertEqual(browser.tabs.filter { !$0.isBlank }.map(\.address), before, file: file, line: line)
        XCTAssertNil(browser.announcement, "they are back: nothing cleared any more", file: file, line: line)
        XCTAssertFalse(browser.offersUndo, file: file, line: line)
    }

    func testClear() {
        withBrowser { browser, tabs in
            let before = tabs.map(\.address)
            browser.clearTabs()
            XCTAssertEqual(browser.announcement, "4 tabs cleared · ⌘Z")
            undo(browser, brings: before)
        }
    }

    func testAnEmptyTabIsNotCounted() {
        withBrowser { browser, tabs in
            browser.newTab()
            XCTAssertEqual(browser.tabs.count, 5)
            browser.clearTabs()
            XCTAssertEqual(browser.announcement, "4 tabs cleared · ⌘Z")
        }
    }

    func testCloseTabsBelow() {
        withBrowser { browser, tabs in
            let before = tabs.map(\.address)
            browser.select(tabs[0])
            browser.closeTabsBelow(tabs[1])
            XCTAssertEqual(browser.announcement, "2 tabs closed · ⌘Z")
            undo(browser, brings: before)
        }
    }

    func testTabsPickedInTheColumn() {
        withBrowser { browser, tabs in
            let before = tabs.map(\.address)
            browser.select(tabs[0])
            browser.extendTabSelection(to: tabs[2], modifiers: .shift)
            XCTAssertEqual(browser.pickedTabs.count, 3)
            browser.closePickedTabs()
            XCTAssertEqual(browser.announcement, "3 tabs closed · ⌘Z")
            undo(browser, brings: before)
        }
    }

    func testBothPagesOfASplit() {
        withBrowser { browser, tabs in
            browser.prefs.splitView = true
            browser.pair(tabs[2], with: tabs[1], onLeft: false)
            // Side by side they are loaded, and WebKit writes the # of these
            // empty pages its own way.
            let before = tabs.map(\.address)
            browser.closeSplit()
            XCTAssertEqual(browser.announcement, "2 tabs closed · ⌘Z")
            undo(browser, brings: before)
            XCTAssertEqual(browser.splits.count, 1, "side by side again")
        }
    }

    func testAGroupIsSaidByItsName() {
        withBrowser { browser, tabs in
            browser.prefs.usesTabGroups = true
            let group = browser.addTabGroup(containing: tabs[0])
            browser.move(tabs[1], toGroup: group)
            browser.renameTabGroup(group, to: "Trip to Bergen")
            browser.select(tabs[3])
            let before = browser.tabs.map(\.address)
            browser.closeTabGroup(group)
            XCTAssertEqual(browser.announcement, "Trip to Bergen closed · ⌘Z")
            undo(browser, brings: before)
            XCTAssertEqual(browser.tabGroups.map(\.name), ["Trip to Bergen"])
        }
    }

    // MARK: - no key where it would not be true

    /// Close Other Tabs is remembered one tab at a time.
    func testCloseOtherTabsSaysNoKey() {
        withBrowser { browser, tabs in
            browser.closeOthers(but: tabs[1])
            XCTAssertEqual(browser.announcement, "3 tabs closed")
            XCTAssertFalse(browser.offersUndo)
            browser.undoClose()
            XCTAssertEqual(browser.tabs.count, 2, "⌘Z has only the last of them")
        }
    }

    func testAPrivateTabAmongThemCantComeBack() {
        withBrowser { browser, tabs in
            let shy = Tab(shy: true)
            shy.restore(url: URL(string: "about:blank#shy")!, title: "shy")
            browser.insert(shy, at: browser.tabs.count)
            browser.select(tabs[0])
            browser.closeTabsBelow(tabs[1])
            XCTAssertEqual(browser.announcement, "3 tabs closed")
        }
    }

    func testOffWithCommandZLeftToThePage() {
        withBrowser { browser, tabs in
            let was = browser.prefs.undoReopensTab
            defer { browser.prefs.undoReopensTab = was }
            browser.prefs.undoReopensTab = false
            browser.clearTabs()
            XCTAssertEqual(browser.announcement, "4 tabs cleared")
        }
    }

    func testOneTabIsNotWorthALine() {
        withBrowser { browser, tabs in
            browser.select(tabs[0])
            browser.closeTabsBelow(tabs[2])
            XCTAssertEqual(browser.tabs.count, 3)
            XCTAssertNil(browser.announcement)
        }
    }

    // MARK: - as long as it is true

    /// A key or a click is something done since, and ⌘Z is the page's again
    /// (ContentView.keyed): the line goes with it.
    func testSomethingDoneSinceTakesTheLineDown() {
        withBrowser { browser, tabs in
            browser.clearTabs()
            Browser.lastClose = nil
            XCTAssertNil(browser.announcement)
        }
    }

    func testBroughtBackFromTheMenuTakesTheLineDown() {
        withBrowser { browser, tabs in
            let before = tabs.map(\.address)
            browser.clearTabs()
            browser.reopen()
            XCTAssertEqual(browser.tabs.filter { !$0.isBlank }.map(\.address), before)
            XCTAssertNil(browser.announcement)
        }
    }

    /// Said while another line is up, it waits, and goes from there too.
    func testNorDoesItComeUpLate() {
        withBrowser { browser, tabs in
            browser.announce("Address copied")
            browser.clearTabs()
            XCTAssertEqual(browser.announcement, "Address copied")
            XCTAssertFalse(browser.offersUndo, "not said yet: ⌘Z is the page's first")
            browser.undoClose()
            browser.takeBack("Address copied")
            XCTAssertNil(browser.announcement)
        }
    }

    private func withBrowser(_ body: (Browser, [Tab]) throws -> Void) rethrows {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        let prefs = browser.prefs
        let saved = (prefs.usesTabGroups, prefs.splitView, prefs.clearKeepsFront)
        defer {
            browser.closeAll()
            (prefs.usesTabGroups, prefs.splitView, prefs.clearKeepsFront) = saved
        }
        prefs.usesTabGroups = false
        prefs.splitView = false
        prefs.clearKeepsFront = false
        for number in 1...4 {
            if number > 1 { browser.newTab() }
            browser.tabs.last?.restore(url: URL(string: "about:blank#\(number)")!, title: "Tab \(number)")
        }
        try body(browser, browser.tabs)
    }
}
