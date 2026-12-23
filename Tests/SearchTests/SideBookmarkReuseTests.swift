import AppKit
import SwiftUI
import XCTest
@testable import Search

/// A plain click on a bookmark in the column goes to the tab already on its
/// address in this space, and opens one only when there is none (#1746).
/// ⌘-click, the middle button and the bar above the page open another each
/// time, as they did.
@MainActor
final class SideBookmarkReuseTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private var browsers: [Browser] = []
    private var windows: [NSWindow] = []
    private var files: [URL] = []
    private var restorePreferences: (() -> Void)?

    private let mark = URL(string: "https://mark.example/")!

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let previous = (prefs.usesSpaces, prefs.usesTabGroups, prefs.splitView, prefs.floatingNewTab)
        restorePreferences = {
            (prefs.usesSpaces, prefs.usesTabGroups, prefs.splitView, prefs.floatingNewTab) = previous
        }
        prefs.floatingNewTab = false
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        windows.removeAll()
        for browser in browsers {
            for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
            browser.closeAll()
        }
        browsers.removeAll()
        restorePreferences?()
        Disk.drain()
        for file in files { try? FileManager.default.removeItem(at: file) }
        files.removeAll()
        try await super.tearDown()
    }

    /// A window with a page in front that is no bookmark's.
    private func window(privately: Bool = false) -> Browser {
        let browser = Browser(record: WindowRecord(), privately: privately)
        browsers.append(browser)
        browser.welcoming = false
        browser.active?.restore(url: URL(string: "https://here.example/")!, title: "Here")
        return browser
    }

    /// A tab on `url`, behind the one in front.
    @discardableResult
    private func tab(_ url: URL, in browser: Browser, shy: Bool = false) -> Search.Tab {
        let tab = Search.Tab(shy: shy)
        tab.setAddressOptimistically(url)
        browser.insert(tab, at: browser.tabs.count)
        return tab
    }

    private func count(_ url: URL, in browser: Browser) -> Int {
        browser.tabs.filter { Browser.samePage(url, $0.address) }.count
    }

    // MARK: - used again

    func testTheSecondClickGoesToTheTabTheFirstOpened() throws {
        let browser = window()
        let here = try XCTUnwrap(browser.active)

        browser.openSideBookmark(mark, behind: false)
        let opened = try XCTUnwrap(browser.active)
        XCTAssertNotEqual(opened.id, here.id, "a tab of its own, the page in front left alone")
        browser.openSideBookmark(mark, behind: false)
        XCTAssertEqual(browser.activeID, opened.id, "already in front: it stays there")
        browser.select(here)
        browser.openSideBookmark(mark, behind: false)

        XCTAssertEqual(browser.activeID, opened.id)
        XCTAssertEqual(count(mark, in: browser), 1)
    }

    func testATabGoneOnToAnotherPageIsNotTheBookmarks() throws {
        let browser = window()
        browser.openSideBookmark(mark, behind: false)
        let opened = try XCTUnwrap(browser.active)
        opened.setAddressOptimistically(URL(string: "https://mark.example/further")!)

        browser.openSideBookmark(mark, behind: false)

        XCTAssertNotEqual(browser.activeID, opened.id)
        XCTAssertEqual(opened.address?.path, "/further", "left where it was")
        XCTAssertEqual(count(mark, in: browser), 1)
    }

    /// The one in front, then a pin, then the first in the row.
    func testWhichOfSeveral() throws {
        let browser = window()
        let first = tab(mark, in: browser)
        let second = tab(mark, in: browser)
        XCTAssertTrue(browser.openTab(at: mark) === first)

        let pin = tab(mark, in: browser)
        browser.pin(pin)
        XCTAssertTrue(browser.openTab(at: mark) === pin, "a pin before a loose tab")

        browser.select(second)
        browser.openSideBookmark(mark, behind: false)
        XCTAssertEqual(browser.activeID, second.id, "the one you are on before any other")
        XCTAssertEqual(count(mark, in: browser), 3)
    }

    func testAPinIsGoneTo() {
        let browser = window()
        let pin = tab(mark, in: browser)
        browser.pin(pin)
        XCTAssertNotEqual(browser.activeID, pin.id)

        browser.openSideBookmark(mark, behind: false)

        XCTAssertEqual(browser.activeID, pin.id)
        XCTAssertEqual(count(mark, in: browser), 1)
    }

    func testASleepingTabIsWoken() {
        let browser = window()
        let asleep = Search.Tab()
        asleep.restore(url: mark, title: "Mark")
        browser.insert(asleep, at: browser.tabs.count)
        XCTAssertTrue(asleep.asleep)

        browser.openSideBookmark(mark, behind: false)

        XCTAssertEqual(browser.activeID, asleep.id)
        XCTAssertFalse(asleep.asleep)
        XCTAssertEqual(count(mark, in: browser), 1)
    }

    func testAFoldedGroupOpensForItsTab() throws {
        let browser = window()
        browser.prefs.usesTabGroups = true
        let grouped = tab(mark, in: browser)
        let group = browser.addTabGroup(containing: grouped)
        browser.toggleTabGroup(group)
        XCTAssertTrue(try XCTUnwrap(browser.tabGroups.first { $0.id == group }).collapsed)

        browser.openSideBookmark(mark, behind: false)

        XCTAssertEqual(browser.activeID, grouped.id)
        XCTAssertFalse(try XCTUnwrap(browser.tabGroups.first { $0.id == group }).collapsed)
    }

    func testATabInASplitBringsItsSplit() throws {
        let browser = window()
        browser.prefs.splitView = true
        let here = try XCTUnwrap(browser.active)
        let left = tab(mark, in: browser)
        let right = tab(URL(string: "https://other.example/")!, in: browser)
        browser.pair(right, with: left, onLeft: false)
        XCTAssertNotNil(browser.split(for: left))
        browser.select(here)
        XCTAssertNil(browser.activeSplit)

        browser.openSideBookmark(mark, behind: false)

        XCTAssertEqual(browser.activeSplit?.contains(left.id), true)
        XCTAssertEqual(count(mark, in: browser), 1)

        // The keys go to the bookmark's own half, on screen beside the other.
        browser.focusPane(right)
        XCTAssertEqual(browser.activeID, right.id)
        browser.openSideBookmark(mark, behind: false)
        XCTAssertEqual(browser.activeID, left.id)
    }

    func testAnEmptyTabIsUsedOnlyWhenThePageIsOpenNowhere() throws {
        let browser = window()
        browser.newTab()
        let blank = try XCTUnwrap(browser.active)
        XCTAssertTrue(blank.isBlank)
        browser.openSideBookmark(mark, behind: false)
        XCTAssertEqual(browser.activeID, blank.id, "open nowhere: in the empty tab, as before")
        XCTAssertTrue(Browser.samePage(mark, blank.address))

        browser.newTab()
        let next = try XCTUnwrap(browser.active)
        browser.typed = "fjords"
        browser.openSideBookmark(mark, behind: false)
        XCTAssertEqual(browser.activeID, blank.id, "open already: gone to, not opened in the empty tab")
        XCTAssertEqual(next.draft, "fjords", "the words typed there are kept, as when any tab is picked")
        XCTAssertEqual(browser.typed, "")
    }

    // MARK: - another each time, as before

    func testCommandClickStillOpensAnotherBehind() {
        let browser = window()
        let here = browser.activeID
        browser.openSideBookmark(mark, behind: true)
        browser.openSideBookmark(mark, behind: true)
        XCTAssertEqual(count(mark, in: browser), 2)
        XCTAssertEqual(browser.activeID, here)
    }

    func testTheMiddleButtonStillOpensAnotherBehind() {
        let browser = window()
        let here = browser.activeID
        browser.pickBookmark(mark, inNewTab: true)
        browser.pickBookmark(mark, inNewTab: true)
        XCTAssertEqual(count(mark, in: browser), 2)
        XCTAssertEqual(browser.activeID, here)
    }

    func testTheBarAboveThePageStillOpensAnother() {
        let browser = window()
        browser.openBookmark(mark, behind: false)
        browser.openBookmark(mark, behind: false)
        XCTAssertEqual(count(mark, in: browser), 2)
    }

    // MARK: - never these

    func testATabInAnotherSpaceIsLeftThere() throws {
        let browser = window()
        browser.prefs.usesSpaces = true
        let home = browser.spaceID, away = UUID()
        browser.spaces = [Space(id: home, name: "Home", colour: 0), Space(id: away, name: "Away", colour: 1)]
        files.append(Store.file("session-\(away.uuidString).json"))
        let there = tab(mark, in: browser)

        browser.switchSpace(to: away)
        browser.openSideBookmark(mark, behind: false)

        XCTAssertEqual(browser.spaceID, away)
        XCTAssertEqual(count(mark, in: browser), 1, "opened in this space")
        XCTAssertNotEqual(browser.activeID, there.id)
        XCTAssertTrue(try XCTUnwrap(browser.parked[home]).tabs.contains { $0 === there })
    }

    func testPrivateAndOrdinaryTabsAreNotTakenForEachOther() throws {
        let ordinary = window()
        tab(mark, in: ordinary, shy: true)
        XCTAssertNil(ordinary.openTab(at: mark), "a private tab, from a window that isn't private")

        let shy = window(privately: true)
        tab(mark, in: shy)
        XCTAssertNil(shy.openTab(at: mark), "a tab that isn't private, from a private window")

        let own = tab(mark, in: shy, shy: true)
        shy.openSideBookmark(mark, behind: false)
        XCTAssertEqual(shy.activeID, own.id, "a private window's own private tab is used again")
    }

    func testAScriptsTabIsPassedOver() {
        let browser = window()
        browser.benchOpen(mark)
        XCTAssertNil(browser.openTab(at: mark))
    }

    // MARK: - a folder's menu

    private func pick(_ title: String, in menu: NSMenu) throws {
        menu.performActionForItem(at: try XCTUnwrap(menu.items.firstIndex { $0.title == title }))
    }

    func testAFoldersMenuFromTheColumnGoesToTheOpenTab() throws {
        let browser = window()
        Front.shared.set(browser)
        let site = Bookmark.site("Mark", mark)
        let folder = Bookmark.folder("Reading", [site, .folder("Deeper", [site])])
        let open = tab(mark, in: browser)
        let here = try XCTUnwrap(browser.active)

        let menu = BookmarkMenu.shared.menu(of: folder, inSidebar: true)
        try pick("Mark", in: menu)
        XCTAssertEqual(browser.activeID, open.id)

        browser.select(here)
        let deeper = try XCTUnwrap(menu.items.first { $0.title == "Deeper" }?.submenu)
        BookmarkMenu.shared.menuNeedsUpdate(deeper)
        try pick("Mark", in: deeper)
        XCTAssertEqual(browser.activeID, open.id, "in a folder in the folder too")
        XCTAssertEqual(count(mark, in: browser), 1)
    }

    /// The same folder on the bar above the page, and the bar's »; also
    /// right after one was opened from the column.
    func testTheSameMenuFromTheBarOpensAnother() throws {
        let browser = window()
        Front.shared.set(browser)
        let site = Bookmark.site("Mark", mark)
        let folder = Bookmark.folder("Reading", [site])
        tab(mark, in: browser)
        _ = BookmarkMenu.shared.menu(of: folder, inSidebar: true)

        try pick("Mark", in: BookmarkMenu.shared.menu(of: folder))
        XCTAssertEqual(count(mark, in: browser), 2)
        try pick("Mark", in: BookmarkMenu.shared.overflow([site], title: "More Bookmarks"))
        XCTAssertEqual(count(mark, in: browser), 3)
    }

    // MARK: - the row itself

    /// A real press on the column's row, in a window off every screen.
    func testAClickOnTheRowGoesToTheOpenTab() throws {
        let browser = window()
        let open = tab(mark, in: browser)
        let list = Bookmarks(file: "side-reuse-\(UUID().uuidString).json")
        defer { list.retire() }
        list.insert(.site("Mark", mark), into: nil)
        let host = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 220, height: 100), styleMask: [.borderless],
                            backing: .buffered, defer: false)
        host.isReleasedWhenClosed = false
        windows.append(host)
        host.contentView = NSHostingView(rootView: SideBookmarks(browser: browser, prefs: browser.prefs, bookmarks: list, room: 220)
            .frame(width: 220, height: 100, alignment: .top))
        host.orderFrontRegardless()
        host.contentView?.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))

        let at = NSPoint(x: 80, y: 100 - browser.layout.sideRow / 2)
        let start = ProcessInfo.processInfo.systemUptime
        for (type, after) in [(NSEvent.EventType.leftMouseDown, 0.0), (.leftMouseUp, 0.05)] {
            host.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: at, modifierFlags: [], timestamp: start + after, windowNumber: host.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)))
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.3))

        XCTAssertEqual(browser.activeID, open.id)
        XCTAssertEqual(count(mark, in: browser), 1)
    }
}
