import AppKit
import SwiftUI
import XCTest
@testable import Search

/// A bookmark's right-click menu is the bookmarks bar's wherever it shows:
/// the list under the bookmark button and the Bookmarks page hand their
/// rows the bar's BookmarkActions, and its Move to can take a bookmark out
/// of its folder, as those lists' own menus could (#1802).
@MainActor
final class BookmarkMenuEverywhereTests: XCTestCase {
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
}
