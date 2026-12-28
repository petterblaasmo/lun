import AppKit
import SwiftUI
import XCTest
@testable import Search

/// A page listed in History opens as a link does: a click in this tab, ⌘ or
/// the middle button in a tab behind the list, ⇧⌘ in front. And what its
/// right-click menu says and does, for one page and for all that are chosen.
@MainActor
final class HistoryLinksTests: XCTestCase {
    private var stages: [HistoryStage] = []
    private var browsers: [Browser] = []
    private var board: NSPasteboard?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        Ask.testing = nil
        Ask.asked = []
        if let board {
            Browser.addressBoard = .general
            board.releaseGlobally()
        }
        board = nil
        stages.forEach { $0.close() }
        stages.removeAll()
        for browser in browsers {
            for node in browser.bookmarks.roots where node.url?.contains(".invalid") == true { browser.bookmarks.remove(node.id) }
            browser.closeAll()
        }
        browsers.removeAll()
        try await super.tearDown()
    }

    /// History open in a window of its own, four pages of it listed: 0, 1
    /// and 2 of one site, 3 of another.
    private func listed() async throws -> (Browser, HistoryStage, StandInHistory) {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.recalling = true
        browser.select(try XCTUnwrap(browser.pageTab(.history), "History, in a tab"))
        let noon = Calendar.current.startOfDay(for: Date()).addingTimeInterval(12 * 3_600)
        let pages = StandInHistory((0..<4).map { n in
            let address = (n == 3 ? "ord.invalid" : "www.kart.invalid") + "/\(n)"
            return History.Trace(key: "k\(n)", address: address, title: n == 2 ? "" : "Page \(n)",
                                 url: URL(string: "https://" + address)!, last: noon.addingTimeInterval(-Double(n)), count: 1)
        })
        let stage = HistoryStage(pages, browser: browser)
        stages.append(stage)
        try await stage.listed()
        return (browser, stage, pages)
    }

    private func trace(_ n: Int, _ stage: HistoryStage) throws -> History.Trace { try XCTUnwrap(stage.listing.traces["k\(n)"]) }

    /// The tabs after History's, by where they are going.
    private func beside(_ browser: Browser) -> [String] {
        guard let home = browser.tabs.firstIndex(where: { $0.page?.kind == .history }) else { return [] }
        return browser.tabs[(home + 1)...].compactMap { $0.address?.absoluteString }
    }

    private func titles(_ entries: [BookmarkActions.Entry]) -> [String] {
        entries.map { entry in
            switch entry {
            case .button(let title, destructive: _, enabled: let enabled, run: _): enabled ? title : title + " (off)"
            case .line: "-"
            default: "?"
            }
        }
    }

    private func choose(_ title: String, in entries: [BookmarkActions.Entry]) throws {
        for entry in entries {
            if case .button(let name, destructive: _, enabled: _, run: let act) = entry, name == title { return act() }
        }
        XCTFail("no \(title) in the menu")
    }

    // MARK: - clicks

    func testCommandClickOpensBehindTheListAndLeavesItThere() async throws {
        let (browser, stage, _) = try await listed()
        let before = browser.tabs.count
        try await stage.click(stage.row(0, 300), .command)
        try await stage.click(stage.row(1, 300), .command)
        XCTAssertEqual(browser.tabs.count, before + 2)
        XCTAssertEqual(beside(browser), ["https://www.kart.invalid/0", "https://www.kart.invalid/1"], "beside the list, in the order opened")
        XCTAssertEqual(browser.active?.page?.kind, .history, "History is still what is on screen")
        XCTAssertEqual(stage.chosen, [], "and nothing is chosen by it")
    }

    func testShiftCommandClickOpensInFront() async throws {
        let (browser, stage, _) = try await listed()
        let before = browser.tabs.count
        try await stage.click(stage.row(3, 300), [.command, .shift])
        XCTAssertEqual(browser.tabs.count, before + 1)
        XCTAssertEqual(browser.active?.address?.absoluteString, "https://ord.invalid/3")
        XCTAssertNotNil(browser.pageTab(.history), "the list has its own tab still")
        XCTAssertEqual(stage.chosen, [])
    }

    func testAPlainClickGoesThereInThisTab() async throws {
        let (browser, stage, _) = try await listed()
        let before = browser.tabs.count
        try await stage.click(stage.row(1, 300))
        XCTAssertEqual(browser.tabs.count, before, "no tab added")
        XCTAssertEqual(browser.active?.address?.absoluteString, "https://www.kart.invalid/1")
        XCTAssertNil(browser.pageTab(.history), "the list gave way to the page")
    }

    func testTheMiddleButtonOpensBehind() async throws {
        let (browser, stage, _) = try await listed()
        let before = browser.tabs.count
        try await stage.middle(stage.row(2, 300))
        XCTAssertEqual(browser.tabs.count, before + 1)
        XCTAssertEqual(beside(browser), ["https://www.kart.invalid/2"])
        XCTAssertEqual(browser.active?.page?.kind, .history)
    }

    func testReturnOpensWhatIsChosen() async throws {
        let (browser, stage, _) = try await listed()
        let before = browser.tabs.count
        try await stage.press(.down)
        try await stage.press(.enter, .command)
        XCTAssertEqual(beside(browser), ["https://www.kart.invalid/0"], "⌘Return, behind")
        try await stage.press(.down)
        try await stage.press(.down, .shift)
        XCTAssertEqual(stage.chosen, ["k1", "k2"])
        try await stage.press(.enter)
        XCTAssertEqual(browser.tabs.count, before + 3, "several: a tab each, behind the list")
        XCTAssertEqual(beside(browser).suffix(2), ["https://www.kart.invalid/1", "https://www.kart.invalid/2"])
        XCTAssertEqual(browser.active?.page?.kind, .history)
        try await stage.press(.escape)
        try await stage.press(.up)
        try await stage.press(.enter)
        XCTAssertEqual(browser.active?.address?.absoluteString, "https://www.kart.invalid/1", "one alone: here")
    }

    // MARK: - the menu

    func testTheMenuOfOnePage() async throws {
        let (browser, stage, pages) = try await listed()
        let first = try trace(0, stage)
        XCTAssertEqual(titles(stage.listing.entries(for: first)), [
            "Open in New Tab", "Copy Address", "Add to Bookmarks", "-", "Forget This Page", "Forget Everything from This Site…",
        ])
        let own = NSPasteboard.withUniqueName()
        board = own
        Browser.addressBoard = own
        try choose("Copy Address", in: stage.listing.entries(for: first))
        XCTAssertEqual(own.string(forType: .string), "https://www.kart.invalid/0")
        XCTAssertEqual(browser.announcement, "Address copied")

        try choose("Add to Bookmarks", in: stage.listing.entries(for: first))
        XCTAssertTrue(browser.bookmarks.contains(first.url))
        XCTAssertEqual(titles(stage.listing.entries(for: first))[2], "Already a Bookmark (off)")
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(try stage.menu(0)[2], "Already a Bookmark", "in the menu itself too")
        // One with no title is kept by its address.
        try choose("Add to Bookmarks", in: stage.listing.entries(for: try trace(2, stage)))
        XCTAssertEqual(browser.bookmarks.bookmark(for: try trace(2, stage).url)?.title, "kart.invalid/2")

        try choose("Open in New Tab", in: stage.listing.entries(for: first))
        XCTAssertEqual(beside(browser), ["https://www.kart.invalid/0"])
        try choose("Forget This Page", in: stage.listing.entries(for: first))
        XCTAssertEqual(pages.forgotten, [["k0"]])
        XCTAssertEqual(stage.listing.order, ["k1", "k2", "k3"])
    }

    func testTheMenuActsOnAllThatAreChosen() async throws {
        let (browser, stage, pages) = try await listed()
        for n in [0, 1, 3] { stage.listing.tick(try trace(n, stage), range: false) }
        // On one that isn't chosen, about that one.
        XCTAssertEqual(stage.listing.about(try trace(2, stage)).map(\.key), ["k2"])
        let entries = stage.listing.entries(for: try trace(1, stage))
        XCTAssertEqual(titles(entries), ["Open in New Tabs", "Copy Addresses", "Add to Bookmarks", "-", "Forget 3 Pages"],
                       "of two sites, so no site is offered")
        let own = NSPasteboard.withUniqueName()
        board = own
        Browser.addressBoard = own
        try choose("Copy Addresses", in: entries)
        XCTAssertEqual(own.string(forType: .string), "https://www.kart.invalid/0\nhttps://www.kart.invalid/1\nhttps://ord.invalid/3")
        try choose("Open in New Tabs", in: entries)
        XCTAssertEqual(beside(browser).count, 3)
        XCTAssertEqual(browser.active?.page?.kind, .history)
        try choose("Add to Bookmarks", in: entries)
        // After the line about the addresses has been read (SaidLines).
        try await stage.wait("the line about the bookmarks") { browser.announcement?.hasPrefix("3 pages bookmarked") == true }
        XCTAssertEqual(titles(stage.listing.entries(for: try trace(1, stage)))[2], "Already Bookmarks (off)")
        try choose("Forget 3 Pages", in: entries)
        XCTAssertEqual(pages.forgotten, [["k0", "k1", "k3"]], "in one go")
        XCTAssertEqual(stage.listing.order, ["k2"])
    }

    func testASitesPagesAreForgottenOnlyOnceAnswered() async throws {
        let (_, stage, pages) = try await listed()
        Ask.asked = []
        Ask.testing = false
        try choose("Forget Everything from This Site…", in: stage.listing.entries(for: try trace(1, stage)))
        XCTAssertEqual(Ask.asked, ["Forget everything from kart.invalid?"], "the site by its name, without www")
        XCTAssertEqual(stage.listing.order.count, 4)
        Ask.testing = true
        try choose("Forget Everything from This Site…", in: stage.listing.entries(for: try trace(1, stage)))
        XCTAssertEqual(stage.listing.order, ["k3"])
        XCTAssertEqual(pages.traces.map(\.key), ["k3"])
    }

    /// The page itself, over the browser's own history.
    func testTheHistoryPageListsWhatTheHistoryHas() async throws {
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        let first = URL(string: "https://kart.invalid/first")!
        browser.history.take(first, title: "First", count: 1, last: Date())
        browser.history.take(URL(string: "https://kart.invalid/second")!, title: "Second", count: 1, last: Date().addingTimeInterval(-60))
        // The file is read off the main thread, and what is taken while it
        // loads is kept until it has been.
        for _ in 0..<100 {
            if await browser.history.page(HistoryQuery("kart.invalid")).traces.count == 2 { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        browser.recalling = true
        browser.recallHunt = "kart.invalid"
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 900, height: 600),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: HistoryPanel(browser: browser).environment(\.asTab, true)
            .environment(\.siteIconAsking, nil).frame(width: 900, height: 600))
        window.orderFrontRegardless()
        defer {
            window.contentView = nil
            window.close()
            browser.history.forget(site: "kart.invalid")
        }
        for _ in 0..<100 where HistoryListing.bench?.order.count != 2 { try await Task.sleep(for: .milliseconds(20)) }
        let listing = try XCTUnwrap(HistoryListing.bench)
        XCTAssertEqual(listing.order.compactMap { listing.traces[$0]?.title }, ["First", "Second"])
        listing.forget([try XCTUnwrap(listing.order.first)])
        let left = await browser.history.page(HistoryQuery("kart.invalid"))
        XCTAssertEqual(left.traces.map(\.title), ["Second"])
    }
}
