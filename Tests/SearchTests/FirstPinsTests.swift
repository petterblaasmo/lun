import SQLite3
import XCTest
@testable import Search

/// Which sites the welcome offers as the first pins (FirstPins.swift): the
/// ones gone to on many days, and never a search engine, a sign-in, a till
/// or something on this Mac.
@MainActor
final class FirstPinsTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private static let engines = Set(Engine.allCases.compactMap { Engine.bareHost(of: $0.template(custom: "")) })

    /// `count` visits to an address on each of the last `days` days.
    private func visits(_ address: String, days: Int, count: Int = 2) -> [FirstPins.Visit] {
        (0..<days).map { FirstPins.Visit(url: URL(string: address)!, day: "day \($0)", count: count) }
    }

    private func picked(_ visits: [FirstPins.Visit]) -> [FirstPin] {
        FirstPins.pick(FirstPins.seen(visits), engines: Self.engines)
    }

    func testDaysCountAndVisitsOnlySettleATie() {
        let found = picked(visits("https://daily.example/", days: 30) + visits("https://news.example/", days: 20, count: 90)
                           + visits("https://forum.example/", days: 20, count: 4))
        XCTAssertEqual(found.map(\.host), ["daily.example", "news.example", "forum.example"])
        XCTAssertEqual(found.map(\.days), [30, 20, 20])
    }

    func testOneLongEveningIsNoPin() {
        XCTAssertEqual(picked(visits("https://story.example/", days: 1, count: 400)), [])
        XCTAssertEqual(picked(visits("https://week.example/", days: FirstPins.leastDays - 1, count: 50)), [], "too few days")
        XCTAssertEqual(picked(visits("https://glance.example/", days: FirstPins.leastDays, count: 1)), [], "too few visits")
        XCTAssertEqual(picked(visits("https://weekly.example/", days: FirstPins.leastDays, count: 2)).count, 1)
    }

    func testAPagePerDayIsStillOneSite() {
        let pages = (0..<20).map { FirstPins.Visit(url: URL(string: "https://www.paper.example/story/\($0)?from=mail#top")!, day: "day \($0)", count: 1) }
        let found = picked(pages)
        XCTAssertEqual(found.map(\.host), ["paper.example"])
        XCTAssertEqual(found.first?.url.absoluteString, "https://www.paper.example/", "no one page of it is the site")
    }

    func testAtMostEight() {
        XCTAssertEqual(picked((0..<12).flatMap { visits("https://site\($0).example/", days: 10 + $0) }).map(\.host),
                       (4..<12).reversed().map { "site\($0).example" })
    }

    func testWhatIsNeverOffered() {
        for host in ["google.com", "www.google.com", "google.no", "google.co.uk", "duckduckgo.com", "bing.com", "cn.bing.com", "search.brave.com",
                     "search.example.com", "accounts.google.com", "login.example.com", "eu.login.example.com", "id.example.com", "auth.example.com",
                     "login.microsoftonline.com", "team.okta.com", "checkout.example.com", "pay.example.com", "js.stripe.com", "www.paypal.com",
                     "localhost", "127.0.0.1", "192.168.1.1", "printer.local", "shop.test", "intranet"] {
            XCTAssertEqual(picked(visits("https://\(host)/", days: 40)), [], host)
        }
        for host in ["mail.google.com", "calendar.google.com", "docs.google.com", "github.com", "dashboard.stripe.com", "identity.example.com", "paper.example.com"] {
            XCTAssertEqual(picked(visits("https://\(host)/", days: 40)).map(\.host), [host])
        }
    }

    func testTheFrontDoorWhereItIsUsed() {
        let found = picked(visits("https://code.example/", days: 3) + visits("https://code.example/ada/engine", days: 30))
        XCTAssertEqual(found.first?.url.absoluteString, "https://code.example/")
    }

    func testAMailboxIsOpenedWhereItAlwaysOpens() {
        let mail = picked(visits("https://mail.google.com/mail/u/1/#inbox", days: 30) + visits("https://mail.google.com/mail/u/0/", days: 4))
        XCTAssertEqual(mail.first?.url.absoluteString, "https://mail.google.com/mail/u/1/")
        XCTAssertEqual(mail.first?.name, "Gmail")
        let document = picked(visits("https://docs.google.com/document/d/1AbCdEfGhIjKlMnOp/edit", days: 30))
        XCTAssertEqual(document.first?.url.absoluteString, "https://docs.google.com/", "a document isn't the site")
    }

    func testNoTwoAreSaidTheSameWay() {
        let sites = ["docs.google.com", "meet.google.com", "calendar.google.com", "teams.microsoft.com", "portal.azure.com", "dev.azure.com",
                     "wiki.fjord.example", "mail.fjord.example"].map {
            FirstPin(host: $0, url: URL(string: "https://\($0)/")!, name: FirstPins.name($0), days: 9, visits: 20)
        }
        XCTAssertEqual(sites.map { FirstPins.short($0, among: sites) },
                       ["Docs", "Meet", "Calendar", "Teams", "Portal", "DevOps", "wiki", "mail"])
        XCTAssertEqual(FirstPins.short(sites[6], among: [sites[0], sites[6]]), "fjord", "alone, by its site")
    }

    func testNoAccountGoesIntoAPin() {
        XCTAssertEqual(picked(visits("https://ada:word@wiki.example/", days: 20)).first?.url.absoluteString, "https://wiki.example/")
    }

    func testTwoBrowsersAreOnePersonsDays() {
        var all: [String: FirstPins.Seen] = [:]
        FirstPins.add(FirstPins.seen(visits("https://both.example/", days: 6)), to: &all)
        FirstPins.add(FirstPins.seen((4..<12).map { FirstPins.Visit(url: URL(string: "https://both.example/")!, day: "day \($0)", count: 1) }), to: &all)
        XCTAssertEqual(FirstPins.pick(all, engines: Self.engines).map(\.days), [12], "days both saw are counted once")
    }

    // MARK: - read from a browser's own files

    private func database(_ file: URL, _ sql: String) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
        sqlite3_close(db)
    }

    /// Ten days at noon here, the last of them yesterday.
    private var noons: [TimeInterval] {
        let noon = Calendar.current.startOfDay(for: Date()).addingTimeInterval(12 * 3600)
        return (1...10).map { Calendar.current.date(byAdding: .day, value: -$0, to: noon)!.timeIntervalSince1970 }
    }

    func testChromesVisitsWithoutItsRedirects() throws {
        let root = Chromium.base.appendingPathComponent("Google/Chrome", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func stamp(_ time: TimeInterval) -> Int64 { Int64((time + 11_644_473_600) * 1_000_000) }
        let end = 0x20000000 | 1
        try database(root.appendingPathComponent("Default/History"), """
        CREATE TABLE urls (id INTEGER PRIMARY KEY, url TEXT, title TEXT, visit_count INTEGER, typed_count INTEGER, last_visit_time INTEGER, hidden INTEGER);
        CREATE TABLE visits (id INTEGER PRIMARY KEY, url INTEGER, visit_time INTEGER, from_visit INTEGER, transition INTEGER);
        INSERT INTO urls VALUES (1, 'https://wiki.example/', 'Wiki', 20, 0, 0, 0), (2, 'https://short.example/x', '', 10, 0, 0, 0), (3, 'https://old.example/', '', 10, 0, 0, 0);
        """ + noons.map { """
        INSERT INTO visits (url, visit_time, transition) VALUES (1, \(stamp($0)), \(end)), (1, \(stamp($0 + 60)), \(end)),
            (2, \(stamp($0)), 268435456), (3, \(stamp($0 - 100 * 86_400)), \(end));
        """ }.joined())
        let source = try XCTUnwrap(ImportSource.installed().first { $0.name == "Chrome" })
        let days = FirstPins.days(in: source, profile: "Default", places: [])
        XCTAssertEqual(Set(days.map(\.url.absoluteString)), ["https://wiki.example/"], "not the hop on the way, nor a hundred days back")
        XCTAssertEqual(days.count, 10)
        XCTAssertEqual(days.map(\.count).reduce(0, +), 20)
        XCTAssertEqual(picked(days).map(\.days), [10])
    }

    func testSafarisVisits() throws {
        let root = Chromium.base.appendingPathComponent("Safari", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try database(root.appendingPathComponent("History.db"), """
        CREATE TABLE history_items (id INTEGER PRIMARY KEY, url TEXT, visit_count INTEGER);
        CREATE TABLE history_visits (id INTEGER PRIMARY KEY, history_item INTEGER, visit_time REAL, title TEXT, redirect_destination INTEGER);
        INSERT INTO history_items VALUES (1, 'https://wiki.example/', 7), (2, 'https://hop.example/', 1);
        """ + noons.map { """
        INSERT INTO history_visits (history_item, visit_time, title, redirect_destination)
            VALUES (1, \($0 - WebKitBrowser.appleEpoch), 'Wiki', NULL), (2, \($0 - WebKitBrowser.appleEpoch), 'Hop', 1);
        """ }.joined())
        let source = ImportSource.webkit(WebKitBrowser.Source(name: "Safari", kind: .safari, folder: "Safari"))
        let days = FirstPins.days(in: source, profile: nil, places: [])
        XCTAssertEqual(Set(days.map(\.url.absoluteString)), ["https://wiki.example/"])
        XCTAssertEqual(days.count, 10)
    }

    func testFirefoxsVisits() throws {
        let root = Chromium.base.appendingPathComponent("FirstPins", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try database(root.appendingPathComponent("one/places.sqlite"), """
        CREATE TABLE moz_places (id INTEGER PRIMARY KEY, url TEXT, title TEXT, visit_count INTEGER, hidden INTEGER, last_visit_date INTEGER);
        CREATE TABLE moz_historyvisits (id INTEGER PRIMARY KEY, from_visit INTEGER, place_id INTEGER, visit_date INTEGER, visit_type INTEGER);
        INSERT INTO moz_places VALUES (1, 'https://wiki.example/', 'Wiki', 7, 0, 0), (2, 'https://hop.example/', '', 1, 1, 0), (3, 'https://file.example/a.zip', '', 1, 0, 0);
        """ + noons.map { time in
            (1...3).map { "INSERT INTO moz_historyvisits (place_id, visit_date, visit_type) VALUES (\($0), \(Int64(time * 1_000_000)), \($0 == 3 ? 7 : 1));" }.joined()
        }.joined())
        let source = ImportSource.mozilla(Mozilla.Source(name: "FirstPins", folders: ["FirstPins"]))
        let days = FirstPins.days(in: source, profile: "one", places: [])
        XCTAssertEqual(Set(days.map(\.url.absoluteString)), ["https://wiki.example/"], "neither what Firefox hides nor a download")
        XCTAssertEqual(days.count, 10)
    }

    func testWithoutVisitsADayIsAPagesLast() {
        let source = ImportSource.webkit(WebKitBrowser.Source(name: "Orion", kind: .orion, folder: "Nowhere"))
        let now = Date()
        let places = noons.enumerated().map { Chromium.Place(url: URL(string: "https://paper.example/\($0)")!, title: "", count: 2, last: Date(timeIntervalSince1970: $1)) }
            + [Chromium.Place(url: URL(string: "https://paper.example/old")!, title: "", count: 90, last: now.addingTimeInterval(-200 * 86_400))]
        let found = picked(FirstPins.days(in: source, profile: nil, places: places, now: now))
        XCTAssertEqual(found.map(\.days), [10])
        XCTAssertEqual(found.map(\.visits), [20])
    }

    // MARK: - pinned

    func testTheChosenOnesArePinnedAsleepInTheirOrder() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        // Open, as the window the welcome stands over is: a closed one takes
        // no pins (Browser.retired).
        let browser = Browser(record: WindowRecord())
        addTeardownBlock { @MainActor in
            FirstPins.shared.offer([])
            for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
            browser.closeAll()
        }
        XCTAssertFalse(FirstPins.shared.offers(browser), "nothing counted, nothing offered")
        let sites = ["mail.example", "wiki.example", "code.example"].map {
            FirstPin(host: $0, url: URL(string: "https://\($0)/")!, name: $0, days: 20, visits: 40)
        }
        FirstPins.shared.offer(sites)
        XCTAssertTrue(FirstPins.shared.offers(browser))
        XCTAssertEqual(FirstPins.shared.chosen, Set(sites.map(\.host)), "the first four are on")
        FirstPins.shared.turn(sites[1])
        FirstPins.shared.pin(in: browser)
        let pins = browser.tabs.filter { $0.pin != nil }
        XCTAssertEqual(pins.map(\.home?.absoluteString), ["https://mail.example/", "https://code.example/"])
        XCTAssertTrue(pins.allSatisfy(\.asleep))
        XCTAssertFalse(FirstPins.shared.offers(browser), "there are pins now")
    }
}
