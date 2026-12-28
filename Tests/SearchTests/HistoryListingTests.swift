import XCTest
@testable import Search

/// The History page's list reads a stretch at a time from a history that
/// answers later: what is on screen stays until the answer is in, an answer
/// nobody waits for is dropped, and pages forgotten go from the list where
/// they stand. Against a stand-in for the history, with a hundred thousand
/// pages in it, which answers when it is told to.
@MainActor
final class HistoryListingTests: XCTestCase {
    /// Forgetting many pages asks first, and only in the test world is the
    /// answer the test's (Ask.testing) and not a sheet that waits.
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func wait(_ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<400 {
            if done() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("timed out: \(what)")
    }

    private func rows(_ listing: HistoryListing) -> [String] {
        listing.lines.compactMap { if case .trace(let trace) = $0.kind { trace.key } else { nil } }
    }

    private func days(_ listing: HistoryListing) -> [String] {
        listing.lines.compactMap { if case .day(let name, _) = $0.kind { name } else { nil } }
    }

    private func show(_ listing: HistoryListing, _ typed: String = "", of pages: StandInHistory) async {
        await listing.show(listing.asked(typed, of: pages), of: pages)
    }

    // MARK: - reading

    func testOfAHundredThousandPagesOneStretchIsReadAndThenTheNext() async throws {
        let pages = StandInHistory.made(100_000)
        let listing = HistoryListing()
        XCTAssertFalse(listing.settled, "nothing is said to be missing before the answer")
        await show(listing, of: pages)
        XCTAssertEqual(listing.order.count, HistoryListing.stretch)
        XCTAssertEqual(pages.asked.count, 1)
        XCTAssertEqual(listing.counts[.all], 100_000, "all of them are counted, by the history")
        XCTAssertEqual(listing.most.count, 3)

        // Rows come on screen: nothing more until the end is near.
        for n in 0..<(HistoryListing.stretch - HistoryListing.near) { listing.appeared("k\(n)") }
        XCTAssertEqual(pages.asked.count, 1)
        let before = listing.lines.map(\.id)
        for n in (HistoryListing.stretch - HistoryListing.near)..<HistoryListing.stretch { listing.appeared("k\(n)") }
        try await wait("the next stretch") { listing.order.count == 2 * HistoryListing.stretch }
        XCTAssertEqual(pages.asked.count, 2, "asked for once, however many rows say so")
        XCTAssertEqual(pages.asked[1].after, "k399")
        XCTAssertEqual(Array(listing.lines.map(\.id).prefix(before.count)), before, "nothing above it moved")
        XCTAssertEqual(rows(listing), (0..<800).map { "k\($0)" })
        XCTAssertEqual(Set(listing.lines.map(\.id)).count, listing.lines.count, "a day going on has its name once")
        XCTAssertEqual(listing.turn, 1, "and the list isn't scrolled")
    }

    func testDaysAreNamedOnceEachAndTodayBothWays() async throws {
        let pages = StandInHistory.made(40, apart: 6 * 3_600)
        let listing = HistoryListing()
        await show(listing, of: pages)
        XCTAssertEqual(rows(listing).count, 40)
        XCTAssertTrue(listing.settled)
        let names = days(listing)
        XCTAssertEqual(Set(names).count, names.count)
        let dates = Set(pages.traces.map { Calendar.current.startOfDay(for: $0.last) })
        XCTAssertEqual(names.count, dates.count)
        guard case .day(_, let long)? = listing.lines.first?.kind else { return XCTFail("a day comes first") }
        XCTAssertFalse(long.isEmpty, "Today or Yesterday says its date beside it")
    }

    func testTheListStaysUntilTheNewOneIsThereAndALateAnswerIsDropped() async throws {
        let pages = StandInHistory.made(1_000)
        let listing = HistoryListing()
        await show(listing, of: pages)
        let whole = rows(listing)

        pages.held = true
        let first = Task { await self.show(listing, "page", of: pages) }
        try await wait("the first question") { pages.asked.count == 2 }
        let second = Task { await self.show(listing, "ferry", of: pages) }
        try await wait("the second") { pages.asked.count == 3 }
        XCTAssertEqual(rows(listing), whole, "nothing blinks while it is asked")
        XCTAssertEqual(pages.answer(), 2)
        await first.value
        await second.value
        XCTAssertTrue(rows(listing).allSatisfy { listing.traces[$0]?.title.hasPrefix("Ferry") == true })
        XCTAssertEqual(rows(listing).count, 100)
        XCTAssertEqual(listing.turn, 2, "the first question's answer was never shown")
        XCTAssertTrue(listing.searched)
    }

    /// The side's counts go through every page there is: only the words the
    /// typing stops at are counted.
    func testTheSideCountsOnlyWhatTheTypingStopsAt() async throws {
        let pages = StandInHistory.made(200)
        let listing = HistoryListing()
        await show(listing, of: pages)
        XCTAssertEqual(pages.counted.count, 1)
        var last: Task<Void, Never>?
        for typed in ["f", "fe", "fer", "ferr", "ferry"] {
            last?.cancel()
            last = Task { await self.show(listing, typed, of: pages) }
            try await Task.sleep(for: .milliseconds(10))
        }
        await last?.value
        XCTAssertEqual(pages.counted.map(\.words), [[], ["ferry"]])
        XCTAssertEqual(listing.counts[.all], 20)
        // Another stretch of days: the counts stand.
        listing.span = .today
        await show(listing, "ferry", of: pages)
        XCTAssertEqual(pages.counted.count, 2)
    }

    func testAskedAgainItReadsAsManyAsWereListed() async throws {
        let pages = StandInHistory.made(2_000)
        let listing = HistoryListing()
        await show(listing, of: pages)
        listing.appeared("k399")
        try await wait("the next stretch") { listing.order.count == 800 }
        listing.picking.pick.toggle("k700")
        pages.traces.removeAll { $0.key == "k3" }
        listing.refresh()
        await show(listing, of: pages)
        XCTAssertEqual(pages.asked.last?.limit, 800)
        XCTAssertFalse(rows(listing).contains("k3"))
        XCTAssertEqual(listing.picking.pick.chosen, ["k700"])
        XCTAssertEqual(listing.turn, 1, "the same list, where it was read to")
    }

    // MARK: - choosing

    func testWhatIsChosenStaysAsMoreLoadsAndGoesWithItsList() async throws {
        let pages = StandInHistory.made(2_000)
        let listing = HistoryListing()
        await show(listing, of: pages)
        listing.press(.all, rows: 10)
        XCTAssertEqual(listing.chosen.count, 400, "⌘A takes what is loaded")
        listing.appeared("k399")
        try await wait("the next stretch") { listing.order.count == 800 }
        XCTAssertEqual(listing.chosen.count, 400)
        // k0 and k10 are ferries.
        await show(listing, "ferry", of: pages)
        XCTAssertEqual(listing.chosen.map(\.key), (0..<40).map { "k\($0 * 10)" }, "in the list's order, and only what it shows")
        await show(listing, "nowhere", of: pages)
        XCTAssertEqual(listing.chosen, [])
        XCTAssertTrue(listing.settled && listing.lines.isEmpty)
    }

    func testARangeGoesAcrossTheDaysNames() async throws {
        // Two a day or so: every other line is a day's name.
        let pages = StandInHistory.made(20, apart: 13 * 3_600)
        let listing = HistoryListing()
        await show(listing, of: pages)
        XCTAssertGreaterThan(days(listing).count, 8)
        listing.click(try XCTUnwrap(listing.traces["k2"]), .range)
        listing.click(try XCTUnwrap(listing.traces["k9"]), .range)
        XCTAssertEqual(listing.chosen.map(\.key), (2...9).map { "k\($0)" })
        listing.press(.move(.row, down: true, choosing: true), rows: 10)
        XCTAssertEqual(listing.chosen.count, 9)
        XCTAssertEqual(listing.sight(of: "k0"), listing.lines.first?.id, "the first page comes in sight with its day")
    }

    func testAPageAndAnEndOfTheList() async throws {
        let pages = StandInHistory.made(100)
        let listing = HistoryListing()
        await show(listing, of: pages)
        listing.press(.move(.row, down: true, choosing: false), rows: 11)
        listing.press(.move(.page, down: true, choosing: false), rows: 11)
        XCTAssertEqual(listing.picking.pick.cursor, "k10")
        listing.press(.move(.end, down: true, choosing: false), rows: 11)
        XCTAssertEqual(listing.picking.pick.cursor, "k99")
        listing.press(.move(.end, down: false, choosing: false), rows: 11)
        XCTAssertEqual(listing.picking.pick.cursor, "k0")
        XCTAssertEqual(listing.toSearch, 0)
        listing.press(.move(.row, down: false, choosing: false), rows: 11)
        XCTAssertEqual(listing.toSearch, 1, "up from the first page is the search field")
        // Escape lets go first, and only then leaves.
        listing.press(.tick, rows: 11)
        listing.press(.letGo, rows: 11)
        XCTAssertEqual(listing.chosen, [])
        XCTAssertEqual(listing.toSearch, 1)
        listing.press(.letGo, rows: 11)
        XCTAssertEqual(listing.toSearch, 2)
    }

    // MARK: - forgetting

    func testRemovingWhatIsChosenIsOneForgetAndLeavesTheRestInPlace() async throws {
        let pages = StandInHistory.made(30, apart: 13 * 3_600)
        let listing = HistoryListing()
        await show(listing, of: pages)
        let names = days(listing)
        for key in ["k2", "k3", "k4", "k5", "k20"] { listing.tick(try XCTUnwrap(listing.traces[key]), range: false) }
        listing.press(.remove, rows: 10)
        XCTAssertEqual(pages.forgotten, [["k2", "k3", "k4", "k5", "k20"]])
        XCTAssertEqual(rows(listing), (0..<30).filter { ![2, 3, 4, 5, 20].contains($0) }.map { "k\($0)" })
        XCTAssertLessThan(days(listing).count, names.count, "a day with no page left loses its name")
        XCTAssertEqual(listing.chosen, [])
        XCTAssertEqual(listing.picking.pick.cursor, "k21", "the keys are on the one after")
        XCTAssertEqual(pages.asked.count, 1, "nothing is read again")
        XCTAssertEqual(listing.turn, 1)
        try await wait("the side's counts") { listing.counts[.all] == 25 }
        // With none chosen, the page the arrows are on.
        listing.press(.remove, rows: 10)
        XCTAssertEqual(pages.forgotten.last, ["k21"])
    }

    func testRemovingAllThatIsListedReadsOn() async throws {
        let pages = StandInHistory.made(1_000)
        let listing = HistoryListing()
        await show(listing, of: pages)
        defer { Ask.testing = nil }
        Ask.testing = false
        listing.press(.all, rows: 10)
        listing.press(.remove, rows: 10)
        XCTAssertEqual(Ask.asked.last, "Forget 400 pages?")
        XCTAssertEqual(pages.forgotten, [], "not before the answer")
        XCTAssertEqual(listing.chosen.count, 400, "and after a no they are chosen still")
        Ask.testing = true
        listing.press(.remove, rows: 10)
        XCTAssertFalse(listing.settled, "not “Nothing yet.” with six hundred to come")
        try await wait("the next stretch") { listing.order.count == 400 }
        XCTAssertEqual(rows(listing).first, "k400")
        XCTAssertNil(pages.asked.last?.after, "from the top: nothing is left to read on from")
    }

    /// The last pages were on screen before the ones under them went, and a
    /// row says so only once.
    func testRemovingTheEndOfTheListReadsOnFromWhatIsInSight() async throws {
        let pages = StandInHistory.made(1_000)
        let listing = HistoryListing()
        await show(listing, of: pages)
        for n in 0..<330 { listing.appeared("k\(n)") }
        XCTAssertEqual(pages.asked.count, 1)
        listing.forget(Set((330..<400).map { "k\($0)" }))
        try await wait("the next stretch") { listing.order.count == 730 }
        XCTAssertEqual(pages.asked.last?.after, "k329")
        XCTAssertEqual(rows(listing)[330], "k400")
    }

    func testPagesOnTheirWayAsTheirSiteIsForgottenStayOut() async throws {
        let pages = StandInHistory.made(1_200)
        let listing = HistoryListing()
        await show(listing, of: pages)
        pages.held = true
        listing.appeared("k399")
        try await wait("the next stretch asked for") { pages.asked.count == 2 }
        listing.forget(site: "kart.example")
        try await wait("asked for again") { pages.asked.count == 3 }
        pages.held = false
        pages.answer()
        try await wait("the next stretch") { listing.order.count > 400 }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertFalse(listing.traces.values.contains { HistoryQuery.site(of: $0.url) == "kart.example" })
        XCTAssertEqual(Set(rows(listing)).count, rows(listing).count)
    }

    /// The site picked down the side, forgotten: the list goes back to every
    /// site, and doesn't say there is nothing in between.
    func testForgettingTheSiteShownAloneGoesBackToAll() async throws {
        let pages = StandInHistory.made(90)
        let listing = HistoryListing()
        await show(listing, of: pages)
        listing.site = "kart.example"
        await show(listing, of: pages)
        XCTAssertEqual(rows(listing).count, 30)
        listing.forget(site: "kart.example")
        XCTAssertNil(listing.site)
        XCTAssertFalse(listing.settled)
        await show(listing, of: pages)
        XCTAssertEqual(rows(listing).count, 60)
        XCTAssertEqual(listing.counts[.all], 60)
        XCTAssertEqual(listing.most.map(\.host), ["atlas.example", "ord.example"])
    }

    // MARK: - the days down the side

    func testEveryPageIsInTheDaysItWasVisited() throws {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Oslo"))
        func on(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) throws -> Date {
            try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)))
        }
        // A Friday, and a week that began in the year before.
        let now = try on(2027, 1, 1, 9)
        func spans(_ date: Date) -> [HistorySpan] {
            let url = URL(string: "https://kart.example/")!
            let trace = History.Trace(key: "k", address: "kart.example", title: "Map", url: url, last: date, count: 1)
            return HistorySpan.allCases.filter { $0.query("", now: now, calendar: calendar).holds(trace) }
        }
        XCTAssertEqual(spans(now), [.all, .today, .week])
        XCTAssertEqual(spans(try on(2027, 1, 1)), [.all, .today, .week], "midnight is today's")
        XCTAssertEqual(spans(try on(2026, 12, 31, 23, 59)), [.all, .yesterday, .week])
        XCTAssertEqual(spans(try on(2026, 12, 31)), [.all, .yesterday, .week])
        XCTAssertEqual(spans(try on(2026, 12, 30, 23, 59)), [.all, .week])
        XCTAssertEqual(spans(try on(2026, 12, 28)), [.all, .week], "Monday, the week's first")
        XCTAssertEqual(spans(try on(2026, 12, 27, 23, 59)), [.all, .earlier])
        XCTAssertEqual(spans(now.addingTimeInterval(120)), [.all, .today, .week], "a clock a little ahead")
    }
}

