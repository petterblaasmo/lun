import AppKit
import SwiftUI
import XCTest
@testable import Search

/// A bookmark's right-click menu is the bookmarks bar's wherever it shows:
/// the list under the bookmark button and the Bookmarks page hand their
/// rows the bar's BookmarkActions, and its Move to can take a bookmark out
/// of its folder, as those lists' own menus could (#1802). A bookmark in a
/// folder's menu or the bar's », which AppKit draws, has the same menu on a
/// right-click, made from the same entries (#339). In the test world's own
/// files, never the bookmarks of whoever runs the tests.
@MainActor
final class BookmarkMenuEverywhereTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testMoveToOffersTheTopLevelOnlyInAFolder() {
        let inside = Bookmark(title: "Inside", url: "https://example.com/a", children: nil)
        let top = Bookmark(title: "Top", url: "https://example.com/b", children: nil)
        let folder = Bookmark.folder("Reading", [inside])
        let roots = [folder, top]
        XCTAssertTrue(BookmarkActions.inFolder(inside, roots))
        XCTAssertFalse(BookmarkActions.inFolder(top, roots))
        XCTAssertFalse(BookmarkActions.inFolder(folder, roots))
    }

    func testTheDropdownAndTheBookmarksPageUseTheBarsMenu() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Search")
        let list = try String(contentsOf: sources.appendingPathComponent("Bookmarks.swift"), encoding: .utf8)
        let page = try String(contentsOf: sources.appendingPathComponent("BookmarksPage.swift"), encoding: .utf8)
        // The dropdown's outline is given the window, which turns on
        // BookmarkActions; the page's rows, tiles and tree use it outright.
        XCTAssertTrue(list.contains("BookmarkOutline(bookmarks: bookmarks, expanded: $expanded, browser: browser)"), "the dropdown")
        XCTAssertTrue(list.contains("actions: browser.map { BookmarkActions(browser: $0, bookmarks: bookmarks, node: node)"))
        XCTAssertTrue(page.contains("BookmarkActions(browser: browser, bookmarks: bookmarks, node: node)"), "the Bookmarks page")
        XCTAssertFalse(page.contains("Button(\"Rename…\")"), "the Bookmarks page has no menu of its own")
    }

    /// The menu AppKit shows is the entries SwiftUI draws, line for line.
    func testTheAppKitMenuIsTheBarsMenu() {
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        let list = Bookmarks(file: "bookmark-menu-\(UUID().uuidString).json")
        defer { list.retire() }
        let site = list.insert(.site("Site", URL(string: "https://site.example/")!), into: nil)
        let folder = list.insert(.folder("Reading", []), into: nil)
        for node in [site, folder] {
            let actions = BookmarkActions(browser: browser, bookmarks: list, node: node)
            let menu = actions.menu
            XCTAssertEqual(lines(menu), lines(actions.entries), node.title)
            XCTAssertFalse(menu.autoenablesItems, "an entry says itself whether it can be picked")
        }
        let bookmark = lines(BookmarkActions(browser: browser, bookmarks: list, node: site).entries)
        for title in ["Open in New Tab", "Open in Private Window", "Rename…", "Edit Address…", "Copy Link", "Move to", "Remove"] {
            XCTAssertTrue(bookmark.contains(title), title)
        }
    }

    /// Its items run what they say: Move to › Top Level takes a bookmark
    /// out of its folder.
    func testAnAppKitItemRunsItsEntry() throws {
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        let list = Bookmarks(file: "bookmark-menu-\(UUID().uuidString).json")
        defer { list.retire() }
        let folder = list.insert(.folder("Reading", []), into: nil)
        let site = list.insert(.site("Site", URL(string: "https://site.example/")!), into: folder.id)
        let menu = BookmarkActions(browser: browser, bookmarks: list, node: site).menu
        let move = try XCTUnwrap(menu.items.first { $0.title == "Move to" }?.submenu)
        let top = try XCTUnwrap(move.items.firstIndex { $0.title == "Top Level" })
        move.performActionForItem(at: top)
        XCTAssertEqual(list.roots.map(\.title), ["Reading", "Site"])
    }

    /// A bookmark in a folder's menu or the » carries itself, so a
    /// right-click on it can ask for its own menu.
    func testABookmarkInAFolderMenuCarriesItself() {
        let site = Bookmark.site("Site", URL(string: "https://site.example/")!)
        let menu = BookmarkMenu.shared.overflow([site], title: "More Bookmarks")
        XCTAssertEqual((menu.items.first?.representedObject as? Bookmark)?.id, site.id)
    }

    /// Only a right-click or a Control-click picks an item for its menu; a
    /// click and the keyboard still open the bookmark.
    func testARightClickAsksForTheMenu() {
        func mouse(_ type: NSEvent.EventType, _ flags: NSEvent.ModifierFlags = []) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                               context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        }
        let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                   context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)
        XCTAssertTrue(BookmarkMenu.asksForMenu(mouse(.rightMouseDown)))
        XCTAssertTrue(BookmarkMenu.asksForMenu(mouse(.rightMouseUp)))
        XCTAssertTrue(BookmarkMenu.asksForMenu(mouse(.leftMouseDown, .control)))
        XCTAssertFalse(BookmarkMenu.asksForMenu(mouse(.leftMouseDown)))
        XCTAssertFalse(BookmarkMenu.asksForMenu(mouse(.leftMouseUp, .command)))
        XCTAssertFalse(BookmarkMenu.asksForMenu(key))
        XCTAssertFalse(BookmarkMenu.asksForMenu(nil))
    }

    private func lines(_ menu: NSMenu) -> [String] {
        menu.items.flatMap { item -> [String] in
            if item.isSeparatorItem { return ["—"] }
            return [item.title] + (item.submenu.map { lines($0).map { "  " + $0 } } ?? [])
        }
    }

    private func lines(_ entries: [BookmarkActions.Entry]) -> [String] {
        entries.flatMap { entry -> [String] in
            switch entry {
            case let .button(title, _, _, _): return [title]
            case .line: return ["—"]
            case let .menu(title, kids): return [title] + lines(kids).map { "  " + $0 }
            }
        }
    }
}
