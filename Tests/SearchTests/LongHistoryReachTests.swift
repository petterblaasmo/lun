import AppKit
import SQLite3
import XCTest
@testable import Search

/// Everything that clears, deletes, copies or brings in history reaches the
/// year kept beside it (LongHistory) too: through the window's own Clear
/// History, a profile and a space deleted, the backups, and an import. The
/// store itself is LongHistoryTests'.
@MainActor
final class LongHistoryReachTests: XCTestCase {
    private let files = FileManager.default
    /// In the address and title of every page here, and nowhere else.
    private var word = ""

    override class func setUp() {
        super.setUp()
        TestWorld.enter()
    }

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        word = "w" + UUID().uuidString.prefix(8).lowercased()
        try files.createDirectory(at: Store.folder, withIntermediateDirectories: true)
    }

    private func url(_ path: String) -> URL { URL(string: "https://\(word).example/\(path)")! }

    /// `count` pages, more than the address field's file has room for, from
    /// 60 days ago up to 30, then one from five minutes ago.
    private func fill(_ history: History, _ count: Int = 2_400) async {
        await history.ready()
        let start = Date().addingTimeInterval(-60 * 86_400), step = 30 * 86_400 / Double(count)
        for i in 0..<count { history.record(url("old/\(i)"), title: "Old \(word) \(i)", at: start.addingTimeInterval(Double(i) * step)) }
        history.record(url("lately"), title: "Lately \(word)", at: Date().addingTimeInterval(-300))
        history.flush()
    }

    private func kept(_ history: History) async -> Int {
        await history.counts([HistoryQuery(word)]).first ?? -1
    }

    /// The files under Lun's folder with `text` in them, or in their name.
    private func holding(_ text: String) -> [String] {
        Disk.drain()
        return (files.enumerator(at: Store.folder, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []).filter {
            $0.lastPathComponent.contains(text) || (try? Data(contentsOf: $0))?.range(of: Data(text.utf8)) != nil
        }.map(\.lastPathComponent)
    }

    // MARK: - Clear History

    func testClearHistoryTakesTheYearByItsRange() async throws {
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        let history = Profiles.history(browser.profileID)
        await fill(history)
        let before = await kept(history)
        XCTAssertEqual(before, 2_401)

        browser.clearHistory(range: .lastHour)
        let old = await kept(history)
        XCTAssertEqual(old, 2_400, "all but the last hour's")
        history.flush()
        XCTAssertEqual(holding("Lately \(word)"), [])

        browser.clearHistory()
        let none = await kept(history)
        XCTAssertEqual(none, 0)
        history.flush()
        XCTAssertEqual(holding(word), [], "in no file")
    }

    /// One space's own history, and the others' left alone; then all of them.
    func testClearHistoryOfASpaceIsThatSpacesYear() async throws {
        let browser = Browser(record: WindowRecord())
        let used = browser.prefs.usesSpaces
        browser.prefs.usesSpaces = true
        browser.addSpace(named: "Apart", sharesSignIns: false)
        let own = browser.spaceID
        defer {
            browser.deleteSpace(own)
            browser.closeAll()
            browser.prefs.usesSpaces = used
        }
        XCTAssertTrue(Spaces.ownsStore(own))
        let shared = Profiles.history(browser.profileID), apart = Spaces.history(for: own)
        await fill(shared)
        await fill(apart)

        browser.clearHistory(in: own)
        let gone = await kept(apart), stays = await kept(shared)
        XCTAssertEqual(gone, 0)
        XCTAssertEqual(stays, 2_401)

        await fill(apart, 50)
        browser.clearHistory()
        let both = [await kept(apart), await kept(shared)]
        XCTAssertEqual(both, [0, 0])
        apart.flush()
        shared.flush()
        XCTAssertEqual(holding(word), [])
    }

    // MARK: - deleted

    /// With the history opened in this run, and with one from another.
    func testADeletedProfileTakesItsYear() async throws {
        for opened in [true, false] {
            let made = Profiles.shared.add(named: "Gone")
            let name = "history-\(made.id.uuidString).json"
            if opened {
                await fill(Profiles.history(made.id), 40)
            } else {
                let before = History(file: name)
                await fill(before, 40)
                before.long.close()
                Backups.own.keepOnce(name)
            }
            XCTAssertFalse(holding(word).isEmpty)
            Profiles.shared.delete(made.id)
            XCTAssertEqual(holding(word), [], "opened: \(opened)")
            XCTAssertEqual(holding("history-\(made.id.uuidString)"), [], "opened: \(opened)")
        }
    }

    func testADeletedSpaceTakesItsYear() async throws {
        let browser = Browser(record: WindowRecord())
        let used = browser.prefs.usesSpaces
        browser.prefs.usesSpaces = true
        defer {
            browser.closeAll()
            browser.prefs.usesSpaces = used
        }
        browser.addSpace(named: "Gone", sharesSignIns: false)
        let own = browser.spaceID
        await fill(Spaces.history(for: own), 40)
        XCTAssertFalse(holding(word).isEmpty)
        browser.deleteSpace(own)
        XCTAssertEqual(holding(word), [])

        // One no window has been in since the launch.
        let before = UUID(), history = History(file: "history-space-\(before.uuidString).json")
        await fill(history, 40)
        history.long.close()
        XCTAssertFalse(holding(word).isEmpty)
        Spaces.erase(before)
        XCTAssertEqual(holding(word), [])
    }

    // MARK: - the dated copy

    /// history.json as it was, in the day's folder under the date it was
    /// last saved, once, for as long as the other days are kept.
    func testTheCopyIsMadeOnceAndGoesWithItsDay() throws {
        let home = files.temporaryDirectory.appendingPathComponent("long-history-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: home) }
        func noon(_ day: Int) -> Date { Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: day, hour: 12))! }
        let backups = Backups(home: home), live = home.appendingPathComponent("history.json")
        func put(_ text: String, at date: Date) throws {
            try Data(text.utf8).write(to: live)
            try files.setAttributes([.modificationDate: date], ofItemAtPath: live.path)
        }
        func copies() -> [String] {
            ((try? files.subpathsOfDirectory(atPath: backups.folder.path)) ?? []).filter { $0.hasSuffix(".json") }.sorted()
        }

        try put("", at: noon(1))
        backups.keepOnce("history.json", now: noon(3))
        XCTAssertEqual(copies(), [], "nothing in it, nothing to keep")
        Backups(home: home, keepsHistory: false).keepOnce("history.json", now: noon(3))
        XCTAssertEqual(copies(), [])

        try put("[1]", at: noon(1))
        backups.keepOnce("history.json", now: noon(3))
        XCTAssertEqual(copies(), ["2026-12-03/history.json"])
        let copy = backups.folder.appendingPathComponent("2026-12-03/history.json")
        XCTAssertEqual(try files.attributesOfItem(atPath: copy.path)[.modificationDate] as? Date, noon(1), "as old as what is in it")
        try put("[1,2]", at: noon(4))
        backups.keepOnce("history.json", now: noon(4))
        XCTAssertEqual(copies(), ["2026-12-03/history.json"], "once")
        XCTAssertEqual(try String(contentsOf: copy, encoding: .utf8), "[1]")

        // A clear of what came after it leaves it, and one of its time doesn't.
        backups.wipe(since: noon(2), now: noon(5))
        XCTAssertEqual(copies(), ["2026-12-03/history.json"])
        backups.wipe(since: noon(1).addingTimeInterval(-60), now: noon(5))
        XCTAssertEqual(copies(), [])

        backups.keepOnce("history.json", now: noon(6))
        backups.dropDays(of: "history.json")
        XCTAssertEqual(copies(), [])

        backups.keepOnce("history.json", now: noon(7))
        for day in 8...22 {
            try files.createDirectory(at: backups.folder.appendingPathComponent(String(format: "2026-12-%02d", day)), withIntermediateDirectories: true)
        }
        backups.prune(now: noon(22))
        XCTAssertEqual(copies(), [], "gone with its day")
    }

    // MARK: - another browser's

    /// Every page of the last year comes, and the last 3,000 when there are
    /// fewer of them; what is counted first is what comes.
    func testAYearOfAnotherBrowsersHistoryComes() throws {
        let root = files.temporaryDirectory.appendingPathComponent("long-import-\(UUID().uuidString)", isDirectory: true)
        let profile = root.appendingPathComponent("Default", isDirectory: true)
        try files.createDirectory(at: profile, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let source = Chromium.Source(name: "Fixture", folder: "", service: "", account: "", app: "", rootOverride: root)

        for (within, before, come) in [(5_000, 700, 5_000), (100, 5_000, 3_000), (100, 200, 300)] {
            let file = profile.appendingPathComponent("History")
            try? files.removeItem(at: file)
            var db: OpaquePointer?
            XCTAssertEqual(sqlite3_open(file.path, &db), SQLITE_OK)
            // Microseconds since 1601, a minute apart: up to now, and up to 400 days ago.
            let now = Int64((Date().timeIntervalSince1970 + 11_644_473_600) * 1_000_000), day: Int64 = 86_400_000_000
            let sql = """
            CREATE TABLE urls (id INTEGER PRIMARY KEY, url TEXT, title TEXT, visit_count INTEGER, last_visit_time INTEGER, hidden INTEGER);
            WITH RECURSIVE n(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM n WHERE i < \(within + before - 1))
            INSERT INTO urls SELECT i, 'https://site' || (i % 90) || '.example/' || i, 'Page ' || i, 2,
            \(now) - i * 60000000 - iif(i < \(within), 0, 400 * \(day)), 0 FROM n;
            INSERT INTO urls VALUES (900001, 'file:///etc/hosts', 'File', 3, \(now), 0), (900002, 'https://frame.example/', 'Hidden', 3, \(now), 1);
            """
            XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
            sqlite3_close(db)

            let places = Chromium.places(in: source)
            XCTAssertEqual(places.count, come)
            XCTAssertEqual(places.first?.title, "Page 0", "newest first")
            XCTAssertEqual(Chromium.preview(of: source, profile: nil).places, come, "the sheet's count")
        }
    }
}