/// A history that answers in the order asked, from what it has as it is asked,
/// and when it is told to.
@MainActor
final class StandInHistory: HistorySource {
    var traces: [History.Trace]
    private(set) var asked: [(query: HistoryQuery, after: String?, limit: Int)] = []
    private(set) var counted: [HistoryQuery] = []
    private(set) var forgotten: [Set<String>] = []
    /// Answers wait until `answer()`.
    var held = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(_ traces: [History.Trace]) { self.traces = traces }

    /// `count` pages, the newest a minute ago and each `apart` before the
    /// last, of three sites in turn; every tenth about ferries.
    static func made(_ count: Int, apart: TimeInterval = 300, newest: Date = Date().addingTimeInterval(-60)) -> StandInHistory {
        let sites = ["www.kart.example", "ord.example", "atlas.example"]
        return StandInHistory((0..<count).map { n in
            let address = "https://\(sites[n % 3])/\(n)"
            return History.Trace(key: "k\(n)", address: address, title: n % 10 == 0 ? "Ferry \(n)" : "Page \(n)",
                                 url: URL(string: address)!, last: newest.addingTimeInterval(-Double(n) * apart), count: 1)
        })
    }

    private func found(_ query: HistoryQuery) -> [History.Trace] {
        traces.filter { trace in query.holds(trace) && query.words.allSatisfy { trace.title.lowercased().contains($0) } }
    }

