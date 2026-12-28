import Combine
import Foundation
import XCTest
@testable import Search

/// Clear History by how far back, as Safari offers it (#351): where each
/// range starts, and that clearing one takes what was visited in it and
/// leaves what came before.
@MainActor
final class HistoryRangeTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private var files: [String] = []

    override func tearDown() {
        for name in files { try? FileManager.default.removeItem(at: Store.file(name)) }
        files = []
        super.tearDown()
    }

    /// Oslo's calendar, fixed, so the days and the clock change are the
    /// same wherever the test runs.
    private var oslo: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Oslo")!
        return calendar
    }

    private func date(_ text: String) -> Date {
        let format = ISO8601DateFormatter()
        return format.date(from: text)!
    }

    // MARK: - the range maths

    func testTheLastHourIsSixtyMinutesBack() {
        let now = date("2026-11-30T14:20:00+01:00")
        XCTAssertEqual(HistoryRange.lastHour.since(now: now, calendar: oslo), date("2026-11-30T13:20:00+01:00"))
    }

    func testTodayStartsAtMidnightOfTheCalendarsDay() {
        let now = date("2026-11-30T00:30:00+01:00")
        XCTAssertEqual(HistoryRange.today.since(now: now, calendar: oslo), date("2026-11-30T00:00:00+01:00"))
    }

    func testTodayAndYesterdayStartsAtYesterdaysMidnight() {
        let now = date("2026-11-30T23:59:00+01:00")
        XCTAssertEqual(HistoryRange.todayAndYesterday.since(now: now, calendar: oslo), date("2026-11-29T00:00:00+01:00"))
    }

    /// The day the clocks go forward is 23 hours: yesterday's midnight is
    /// by the calendar, not 24 hours before today's.
    func testTodayAndYesterdayAcrossTheClockChange() {
        // Clocks went forward in Oslo at 02:00 on 29 March 2026.
        let now = date("2026-03-30T10:00:00+02:00")
        XCTAssertEqual(HistoryRange.todayAndYesterday.since(now: now, calendar: oslo), date("2026-03-29T00:00:00+01:00"))
    }

    func testAllHistoryHasNoStart() {
        XCTAssertEqual(HistoryRange.all.since(now: Date(), calendar: oslo), .distantPast)
    }

    func testOffersSafarisFourInItsOrder() {
        XCTAssertEqual(HistoryRange.allCases.map(\.title), ["the last hour", "today", "today and yesterday", "all history"])
        XCTAssertEqual(HistoryRange.allCases.map(\.label), ["The last hour", "Today", "Today and yesterday", "All history"])
    }

    // MARK: - the stores

    private func site(_ i: Int) -> URL { URL(string: "https://site\(i).example/page")! }

    func testHistoryForgetsWhatWasVisitedSinceAndKeepsTheRest() {
        let history = History(file: "history-range-\(UUID().uuidString).json")
        defer { history.retire() }
        let now = Date()
        history.take(site(1), title: "Last week", count: 3, last: now.addingTimeInterval(-7 * 86_400))
        history.take(site(2), title: "Two hours ago", count: 1, last: now.addingTimeInterval(-7_200))
        history.take(site(3), title: "Ten minutes ago", count: 1, last: now.addingTimeInterval(-600))
        history.take(site(4), title: "Just now", count: 2, last: now)

        history.forget(since: HistoryRange.lastHour.since(now: now))

        XCTAssertEqual(Set(history.everything().map(\.title)), ["Last week", "Two hours ago"])
        XCTAssertTrue(history.everything(matching: "site3").isEmpty, "nothing found by its address either")
    }

    func testHistoryForgettingSinceTheStartOfTimeEmptiesIt() {
        let history = History(file: "history-range-\(UUID().uuidString).json")
        defer { history.retire() }
        history.take(site(1), title: "Old", count: 1, last: Date().addingTimeInterval(-300 * 86_400))
        history.take(site(2), title: "New", count: 1, last: Date())

        history.forget(since: HistoryRange.all.since())

        XCTAssertTrue(history.everything().isEmpty)
    }

    /// However many pages go, the windows are told once; and a site with
    /// older pages left is still one you have been to.
    func testClearingARangeIsToldOnceAndKeepsOlderPagesOnTheSameHost() throws {
        let history = History(file: "history-range-\(UUID().uuidString).json")
        defer { history.retire() }
        history.settleLoad()
        let cutoff = Date()
        let old = try XCTUnwrap(URL(string: "https://kept.example/old"))
        history.take(old, title: "Old", count: 1, last: cutoff.addingTimeInterval(-1))
        for host in ["kept", "other", "third"] {
            let url = try XCTUnwrap(URL(string: "https://\(host).example/new"))
            history.take(url, title: "New", count: 1, last: cutoff)
        }
        _ = history.recent()
        var updates = 0
        let subscription = history.objectWillChange.sink { updates += 1 }
        defer { subscription.cancel() }
        history.forget(since: cutoff)
        XCTAssertEqual(updates, 1)
        XCTAssertEqual(history.everything().map(\.url), [old])
        XCTAssertEqual(history.recent().map(\.url), [old])
        XCTAssertEqual(history.suggestions(for: "kept").first?.url, old, "its address is still offered")
        history.forget(since: cutoff)
        XCTAssertEqual(updates, 1, "nothing that new: nothing said")
    }

    func testArchiveClearsTheTabsPutAwaySince() {
        let name = "archive-range-\(UUID().uuidString).json"
        files.append(name)
        let archive = Archive(file: name)
        let now = Date()
        archive.add(site(1), title: "Yesterday", at: now.addingTimeInterval(-86_400 - 3_600))
        archive.add(site(2), title: "Half an hour ago", at: now.addingTimeInterval(-1_800))

        archive.clear(since: HistoryRange.lastHour.since(now: now))

        XCTAssertEqual(archive.tabs.map(\.title), ["Yesterday"])
        Disk.drain()
        let again = Archive(file: name)
        XCTAssertEqual(again.tabs.map(\.title), ["Yesterday"], "written, not only forgotten in memory")
    }
}
