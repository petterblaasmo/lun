import AppKit
import XCTest
@testable import Search

/// ⇧⌘C and Tabs › Copy Address with tabs picked in the column (⌘- or
/// ⇧-click) copy each one's address, as the right-click menu's Copy
/// Addresses, by Reload Page's rule for which (#1386, upstream Search
/// #2337). The address row's link button keeps to its own page.
@MainActor
final class CopyPickedAddressesTests: XCTestCase {
    private var board: NSPasteboard!

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        board = NSPasteboard(name: NSPasteboard.Name("CopyPickedAddressesTests-\(getpid())"))
    }

    override func tearDown() async throws {
        board.releaseGlobally()
    }

    func testTheKeyCopiesARangePickedWithShiftClickInTabOrder() {
        let browser = makeBrowser()
        let tabs = browser.shownTabs
        browser.select(tabs[2])
        browser.extendTabSelection(to: tabs[0], modifiers: .shift)

        XCTAssertEqual(key(browser), "https://one.example/\nhttps://two.example/\nhttps://three.example/")
        XCTAssertEqual(browser.announcement, "3 addresses copied")
        XCTAssertEqual(browser.activeID, tabs[2].id, "No tab comes forward")
        XCTAssertEqual(browser.pickedTabs.count, 3, "The pick stays")

        // Exactly what the right-click menu's Copy Addresses copies.
        let copied = board.string(forType: .string)
        browser.copySelectedTabLinks(to: board)
        XCTAssertEqual(board.string(forType: .string), copied)
    }

    func testTheTabYoureOnIsLeftOutWhenCommandClickTookItOut() {
        let browser = makeBrowser()
        let tabs = browser.shownTabs
        browser.select(tabs[0])
        for at in [3, 1, 0] { browser.extendTabSelection(to: tabs[at], modifiers: .command) }
        XCTAssertEqual(browser.pickedTabs.map(\.title), ["two", "four"])
        XCTAssertEqual(key(browser), "https://two.example/\nhttps://four.example/")
    }

    func testOneOrNonePickedCopiesTheTabYoureOn() {
        let browser = makeBrowser()
        let tabs = browser.shownTabs
        browser.select(tabs[1])
        XCTAssertEqual(key(browser), "https://two.example/")
        XCTAssertEqual(browser.announcement, "Address copied")

        // ⌘-clicked in and out again: only the tab you're on is picked.
        browser.extendTabSelection(to: tabs[2], modifiers: .command)
        browser.extendTabSelection(to: tabs[2], modifiers: .command)
        XCTAssertEqual(browser.pickedTabs.map(\.title), ["two"])
        XCTAssertEqual(key(browser), "https://two.example/")
    }

    func testTheLinkButtonKeepsToItsPage() {
        let browser = makeBrowser()
        let tabs = browser.shownTabs
        browser.select(tabs[0])
        browser.extendTabSelection(to: tabs[3], modifiers: .shift)
        browser.copyAddress(to: board)
        XCTAssertEqual(board.string(forType: .string), "https://one.example/")
    }

    /// A new tab in front has no address of its own; the picked ones do.
    func testTheMenusItemIsOnWhenThePickedTabsHaveAddresses() {
        let browser = makeBrowser()
        let tabs = browser.shownTabs
        browser.newTab()
        XCTAssertFalse(browser.canCopyAddress)
        browser.extendTabSelection(to: tabs[0], modifiers: .command)
        browser.extendTabSelection(to: tabs[1], modifiers: .command)
        XCTAssertTrue(browser.canCopyAddress)
        XCTAssertEqual(key(browser), "https://one.example/\nhttps://two.example/")
    }

    func testAPeekInFrontComesFirst() async throws {
        let site = try LocalDownloadServer(size: 0)
        defer { site.stop() }
        let browser = makeBrowser()
        let tabs = browser.shownTabs
        defer { browser.closePeek() }
        browser.select(tabs[0])
        browser.extendTabSelection(to: tabs[2], modifiers: .shift)
        browser.peek(site.url("peeked"), from: tabs[0])
        let peek = try XCTUnwrap(browser.peekTab)
        for _ in 0..<750 where peek.address == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(browser.tabInFront === peek)
        XCTAssertEqual(key(browser), site.url("peeked").absoluteString)
    }

    /// What ⇧⌘C leaves on the board.
    private func key(_ browser: Browser) -> String? {
        board.clearContents()
        browser.copyAddressOrPicked(to: board)
        return board.string(forType: .string)
    }

    private func makeBrowser() -> Browser {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        // One session serves every suite in the process (see TabSelectionTests).
        browser.closeAll()
        let prefs = browser.prefs
        let saved = (prefs.usesTabGroups, prefs.splitView)
        addTeardownBlock { @MainActor in
            browser.closeAll()
            prefs.usesTabGroups = saved.0
            prefs.splitView = saved.1
        }
        prefs.usesTabGroups = false
        prefs.splitView = false
        for word in ["one", "two", "three", "four"] {
            if browser.tabs.last?.isBlank != true { browser.newTab() }
            browser.tabs.last?.restore(url: URL(string: "https://\(word).example/")!, title: word)
        }
        return browser
    }
}