    func page(_ query: HistoryQuery, after last: History.Trace?, limit: Int) async -> HistoryPage {
        asked.append((query, last?.key, limit))
        let older = found(query).filter { trace in last.map { trace.last < $0.last } ?? true }
        let page = HistoryPage(traces: Array(older.prefix(limit)), more: older.count > limit)
        if held { await withCheckedContinuation { waiting.append($0) } }
        return page
    }

    func counts(_ queries: [HistoryQuery]) async -> [Int] {
        counted.append(queries[0])
        return queries.map { found($0).count }
    }

    func mostVisited(_ query: HistoryQuery, limit: Int) async -> [VisitedSite] {
        var visits: [String: Int] = [:]
        for trace in found(query) {
            if let site = HistoryQuery.site(of: trace.url) { visits[site, default: 0] += trace.count }
        }
        let sites = visits.map { VisitedSite(host: $0.key, visits: $0.value) }
        return Array(sites.sorted { $0.visits == $1.visits ? $0.host < $1.host : $0.visits > $1.visits }.prefix(limit))
    }

    func forget(keys: Set<String>) {
        forgotten.append(keys)
        traces.removeAll { keys.contains($0.key) }
    }

    func forget(site: String) { traces.removeAll { HistoryQuery.site(of: $0.url) == site } }

    /// The answers held so far, given; how many there were.
    @discardableResult
    func answer() -> Int {
        let ready = waiting
        waiting = []
        ready.forEach { $0.resume() }
        return ready.count
    }
}
