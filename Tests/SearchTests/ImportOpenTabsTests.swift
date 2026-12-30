import AppKit
import SQLite3
import XCTest
@testable import Search

/// The open tabs that come with a browser's spaces: Arc's Today and Dia's
/// windows, read with their groups and times, the fifty used last asleep in
/// their space and the rest in the Archive, and none of it twice.
@MainActor
final class ImportOpenTabsTests: XCTestCase {
    private var browsers: [Browser] = []
    private var undo: [() -> Void] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        let prefs = Shared.prefs
        prefs.listsPins = true
        prefs.pinFolders = true
        prefs.usesSpaces = false
        prefs.favorites = false
        let records = Store.settings.data(forKey: "import.records")
        Store.settings.removeObject(forKey: "import.records")
        let profiles = Set(Profiles.shared.list.map(\.id))
        undo.append {
            for profile in Profiles.shared.list where !profiles.contains(profile.id) { Profiles.shared.delete(profile.id) }
            Store.settings.set(records, forKey: "import.records")
        }
    }

    override func tearDown() async throws {
        for browser in browsers {
            browser.archive.clear()
            browser.closeAll()
        }
        browsers.removeAll()
        Pins.forgetShared(of: Profile.personalID)
        for back in undo.reversed() { back() }
        undo.removeAll()
        MadeUpArc.remove()
        try await Task.sleep(for: .milliseconds(200))
        try await super.tearDown()
    }

    private func makeBrowser() -> Browser {
        let browser = Browser(record: WindowRecord())
        let home = browser.homeSpaceID
        browsers.append(browser)
        browser.archive.clear()
        undo.append { Profiles.shared.rehome(browser.profileID, to: home) }
        return browser
    }

    private func bring(_ browser: Browser, _ source: ImportSource, profile: String?) async -> Haul {
        let over = expectation(description: "brought over")
        var came: Haul?
        browser.bringOver([.init(source: source, profile: profile)], [.spaces], now: { _ in }, done: { came = $0; over.fulfill() })
        await fulfillment(of: [over], timeout: 20)
        return came ?? Haul(passwords: 0, bookmarks: 0, history: 0)
    }

    /// Sixty tabs, "Tab 0" on top. Every third was looked at last, the
    /// others longer ago the further down they stand.
    private var sixty: [MadeUpArc.Node] {
        (0..<60).map { .tab("Tab \($0)", active: $0 % 3 == 0 ? 9_000 + Double($0) : 1_000 - Double($0)) }
    }
    /// The ten of them used longest ago, the latest of those first: the last
    /// that aren't a third.
    private let oldest = [46, 47, 49, 50, 52, 53, 55, 56, 58, 59].map { "Tab \($0)" }

    private func titles(_ open: [ArcSidebar.Open]) -> [String] { open.map(\.item.title) }

    // MARK: - reading Arc

    /// Both ways Arc has named a space's containers, two profiles, a split
    /// and a tab group, pinned and open.
    private func reading() throws -> Data {
        try MadeUpArc.sidebar([
            .init(name: "Home", pinned: [.tab("Docs"), .split([.tab("Left"), .tab("Right")]), .folder("Trips", [.tab("Fjord"), .split([.tab("Map"), .tab("Ferry")])]),
                                         .group("Bills", [.tab("Power")])],
                  today: [.tab("News", active: 50), .group("Launch", [.tab("Plan"), .tab("Copy")]), .group(nil, [.tab("Loose")]),
                          .split([.tab("One"), .tab("Two")]), .folder("Kitchen", [.tab("Soup"), .folder("Sweet", [.tab("Cake")])]),
                          .tab("Docs"), .tab("Mail"), .tab("News", active: 70), .split([])]),
            .init(name: "Errands", labels: .strings, pinned: [.tab("Shop")], today: [.tab("Shoes", name: "Running shoes", created: 40)]),
            .init(name: "Office", profile: "Profile 1", today: [.tab("Board"), .tab("Mail")]),
        ], favourites: [("Default", ["Mail"]), ("Profile 1", ["Chat"])])
    }

    func testArcsTodayIsReadWithItsGroupsSplitsAndTimes() throws {
        let sidebar = try XCTUnwrap(Arc.parse(reading(), profile: nil))
        XCTAssertEqual(sidebar.spaces.map(\.name), ["Home", "Errands", "Office"])
        let home = sidebar.spaces[0]
        func page(_ title: String) -> ArcSidebar.Node { .item(.init(title: title, url: MadeUpArc.url(title))) }
        XCTAssertEqual(home.pinned, [
            page("Docs"), page("Left"), page("Right"),
            .folder(.init(title: "Trips", items: [page("Fjord"), page("Map"), page("Ferry")])),
            .folder(.init(title: "Bills", items: [page("Power")])),
        ], "a split's panes stand where the split stood")
        // Not Docs, pinned here, nor Mail, a favourite above it, and News once.
        XCTAssertEqual(titles(home.open), ["News", "Plan", "Copy", "Loose", "One", "Two", "Soup", "Cake"])
        XCTAssertEqual(home.open.map(\.group), [nil, "Launch", "Launch", nil, nil, nil, "Kitchen", "Kitchen"])
        XCTAssertEqual(home.open[0].used, Date(timeIntervalSinceReferenceDate: 70), "the last look at it")
        XCTAssertNil(home.open[1].used)
        XCTAssertEqual(home.older, [])

        let errands = sidebar.spaces[1]
        XCTAssertEqual(errands.pinned, [page("Shop")])
        XCTAssertEqual(titles(errands.open), ["Shoes"], "the older way of naming them")
        XCTAssertEqual(errands.open[0].item.name, "Running shoes")
        XCTAssertEqual(errands.open[0].used, Date(timeIntervalSinceReferenceDate: 40), "made, where no look is kept")
        // Mail is the other profile's favourite.
        XCTAssertEqual(titles(sidebar.spaces[2].open), ["Board", "Mail"])

        let count = SidebarCount(sidebar)
        XCTAssertEqual(count, SidebarCount(spaces: 3, pinned: 10, open: 11))
        XCTAssertEqual(count.said, "3 spaces, 10 pins, and 11 open tabs")
        XCTAssertEqual(SidebarCount(try XCTUnwrap(Arc.parse(reading(), profile: "Profile 1"))).said, "1 space, 1 pin, and 2 open tabs")
    }

    /// Arc can leave a container with one empty space beside the real one.
    /// Ahead of it, that was all that came.
    func testTheSpacesAreReadPastAContainerLeftEmpty() throws {
        let spaces: [MadeUpArc.Space] = [.init(name: "Home", pinned: [.tab("Docs")], today: [.tab("News")]), .init(name: "Errands")]
        let alone = try XCTUnwrap(Arc.parse(MadeUpArc.sidebar(spaces), profile: nil))
        XCTAssertEqual(alone.spaces.map(\.name), ["Home", "Errands"])
        let small: [String: Any] = ["littleBrowser": [String: Any]()]
        for (before, after) in [([small, MadeUpArc.stub], []), ([], [MadeUpArc.stub]), ([MadeUpArc.stub, small], [MadeUpArc.stub])] {
            XCTAssertEqual(try Arc.parse(MadeUpArc.sidebar(spaces, before: before, after: after), profile: nil), alone)
        }
        // No page in any of them: the one with your spaces, all the same.
        let bare: [MadeUpArc.Space] = [.init(name: "Home"), .init(name: "Errands")]
        XCTAssertEqual(try Arc.parse(MadeUpArc.sidebar(bare, before: [MadeUpArc.stub]), profile: nil)?.spaces.map(\.name), ["Home", "Errands"])
        // Nothing but the empty one: read as it stands.
        XCTAssertEqual(try Arc.parse(MadeUpArc.sidebar([], before: [MadeUpArc.stub]), profile: nil)?.spaces.map(\.name), ["Space"])
    }

    func testPastFiftyTheOnesUsedLastStayInTheirOrder() throws {
        let sidebar = try XCTUnwrap(Arc.parse(MadeUpArc.sidebar([.init(name: "Home", today: sixty)]), profile: nil))
        let home = sidebar.spaces[0]
        XCTAssertEqual(home.open.count, 50)
        XCTAssertEqual(titles(home.older), oldest)
        XCTAssertEqual(titles(home.open), (0..<60).map { "Tab \($0)" }.filter { !oldest.contains($0) }, "in Arc's order")
        XCTAssertEqual(SidebarCount(sidebar).said, "1 space and 60 open tabs, the 10 oldest archived")

        // No times at all: the first in the row, where Arc puts new ones.
        let plain = try XCTUnwrap(Arc.parse(MadeUpArc.sidebar([.init(name: "Home", today: (0..<52).map { .tab("Tab \($0)") })]), profile: nil))
        XCTAssertEqual(titles(plain.spaces[0].open), (0..<50).map { "Tab \($0)" })
        XCTAssertEqual(titles(plain.spaces[0].older), ["Tab 50", "Tab 51"])

        var pinsOnly = sidebar
        pinsOnly.leaveOpen()
        XCTAssertEqual(SidebarCount(pinsOnly).open, 0)
    }

    // MARK: - bringing them

    func testTheyComeAsleepInTheirSpaceAndTheOldestIntoTheArchive() async throws {
        try MadeUpArc.install(MadeUpArc.sidebar([
            .init(name: "Home", pinned: [.tab("Docs"), .folder("Trips", [.tab("Fjord")])], today: [.group("Launch", [.tab("Plan"), .tab("Copy")]), .tab("Docs")] + sixty),
            .init(name: "Errands", labels: .strings, pinned: [.tab("Shop")], today: [.tab("Shoes"), .tab("Mail")]),
        ], favourites: [("Default", ["Mail"])]))
        let source = try XCTUnwrap(MadeUpArc.source)
        XCTAssertEqual(source.arcCounts(profile: "Default"), SidebarCount(spaces: 2, pinned: 4, open: 63, older: 12))
        let browser = makeBrowser()
        browser.prefs.tabLife = .halfDay
        let haul = await bring(browser, source, profile: source.usual)

        XCTAssertEqual(haul.took, SidebarTook(spaces: 2, pins: 4, tabs: 0, open: 51, archived: 12))
        XCTAssertEqual(haul.took.said, "2 spaces, 4 pins, and 51 open tabs. 12 older in the Archive for 30 days")
        let record = try XCTUnwrap(ImportRecords.of("Arc"))
        XCTAssertEqual([record.spaces, record.pinned, record.tabs], [2, 4, 63], "pinned and open apart")

        XCTAssertEqual(browser.space.name, "Home")
        let open = browser.tabs.filter { $0.pin == nil && !$0.isBlank }
        XCTAssertEqual(open.count, 50)
        XCTAssertTrue(open.allSatisfy { $0.built == nil && $0.pending != nil }, "no page is made for one until it is gone to")
        XCTAssertTrue(browser.active?.isBlank == true, "nor does one load behind the welcome")
        XCTAssertEqual(Pins.defs(browser.spaceID).map(\.title), ["Mail", "Docs", "Fjord"])
        // Neither had a time: they are among the oldest.
        XCTAssertEqual(browser.archive.tabs.map(\.title), oldest + ["Plan", "Copy"])

        let errands = try XCTUnwrap(browser.spaces.last)
        let row = try XCTUnwrap(browser.parked[errands.id]?.tabs)
        XCTAssertEqual(row.filter { $0.pin == nil }.map(\.title), ["Shoes"], "Mail is a favourite there")
        XCTAssertNil(browser.parked[errands.id]?.active, "it opens on an empty tab beside them")

        // Arc's 12 hours, set up here too, count from now.
        browser.closeLeftAlone()
        XCTAssertEqual(browser.tabs.filter { $0.pin == nil && !$0.isBlank }.count, 50)

        // Again: nothing, not in the archive either.
        let again = await bring(browser, source, profile: source.usual)
        XCTAssertEqual(again.took, SidebarTook())
        XCTAssertEqual(browser.archive.tabs.count, 12)
        XCTAssertEqual(browser.tabs.filter { $0.pin == nil && !$0.isBlank }.count, 50)
        XCTAssertEqual(ImportRecords.of("Arc")?.tabs, 63)
    }

    func testAGroupInTodayIsATabGroup() async throws {
        try MadeUpArc.install(reading(), profiles: ["Default": "Personal", "Profile 1": "Work"])
        let source = try XCTUnwrap(MadeUpArc.source)
        let browser = makeBrowser()
        _ = await bring(browser, source, profile: nil)
        let row = browser.readRow(browser.spaceID)
        let names = Dictionary(uniqueKeysWithValues: (row.groups ?? []).map { ($0.id, $0.name) })
        let open = row.tabs.filter { $0.pin == nil }
        // The groups first, where the column draws them.
        XCTAssertEqual(open.map(\.title), ["Plan", "Copy", "Soup", "Cake", "News", "Loose", "One", "Two"])
        XCTAssertEqual(open.map { $0.groupID.flatMap { names[$0] } }, ["Launch", "Launch", "Kitchen", "Kitchen", nil, nil, nil, nil])
        // The other profile's go to its own space, straight into its files.
        let office = try XCTUnwrap(Spaces.read().first { $0.name == "Office" })
        XCTAssertNotEqual(office.profileID, browser.profileID)
        XCTAssertEqual(Session.read(space: office.id).tabs.filter { $0.pin == nil }.map(\.title), ["Board", "Mail"])
        XCTAssertEqual(Session.read(space: office.id).active, -1)
    }

    /// No history kept, or no room left: they stay tabs, and none is lost.
    func testWhatTheArchiveCantTakeStaysOpen() throws {
        let sidebar = try XCTUnwrap(Arc.parse(MadeUpArc.sidebar([.init(name: "Home", today: sixty)]), profile: nil))
        let browser = makeBrowser()
        browser.prefs.usesSpaces = true
        browser.prefs.keepsHistory = false
        XCTAssertEqual(browser.takeArc(sidebar), SidebarTook(spaces: 1, open: 60))
        XCTAssertTrue(browser.archive.tabs.isEmpty)
        // Kept again: they are open, so not archived as well.
        browser.prefs.keepsHistory = true
        XCTAssertEqual(browser.takeArc(sidebar), SidebarTook())
        XCTAssertTrue(browser.archive.tabs.isEmpty)
    }

    // MARK: - the archive

    private func opened(_ names: ClosedRange<Int>) -> [ArcSidebar.Open] {
        names.map { .init(item: .init(title: "Page \($0)", url: MadeUpArc.url("Page \($0)")), group: nil) }
    }

    func testTheArchiveTakesThemTogetherAndPushesNothingOut() {
        let name = "archive-test-\(UUID().uuidString).json"
        defer { try? FileManager.default.removeItem(at: Store.file(name)) }
        let archive = Archive(file: name)
        archive.add(MadeUpArc.url("Page 2"), title: "Here already", at: Date().addingTimeInterval(-86_400))
        let first = archive.take(opened(1...4))
        XCTAssertEqual(first.new, 3)
        XCTAssertEqual(first.left, [])
        XCTAssertEqual(archive.tabs.map(\.title), ["Page 1", "Page 3", "Page 4", "Here already"], "the latest first, and what was here keeps its days")
        XCTAssertEqual(archive.take(opened(1...4)).new, 0)

        let much = archive.take(opened(5...(Archive.cap + 3)))
        XCTAssertEqual(much.new, Archive.cap - 4)
        XCTAssertEqual(much.left.map(\.item.title), ["Page 501", "Page 502", "Page 503"], "no room: given back")
        XCTAssertTrue(archive.tabs.contains { $0.title == "Here already" })
        Disk.drain()
        XCTAssertEqual(Archive(file: name).tabs.map(\.title), archive.tabs.map(\.title), "in the same order from the file")
    }

    // MARK: - Dia

    func testDiasWindowsAreItsSpacesOpenTabs() throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("search-dia-open-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let file = scratch.appendingPathComponent("plain.db")
        try ImportSidebarsTests.makeDiaDatabase(at: file)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.path, &db), SQLITE_OK)
        // A second window in Home: a pinned page again, a named group with
        // two panes side by side, a group without a name; and sixty in Work.
        var sql = """
        CREATE TABLE tabs (id TEXT PRIMARY KEY, creation_date TEXT);
        INSERT INTO nodes VALUES (30, 'window', 'w2', NULL, 4, NULL, 'home'),
          (31, 'tab', 't8', 30, 0, NULL, 'home'), (32, 'content_pane', 'p9', 31, 0, NULL, 'home'),
          (33, 'group', 'g3', 30, 1, NULL, 'home'), (34, 'tab', 't9', 33, 0, NULL, 'home'),
          (35, 'content_pane', 'p10', 34, 0, NULL, 'home'), (36, 'content_pane', 'p11', 34, 1, NULL, 'home'),
          (37, 'group', 'g4', 30, 2, NULL, 'home'), (38, 'tab', 't10', 37, 0, NULL, 'home'), (39, 'content_pane', 'p12', 38, 0, NULL, 'home'),
          (40, 'window', 'w3', NULL, 5, NULL, 'work');
        INSERT INTO tab_groups VALUES ('g3', 'Launch'), ('g4', NULL);
        INSERT INTO content_panes VALUES ('p9', NULL), ('p10', NULL), ('p11', NULL), ('p12', NULL);
        INSERT INTO web_contents (content_pane_id, url, title) VALUES ('p9', 'https://docs.example.com/', 'Docs again'),
          ('p10', 'https://plan.example.com/', 'Plan'), ('p11', 'https://copy.example.com/', 'Copy'), ('p12', 'https://loose.example.com/', 'Loose');
        INSERT INTO tabs VALUES ('t7', '2026-10-14 07:32:24.443');
        """
        for i in 0..<60 {
            // The first ten are the oldest.
            sql += """
            INSERT INTO nodes VALUES (\(100 + i), 'tab', 'm\(i)', 40, \(i), NULL, 'work'), (\(200 + i), 'content_pane', 'q\(i)', \(100 + i), 0, NULL, 'work');
            INSERT INTO content_panes VALUES ('q\(i)', NULL);
            INSERT INTO web_contents (content_pane_id, url, title) VALUES ('q\(i)', 'https://many-\(i).example.com/', 'Many \(i)');
            INSERT INTO tabs VALUES ('m\(i)', '2026-10-\(i < 10 ? "01" : "20") 08:\(String(format: "%02d", i)):00.000');
            """
        }
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
        sqlite3_close(db)

        let spaces = try XCTUnwrap(DiaTabs.read(Data(contentsOf: file), profile: "Default"))
        XCTAssertEqual(titles(spaces[0].open), ["Open", "Plan", "Copy", "Loose"], "every window of the space, but no page pinned in it")
        XCTAssertEqual(spaces[0].open.map(\.group), [nil, "Launch", "Launch", nil])
        XCTAssertEqual(spaces[0].open[0].used?.timeIntervalSince1970, 1_791_963_144)
        XCTAssertEqual(titles(spaces[1].open), (10..<60).map { "Many \($0)" })
        XCTAssertEqual(titles(spaces[1].older), (0..<10).reversed().map { "Many \($0)" })
        XCTAssertEqual(SidebarCount(ArcSidebar(favorites: [], spaces: spaces)).said, "2 spaces, 6 pins, and 64 open tabs, the 10 oldest archived")
    }
}
