import XCTest
@testable import Search

/// How long ago a download came, in the English of the page around it on a
/// Mac in any language, and never less than none: "-1 t" stood beside a
/// file on a Mac in Norwegian.
final class WhenTests: XCTestCase {
    private func calendar() throws -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Oslo"))
        calendar.locale = Locale(identifier: "nb_NO")
        return calendar
    }

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0, in calendar: Calendar) throws -> Date {
        try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute)))
    }

    func testSaysHowLongAgoInWords() throws {
        let calendar = try calendar()
        let now = try at(26, 18, in: calendar)
        func said(_ date: Date) -> String { When.said(date, now: now, calendar: calendar) }
        XCTAssertEqual(said(now), "Just now")
        XCTAssertEqual(said(now.addingTimeInterval(-59)), "Just now")
        XCTAssertEqual(said(now.addingTimeInterval(-5 * 60)), "5 min ago")
        XCTAssertEqual(said(now.addingTimeInterval(-3_600)), "1 hr ago")
        XCTAssertEqual(said(try at(26, 1, in: calendar)), "17 hr ago")
        XCTAssertEqual(said(try at(25, 9, in: calendar)), "Yesterday")
        XCTAssertEqual(said(try at(22, 9, in: calendar)), "4 days ago")
        XCTAssertEqual(said(try at(17, 9, in: calendar)), "17 November")
    }

    func testAMomentAheadIsNowNeverBelowNone() throws {
        let calendar = try calendar()
        let now = try at(26, 18, in: calendar)
        for ahead: TimeInterval in [1, 59, 3_600, 3 * 86_400] {
            let words = When.said(now.addingTimeInterval(ahead), now: now, calendar: calendar)
            XCTAssertEqual(words, "Just now", "\(ahead) s ahead")
            XCTAssertFalse(words.contains("-"))
        }
    }

    func testJustAfterMidnightYesterdayIsHoursAgo() throws {
        let calendar = try calendar()
        let now = try at(26, 0, 30, in: calendar)
        XCTAssertEqual(When.said(try at(25, 23, 0, in: calendar), now: now, calendar: calendar), "1 hr ago")
        XCTAssertEqual(When.said(try at(25, 12, 0, in: calendar), now: now, calendar: calendar), "Yesterday")
    }

    func testDaysAreNamedInEnglish() throws {
        let calendar = try calendar()
        let now = try at(26, 18, in: calendar)
        XCTAssertEqual(When.day(now, now: now, calendar: calendar), "Today")
        XCTAssertEqual(When.day(try at(25, 3, in: calendar), now: now, calendar: calendar), "Yesterday")
        XCTAssertEqual(When.day(try at(17, 12, in: calendar), now: now, calendar: calendar), "17 November")
        XCTAssertEqual(When.weekday(try at(17, 12, in: calendar), now: now, calendar: calendar), "Tuesday 17 November")
    }

    /// History goes back a year, so a date from another one says which.
    func testADateFromAnotherYearSaysItsYear() throws {
        let calendar = try calendar()
        func on(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) throws -> Date {
            try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)))
        }
        let now = try on(2027, 1, 9, 12)
        XCTAssertEqual(When.day(try on(2026, 12, 31, 23, 59), now: now, calendar: calendar), "31 December 2026")
        XCTAssertEqual(When.said(try on(2026, 12, 31, 23, 59), now: now, calendar: calendar), "31 December 2026")
        XCTAssertEqual(When.weekday(try on(2026, 12, 31, 23, 59), now: now, calendar: calendar), "Thursday 31 December 2026")
        XCTAssertEqual(When.day(try on(2027, 1, 1, 0, 0), now: now, calendar: calendar), "1 January")
        XCTAssertEqual(When.weekday(try on(2027, 1, 1, 0, 0), now: now, calendar: calendar), "Friday 1 January")
        // Less than a year ago, and still another year.
        XCTAssertEqual(When.weekday(try on(2026, 1, 10, 12), now: now, calendar: calendar), "Saturday 10 January 2026")
    }

    /// The night itself: yesterday is yesterday, and a few days are counted,
    /// whichever year they were in.
    func testTheNightTheYearTurns() throws {
        let calendar = try calendar()
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 0, minute: 30)))
        let before = now.addingTimeInterval(-3_600)
        XCTAssertEqual(When.day(before, now: now, calendar: calendar), "Yesterday")
        XCTAssertEqual(When.said(before, now: now, calendar: calendar), "1 hr ago")
        XCTAssertEqual(When.said(now.addingTimeInterval(-3 * 86_400), now: now, calendar: calendar), "3 days ago")
        XCTAssertEqual(When.weekday(before, now: now, calendar: calendar), "Thursday 31 December 2026")
    }
}
