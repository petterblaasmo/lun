import SwiftUI
import XCTest
@testable import Search

/// The next meeting on a pinned calendar (NextMeeting.swift), read from the
/// names a calendar's page gives its events (CalendarPage.swift).
@MainActor
final class NextMeetingTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private typealias Said = CalendarPage.Said

    private static let oslo: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Oslo")!
        return calendar
    }()

    /// Oslo's time, on Monday 28 December 2026 unless it says another.
    private func at(_ time: String, _ day: String = "2026-12-28") -> Date {
        CalendarPage.moment("\(day)T\(time)", calendar: Self.oslo)!
    }

    private func read(_ said: Said, lang: String = "en", now: Date? = nil) -> Meeting? {
        CalendarPage.event(said, words: .of(lang), now: now ?? at("08:00"), calendar: Self.oslo)
    }

    private func said(_ label: String, lang: String = "en") -> String? {
        read(Said(label: label), lang: lang).map { "\($0.title) \(span($0))" }
    }

    private func span(_ meeting: Meeting) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = Self.oslo.timeZone
        format.dateFormat = "d/M HH:mm"
        return "\(format.string(from: meeting.start)) \(format.string(from: meeting.end))"
    }

    private func meeting(_ title: String, _ from: String, _ to: String, link: String? = nil) -> Meeting {
        Meeting(title: title, start: at(from), end: at(to), link: link.flatMap(URL.init))
    }

    // MARK: - which pages

    func testOnlyTheCalendarsThemselves() {
        for address in ["https://calendar.google.com/", "https://calendar.google.com/calendar/u/1/r/week", "https://outlook.office.com/calendar/view/week",
                        "https://outlook.live.com/calendar/0/", "https://outlook.office365.com/calendar", "https://calendar.notion.so/",
                        "https://calendar.proton.me/u/0/", "https://www.icloud.com/calendar/", "https://app.fastmail.com/calendar/week"] {
            XCTAssertTrue(CalendarPage.matches(URL(string: address)), address)
        }
        for address in ["https://outlook.office.com/mail/", "https://outlook.office.com/calendars", "https://mail.google.com/", "https://calendar.google.com.example.com/",
                        "https://notcalendar.google.com/", "https://www.icloud.com/mail", "http://calendar.google.com/", "https://app.fastmail.com/mail/"] {
            XCTAssertFalse(CalendarPage.matches(URL(string: address)), address)
        }
        XCTAssertFalse(CalendarPage.matches(nil))
    }

    // MARK: - reading a name

    func testAsGoogleSaysIt() {
        let sync = "Team sync 28/12 10:00 28/12 10:30"
        XCTAssertEqual(said("10am to 10:30am, Team sync, Ada Lovelace, Accepted, No location, December 28, 2026"), sync)
        XCTAssertEqual(said("10:00 to 10:30, Team sync, Ada Lovelace, Needs RSVP, December 28, 2026"), sync)
        XCTAssertEqual(said("10:00 til 10:30, Team sync, Ada Lovelace, Godtatt, Ingen plassering, 28. desember 2026", lang: "nb"), sync)
        XCTAssertEqual(said("10:00 bis 10:30 Uhr, Team sync, Ada Lovelace, 28. Dezember 2026", lang: "de"), sync)
        XCTAssertEqual(said("10:00 à 10:30, Team sync, Ada Lovelace, 28 décembre 2026", lang: "fr"), sync)
        XCTAssertEqual(said("10h à 10h30, Team sync, Ada Lovelace, 28 décembre 2026", lang: "fr"), sync)
        XCTAssertEqual(said("de 10:00 a 10:30, Team sync, Ada Lovelace, 28 de diciembre de 2026", lang: "es"), sync)
        XCTAssertEqual(said("Dalle 10:00 alle 10:30, Team sync, Ada Lovelace, 28 dicembre 2026", lang: "it"), sync)
        XCTAssertEqual(said("Das 10:00 às 10:30, Team sync, Ada Lovelace, 28 de dezembro de 2026", lang: "pt-BR"), sync)
        XCTAssertEqual(said("10:00 tot 10:30, Team sync, Ada Lovelace, 28 december 2026", lang: "nl"), sync)
        XCTAssertEqual(said("10:00 till 10:30, Team sync, Ada Lovelace, 28 december 2026", lang: "sv"), sync)
        XCTAssertEqual(said("kl. 10.00 til 10.30, Team sync, Ada Lovelace, 28. december 2026", lang: "da"), sync)
    }

    func testAsOutlookSaysIt() {
        let sync = "Team sync 28/12 10:00 28/12 10:30"
        XCTAssertEqual(said("Team sync, 10:00 AM to 10:30 AM, Monday, December 28, 2026, Microsoft Teams Meeting, By Ada Lovelace, Busy"), sync)
        XCTAssertEqual(said("Team sync, 10:00 til 10:30, mandag 28. desember 2026, Microsoft Teams-møte, Opptatt", lang: "nb-NO"), sync)
        XCTAssertEqual(said("Team sync, 10:00 bis 10:30, Montag, 28. Dezember 2026, Gebucht", lang: "de"), sync)
        XCTAssertEqual(said("Team sync, Monday, December 28, 2026, 10:00 – 10:30"), sync, "with the day before the times")
        XCTAssertEqual(said("Plan, budget and names, 10:00 AM to 10:30 AM, Monday, December 28, 2026"), "Plan, budget and names 28/12 10:00 28/12 10:30")
    }

    func testTheHalfOfTheDay() {
        func times(_ text: String) -> String? { said("\(text), x, December 28, 2026").map { String($0.dropFirst(2)) } }
        XCTAssertEqual(times("9 – 10am"), "28/12 09:00 28/12 10:00")
        XCTAssertEqual(times("11 – 1pm"), "28/12 11:00 28/12 13:00")
        XCTAssertEqual(times("11:30 – 12pm"), "28/12 11:30 28/12 12:00")
        XCTAssertEqual(times("12:30 – 1:30pm"), "28/12 12:30 28/12 13:30")
        XCTAssertEqual(times("9:00\u{202F}p.\u{00A0}m. to 10:00\u{202F}p.\u{00A0}m."), "28/12 21:00 28/12 22:00", "with the narrow spaces macOS and the sites write")
        XCTAssertEqual(times("12am to 1am"), "28/12 00:00 28/12 01:00")
        XCTAssertEqual(times("22:00 to 24:00"), "28/12 22:00 29/12 00:00")
        XCTAssertNil(times("9am – 10"), "says it for one and not the other")
        XCTAssertNil(times("9 – 10"), "as likely a score")
        XCTAssertNil(times("13:00pm to 14:00pm"))
        XCTAssertNil(times("10:00 to 10:75"))
    }

    func testUnsureIsNothing() {
        XCTAssertNil(said("10:00 to 10:30, Team sync"), "no day at all")
        XCTAssertNil(said("Team sync"))
        XCTAssertNil(said("10:00, Team sync, December 28, 2026"), "no end")
        XCTAssertNil(said("午後3:00 - 4:00, 会議, December 28, 2026"), "a half of the day it can't read")
        XCTAssertNil(said("3:00 PTG to 4:00 PTG, Mesyuarat, December 28, 2026"))
        XCTAssertNil(said("Release 10:00 – 12:00 today, Ada, December 28, 2026"), "a time inside a title")
        XCTAssertNil(said("9:00-10:00, 10:00 AM to 10:30 AM, Monday, December 28, 2026"), "two times, and no telling which")
        XCTAssertNil(said("Team sync, 10:00 to 10:30, December 28, 2026, December 29, 2026"), "two days")
        XCTAssertNil(said("10:00 to 10:30, Team sync, 28/12/2026"), "a day and a month in either order")
        XCTAssertNil(said("10:00 to 10:00, Reminder, December 28, 2026"), "no length")
        XCTAssertNil(said("10:00 to 11:00, , February 30, 2026"))
    }

    func testWhatIsLeftOut() {
        XCTAssertNil(said("All day, Conference, Ada Lovelace, December 28, 2026"))
        XCTAssertNil(said("All day, 9:00 – 17:00, Conference, December 28, 2026"))
        XCTAssertNil(said("10am to 11am, Team sync, Ada Lovelace, Declined, December 28, 2026"))
        XCTAssertNil(said("10:00 til 11:00, Team sync, Ada Lovelace, Avslått, 28. desember 2026", lang: "nb"))
        XCTAssertNil(said("Canceled: Team sync, 10:00 AM to 10:30 AM, Monday, December 28, 2026"))
        XCTAssertNil(said("Avlyst: Team sync, 10:00 til 10:30, mandag 28. desember 2026", lang: "nb"))
        XCTAssertNil(read(Said(label: "10am to 11am, Team sync, December 28, 2026", struck: true)), "drawn struck through")
        XCTAssertNotNil(said("10am to 11am, Declined budgets, Ada Lovelace, December 28, 2026"), "a title is not an answer")
    }

    func testATitleWithCommasIsAsThePageDrawsIt() {
        let one = Said(id: "a", label: "10am to 11am, Plan, budget and names, Ada Lovelace, December 28, 2026", pieces: ["Plan, budget and names", "10 – 11am"])
        XCTAssertEqual(read(one)?.title, "Plan, budget and names")
        XCTAssertEqual(read(Said(id: "a", label: "10am to 11am, Notes for March 3, 2027, Ada, December 28, 2026", pieces: [], day: "29084"))?.title, "Notes for March 3, 2027")
    }

    func testTheColumnsDay() {
        XCTAssertEqual(CalendarPage.day("29084", calendar: Self.oslo), at("00:00"), "Google's number for a day")
        XCTAssertEqual(CalendarPage.day("20261228", calendar: Self.oslo), at("00:00"))
        XCTAssertEqual(CalendarPage.day("2026-12-28", calendar: Self.oslo), at("00:00"))
        for odd in ["", "x", "7", "1798412400000", "2026-13-01"] { XCTAssertNil(CalendarPage.day(odd, calendar: Self.oslo), odd) }

        XCTAssertEqual(read(Said(label: "10am to 11am, Team sync", day: "29084")).map(span), "28/12 10:00 28/12 11:00")
        XCTAssertNil(read(Said(label: "10am to 11am, Team sync, December 30, 2026", day: "29084")), "the column and the name don't agree")
        XCTAssertNil(read(Said(label: "11pm to 1am, Deploy", day: "29084")), "either night's column")
    }

    func testMachineTimesFirst() {
        let one = Said(label: "10am to 10:30am, Team sync", from: "2026-12-28T10:00:00+01:00", to: "2026-12-28T10:30:00+01:00")
        XCTAssertEqual(read(one).map(span), "28/12 10:00 28/12 10:30")
        let other = Said(label: "10am to 10:30am, Team sync", from: "2026-12-28T14:00:00Z", to: "2026-12-28T14:30:00Z")
        XCTAssertNil(read(other), "the page draws it in another time zone than this Mac's")
    }

    func testAcrossMidnight() {
        XCTAssertEqual(said("December 28, 2026 at 11pm to December 29, 2026 at 1am, Deploy, Ada Lovelace"), "Deploy 28/12 23:00 29/12 01:00")
        XCTAssertEqual(said("28. desember 2026 kl. 23:00 til 29. desember 2026 kl. 01:00, Deploy, Ada", lang: "nb"), "Deploy 28/12 23:00 29/12 01:00")
        XCTAssertEqual(said("Deploy, 11:00 PM to 1:00 AM, Monday, December 28, 2026"), "Deploy 28/12 23:00 29/12 01:00")
        XCTAssertEqual(said("December 31, 2026 at 11pm to January 1, 2027 at 1am, New Year"), "New Year 31/12 23:00 1/1 01:00")
        XCTAssertNil(said("December 28, 2026 at 9am to December 30, 2026 at 5pm, Conference"), "days long: nothing starts")
        XCTAssertEqual(read(Said(label: "11pm to 1am, Deploy, December 28, 2026", day: "29085")).map(span), "28/12 23:00 29/12 01:00", "its second half, in the next column")
    }

    func testWithoutAYearTheNearest() {
        XCTAssertEqual(read(Said(label: "Team sync, 10:00 to 10:30, January 2"), now: at("08:00", "2026-12-31")).map(span), "2/1 10:00 2/1 10:30")
        XCTAssertEqual(read(Said(label: "Team sync, 10:00 to 10:30, January 2"), now: at("08:00", "2026-12-31"))?.start, at("10:00", "2027-01-02"))
    }

    /// Nine is nine on the day the clocks change, and a night across it is
    /// an hour shorter or longer than it reads.
    func testDaylightSaving() throws {
        let spring = try XCTUnwrap(read(Said(label: "9am to 10am, Team sync, March 29, 2026")))
        XCTAssertEqual(spring.start, ISO8601DateFormatter().date(from: "2026-03-29T07:00:00Z"))
        let night = try XCTUnwrap(read(Said(label: "March 28, 2026 at 11pm to March 29, 2026 at 5am, Deploy")))
        XCTAssertEqual(night.end.timeIntervalSince(night.start), 5 * 3600)
        let autumn = try XCTUnwrap(read(Said(label: "October 24, 2026 at 11pm to October 25, 2026 at 5am, Deploy")))
        XCTAssertEqual(autumn.end.timeIntervalSince(autumn.start), 7 * 3600)
        // A quarter to nine that morning, eight and a quarter hours after midnight's.
        XCTAssertEqual(NextMeeting.sign(of: [spring], at: at("08:48", "2026-03-29"))?.word, "12m")
    }

    // MARK: - the call

    func testOnlyLinksToCalls() {
        for link in ["https://meet.google.com/abc-defg-hij", "https://us02web.zoom.us/j/123456789?pwd=x", "https://zoom.us/my/ada",
                     "https://teams.microsoft.com/l/meetup-join/19%3ameeting", "https://teams.live.com/meet/9312", "https://acme.webex.com/meet/ada"] {
            XCTAssertEqual(CalendarPage.call(link)?.absoluteString, link)
        }
        XCTAssertEqual(CalendarPage.call("https://www.google.com/url?q=https://meet.google.com/abc-defg-hij&sa=D")?.absoluteString, "https://meet.google.com/abc-defg-hij")
        for link in ["http://meet.google.com/abc-defg-hij", "https://meet.google.com/", "https://meet.google.com.example.com/abc-defg-hij", "https://notzoom.us/j/1",
                     "https://zoom.us/pricing", "https://teams.microsoft.com/", "https://a:b@zoom.us/j/1", "https://www.google.com/url?q=https://www.google.com/url?q=x", "Zoom"] {
            XCTAssertNil(CalendarPage.call(link), link)
        }
    }

    func testTheCallInTheNameOrBesideIt() {
        XCTAssertEqual(read(Said(label: "10am to 11am, Team sync, Ada, Location: https://meet.google.com/abc-defg-hij, December 28, 2026"))?.link?.host(), "meet.google.com")
        XCTAssertEqual(read(Said(label: "10am to 11am, Team sync, December 28, 2026", links: ["https://help.example.com/", "https://zoom.us/j/1"]))?.link?.host(), "zoom.us")
        XCTAssertNil(read(Said(label: "10am to 11am, Team sync, Ada, December 28, 2026"))?.link)
    }

    // MARK: - which one

    private func word(_ meetings: [Meeting], _ time: String) -> String? {
        NextMeeting.sign(of: meetings, at: at(time)).map { "\($0.meeting.title) \($0.word)" }
    }

    func testFromAQuarterOfAnHourBeforeToItsEnd() {
        let sync = [meeting("Sync", "10:00", "10:30")]
        XCTAssertNil(word(sync, "09:44:59"))
        XCTAssertEqual(word(sync, "09:45"), "Sync 15m")
        XCTAssertEqual(word(sync, "09:48"), "Sync 12m")
        XCTAssertEqual(word(sync, "09:59:40"), "Sync 1m", "never 0m")
        XCTAssertEqual(word(sync, "10:00"), "Sync now")
        XCTAssertEqual(word(sync, "10:29:59"), "Sync now")
        XCTAssertNil(word(sync, "10:30"))
        XCTAssertNil(word([], "10:00"))
    }

    func testOfTwoAtOnce() {
        let both = [meeting("Workshop", "09:00", "12:00"), meeting("Sync", "10:00", "10:30")]
        XCTAssertEqual(word(both, "09:30"), "Workshop now")
        XCTAssertEqual(word(both, "09:50"), "Sync 10m", "what is about to start is what can be missed")
        XCTAssertEqual(word(both, "10:10"), "Sync now", "the one that began last")
        XCTAssertEqual(word(both, "10:40"), "Workshop now")
        let same = [meeting("Focus", "10:00", "11:00"), meeting("Sync", "10:00", "10:30", link: "https://zoom.us/j/1")]
        XCTAssertEqual(word(same, "09:50"), "Sync 10m", "the one with a call")
        XCTAssertEqual(word(same, "10:10"), "Sync now")
        XCTAssertEqual(word(same.reversed(), "10:10"), "Sync now")
    }

    func testSaidInWords() {
        let sign = NextMeeting.Sign(word: "12m", meeting: meeting("Sync", "10:00", "10:30"))
        XCTAssertTrue(sign.line.hasPrefix("Sync, "))
        XCTAssertEqual(sign.spoken, "\(sign.line), in 12 minutes")
        XCTAssertEqual(NextMeeting.Sign(word: "1m", meeting: sign.meeting).spoken, "\(sign.line), in 1 minute")
        XCTAssertEqual(NextMeeting.Sign(word: "now", meeting: sign.meeting).spoken, "\(sign.line), now")
    }

    // MARK: - read again

    private func reading(_ labels: [String], days: [String] = ["29084"], calls: [String: [String]] = [:]) -> CalendarPage.Reading {
        CalendarPage.Reading(lang: "en", said: labels.enumerated().map { Said(id: "e\($0)", label: $1) }, days: days, calls: calls)
    }

    private func merged(_ old: [Meeting], _ new: CalendarPage.Reading, sure: Bool = false, now: Date? = nil) -> [String] {
        NextMeeting.merged(old, with: new, now: now ?? at("09:00"), sure: sure, calendar: Self.oslo).meetings.map { "\($0.title) \(span($0))" }
    }

    func testAMeetingMovedIsWhereItNowIs() {
        let old = NextMeeting.merged([], with: reading(["10am to 11am, Sync, December 28, 2026"], calls: ["e0": ["https://zoom.us/j/1"]]),
                                     now: at("09:00"), sure: false, calendar: Self.oslo).meetings
        XCTAssertEqual(old.first?.link?.host(), "zoom.us", "its call, from the event opened on the page")
        let moved = NextMeeting.merged(old, with: reading(["2pm to 3pm, Sync, December 28, 2026"]), now: at("09:01"), sure: false, calendar: Self.oslo).meetings
        XCTAssertEqual(moved.map(span), ["28/12 14:00 28/12 15:00"])
        XCTAssertEqual(moved.first?.link?.host(), "zoom.us", "kept, with the card closed again")
    }

    func testAnotherWeekSaysNothingOfToday() {
        let old = [meeting("Sync", "10:00", "11:00")]
        XCTAssertEqual(merged(old, reading(["10am to 11am, Later, January 5, 2027"], days: ["29221"])), ["Sync 28/12 10:00 28/12 11:00"])
        XCTAssertEqual(merged(old, reading(["10am to 11am, Before, December 27, 2026", "10am to 11am, After, December 29, 2026"], days: [])), [],
                       "days on both sides of it, and it empty between them")
    }

    func testAnEmptyDayIsBelievedTheSecondTime() {
        let old = [meeting("Sync", "10:00", "11:00")]
        XCTAssertEqual(merged(old, reading([])).count, 1, "the columns come before the events do")
        XCTAssertEqual(merged(old, reading([]), sure: true), [])
        XCTAssertEqual(merged(old, reading([], days: []), sure: true).count, 1)
        func blank(_ days: [String]) -> Bool {
            NextMeeting.merged(old, with: reading([], days: days), now: at("09:00"), sure: false, calendar: Self.oslo).blank
        }
        XCTAssertTrue(blank(["29084"]))
        XCTAssertFalse(blank(["29221"]), "another week with nothing in it is not today empty")
    }

    func testTodayOnly() {
        let day = reading(["8am to 9am, Over, December 28, 2026", "10am to 11am, Sync, December 28, 2026", "10am to 11am, Tomorrow, December 29, 2026",
                           "December 29, 2026 at 12:10am to December 29, 2026 at 1am, Night"])
        XCTAssertEqual(merged([], day), ["Sync 28/12 10:00 28/12 11:00", "Night 29/12 00:10 29/12 01:00"])
        XCTAssertEqual(NextMeeting.sign(of: [Meeting(title: "Night", start: at("00:10", "2026-12-29"), end: at("01:00", "2026-12-29"))], at: at("23:58"))?.word, "12m")
    }

    func testOneEventDrawnTwiceIsOne() {
        let label = "10am to 11am, Sync, December 28, 2026"
        let twice = CalendarPage.Reading(lang: "en", said: [Said(label: label), Said(id: "a", label: label, links: ["https://zoom.us/j/1"])], days: ["29084"])
        let read = CalendarPage.events(in: twice, now: at("09:00"), calendar: Self.oslo)
        XCTAssertEqual(read.meetings.count, 1)
        XCTAssertEqual(read.meetings.first?.id, "a")
        XCTAssertNotNil(read.meetings.first?.link)
    }

    // MARK: - on the pin

    func testTheWordReadsOnEverySpacesColour() throws {
        for (name, colour) in Spaces.colours.enumerated() {
            let own = try XCTUnwrap(NSColor(colour).usingColorSpace(.sRGB)), ink = try XCTUnwrap(NSColor(PinBadge.ink(on: colour)).usingColorSpace(.sRGB))
            let contrast = PageColour(red: own.redComponent, green: own.greenComponent, blue: own.blueComponent)
                .contrast(PageColour(red: ink.redComponent, green: ink.greenComponent, blue: ink.blueComponent))
            XCTAssertGreaterThanOrEqual(contrast, 3.5, "colour \(name)")
        }
    }
}
