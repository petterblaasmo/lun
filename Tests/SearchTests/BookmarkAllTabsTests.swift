import AppKit
import XCTest
@testable import Search

/// Bookmarks › Bookmark All Tabs… saves the window's pages, in the column's
/// order, as a new folder where you say (#1260, upstream Search #2226).
@MainActor
final class BookmarkAllTabsTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testSavesTheWindowsPagesInOrderInTheChosenFolder() throws {
        try withBrowser { browser in
            let one = try XCTUnwrap(URL(string: "https://all-tabs.example/one"))
            let two = try XCTUnwrap(URL(string: "https://all-tabs.example/two"))
            browser.tabs.last?.restore(url: one, title: "First")
            browser.newTab(); browser.tabs.last?.restore(url: two, title: "Second")
            browser.newTab(); browser.tabs.last?.restore(url: one, title: "First again")
            // An empty tab has no page to keep.
            browser.newTab()

            let books = browser.bookmarks
            let before = books.roots
            let reading = books.insert(.folder("Reading", []), into: nil)
            books.lastFolder = reading.id
            defer {
                books.remove(reading.id)
                books.lastFolder = nil
                XCTAssertEqual(books.roots, before)
            }
            var save: ((String, Bookmark.ID?) -> Void)?

            XCTAssertTrue(browser.canBookmarkAllTabs)
            browser.bookmarkAllTabs { count, roots, start, confirmed in
                XCTAssertEqual(count, 3)
                XCTAssertEqual(roots, books.roots)
                XCTAssertEqual(start, reading.id, "Starts at the folder picked last")
                save = confirmed
            }
            XCTAssertNil(books.bookmark(reading.id)?.children?.first, "Nothing saved before the answer")

            // The pages saved are those there when it was asked for.
            browser.tabs.first?.restore(url: two, title: "Changed")
            try XCTUnwrap(save)("Window Tabs", reading.id)

            let folder = try XCTUnwrap(books.bookmark(reading.id)?.children?.first)
            XCTAssertEqual(folder.title, "Window Tabs")
            XCTAssertEqual(folder.children?.map(\.title), ["First", "Second", "First again"])
            XCTAssertEqual(folder.children?.compactMap(\.address), [one, two, one])
        }
    }

    func testAsksNothingWithoutPagesAndWritesNothingWhenCancelled() throws {
        try withBrowser { browser in
            let before = browser.bookmarks.roots
            XCTAssertFalse(browser.canBookmarkAllTabs)
            browser.bookmarkAllTabs { _, _, _, _ in XCTFail("An empty window has no tabs to bookmark") }

            browser.tabs.last?.restore(url: try XCTUnwrap(URL(string: "https://all-tabs.example/")), title: "Home")
            var asked = false
            browser.bookmarkAllTabs { count, _, _, _ in
                asked = true
                XCTAssertEqual(count, 1)
            }
            XCTAssertTrue(asked)
            XCTAssertEqual(browser.bookmarks.roots, before)
        }
    }

    private func withBrowser(_ body: (Browser) throws -> Void) rethrows {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        let prefs = browser.prefs
        let saved = (prefs.usesTabGroups, prefs.splitView, prefs.newTabEveryTime)
        defer {
            browser.closeAll()
            prefs.usesTabGroups = saved.0
            prefs.splitView = saved.1
            prefs.newTabEveryTime = saved.2
        }
        prefs.usesTabGroups = false
        prefs.splitView = false
        prefs.newTabEveryTime = true
        try body(browser)
    }
}
