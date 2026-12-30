import AppKit
import XCTest
@testable import Search

/// A pin made in a space is that space's alone while Favorites is off
/// (Preferences.favorites): another space, in this window or another,
/// never shows it, however it was pinned.
@MainActor
final class PinsStayInTheirSpaceTests: XCTestCase {
    private var browsers: [Browser] = []
    private var extraSpaces: [UUID] = []
    private var restorePreferences: (() -> Void)?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for browser in browsers {
            for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
            for space in extraSpaces where browser.spaces.contains(where: { $0.id == space }) {
                Pins.forget(space)
            }
            browser.closeAll()
        }
        for space in extraSpaces { Spaces.known[space] = nil }
        restorePreferences?()
        browsers.removeAll()
        extraSpaces.removeAll()
        try await Task.sleep(for: .milliseconds(250))
        try await super.tearDown()
    }

    // MARK: - the ways a pin is made

    func testPinTabKeepsItsPinsInItsSpace() {
        let (browser, second) = makeBrowser()
        let a = browser.spaceID
        let square = page("square", in: browser)
        browser.pin(square)
        let row = page("row", in: browser)
        browser.pin(row, listed: true)
        assertOnlyIn(a, pins: [square, row], browser: browser, other: second)
    }

    func testASpaceWithItsOwnSignInsKeepsItsPinsToo() {
        let (browser, second) = makeBrowser(sharesSignIns: false)
        let a = browser.spaceID
        let square = page("ownStore", in: browser)
        browser.pin(square)
        let row = page("ownStoreRow", in: browser)
        browser.pin(row, listed: true)
        assertOnlyIn(a, pins: [square, row], browser: browser, other: second)
        // And the other way: pinned in the space with its own sign-ins.
        browser.switchSpace(to: second)
        let there = page("ownStoreThere", in: browser)
        browser.pin(there)
        browser.switchSpace(to: a)
        XCTAssertFalse(browser.tabs.contains { $0.pinID == there.pinID })
        XCTAssertTrue(Pins.defs(second).contains { $0.id == there.pinID })
    }

    func testTheShortcutKeepsItsPinInItsSpace() {
        let (browser, second) = makeBrowser()
        let a = browser.spaceID
        let tab = page("shortcut", in: browser)
        browser.activeID = tab.id
        // Pin Tab as Row, as Shortcuts.swift has it: a row with the rows showing.
        browser.pin(tab, listed: browser.layout.showsPinRows)
        assertOnlyIn(a, pins: [tab], browser: browser, other: second)
    }

    func testADragOntoThePinsKeepsItInItsSpace() {
        let (browser, second) = makeBrowser()
        let a = browser.spaceID
        let square = page("dragged", in: browser)
        XCTAssertTrue(browser.pinDropped(square, listed: false, at: 0))
        let row = page("draggedRow", in: browser)
        XCTAssertTrue(browser.pinDropped(row, listed: true, at: 0))
        assertOnlyIn(a, pins: [square, row], browser: browser, other: second)
    }

    func testAnotherWindowKeepsThePinInItsSpace() {
        let (browser, second) = makeBrowser()
        let a = browser.spaceID
        let other = Browser(record: WindowRecord())
        browsers.append(other)
        if let space = Spaces.known[second], !other.spaces.contains(where: { $0.id == second }) {
            other.spaces.append(space)
        }
        let square = page("twoWindows", in: browser)
        browser.pin(square)
        let row = page("twoWindowsRow", in: browser)
        browser.pin(row, listed: true)

        other.switchSpace(to: second)
        XCTAssertEqual(other.spaceID, second)
        XCTAssertFalse(other.tabs.contains { $0.pin != nil && [square.pinID, row.pinID].contains($0.pinID) },
                       "the other window's second space has none of the first's pins")
        other.switchSpace(to: a)
        XCTAssertEqual(Set(other.tabs.compactMap(\.pinID)).intersection([square.pinID!, row.pinID!]).count, 2,
                       "…and its first space has both")
        assertOnlyIn(a, pins: [square, row], browser: browser, other: second)
    }

    func testBesideAPinEverySpaceShowsANewPinStaysInItsSpace() {
        let (browser, second) = makeBrowser()
        let a = browser.spaceID
        let kept = page("everywhere", in: browser)
        browser.pin(kept)
        browser.shareEverywhere(kept)
        XCTAssertTrue(kept.everywhere)
        // Its page comes along to the second space and back (pinPages).
        browser.switchSpace(to: second)
        browser.switchSpace(to: a)

        let square = page("besideSquare", in: browser)
        browser.pin(square)
        let row = page("besideRow", in: browser)
        browser.pin(row, listed: true)
        assertOnlyIn(a, pins: [square, row], browser: browser, other: second)

        // Pinned in the second space, with the shared pin's page there.
        browser.switchSpace(to: second)
        let there = page("inSecond", in: browser)
        browser.pin(there)
        XCTAssertFalse(there.everywhere)
        XCTAssertTrue(Pins.defs(second).contains { $0.id == there.pinID })
        XCTAssertFalse(Pins.defs(a).contains { $0.id == there.pinID })
        XCTAssertFalse(Pins.shared(browser.profileID).contains { $0.id == there.pinID })
        browser.switchSpace(to: a)
        XCTAssertFalse(browser.tabs.contains { $0.pinID == there.pinID }, "the first space doesn't show it")

        // The shared pin unpinned where its page is, then pinned again there:
        // that space's own from now on.
        browser.switchSpace(to: second)
        let shared = browser.tabs.first { $0.everywhere }!
        browser.unpin(shared)
        browser.pin(shared)
        XCTAssertFalse(shared.everywhere)
        browser.switchSpace(to: a)
        XCTAssertFalse(browser.tabs.contains { $0.pinID == shared.pinID }, "re-pinned in the second space only")
    }

    // MARK: -

    private func assertOnlyIn(_ a: UUID, pins: [Tab], browser: Browser, other b: UUID,
                              file: StaticString = #filePath, line: UInt = #line) {
        let ids = Set(pins.compactMap(\.pinID))
        XCTAssertEqual(ids.count, pins.count, "every one pinned", file: file, line: line)
        XCTAssertFalse(pins.contains(where: \.everywhere), "none of them a pin every space shows", file: file, line: line)
        XCTAssertTrue(Pins.shared(browser.profileID).filter { ids.contains($0.id) }.isEmpty,
                      "none in the shared list", file: file, line: line)
        XCTAssertEqual(Set(Pins.defs(a).map(\.id)).intersection(ids), ids, "all in the first space's list", file: file, line: line)
        XCTAssertTrue(Pins.defs(b).filter { ids.contains($0.id) }.isEmpty, "none in the second's", file: file, line: line)

        browser.switchSpace(to: b)
        XCTAssertEqual(browser.spaceID, b, file: file, line: line)
        XCTAssertTrue(browser.tabs.filter { $0.pin != nil && ids.contains($0.pinID ?? UUID()) }.isEmpty,
                      "the second space shows none of them", file: file, line: line)
        browser.switchSpace(to: a)
        XCTAssertEqual(Set(browser.tabs.compactMap(\.pinID)).intersection(ids), ids,
                       "the first space keeps them all", file: file, line: line)
        browser.switchSpace(to: b)
        XCTAssertTrue(browser.tabs.filter { $0.pin != nil && ids.contains($0.pinID ?? UUID()) }.isEmpty,
                      "…and the second still none, the second time", file: file, line: line)
        browser.switchSpace(to: a)
    }

    private func page(_ word: String, in browser: Browser) -> Tab {
        browser.newTab()
        let tab = browser.tabs.last { $0.pin == nil }!
        tab.restore(url: URL(string: "https://\(word.lowercased()).example/")!, title: word)
        return tab
    }

    /// A window with two spaces, the owner's settings: Spaces, pinned rows,
    /// folders and colours on, Favorites off, pins in every space as it
    /// always is now. The second space's id comes back with it.
    private func makeBrowser(sharesSignIns: Bool = true) -> (Browser, UUID) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let saved = (prefs.usesSpaces, prefs.listsPins, prefs.pinFolders, prefs.favorites, prefs.sharesPins,
                     prefs.defaultSidebar, prefs.usesTabGroups, prefs.splitView)
        restorePreferences = {
            (prefs.usesSpaces, prefs.listsPins, prefs.pinFolders, prefs.favorites, prefs.sharesPins,
             prefs.defaultSidebar, prefs.usesTabGroups, prefs.splitView) = saved
        }
        prefs.usesSpaces = true
        prefs.listsPins = true
        prefs.pinFolders = true
        prefs.favorites = false
        prefs.sharesPins = true
        prefs.defaultSidebar = true
        prefs.usesTabGroups = false
        prefs.splitView = false
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        let space = Space(id: UUID(), name: "Second", colour: 1, sharesSignIns: sharesSignIns)
        Spaces.known[space.id] = space
        browser.spaces.append(space)
        extraSpaces.append(space.id)
        XCTAssertFalse(prefs.sharesSquares)
        return (browser, space.id)
    }
}
