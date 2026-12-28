import AppKit
import XCTest
@testable import Search

/// The welcome brings Arc's spaces and pins over: what its row says of them
/// before and after, and what is in the window once they came, through the
/// call Bring Over itself makes (Browser.bringOver).
@MainActor
final class WelcomeSpacesTests: XCTestCase {
    private var browsers: [Browser] = []
    private var undo: [() -> Void] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        // As a new install has them (RetiredSettings.fixed), and nothing
        // else asked for yet.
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
        for browser in browsers { browser.closeAll() }
        browsers.removeAll()
        // Favourites left behind are something in the empty space, which
        // then stays beside those the next test brings.
        Pins.forgetShared(of: Profile.personalID)
        for back in undo.reversed() { back() }
        undo.removeAll()
        if LikeArc.shared.before != nil { LikeArc.shared.undo(Shared.prefs) }
        MadeUpArc.remove()
        try? FileManager.default.removeItem(at: Chromium.base.appendingPathComponent("Dia"))
        try await Task.sleep(for: .milliseconds(200))
        try await super.tearDown()
    }

    private func makeBrowser() -> Browser {
        let browser = Browser(record: WindowRecord())
        let home = browser.homeSpaceID
        browsers.append(browser)
        // The spaces that come take the untouched home's place.
        undo.append { Profiles.shared.rehome(browser.profileID, to: home) }
        return browser
    }

    /// Brings over as the welcome does, and waits for all of it.
    private func bring(_ browser: Browser, _ source: ImportSource, profile: String?, _ kinds: Set<Haul.Kind> = [.spaces]) async -> Haul {
        let over = expectation(description: "brought over")
        var came: Haul?
        browser.bringOver([.init(source: source, profile: profile)], kinds, now: { _ in }, done: { came = $0; over.fulfill() })
        await fulfillment(of: [over], timeout: 20)
        return came ?? Haul(passwords: 0, bookmarks: 0, history: 0)
    }

    private func arc(_ spaces: [MadeUpArc.Space], favourites: [(profile: String, titles: [String])] = [],
                     profiles: [String: String] = ["Default": "Personal"], usual: String = "Default") throws -> ImportSource {
        try MadeUpArc.install(MadeUpArc.sidebar(spaces, favourites: favourites), profiles: profiles, usual: usual)
        return try XCTUnwrap(MadeUpArc.source)
    }

    /// A space's rows and folders as the column draws them.
    private func rows(_ space: Space) -> [String] {
        let pins = Pins.defs(space.id).filter { $0.listed == true }
        let titles = Dictionary(uniqueKeysWithValues: pins.map { ($0.id, $0.title) })
        return PinTree.lines(pins: pins.map { ($0.id, $0.folder) }, folders: PinFolders.folders(space.id)).map { line in
            let indent = String(repeating: "  ", count: line.depth)
            switch line {
            case .folder(let folder, _): return indent + folder.name + "/"
            case .pin(let id, _): return indent + (titles[id] ?? "?")
            case .item: return "?"
            }
        }
    }

    private func squares(_ space: Space) -> [String] {
        (Pins.shared(space.profileID) + Pins.defs(space.id)).filter { $0.listed != true }.map(\.title)
    }

    // MARK: - bringing

    func testBringOverBringsArcsSpacesWithTheirPinsAsRowsAndFolders() async throws {
        let source = try arc([
            .init(name: "Home", emoji: "🏠", pinned: [.tab("Docs"), .folder("Trips", [.tab("Fjord"), .folder("Food", [.tab("Soup")])]), .tab("News")]),
            .init(name: "Errands", labels: .strings, pinned: [.tab("Shop", name: "The shop")]),
        ], favourites: [("Default", ["Mail", "Calendar"])])
        let browser = makeBrowser()
        let home = browser.homeSpaceID
        let haul = await bring(browser, source, profile: source.usual, [.spaces, .bookmarks])

        XCTAssertEqual(haul.took, SidebarTook(spaces: 2, pins: 7, tabs: 0), "a favourite above both spaces is one")
        XCTAssertEqual(haul.said, "2 spaces and 7 pins · 1 bookmark")
        XCTAssertTrue(browser.prefs.usesSpaces)
        XCTAssertEqual(browser.spaces.map(\.name), ["Home", "Errands"])
        XCTAssertFalse(browser.spaces.contains { $0.id == home }, "the empty space there was gives way")
        XCTAssertEqual(browser.space.name, "Home", "what is behind the welcome is the first of them")
        XCTAssertEqual(rows(browser.spaces[0]), ["Docs", "Trips/", "  Fjord", "  Food/", "    Soup", "News"])
        XCTAssertEqual(rows(browser.spaces[1]), ["Shop"])
        XCTAssertEqual(Pins.defs(browser.spaces[1].id).last?.name, "The shop")
        XCTAssertEqual(browser.spaces.map(squares), [["Mail", "Calendar"], ["Mail", "Calendar"]])
        XCTAssertEqual(browser.spaces[0].symbol, "house")
        let record = try XCTUnwrap(ImportRecords.of("Arc"))
        XCTAssertEqual([record.spaces, record.pinned, record.bookmarks], [2, 7, 1])

        // Again, from anywhere: nothing twice.
        let again = await bring(browser, source, profile: source.usual)
        XCTAssertEqual(again.took, SidebarTook())
        XCTAssertEqual(again.said, "All here already")
        XCTAssertEqual(browser.spaces.count, 2)
    }

    /// One space in Arc is still a space: its name and picture stand at the
    /// top of the column, rather than its pins in a window without any.
    func testALoneSpaceComesAsTheSpaceItWas() async throws {
        let source = try arc([.init(name: "Studio", emoji: "🎨", pinned: [.tab("Board")])])
        let browser = makeBrowser()
        let haul = await bring(browser, source, profile: source.usual)
        XCTAssertEqual(haul.took, SidebarTook(spaces: 1, pins: 1, tabs: 0))
        XCTAssertTrue(browser.prefs.usesSpaces)
        XCTAssertEqual(browser.spaces.map(\.name), ["Studio"])
        XCTAssertEqual(browser.space.symbol, "paintpalette")
        XCTAssertEqual(rows(browser.spaces[0]), ["Board"])
    }

    /// The profile used most is the one brought, and its spaces are the ones
    /// behind the welcome, whichever folder Arc keeps it in.
    func testTheProfileBroughtIsTheWindowsOwn() async throws {
        let source = try arc([.init(name: "Home", pinned: [.tab("Docs")]), .init(name: "Office", profile: "Profile 1", pinned: [.tab("Board")])],
                             favourites: [("Default", ["Mail"]), ("Profile 1", ["Chat"])],
                             profiles: ["Default": "Personal", "Profile 1": "Work"], usual: "Profile 1")
        XCTAssertEqual(source.usual, "Profile 1")
        let browser = makeBrowser()
        _ = await bring(browser, source, profile: "Profile 1")
        XCTAssertEqual(browser.spaces.map(\.name), ["Office"])
        XCTAssertEqual(squares(browser.spaces[0]), ["Chat"])
        XCTAssertFalse(Profiles.shared.several, "one profile came, into the one there is")

        // The rest later, from the full page: the other profile is one of
        // its own, and Office isn't made a second time in it.
        let all = try XCTUnwrap(source.arcSidebar(profile: nil))
        let took = browser.takeArc(all, from: source, profile: nil)
        XCTAssertEqual(took, SidebarTook(spaces: 1, pins: 2, tabs: 0))
        XCTAssertEqual(browser.spaces.map(\.name), ["Office"])
        XCTAssertEqual(Spaces.read().filter { $0.profileID != browser.profileID }.map(\.name), ["Home"])
    }

    /// Dia's first profile is often "Profile 1", with no "Default" beside
    /// it: its spaces come into this window, not a profile made for them.
    func testAnOnlyProfileOfAnotherNameIsTheWindowsOwn() throws {
        let browser = makeBrowser()
        let root = Chromium.base.appendingPathComponent("Dia/User Data", isDirectory: true)
        let folder = root.appendingPathComponent("Profile 1", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: folder.appendingPathComponent("Bookmarks"))
        let source = try XCTUnwrap(ImportSource.installed().first { $0.name == "Dia" })
        XCTAssertEqual(source.firstProfile, "Profile 1")
        browser.takeArc(ArcSidebar(favorites: [], spaces: [
            .init(name: "Day", symbol: "house", profile: "Profile 1", pinned: [], favorites: []),
            .init(name: "Night", symbol: "house", profile: "Profile 1", pinned: [], favorites: []),
        ]), from: source)
        XCTAssertEqual(browser.spaces.map(\.name), ["Day", "Night"])
        XCTAssertFalse(Profiles.shared.several)
    }

    /// macOS asked for Dia's key and told no: said, and nothing else stops.
    func testARefusedKeyIsSaid() async throws {
        let root = Chromium.base.appendingPathComponent("Dia/User Data", isDirectory: true)
        let folder = root.appendingPathComponent("Default", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{\"roots\":{}}".utf8).write(to: folder.appendingPathComponent("Bookmarks"))
        try Data(repeating: 1, count: 4096).write(to: folder.appendingPathComponent("tabs.db"))
        // A key of its own, so no other test's answer stands in for this one.
        let source = ImportSource.chromium(.init(name: "Dia", folder: "Dia/User Data", service: UUID().uuidString, account: "Dia", app: "Dia.app"))
        XCTAssertTrue(source.hasSidebar)
        let browser = makeBrowser()
        let haul = await bring(browser, source, profile: "Default", [.spaces, .history])
        XCTAssertEqual(haul.lines[.spaces]?.stage, .refused)
        XCTAssertEqual(haul.said(.spaces), "not brought over")
        XCTAssertEqual(haul.lines[.history]?.stage, .here)
        XCTAssertEqual(haul.troubles.count, 1)
        XCTAssertTrue(haul.troubles[0].hasPrefix("Dia's spaces: macOS didn't hand over the key."), haul.troubles[0])
        XCTAssertFalse(browser.prefs.usesSpaces, "nothing came, so nothing is turned on")
    }

    // MARK: - Set Up Like Arc, the page after

    func testUndoingSetUpLikeArcLeavesTheSpacesThatCame() async throws {
        for setsUpFirst in [false, true] {
            let source = try arc([.init(name: "Home", pinned: [.tab("Docs")]), .init(name: "Errands", pinned: [.tab("Shop")])],
                                 favourites: [("Default", ["Mail"])])
            let prefs = Shared.prefs
            prefs.usesSpaces = false
            let browser = makeBrowser()
            if setsUpFirst { LikeArc.shared.setUp(prefs) }
            _ = await bring(browser, source, profile: source.usual)
            if !setsUpFirst {
                XCTAssertFalse(LikeArc.shared.setUp(prefs).contains("Spaces"), "they are on by then")
            }
            // Its Favorites are gathered on the next turn of the run loop.
            try await Task.sleep(for: .milliseconds(100))
            LikeArc.shared.undo(prefs)
            try await Task.sleep(for: .milliseconds(100))
            XCTAssertTrue(prefs.usesSpaces, "set up first: \(setsUpFirst)")
            XCTAssertEqual(prefs.tabLife, .never, "the rest is as it was")
            XCTAssertEqual(browser.spaces.map(\.name), ["Home", "Errands"])
            XCTAssertEqual(browser.spaces.map(rows), [["Docs"], ["Shop"]])
            XCTAssertEqual(browser.spaces.map(squares), [["Mail"], ["Mail"]], "a favourite is in every space still")
            Profiles.shared.rehome(browser.profileID, to: Space.firstID)
            browser.closeAll()
            browsers.removeAll()
            TestWorld.reset(after: nil)
            Pins.forgetShared(of: Profile.personalID)
            prefs.listsPins = true
            prefs.pinFolders = true
            Store.settings.removeObject(forKey: "import.records")
        }
    }

    // MARK: - what the row says

    private func find(_ name: String, asksKey: Bool = false, profiles: [String] = ["Default"], counts: [String: SidebarCount]? = nil) -> WelcomeFind {
        var find = WelcomeFind(id: name, name: name, keepsSpaces: true, asksKey: asksKey, several: profiles.count > 1)
        if let counts {
            find.took(.init(profiles: profiles.map { .init(id: $0, name: $0 == "Default" ? "Personal" : $0) }, usual: profiles[0], counts: counts))
        }
        return find
    }

    func testTheRowSaysWhatIsThere() {
        let some = SidebarCount(spaces: 3, pinned: 24), one = SidebarCount(spaces: 1, pinned: 1)
        XCTAssertEqual(WelcomeFind.lines([find("Arc")], alone: true), ["Counting…"])
        XCTAssertEqual(WelcomeFind.lines([find("Arc", counts: ["": some, "Default": some])], alone: true), ["3 spaces and 24 pins."])
        XCTAssertEqual(WelcomeFind.lines([find("Arc", counts: ["": one, "Default": one])], alone: true), ["1 space and 1 pin."])
        // More than one browser: whose they are.
        XCTAssertEqual(WelcomeFind.lines([find("Arc", counts: ["": some, "Default": some])], alone: false), ["3 spaces and 24 pins from Arc."])
        XCTAssertEqual(WelcomeFind.lines([find("Arc", counts: ["": some, "Default": some]), find("Zen", counts: ["": one, "Default": one])], alone: false),
                       ["4 spaces and 25 pins from Arc and Zen."])
        // Dia's aren't counted before its key is handed over.
        let dia = find("Dia", asksKey: true, counts: ["": one, "Default": one])
        XCTAssertEqual(WelcomeFind.lines([dia], alone: true), ["Its spaces, pins and open tabs, read with Dia's key."])
        XCTAssertEqual(WelcomeFind.lines([find("Arc", counts: ["": some, "Default": some]), dia], alone: false),
                       ["3 spaces and 24 pins from Arc.", "Dia's too, read with its key."])
        // Nothing there, or nothing readable.
        let none = find("Zen", counts: [:])
        XCTAssertEqual(WelcomeFind.lines([none], alone: true), ["No spaces found in Zen."])
        XCTAssertFalse(none.bringsSpaces)
        XCTAssertEqual(WelcomeFind.lines([find("Arc", counts: ["": some, "Default": some])], alone: true, took: SidebarTook(spaces: 3, pins: 24)),
                       ["3 spaces and 24 pins."])
        // Its open tabs with them, and where the oldest of very many go.
        let open = SidebarCount(spaces: 3, pinned: 24, open: 23), many = SidebarCount(spaces: 3, pinned: 24, open: 60, older: 10)
        XCTAssertEqual(WelcomeFind.lines([find("Arc", counts: ["": open, "Default": open])], alone: true), ["3 spaces, 24 pins, and 23 open tabs."])
        XCTAssertEqual(WelcomeFind.lines([find("Arc", counts: ["": many, "Default": many])], alone: true),
                       ["3 spaces, 24 pins, and 60 open tabs, the 10 oldest archived."])
        XCTAssertEqual(WelcomeFind.lines([find("Arc", counts: ["": many, "Default": many])], alone: true,
                                         took: SidebarTook(spaces: 3, pins: 24, open: 50, archived: 10)),
                       ["3 spaces, 24 pins, and 50 open tabs. 10 older in Archived Tabs for 30 days."])
        // And Arc's Boosts, which are no profile's.
        var arc = find("Arc")
        arc.took(.init(profiles: [.init(id: "Default", name: "Personal")], usual: "Default", counts: ["": open, "Default": open], boosts: 4))
        XCTAssertEqual(WelcomeFind.lines([arc], alone: true), ["3 spaces, 24 pins, and 23 open tabs. And 4 Boosts."])
        XCTAssertEqual(WelcomeFind.lines([arc], alone: true, took: SidebarTook(spaces: 3, pins: 24, open: 23, boosts: 1)),
                       ["3 spaces, 24 pins, and 23 open tabs. And 1 Boost."])
        XCTAssertEqual(WelcomeFind.lines([arc], alone: true, took: SidebarTook(boosts: 4)), ["4 Boosts."])
        arc.took(.init(boosts: 4))
        XCTAssertTrue(arc.bringsSpaces, "with nothing else to bring")
        XCTAssertEqual(WelcomeFind.lines([arc], alone: true), ["No spaces found in Arc. And 4 Boosts."])
    }

    /// Boosts that can't be read are said, and hold nothing back.
    func testTheSpacesComeThoughTheBoostsCantBeRead() async throws {
        let source = try arc([.init(name: "Home", pinned: [.tab("Docs")])])
        try FileManager.default.createDirectory(at: ArcBoosts.folder, withIntermediateDirectories: true)
        undo.append { try? FileManager.default.removeItem(at: Chromium.base.appendingPathComponent("firestore")) }
        try Data("no database".utf8).write(to: ArcBoosts.folder.appendingPathComponent("CURRENT"))
        let browser = makeBrowser()
        let haul = await bring(browser, source, profile: source.usual)
        XCTAssertEqual(haul.said, "1 space and 1 pin\nArc's Boosts: nothing readable.")
        XCTAssertEqual(haul.lines[.spaces]?.stage, .here)
        XCTAssertEqual(browser.spaces.map(\.name), ["Home"])
    }

    /// Nothing is left behind unsaid, and the lines are as many before the
    /// numbers are there as after, so nothing jumps.
    func testTheRowSaysWhatItsOtherProfilesHold() {
        let folders = ["Default", "Work", "Old"]
        let counts: [String: SidebarCount] = ["": .init(spaces: 5, pinned: 30), "Default": .init(spaces: 3, pinned: 24), "Work": .init(spaces: 2, pinned: 6)]
        var arc = find("Arc", profiles: folders, counts: counts)
        XCTAssertEqual(WelcomeFind.lines([find("Arc", profiles: folders)], alone: true), ["Counting…", "Looking in the other profiles…"])
        XCTAssertEqual(WelcomeFind.lines([arc], alone: true), ["3 spaces and 24 pins.", "2 more spaces in its other profiles."])
        XCTAssertEqual(WelcomeFind.lines([arc], alone: false).last, "2 more spaces in Arc's other profiles.")
        // Brought over, its tile and its pop-up are done with: where to go on.
        XCTAssertEqual(WelcomeFind.lines([arc], alone: true, took: SidebarTook(spaces: 3, pins: 24)),
                       ["3 spaces and 24 pins.", "2 more spaces in its other profiles: File › Import from Another Browser…"])
        XCTAssertEqual(arc.shows, "Most recent: Personal")
        XCTAssertEqual(arc.profile, "Default")
        arc.chosen = "Work"
        XCTAssertEqual(arc.shows, "Work")
        XCTAssertEqual(WelcomeFind.lines([arc], alone: true), ["2 spaces and 6 pins.", "3 more spaces in its other profiles."])
        arc.chosen = "Old"
        XCTAssertEqual(WelcomeFind.lines([arc], alone: true), ["None in this profile.", "5 more spaces in its other profiles."])
        XCTAssertFalse(arc.bringsSpaces)
        arc.chosen = ""
        XCTAssertNil(arc.profile, "every one")
        XCTAssertEqual(arc.shows, "All profiles")
        XCTAssertEqual(WelcomeFind.lines([arc], alone: true), ["5 spaces and 30 pins.", "Profiles stay apart. Bookmarks and history are put together."])
        XCTAssertEqual(WelcomeFind.lines([arc], alone: true, took: SidebarTook(spaces: 5, pins: 30)),
                       ["5 spaces and 30 pins.", "The other profiles' spaces are in File › Profile."], "they aren't in this window")
        let lone = find("Arc", profiles: folders, counts: ["": .init(spaces: 1), "Default": .init(spaces: 1)])
        XCTAssertEqual(WelcomeFind.lines([lone], alone: true).last, "No more spaces in the other profiles.")
        var all = lone
        all.chosen = ""
        XCTAssertEqual(WelcomeFind.lines([all], alone: true, took: SidebarTook(spaces: 1)).last,
                       "Profiles stay apart. Bookmarks and history are put together.", "one profile has them all")
        // Dia's can't be counted, only said to be there.
        let dia = find("Dia", asksKey: true, profiles: ["Default", "Work"], counts: ["": .init(spaces: 2), "Default": .init(spaces: 1), "Work": .init(spaces: 1)])
        XCTAssertEqual(WelcomeFind.lines([dia], alone: true).last, "More spaces in its other profiles.")
        XCTAssertEqual(WelcomeFind.lines([dia], alone: true, took: SidebarTook(spaces: 1)).last,
                       "More spaces in its other profiles: File › Import from Another Browser…")
    }

    /// What the page reads of a made-up Arc: known at once from its files,
    /// then its names and numbers.
    func testAnArcIsFoundWithItsProfilesAndCounts() throws {
        let source = try arc([.init(name: "Home", pinned: [.tab("Docs"), .folder("Trips", [.tab("Fjord")])]), .init(name: "Office", profile: "Profile 1", pinned: [.tab("Board")])],
                             favourites: [("Default", ["Mail"])], profiles: ["Default": "Personal", "Profile 1": "Work"])
        var find = WelcomeFind(source)
        XCTAssertTrue(find.keepsSpaces && find.several && !find.asksKey)
        find.took(.init(source))
        XCTAssertEqual(find.profiles.map(\.name), ["Personal", "Work"])
        XCTAssertEqual(WelcomeFind.lines([find], alone: true), ["1 space and 3 pins.", "1 more space in its other profiles."])
        MadeUpArc.remove()
        XCTAssertFalse(source.hasSidebar)
    }
}
