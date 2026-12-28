import AppKit
import SwiftUI
import XCTest
@testable import Search

/// History's list under the hand and the keys: a click on a row's tick, on
/// the row with ⇧ held, the arrows, ⌘A, Delete and Escape, each as an event
/// given to a window far off every screen, over a stand-in for the history.
/// What a click opens is HistoryLinksTests'. LUN_PICTURES keeps the pictures.
@MainActor
final class HistoryRowsTests: XCTestCase {
    private var stages: [HistoryStage] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        Ask.testing = nil
        Ask.asked = []
        stages.forEach { $0.close() }
        stages.removeAll()
        try await super.tearDown()
    }

    /// Noon today, whatever the time is: the rows are all under one day.
    private var noon: Date { Calendar.current.startOfDay(for: Date()).addingTimeInterval(12 * 3_600) }

    private func show(_ pages: StandInHistory, dark: Bool = false) async throws -> HistoryStage {
        let stage = HistoryStage(pages, dark: dark)
        stages.append(stage)
        try await stage.listed()
        return stage
    }

    // MARK: - the pointer

    func testTheTickChoosesAndShiftTakesTheRowsBetween() async throws {
        let shown = try await show(.made(30, apart: 1, newest: noon))
        // Where the site's icon is, though no tick is seen without a pointer.
        try await shown.click(shown.row(1, 22))
        XCTAssertEqual(shown.chosen, ["k1"])
        XCTAssertTrue(shown.hasKeys, "and the keys are the list's")
        try await shown.click(shown.row(3, 22))
        XCTAssertEqual(shown.chosen, ["k1", "k3"], "each on its own")
        // ⇧ on the row itself, from the last one chosen.
        try await shown.click(shown.row(6, 300), .shift)
        XCTAssertEqual(shown.chosen, ["k1", "k3", "k4", "k5", "k6"])
        try await shown.click(shown.row(4, 22), .shift)
        XCTAssertEqual(shown.chosen, ["k1", "k3", "k4"], "drawn back in; what was chosen before it stays")
        try await shown.click(shown.row(1, 22))
        XCTAssertEqual(shown.chosen, ["k3", "k4"])
    }

    func testTheLineUnderTheListActsOnAllOfThem() async throws {
        let pages = StandInHistory.made(30, apart: 1, newest: noon)
        let shown = try await show(pages)
        try await shown.click(shown.row(0, 22))
        try await shown.click(shown.row(2, 22), .shift)
        XCTAssertEqual(shown.chosen.count, 3)
        // Remove, the last of the three, at the line's end.
        try await shown.click(NSPoint(x: HistoryStage.size.width - 36, y: 14))
        XCTAssertEqual(pages.forgotten, [["k0", "k1", "k2"]])
        XCTAssertEqual(shown.listing.order.first, "k3")
        XCTAssertEqual(shown.chosen, [])
        XCTAssertEqual(HistoryRows.said(1), "1 page selected")
        XCTAssertEqual(HistoryRows.said(2), "2 pages selected")
    }

    /// SwiftUI keeps a row's menu between one right-click and the next.
    func testTheMenuFollowsWhatIsChosen() async throws {
        let shown = try await show(.made(30, apart: 1, newest: noon))
        let one = ["Open in New Tab", "Copy Address", "Add to Bookmarks", "Forget This Page", "Forget Everything from This Site…"]
        XCTAssertEqual(try shown.menu(1), one)
        for key in ["k1", "k3"] { shown.listing.tick(try XCTUnwrap(shown.listing.traces[key]), range: false) }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(try shown.menu(1), ["Open in New Tabs", "Copy Addresses", "Add to Bookmarks", "Forget 2 Pages"])
        XCTAssertEqual(try shown.menu(2), one, "one that isn't chosen, about itself")
        shown.listing.tick(try XCTUnwrap(shown.listing.traces["k5"]), range: false)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(try shown.menu(3).last, "Forget 3 Pages")
    }

    // MARK: - the keys

    func testTheArrowsChooseAndDeleteRemoves() async throws {
        let pages = StandInHistory.made(30, apart: 1, newest: noon)
        let shown = try await show(pages)
        try await shown.press(.down)
        XCTAssertTrue(shown.hasKeys, "↓ comes down from the search field")
        XCTAssertEqual(shown.pick.cursor, "k0")
        XCTAssertEqual(shown.chosen, [], "and chooses nothing by it")
        try await shown.press(.down)
        try await shown.press(.down, .shift)
        try await shown.press(.down, .shift)
        XCTAssertEqual(shown.chosen, ["k1", "k2", "k3"])
        try await shown.press(.up, .shift)
        XCTAssertEqual(shown.chosen, ["k1", "k2"])
        try await shown.press(.delete)
        XCTAssertEqual(pages.forgotten, [["k1", "k2"]])
        XCTAssertEqual(shown.pick.cursor, "k3")
        XCTAssertTrue(shown.hasKeys)
        try await shown.press(.space)
        XCTAssertEqual(shown.chosen, ["k3"])
        try await shown.press(.escape)
        XCTAssertEqual(shown.chosen, [], "Escape lets go of them")
        XCTAssertTrue(shown.hasKeys)
        try await shown.press(.escape)
        XCTAssertFalse(shown.hasKeys, "and then goes back to the search")
        XCTAssertTrue(shown.window.firstResponder is NSTextView)
    }

    /// Delete and ⌘A in the search field are the field's own.
    func testWhileTheSearchHasTheKeysNoPageIsRemoved() async throws {
        let pages = StandInHistory.made(30, apart: 1, newest: noon)
        let shown = try await show(pages)
        XCTAssertTrue(shown.window.firstResponder is NSTextView, "the search has them from the start")
        shown.typed.words = "ferry"
        try await shown.wait("the search") { shown.listing.searched }
        try await shown.press(.delete)
        XCTAssertEqual(pages.forgotten, [])
        try await shown.wait("a letter less") { shown.typed.words != "ferry" }
        // Pages chosen by hand, then back to the field: still its own.
        try await shown.wait("the list") { shown.listing.order.count > 0 }
        shown.listing.tick(try XCTUnwrap(shown.listing.traces["k0"]), range: false)
        XCTAssertTrue(shown.hasKeys)
        try await shown.press(.up)
        XCTAssertFalse(shown.hasKeys, "↑ from the first page")
        XCTAssertEqual(shown.chosen, ["k0"])
        try await shown.press(.delete)
        XCTAssertEqual(pages.forgotten, [])
    }

    func testEditMenusSelectAllAndDeleteAreTheLists() async throws {
        let pages = StandInHistory.made(30, apart: 1, newest: noon)
        let shown = try await show(pages)
        try await shown.press(.down)
        let keys = try XCTUnwrap(shown.window.firstResponder as? HistoryKeys.Catch)
        let all = NSMenuItem(title: "Select All", action: #selector(NSResponder.selectAll(_:)), keyEquivalent: "a")
        let gone = NSMenuItem(title: "Delete", action: #selector(HistoryKeys.Catch.delete(_:)), keyEquivalent: "")
        XCTAssertTrue(keys.validateUserInterfaceItem(all))
        XCTAssertTrue(keys.validateUserInterfaceItem(gone))
        keys.selectAll(nil)
        XCTAssertEqual(shown.chosen.count, 30)
        XCTAssertTrue(keys.letGo(), "Escape, given to it by the window")
        XCTAssertFalse(keys.letGo(), "and with none chosen left to it")
        keys.selectAll(nil)
        // More than twenty are asked about first. Answered here: the question
        // itself waits for a hand.
        Ask.asked = []
        Ask.testing = true
        keys.delete(nil)
        XCTAssertEqual(Ask.asked, ["Forget 30 pages?"])
        XCTAssertEqual(pages.forgotten.map(\.count), [30])
        try await shown.wait("the search to have the keys") { !shown.hasKeys }
        XCTAssertFalse(keys.validateUserInterfaceItem(all), "nothing left to select")
    }

    // MARK: - scrolling

    /// The list scrolled to its end by the End key asks for more, and stays
    /// where it is as they come.
    func testMoreComesUnderTheEndWithoutAJump() async throws {
        let pages = StandInHistory.made(1_000, apart: 1, newest: noon)
        let shown = try await show(pages)
        let scroll = try XCTUnwrap(shown.scroll)
        try await shown.press(.down)
        pages.held = true
        try await shown.press(.end)
        try await shown.wait("the next stretch asked for") { pages.asked.count == 2 }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(shown.pick.cursor, "k399")
        let before = scroll.contentView.bounds.origin.y
        XCTAssertGreaterThan(before, 300 * Metrics.pageRow, "the end is in sight")
        pages.held = false
        pages.answer()
        try await shown.wait("more") { shown.listing.order.count == 800 }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(scroll.contentView.bounds.origin.y, before, accuracy: 1)
        // Another search starts from its top.
        shown.typed.words = "ferry"
        try await shown.wait("the search") { shown.listing.searched }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(scroll.contentView.bounds.origin.y, 0, accuracy: 1)
    }

    // MARK: - drawn

    func testDrawn() async throws {
        for dark in [false, true] {
            let shown = try await show(Self.days(), dark: dark)
            try shown.keep("history-rows")
            let plain = try shown.pixels()
            for key in ["d1", "d2", "d4"] { shown.listing.tick(try XCTUnwrap(shown.listing.traces[key]), range: false) }
            try await Task.sleep(for: .milliseconds(400))
            try shown.keep("history-rows-chosen")
            XCTAssertNotEqual(try shown.pixels(), plain)
        }
    }

    /// Pages as people have them, over three days and one of another year.
    private static func days() -> StandInHistory {
        let calendar = Calendar.current
        let noon = calendar.startOfDay(for: Date()).addingTimeInterval(12 * 3_600)
        let pages: [(String, String, Double, Int)] = [
            ("Ferry timetable, winter", "https://www.kystruta.example/timetable", 0.02, 6),
            ("Cabin by the fjord, two nights", "https://hytta.example/fjord/book", 0.05, 1),
            ("How to wax a pair of skis", "https://fjell.example/guides/waxing", 0.1, 3),
            ("Weather for Saturday", "https://vaer.example/saturday", 1.1, 12),
            ("Sourdough, step by step", "https://brod.example/sourdough", 1.2, 1),
            ("Trail map", "https://fjell.example/maps/north", 2.05, 2),
            ("Opening hours", "https://bibliotek.example/hours", 2.3, 1),
            ("Photographs from the lighthouse", "https://fyret.example/photos", 400, 1),
        ]
        return StandInHistory(pages.enumerated().map { n, page in
            History.Trace(key: "d\(n)", address: String(page.1.dropFirst(8)), title: page.0, url: URL(string: page.1)!,
                          last: noon.addingTimeInterval(-page.2 * 86_400), count: page.3)
        })
    }
}
