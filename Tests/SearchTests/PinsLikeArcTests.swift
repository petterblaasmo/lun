import AppKit
import SwiftUI
import XCTest
@testable import Search

/// Pins as Arc has them, with Favorites on (Preferences.favorites): every
/// way of pinning keeps the pin in the space it was made in, a row with the
/// rows showing; only Add to Favorites and a drag into the squares put one
/// in every space. With Favorites off, the menu is as it was. The tab's
/// menu is built, never shown (NSHostingMenu); LUN_PICTURES keeps a drawing
/// of its items, light and dark.
@MainActor
final class PinsLikeArcTests: XCTestCase {
    private var browsers: [Browser] = []
    private var extraSpaces: [UUID] = []
    private var restorePreferences: (() -> Void)?
    private var windows: [NSWindow] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for window in windows { window.orderOut(nil) }
        windows.removeAll()
        for browser in browsers {
            if let first = browser.spaces.first?.id, browser.spaceID != first { browser.switchSpace(to: first) }
            for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
            for space in extraSpaces where browser.spaces.contains(where: { $0.id == space }) {
                Pins.forget(space)
            }
            Pins.setShared([], from: browser)
            browser.closeAll()
        }
        for space in extraSpaces { Spaces.known[space] = nil }
        restorePreferences?()
        browsers.removeAll()
        extraSpaces.removeAll()
        try await Task.sleep(for: .milliseconds(250))
        try await super.tearDown()
    }

    // MARK: - Pin keeps it in its space

    func testTheMenusPinIsARowOfThisSpace() throws {
        guard #available(macOS 14.4, *) else { throw XCTSkip("NSHostingMenu needs macOS 14.4") }
        let (browser, second) = makeBrowser()
        let tab = page("menuPin", in: browser)
        try choose("Pin", for: tab, in: browser)
        XCTAssertTrue(tab.listed, "a row, as Arc's Pin Tab: the squares are the favourites")
        assertOnlyIn(browser.spaceID, pins: [tab], browser: browser, other: second)
    }

    /// The same page pinned on two Macs is one pin, iCloud's: the open tab
    /// is that pin's from then on, page and all, not closed for a new one.
    func testATabGoesOverToThePinThatTakesItsPinsPlace() {
        let (browser, second) = makeBrowser()
        func pin(_ word: String) -> PinDef { PinDef(id: UUID(), letter: "n", home: "https://\(word).example/", title: word, listed: true) }
        func adopt(_ pins: [PinDef]) { Pins.adopt([second: pins], in: [second], shared: Pins.shared(browser.profileID), profile: browser.profileID) }
        let ours = pin("news"), gone = pin("gone"), theirs = pin("news")
        adopt([ours, gone])
        let row = browser.reconcilePins([], space: second)
        XCTAssertEqual(row.map(\.pinID), [ours.id, gone.id])
        adopt([pin("other"), theirs])
        let after = browser.reconcilePins(row, space: second)
        XCTAssertEqual(after.map(\.pinID).last, theirs.id)
        XCTAssertTrue(after.last === row[0], "the tab that was open")
        XCTAssertFalse(after.contains { $0 === row[1] }, "an unpinned one is still closed")
        after.forEach { $0.close() }
    }

    func testThePinCommandsKeepItInThisSpace() throws {
        let (browser, second) = makeBrowser()
        var pinned: [Search.Tab] = []
        for id in ["tabs.pin", "tabs.pinRow"] {
            let tab = page(id, in: browser)
            browser.select(tab)
            try XCTUnwrap(Command.named(id)).run(browser)
            XCTAssertNotNil(tab.pin, id)
            XCTAssertTrue(tab.listed, id)
            pinned.append(tab)
        }
        assertOnlyIn(browser.spaceID, pins: pinned, browser: browser, other: second)
    }

    /// Extensions (tabs.update, tabs.create with pinned) and Pin N Tabs ask
    /// Browser.pin as the menu does.
    func testPinningAsExtensionsAndPickedTabsDoKeepsItInThisSpace() {
        let (browser, second) = makeBrowser()
        let one = page("extension", in: browser)
        browser.pin(one)
        let two = page("picked", in: browser)
        browser.pin(two)
        XCTAssertTrue(one.listed && two.listed)
        assertOnlyIn(browser.spaceID, pins: [one, two], browser: browser, other: second)
    }

    func testWithTheRowsOffPinIsASquareOfThisSpace() {
        let (browser, second) = makeBrowser(rows: false)
        let tab = page("square", in: browser)
        browser.pin(tab)
        XCTAssertFalse(tab.listed)
        assertOnlyIn(browser.spaceID, pins: [tab], browser: browser, other: second)
    }

    func testADragIntoTheRowsKeepsItInThisSpace() {
        let (browser, second) = makeBrowser()
        let tab = page("draggedRow", in: browser)
        XCTAssertTrue(browser.pinDropped(tab, listed: true, at: 0))
        assertOnlyIn(browser.spaceID, pins: [tab], browser: browser, other: second)
    }

    func testAPinMadeInTheSecondSpaceStaysThere() {
        let (browser, second) = makeBrowser()
        let a = browser.spaceID
        browser.switchSpace(to: second)
        let tab = page("inSecond", in: browser)
        browser.pin(tab)
        XCTAssertFalse(tab.everywhere)
        XCTAssertTrue(Pins.defs(second).contains { $0.id == tab.pinID })
        browser.switchSpace(to: a)
        XCTAssertFalse(browser.tabs.contains { $0.pinID == tab.pinID }, "the first space doesn't show it")
    }

    // MARK: - Add to Favorites and a drag into the squares share it

    func testAddToFavoritesFromTheMenuPutsATabInEverySpace() throws {
        guard #available(macOS 14.4, *) else { throw XCTSkip("NSHostingMenu needs macOS 14.4") }
        let (browser, second) = makeBrowser()
        let tab = page("favourite", in: browser)
        try choose("Add to Favorites", for: tab, in: browser)
        assertInEvery(tab, browser: browser, other: second)
    }

    func testAddToFavoritesMakesARowOfThisSpaceAFavourite() throws {
        guard #available(macOS 14.4, *) else { throw XCTSkip("NSHostingMenu needs macOS 14.4") }
        let (browser, second) = makeBrowser()
        let tab = page("rowFavourite", in: browser)
        browser.pin(tab)
        XCTAssertTrue(tab.listed)
        XCTAssertNil(try item("Show as Square", for: tab, in: browser), "Add to Favorites is the way to the squares")
        try choose("Add to Favorites", for: tab, in: browser)
        assertInEvery(tab, browser: browser, other: second)
    }

    func testADragIntoTheSquaresIsAFavourite() {
        let (browser, second) = makeBrowser()
        let tab = page("draggedSquare", in: browser)
        XCTAssertTrue(browser.pinDropped(tab, listed: false, at: 0))
        assertInEvery(tab, browser: browser, other: second)
        let row = page("rowDragged", in: browser)
        browser.pin(row)
        XCTAssertTrue(browser.pinDropped(row, listed: false, at: 1))
        assertInEvery(row, browser: browser, other: second)
        XCTAssertEqual(browser.squarePins.map(\.pinID), [tab.pinID, row.pinID], "where it was let go")
    }

    func testASquareOfThisSpaceMovedAmongTheSquaresStaysItsOwn() {
        let (browser, second) = makeBrowser(rows: false)
        let tab = page("ownSquare", in: browser)
        browser.pin(tab)
        XCTAssertTrue(browser.pinDropped(tab, listed: false, at: 0))
        assertOnlyIn(browser.spaceID, pins: [tab], browser: browser, other: second)
    }

    func testRemoveFromFavoritesKeepsItAsARowOfThisSpace() throws {
        guard #available(macOS 14.4, *) else { throw XCTSkip("NSHostingMenu needs macOS 14.4") }
        let (browser, second) = makeBrowser()
        let tab = page("removed", in: browser)
        browser.addToFavorites(tab)
        XCTAssertTrue(tab.everywhere)
        try choose("Remove from Favorites", for: tab, in: browser)
        XCTAssertTrue(tab.listed)
        assertOnlyIn(browser.spaceID, pins: [tab], browser: browser, other: second)
    }

    // MARK: - the menu, on and off

    func testTheMenuWithFavoritesOn() throws {
        guard #available(macOS 14.4, *) else { throw XCTSkip("NSHostingMenu needs macOS 14.4") }
        let (browser, _) = makeBrowser()
        let tab = page("menuOn", in: browser)
        let titles = try menu(for: tab, in: browser).items.map(\.title)
        XCTAssertTrue(titles.contains("Pin"))
        XCTAssertTrue(titles.contains("Add to Favorites"))
        XCTAssertFalse(titles.contains("Pin as Row"), "Pin makes a row already")
        browser.pin(tab)
        let pinned = try menu(for: tab, in: browser).items.map(\.title)
        XCTAssertTrue(pinned.contains("Add to Favorites"))
        XCTAssertFalse(pinned.contains("Keep in Every Space"))
    }

    func testTheMenuWithFavoritesOffIsAsItWas() throws {
        guard #available(macOS 14.4, *) else { throw XCTSkip("NSHostingMenu needs macOS 14.4") }
        let (browser, second) = makeBrowser(favorites: false)
        let tab = page("menuOff", in: browser)
        let titles = try menu(for: tab, in: browser).items.map(\.title)
        XCTAssertTrue(titles.contains("Pin"))
        XCTAssertFalse(titles.contains("Add to Favorites"))
        try choose("Pin", for: tab, in: browser)
        XCTAssertFalse(tab.listed, "a square, as before, in a space with no rows")
        let pinned = try menu(for: tab, in: browser).items.map(\.title)
        XCTAssertTrue(pinned.contains("Keep in Every Space"))
        XCTAssertFalse(pinned.contains("Add to Favorites"))
        assertOnlyIn(browser.spaceID, pins: [tab], browser: browser, other: second)
        try choose("Keep in Every Space", for: tab, in: browser)
        XCTAssertTrue(tab.everywhere)
        XCTAssertNotNil(try item("Only in This Space", for: tab, in: browser))
    }

    // MARK: - one Pin, the kind the space keeps (#714)

    func testTheMenuHasOnePinWithTheRowsShowing() throws {
        guard #available(macOS 14.4, *) else { throw XCTSkip("NSHostingMenu needs macOS 14.4") }
        for favorites in [true, false] {
            let (browser, _) = makeBrowser(favorites: favorites)
            let one = page("one", in: browser)
            let two = page("two", in: browser)
            XCTAssertEqual(try menu(for: one, in: browser).items.map(\.title).filter { $0.hasPrefix("Pin") }, ["Pin"])
            browser.select(two)
            browser.extendTabSelection(to: one, modifiers: .command)
            XCTAssertEqual(Set(browser.pickedTabs.map(\.id)), [one.id, two.id])
            XCTAssertEqual(try menu(for: one, in: browser).items.map(\.title).filter { $0.hasPrefix("Pin") },
                           ["Pin 2 Tabs"])
            browser.clearTabSelection()
            browser.closeAll()
        }
    }

    func testPinMakesASquareUntilTheSpaceKeepsARow() throws {
        guard #available(macOS 14.4, *) else { throw XCTSkip("NSHostingMenu needs macOS 14.4") }
        let (browser, _) = makeBrowser(favorites: false)
        let first = page("first", in: browser)
        try choose("Pin", for: first, in: browser)
        XCTAssertFalse(first.listed, "no rows yet: a square")
        let second = page("second", in: browser)
        try choose("Pin", for: second, in: browser)
        XCTAssertFalse(second.listed, "squares only: still a square")
        try choose("Show as Row", for: second, in: browser)
        let third = page("third", in: browser)
        try choose("Pin", for: third, in: browser)
        XCTAssertTrue(third.listed, "the space keeps a row now: a row")
        browser.setListed(second, false)
        let fourth = page("fourth", in: browser)
        browser.pin(fourth)
        XCTAssertTrue(fourth.listed, "a row is still kept")
        let square = page("square", in: browser)
        browser.pin(square, listed: false)
        XCTAssertFalse(square.listed, "asked for a square, a square")
    }

    func testAcrossTheTopPinIsASquare() {
        let (browser, _) = makeBrowser(favorites: false)
        let row = page("row", in: browser)
        browser.pin(row, listed: true)
        Shared.prefs.defaultSidebar = false
        let tab = page("top", in: browser)
        browser.pin(tab)
        XCTAssertFalse(tab.listed, "across the top every pin is a square")
    }

    /// The menu of an unpinned tab and of a pinned row, Favorites on and
    /// off, light and dark: drawn from the built menu's items, off screen.
    func testPictures() async throws {
        guard #available(macOS 14.4, *) else { throw XCTSkip("NSHostingMenu needs macOS 14.4") }
        guard let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"] else { return }
        for favorites in [true, false] {
            let (browser, _) = makeBrowser(favorites: favorites)
            let tab = page("https", in: browser)
            tab.restore(url: URL(string: "https://mail.example/")!, title: "Mail")
            let loose = try menu(for: tab, in: browser).items
            browser.pin(tab, listed: true)
            let row = try menu(for: tab, in: browser).items
            for dark in [false, true] {
                let view = HStack(alignment: .top, spacing: 24) {
                    MenuPicture(heading: "A tab", items: loose)
                    MenuPicture(heading: "A pinned row", items: row)
                }
                .padding(24)
                .background(Color(nsColor: .windowBackgroundColor))
                let name = "tab-menu-favorites-\(favorites ? "on" : "off")-\(dark ? "dark" : "light")"
                try await draw(view, dark: dark, to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
            }
            for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
        }
    }

    // MARK: -

    @available(macOS 14.4, *)
    private func menu(for tab: Search.Tab, in browser: Browser) throws -> NSMenu {
        let menu = NSHostingMenu(rootView: TabMenu(browser: browser, tab: tab, close: {}))
        menu.update()
        XCTAssertFalse(menu.items.isEmpty, "the menu was built")
        return menu
    }

    @available(macOS 14.4, *)
    private func item(_ title: String, for tab: Search.Tab, in browser: Browser) throws -> NSMenuItem? {
        try menu(for: tab, in: browser).items.first { $0.title == title }
    }

    /// The item chosen, as a click on it would.
    @available(macOS 14.4, *)
    private func choose(_ title: String, for tab: Search.Tab, in browser: Browser,
                        file: StaticString = #filePath, line: UInt = #line) throws {
        let menu = try menu(for: tab, in: browser)
        let index = try XCTUnwrap(menu.items.firstIndex { $0.title == title }, "\(menu.items.map(\.title))",
                                  file: file, line: line)
        XCTAssertTrue(menu.items[index].isEnabled, title, file: file, line: line)
        menu.performActionForItem(at: index)
    }

    private func draw<V: View>(_ view: V, dark: Bool, to url: URL) async throws {
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.orderFrontRegardless()
        XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "never on a screen")
        windows.append(window)
        try await Task.sleep(for: .milliseconds(300))
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: url)
    }

    private func assertInEvery(_ tab: Search.Tab, browser: Browser, other b: UUID,
                               file: StaticString = #filePath, line: UInt = #line) {
        let a = browser.spaceID
        XCTAssertTrue(tab.everywhere, "a favourite", file: file, line: line)
        XCTAssertFalse(tab.listed, "…a square", file: file, line: line)
        XCTAssertTrue(Pins.shared(browser.profileID).contains { $0.id == tab.pinID }, "in the shared list",
                      file: file, line: line)
        browser.switchSpace(to: b)
        XCTAssertTrue(browser.squarePins.contains { $0.pinID == tab.pinID }, "the second space has it",
                      file: file, line: line)
        browser.switchSpace(to: a)
    }

    private func assertOnlyIn(_ a: UUID, pins: [Search.Tab], browser: Browser, other b: UUID,
                              file: StaticString = #filePath, line: UInt = #line) {
        let ids = Set(pins.compactMap(\.pinID))
        XCTAssertEqual(ids.count, pins.count, "every one pinned", file: file, line: line)
        XCTAssertFalse(pins.contains(where: \.everywhere), "none of them a favourite", file: file, line: line)
        XCTAssertTrue(Pins.shared(browser.profileID).filter { ids.contains($0.id) }.isEmpty,
                      "none in the shared list", file: file, line: line)
        XCTAssertEqual(Set(Pins.defs(a).map(\.id)).intersection(ids), ids, "all in the first space's list",
                       file: file, line: line)
        browser.switchSpace(to: b)
        XCTAssertTrue(browser.tabs.filter { $0.pin != nil && ids.contains($0.pinID ?? UUID()) }.isEmpty,
                      "the second space shows none of them", file: file, line: line)
        browser.switchSpace(to: a)
        XCTAssertEqual(Set(browser.tabs.compactMap(\.pinID)).intersection(ids), ids,
                       "the first space keeps them all", file: file, line: line)
    }

    private func page(_ word: String, in browser: Browser) -> Search.Tab {
        browser.newTab()
        let tab = browser.tabs.last { $0.pin == nil }!
        tab.restore(url: URL(string: "https://\(word.lowercased().replacingOccurrences(of: ".", with: "-")).example/")!,
                    title: word)
        return tab
    }

    /// A window with two spaces, as Set Up Like Arc leaves it: Spaces,
    /// pinned rows in the column and Favorites on.
    private func makeBrowser(favorites: Bool = true, rows: Bool = true) -> (Browser, UUID) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        if restorePreferences == nil {
            let saved = (prefs.usesSpaces, prefs.listsPins, prefs.favorites, prefs.sharesPins,
                         prefs.defaultSidebar, prefs.usesTabGroups, prefs.splitView)
            restorePreferences = {
                (prefs.usesSpaces, prefs.listsPins, prefs.favorites, prefs.sharesPins,
                 prefs.defaultSidebar, prefs.usesTabGroups, prefs.splitView) = saved
            }
        }
        prefs.usesSpaces = true
        prefs.listsPins = rows
        prefs.favorites = favorites
        prefs.sharesPins = true
        prefs.defaultSidebar = true
        prefs.usesTabGroups = false
        prefs.splitView = false
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        let space = Space(id: UUID(), name: "Second", colour: 1, sharesSignIns: true)
        Spaces.known[space.id] = space
        browser.spaces.append(space)
        extraSpaces.append(space.id)
        XCTAssertEqual(prefs.sharesSquares, favorites)
        XCTAssertEqual(browser.pinsAsRows, favorites && rows)
        return (browser, space.id)
    }
}

/// A menu's items as macOS lays one out, for the pictures: separators as
/// lines, items it can't take dimmed.
private struct MenuPicture: View {
    let heading: String
    let items: [NSMenuItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(heading).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    if item.isSeparatorItem {
                        Divider().padding(.vertical, 5).padding(.horizontal, 10)
                    } else {
                        HStack {
                            Text(item.title)
                            Spacer(minLength: 24)
                            if item.hasSubmenu { Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)) }
                        }
                        .font(.system(size: 13))
                        .foregroundStyle(item.isEnabled ? Color.primary : Color.secondary.opacity(0.6))
                        .padding(.horizontal, 14)
                        .frame(height: 22)
                        .background(highlighted(item) ? Color.accentColor.opacity(0.22) : .clear,
                                    in: RoundedRectangle(cornerRadius: 4))
                        .padding(.horizontal, 5)
                    }
                }
            }
            .padding(.vertical, 5)
            .frame(width: 250, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.12)))
            .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
        }
    }

    /// The items this change is about, picked out.
    private func highlighted(_ item: NSMenuItem) -> Bool {
        ["Pin", "Pin as Row", "Add to Favorites", "Keep in Every Space", "Remove from Favorites"].contains(item.title)
    }
}
