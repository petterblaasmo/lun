import AppKit
import XCTest
@testable import Search

/// The page's commands in a small window, from their keys and from the menu
/// bar, are about its own page or do nothing: never about the browser's tab
/// behind it, or the window that tab is in (#1616). No sheet is ever opened
/// here: which page a command is about is asked (Browser.filed), and the
/// key is pressed on a small window with nothing to print. What goes by way
/// of the Mac's clipboard is in `Tests/little_window_commands.py`.
@MainActor
final class SmallWindowCommandTests: XCTestCase {
    private var browser: Browser!

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        browser = Browser(record: WindowRecord())
        browser.closeAll()
    }

    override func tearDown() {
        for little in LittleWindow.all { little.close() }
        browser?.closeAll()
        browser = nil
        super.tearDown()
    }

    private func tab(_ name: String) -> Tab {
        let tab = Tab(configuration: Web.configuration(space: browser.spaceID))
        tab.restore(url: URL(string: "about:blank#\(name)")!, title: name)
        return tab
    }

    private func little(_ tab: Tab) throws -> (LittleWindow, NSWindow) {
        LittleWindow.show(tab, for: browser, front: false)
        let little = try XCTUnwrap(LittleWindow.all.last)
        return (little, try XCTUnwrap(NSApp.window(withWindowNumber: little.windowNumber)))
    }

    func testTheCommandsAreAboutTheSmallWindowsPageWhileItHasTheKeys() throws {
        let (a, b) = (tab("A"), tab("B"))
        browser.showRow([a, b], active: a.id)
        let (small, window) = try little(tab("Receipt"))
        XCTAssertTrue(browser.filed(in: window) === small.tab, "the small window's own page, not the tab in front")
        XCTAssertTrue(browser.filed(in: nil) === a)
        XCTAssertTrue(browser.filed(in: NSWindow()) === a, "any other window: the tab in front, as before")
        small.close()
        XCTAssertTrue(browser.filed(in: window) === a, "closed, it has no page to be about")
    }

    /// ⌘P is the small window's, not left to File › Print…, which is greyed
    /// by the browser's tab. Its page here is empty, so nothing is printed.
    func testTheSmallWindowTakesPrintItself() throws {
        let empty = Tab(configuration: Web.configuration(space: browser.spaceID))
        XCTAssertFalse(empty.isWeb)
        let (_, window) = try little(empty)
        let press = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "p", charactersIgnoringModifiers: "p", isARepeat: false, keyCode: 35))
        XCTAssertNil(LittleWindow.handle(press))
    }

    /// Share and Copy Clean Link are its own too: the key never gets to an
    /// item in the menu bar, which could be grey still. Boost is about the
    /// browser's tab, and does. Its page here is empty, so nothing is shared
    /// or copied.
    func testItTakesShareAndCopyCleanLinkItself() throws {
        let (_, window) = try little(Tab(configuration: Web.configuration(space: browser.spaceID)))
        XCTAssertNil(try press("i", 34, [.command, .shift], in: window), "⇧⌘I")
        XCTAssertNil(try press("c", 8, [.command, .shift, .option], in: window), "⇧⌥⌘C")
        XCTAssertNotNil(try press("b", 11, [.command, .option], in: window), "⌥⌘B is the menu bar's")
    }

    /// A key pressed in a small window. Nil: the window took it. Anything
    /// else goes on to the menus, whose items wear the same keys.
    private func press(_ chars: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags, in window: NSWindow) throws -> NSEvent? {
        LittleWindow.handle(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)))
    }

    /// A row of two, the first in front, and a small window over it.
    private func beside() throws -> (row: [Tab], small: LittleWindow, window: NSWindow) {
        let row = [tab("A"), tab("B")]
        browser.showRow(row, active: row[0].id)
        let (small, window) = try little(tab("Receipt"))
        return (row, small, window)
    }

    private func said(of small: LittleWindow, _ id: String, key window: NSWindow) -> String? {
        LittleWindow.menu(id, in: browser, key: window)
        return small.said
    }

    func testEachCommandIsOneTheMenusHave() {
        for id in LittleWindow.commands { XCTAssertNotNil(Command.named(id), id) }
        XCTAssertTrue(LittleWindow.afterPage.isSubset(of: LittleWindow.commands))
    }

    func testCloseWindowClosesTheSmallWindowAndNotTheBrowsers() throws {
        let (row, small, window) = try beside()
        XCTAssertNil(try press("w", 13, [.command, .shift], in: window), "⇧⌘W is the small window's")
        XCTAssertNil(LittleWindow.holding(small.tab.id))
        XCTAssertEqual(browser.tabs.map(\.id), row.map(\.id))
    }

    func testClosingFromTheFileMenuClosesTheSmallWindow() throws {
        for id in ["file.closeWindow", "file.closeTab"] {
            let (row, small, window) = try beside()
            LittleWindow.menu(id, in: browser, key: window)
            XCTAssertNil(LittleWindow.holding(small.tab.id), id)
            XCTAssertEqual(browser.tabs.map(\.id), row.map(\.id), id)
        }
    }

    /// No find bar and no row in a small window: nothing, rather than the
    /// tab behind found in or copied.
    func testFindAndDuplicateDoNothing() throws {
        let (row, small, window) = try beside()
        // ⌘D as a Lun from before the bookmark had it.
        ShortcutStore.shared.assign(KeyCombo("d"), to: "tabs.duplicate")
        defer { ShortcutStore.shared.resetAll() }
        XCTAssertNil(try press("f", 3, .command, in: window))
        XCTAssertNil(try press("d", 2, .command, in: window))
        for id in ["edit.find", "edit.findNext", "edit.findPrevious", "tabs.duplicate"] {
            LittleWindow.menu(id, in: browser, key: window)
        }
        XCTAssertFalse(browser.finding)
        XCTAssertEqual(browser.tabs.map(\.id), row.map(\.id))
        XCTAssertNotNil(LittleWindow.holding(small.tab.id))
    }

    /// The pin behind stays where it has wandered to: the small window's
    /// page is no pin.
    func testBackToPinnedPageLeavesThePinBehind() throws {
        let (row, small, window) = try beside()
        let away = URL(string: "about:blank#away")!
        browser.pin(row[0])
        // A site: WebKit spells about:blank's # as %23 once it goes there.
        row[0].home = URL(string: "https://pin.invalid/")!
        row[0].setAddressOptimistically(away)
        defer { browser.unpin(row[0]) }
        LittleWindow.menu("tabs.pinHome", in: browser, key: window)
        XCTAssertEqual(row[0].address, away)
        XCTAssertNotNil(LittleWindow.holding(small.tab.id))
        LittleWindow.menu("tabs.pinHome", in: browser, key: nil)
        XCTAssertEqual(row[0].address, row[0].home, "the browser's window in front, it goes")
    }

    func testTheMenusAreTheBrowsersWithoutASmallWindowInFront() throws {
        let (row, small, _) = try beside()
        LittleWindow.menu("edit.find", in: browser, key: nil)
        XCTAssertTrue(browser.finding)
        LittleWindow.menu("tabs.next", in: browser, key: NSWindow())
        XCTAssertEqual(browser.activeID, row[1].id)
        XCTAssertNotNil(LittleWindow.holding(small.tab.id))
    }

    /// Kept, and said at the small window's own foot: no card opens in the
    /// window behind.
    func testAddThisPageKeepsTheSmallWindowsPage() throws {
        let (row, small, window) = try beside()
        let place = try XCTUnwrap(small.tab.address)
        defer { browser.bookmarks.bookmark(for: place).map { browser.bookmarks.remove($0.id) } }
        XCTAssertNil(try press("d", 2, .command, in: window))
        XCTAssertNotNil(browser.bookmarks.bookmark(for: place))
        XCTAssertNil(browser.bookmarks.bookmark(for: try XCTUnwrap(row[0].address)), "not the tab behind")
        XCTAssertEqual(small.said?.hasPrefix("Bookmarked"), true, small.said ?? "nothing said")
        XCTAssertNil(try press("b", 11, [.command, .shift], in: window))
        XCTAssertEqual(small.said, "Already a bookmark", "⇧⌘B is a second way to it")
        XCTAssertEqual(said(of: small, "bookmarks.add", key: window), "Already a bookmark")
        XCTAssertFalse(browser.bookmarksOpen)
        XCTAssertNil(browser.announcement)
    }

    func testStopSoundSaysSoInTheSmallWindow() throws {
        let (_, small, window) = try beside()
        XCTAssertNil(try press("m", 46, [.command, .shift], in: window))
        XCTAssertEqual(small.said, "Paused")
        XCTAssertNil(browser.announcement)
    }

    func testDarkenThisSiteIsTheSmallWindowsSite() throws {
        let place = try XCTUnwrap(URL(string: "https://small.invalid/page"))
        let behind = tab("A")
        browser.showRow([behind], active: behind.id)
        let aside = Tab(configuration: Web.configuration(space: browser.spaceID))
        aside.restore(url: place, title: "Aside")
        let (small, window) = try little(aside)
        let was = SiteStyles.shared.darkens("small.invalid")
        defer { if SiteStyles.shared.darkens("small.invalid") != was { _ = SiteStyles.shared.toggleDark(on: "small.invalid") } }
        XCTAssertNil(try press("d", 2, [.command, .shift], in: window))
        XCTAssertNotEqual(SiteStyles.shared.darkens("small.invalid"), was)
        XCTAssertEqual(small.said, "small.invalid dark")
        XCTAssertNil(browser.announcement)
    }
}
