import XCTest
@testable import Search

/// The card after an update, for Lun's own versions (WhatsNew.swift): which
/// versions have one, which switches each lists, and who is shown it. Lun's
/// numbers (0.1.x) are lower than upstream's (1.0.x), so nothing here may
/// rest on one of theirs being the earlier.
@MainActor
final class WhatsNewTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private var suite = ""
    private var store: UserDefaults!
    private var asksFirst = SyncDefault.asksFirst
    private var was: (handoff: Bool, tiles: Bool, line: Bool, sidebar: Bool, icons: Bool, address: Bool, bar: Bool, captures: Bool,
                      place: AddressPlace)!

    override func setUp() {
        super.setUp()
        suite = "com.lunbrowser.lun.test.whats-new-\(getpid())-\(UUID().uuidString)"
        store = UserDefaults(suiteName: suite)
        asksFirst = SyncDefault.asksFirst
        SyncDefault.asksFirst = true
        let prefs = Shared.prefs
        was = (prefs.handoff, prefs.homeTiles, prefs.showsLoadingLine, prefs.sidebar, prefs.sideIcons,
               prefs.addressLine, prefs.bookmarksBar, prefs.capturesPages, prefs.addressPlace)
        prefs.handoff = false
        prefs.homeTiles = false
        prefs.showsLoadingLine = false
    }

    override func tearDown() {
        let prefs = Shared.prefs
        prefs.handoff = was.handoff
        prefs.homeTiles = was.tiles
        prefs.showsLoadingLine = was.line
        prefs.sidebar = was.sidebar
        prefs.sideIcons = was.icons
        prefs.addressLine = was.address
        prefs.bookmarksBar = was.bar
        prefs.capturesPages = was.captures
        prefs.addressPlace = was.place
        SyncDefault.asksFirst = asksFirst
        store.removePersistentDomain(forName: suite)
        store = nil
        super.tearDown()
    }

    /// Every switch a card can list, with its row in Settings.
    private let rows = [
        "Sync with iCloud": "icloud", "Handoff to your iPhone": "handoff",
        "Full screen stays on this desktop": "fullscreen.inPlace", "Address bar above the page": "address.place",
        "Refuse cookie banners": "privacy.cookieBanners",
        "Site tiles on a new tab": "home.tiles", "Loading line along the page's top": "fold.loadingLine",
        "Double click to rename": "tabs.clickRenames", "Return takes the top suggestion": "field.top",
        "Show screenshots in Downloads": "downloads.screenshots", "Animate downloads": "motion.downloads",
        "Copy captures only": "pages.capture.copyOnly", "Move and resize with Hide Elements": "hiding.shapes",
        "Controls over a page in Split View": "split.controls", "Icons only on the bookmarks bar": "bookmarks.iconsOnly",
        "Favorites": "pins.favorites", "Pinned squares in colour": "pins.colour",
        "Switching tabs by key leaves out pinned tabs": "tabs.switcherLeavesOutPins",
        "Close the window with its last page": "tabs.closeWindow",
        "⌘W closes the tab under the address field": "field.closesTab",
    ]

    /// The switches a card can list: the leading ones, and those a version
    /// with a card added.
    private var offered: [WhatsNew.Toggle] {
        WhatsNew.toggles.filter { toggle in toggle.lead || WhatsNew.releases.contains { $0.version == toggle.since } }
    }

    private func titles(_ version: String) -> (first: [String], earlier: [String]) {
        let rows = WhatsNew.rows(for: WhatsNew.Release(version: version), prefs: Shared.prefs)
        return ((rows.leading + rows.own).map(\.title), rows.earlier.map(\.title))
    }

    private func due(_ version: String, seen: String?, welcoming: Bool = false, testing: Bool = false) -> Bool {
        store.removeObject(forKey: WhatsNew.seenKey)
        if let seen { store.set(seen, forKey: WhatsNew.seenKey) }
        return WhatsNew.due(prefs: Shared.prefs, welcoming: welcoming, version: version, store: store, testing: testing)
    }

    // MARK: - the versions

    func testTheCardsAreLunsVersionsNewestFirst() {
        let versions = WhatsNew.releases.map(\.version)
        XCTAssertEqual(versions, ["0.1.6", "0.1.4", "0.1.3", "0.1.2", "0.1.1"])
        for (newer, older) in zip(versions, versions.dropFirst()) {
            XCTAssertTrue(WhatsNew.older(older, than: newer), "\(older) before \(newer)")
        }
        XCTAssertTrue(WhatsNew.older("0.1.9", than: "0.1.10"))
        // Why nothing may ask which of a Lun and an upstream version is later.
        XCTAssertTrue(WhatsNew.older("0.1.4", than: "1.0.4"))
    }

    func testNoCardListsASwitchNumberedAsUpstreams() {
        let lun = Set(offered.map(\.title))
        XCTAssertEqual(lun, Set(rows.keys), "a switch added to the card gets its row here")
        XCTAssertTrue(offered.allSatisfy { $0.since.hasPrefix("0.") }, "\(offered.map(\.since))")
        for release in WhatsNew.releases {
            let listed = titles(release.version)
            XCTAssertTrue(Set(listed.first + listed.earlier).isSubset(of: lun), release.version)
        }
    }

    // MARK: - the switches

    func testEverySwitchOnACardStillHasItsRowInSettings() throws {
        let fixed = Set(RetiredSettings.fixed.map(\.key) + RetiredSettings.keys)
        for toggle in offered {
            let id = try XCTUnwrap(rows[toggle.title], toggle.title)
            let item = try XCTUnwrap(SettingsIndex.item(id), "\(toggle.title) has no row")
            XCTAssertFalse(RetiredSettings.rows.contains(id), "\(toggle.title) is retired")
            XCTAssertFalse(RetiredSettings.offers.contains(toggle.title), toggle.title)
            XCTAssertTrue(fixed.isDisjoint(with: item.keys), "\(toggle.title) is fixed")
        }
        XCTAssertFalse(offered.contains { $0.title == "Always show the downloads button" })
    }

    func testASwitchIsOnTheCardOnlyWhereItsRowApplies() throws {
        let prefs = Shared.prefs
        // Titles in the column and an address bar; then the tabs across the
        // top; then a column of icons, no bookmarks bar and no Capture.
        let worlds: [(sidebar: Bool, icons: Bool, address: Bool, bar: Bool, captures: Bool)] = [
            (true, false, true, true, true), (false, false, true, true, true), (true, true, false, false, false),
        ]
        for world in worlds {
            prefs.sidebar = world.sidebar
            prefs.sideIcons = world.icons
            prefs.addressLine = world.address
            prefs.bookmarksBar = world.bar
            prefs.capturesPages = world.captures
            // Sync with iCloud has a rule of its own (SyncDefaultTests).
            for toggle in offered where toggle.title != "Sync with iCloud" {
                let item = try XCTUnwrap(SettingsIndex.item(try XCTUnwrap(rows[toggle.title])))
                XCTAssertEqual(toggle.shown(prefs), SettingsIndex.applies(item, prefs), "\(toggle.title) in \(world)")
            }
        }
    }

    func testEachVersionsCardListsWhatItAdded() {
        let prefs = Shared.prefs
        prefs.sidebar = true
        prefs.sideIcons = false
        prefs.addressLine = true
        // 0.1.3, for whoever comes from 0.1.2: its three, under Handoff.
        let third = titles("0.1.3")
        XCTAssertEqual(third.first, ["Handoff to your iPhone", "Full screen stays on this desktop",
                                     "Address bar above the page", "Refuse cookie banners"])
        XCTAssertTrue(third.earlier.contains("Site tiles on a new tab"))
        XCTAssertTrue(third.earlier.contains("Loading line along the page's top"))
        XCTAssertTrue(Set(third.earlier).isDisjoint(with: third.first))
        // 0.1.2's own, on or off.
        prefs.homeTiles = true
        let second = titles("0.1.2")
        XCTAssertTrue(second.first.contains("Site tiles on a new tab"))
        XCTAssertTrue(second.first.contains("Double click to rename"))
        XCTAssertEqual(second.earlier, [], "nothing came before 0.1.2's")
        // 0.1.1 added none.
        XCTAssertEqual(titles("0.1.1").first, ["Handoff to your iPhone"])
        XCTAssertEqual(titles("0.1.1").earlier, [])
    }

    func testSkippedVersionsAreOfferedUnderEarlier() {
        let prefs = Shared.prefs
        prefs.sidebar = true
        prefs.addressLine = true
        prefs.addressPlace = .side
        // 0.1.4's one switch is Sync with iCloud, not offered for now: the
        // card is Handoff and what 0.1.3 and 0.1.2 added, still off.
        var fourth = titles("0.1.4")
        XCTAssertEqual(fourth.first, ["Handoff to your iPhone"])
        XCTAssertTrue(fourth.earlier.contains("Address bar above the page"))
        XCTAssertTrue(fourth.earlier.contains("Site tiles on a new tab"))
        XCTAssertTrue(fourth.earlier.contains("Loading line along the page's top"))
        XCTAssertFalse((fourth.first + fourth.earlier).contains("Sync with iCloud"))
        // One turned on since is not asked about again.
        prefs.homeTiles = true
        prefs.handoff = true
        fourth = titles("0.1.4")
        XCTAssertEqual(fourth.first, [])
        XCTAssertFalse(fourth.earlier.contains("Site tiles on a new tab"))
        XCTAssertTrue(fourth.earlier.contains("Loading line along the page's top"))
    }

    // MARK: - who is shown it

    func testANewInstallIsNotShownTheCard() {
        XCTAssertFalse(due("0.1.4", seen: nil, welcoming: true))
        XCTAssertEqual(store.string(forKey: WhatsNew.seenKey), "0.1.4", "and this version counts as seen")
        XCTAssertFalse(WhatsNew.due(prefs: Shared.prefs, welcoming: false, version: "0.1.4", store: store, testing: false))
    }

    func testAnUpdateIsShownItOnceWhateverWasSeenLast() {
        // Nothing: every Lun before 0.1.4, which kept no version. 1.0.20:
        // a store upstream's Search wrote, a later number than any of Lun's.
        for seen in [nil, "0.1.2", "0.1.3", "1.0.20", "1.0.22"] {
            XCTAssertTrue(due("0.1.4", seen: seen), seen ?? "nothing")
            XCTAssertEqual(store.string(forKey: WhatsNew.seenKey), "0.1.4")
            XCTAssertFalse(WhatsNew.due(prefs: Shared.prefs, welcoming: false, version: "0.1.4", store: store, testing: false),
                           "once: \(seen ?? "nothing")")
        }
        XCTAssertFalse(due("0.1.4", seen: "0.1.4"))
        XCTAssertTrue(due("0.1.3", seen: "0.1.2"))
    }

    func testAVersionWithNoCardShowsNone() {
        for version in ["0.1.5", "0.1.0", "1.0.20", "dev"] {
            XCTAssertFalse(due(version, seen: "0.1.2"), version)
            XCTAssertEqual(store.string(forKey: WhatsNew.seenKey), "0.1.2", "\(version) is not noted as seen")
        }
        XCTAssertFalse(due("0.1.4", seen: nil, testing: true), "nor a test world")
        XCTAssertNil(store.string(forKey: WhatsNew.seenKey))
    }

    func testACardWithNothingToListIsNotShown() {
        // 0.1.1 added no switch and nothing came before it: only Handoff.
        XCTAssertTrue(due("0.1.1", seen: nil))
        Shared.prefs.handoff = true
        XCTAssertFalse(due("0.1.1", seen: nil))
        XCTAssertEqual(store.string(forKey: WhatsNew.seenKey), "0.1.1", "seen all the same: it is not kept for later")
    }

    // MARK: - the version's notes

    func testEverythingThatsNewLeadsToLunsNotesForTheVersion() {
        for release in WhatsNew.releases {
            XCTAssertEqual(WhatsNew.notes(release)?.absoluteString,
                           "https://github.com/petterblaasmo/lun/releases/tag/v\(release.version)")
        }
    }
}
