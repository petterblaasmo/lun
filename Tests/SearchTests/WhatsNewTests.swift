import AppKit
import XCTest
@testable import Search

/// The card after an update, for Lun's own versions (WhatsNew.swift): which
/// versions have one, what each says and offers, and who is shown it. Lun's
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
    private var favorites = false

    override func setUp() {
        super.setUp()
        suite = "com.lunbrowser.lun.test.whats-new-\(getpid())-\(UUID().uuidString)"
        store = UserDefaults(suiteName: suite)
        favorites = Shared.prefs.favorites
    }

    override func tearDown() {
        Shared.prefs.favorites = favorites
        store.removePersistentDomain(forName: suite)
        store = nil
        super.tearDown()
    }

    private func due(_ version: String, seen: String?, welcoming: Bool = false, testing: Bool = false) -> Bool {
        store.removeObject(forKey: WhatsNew.seenKey)
        if let seen { store.set(seen, forKey: WhatsNew.seenKey) }
        return WhatsNew.due(prefs: Shared.prefs, welcoming: welcoming, version: version, store: store, testing: testing)
    }

    private func release(_ version: String) throws -> WhatsNew.Release {
        try XCTUnwrap(WhatsNew.releases.first { $0.version == version }, version)
    }

    /// The checkout's root, for the files build.sh copies.
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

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

    // MARK: - what 0.1.6's card says

    func testTheNewestCardSaysWhatItsDesignSays() throws {
        let card = try release("0.1.6")
        XCTAssertTrue(card.says)
        XCTAssertEqual(card.headline, "A window that keeps nothing.")
        XCTAssertEqual(card.lead, "Private browsing now has a window of its own. Close it, and every page, cookie and search in it is gone.")
        XCTAssertEqual(card.features.map(\.title), ["Private windows", "Favorites", "A colour for each space"])
        XCTAssertEqual(card.features.map(\.symbol), ["eye.slash", "star.square.on.square", "paintpalette"])
        XCTAssertEqual(card.features[0].keys, ["⇧", "⌘", "N"])
        XCTAssertEqual(card.features[0].keys.joined() + card.features[0].line, "⇧⌘N, or Open in Private Window on any link")
        XCTAssertEqual(card.more, ["Folders in folders", "Clear history by the hour", "Share and AirDrop",
                                   "Previews on rows", "Passkeys on Meta"])
        // The full stop is the card's to add.
        XCTAssertTrue(card.more.allSatisfy { !$0.hasSuffix(".") })
    }

    func testEveryFeaturesSymbolIsTheMacs() {
        for release in WhatsNew.releases {
            for feature in release.features {
                XCTAssertNotNil(NSImage(systemSymbolName: feature.symbol, accessibilityDescription: nil),
                                "\(release.version): \(feature.symbol)")
            }
        }
    }

    // MARK: - the pills

    func testOnlyAFeatureWithSomethingToDoHasAPill() throws {
        let features = try release("0.1.6").features
        XCTAssertNil(features[0].action, "a private window is a key away, nothing to turn on")
        XCTAssertNotNil(features[1].action)
        XCTAssertNotNil(features[2].action)
    }

    func testTurnOnIsFavoritesOwnSwitch() throws {
        let action = try XCTUnwrap(try release("0.1.6").features[1].action)
        guard case .turnOn(let get, let set) = action else { return XCTFail("\(action)") }
        // Settings' own row for it, still there to turn off.
        let row = try XCTUnwrap(SettingsIndex.item("pins.favorites"))
        XCTAssertFalse(RetiredSettings.rows.contains(row.id))
        let prefs = Shared.prefs
        prefs.favorites = false
        XCTAssertFalse(get(prefs))
        set(prefs, !get(prefs))
        XCTAssertTrue(prefs.favorites, "Turn on turns Favorites on")
        XCTAssertTrue(get(prefs), "and the pill says it is on")
        set(prefs, !get(prefs))
        XCTAssertFalse(prefs.favorites, "and a second press off again")
    }

    func testChooseOpensTheSpacesColour() throws {
        let action = try XCTUnwrap(try release("0.1.6").features[2].action)
        guard case .open(let title, let opening) = action else { return XCTFail("\(action)") }
        XCTAssertEqual(title, "Choose")
        XCTAssertEqual(opening, .spaceColour)
    }

    func testOpeningPutsTheCardAway() {
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        browser.newsShowing = true
        // No window on screen: the popover is not shown, the card still goes.
        WhatsNew.open(.spaceColour, in: browser)
        XCTAssertFalse(browser.newsShowing)
    }

    // MARK: - the pictures

    func testThePicturesAreFoundOutsideTheApp() throws {
        // A test run's Bundle.main is xctest's: the checkout's are read.
        let folder = try XCTUnwrap(WhatsNew.pictures)
        XCTAssertEqual(folder.standardizedFileURL, root.appendingPathComponent("WhatsNew").standardizedFileURL)
        for release in WhatsNew.releases where release.says {
            for picture in [release.painting, release.hero] {
                let picture = try XCTUnwrap(picture, release.version)
                XCTAssertNotNil(WhatsNew.image(picture.light), picture.light)
                XCTAssertNotNil(WhatsNew.image(picture.dark), picture.dark)
            }
        }
        XCTAssertNil(WhatsNew.image("nothing-here.jpg"))
    }

    func testThePicturesAreSmallAndGoInTheApp() throws {
        let folder = root.appendingPathComponent("WhatsNew")
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        var bytes = 0
        for file in files {
            let size = try XCTUnwrap(try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(file).path)[.size] as? Int)
            XCTAssertLessThan(size, 60_000, file)
            bytes += size
        }
        XCTAssertLessThan(bytes, 150_000)
        let build = try String(contentsOf: root.appendingPathComponent("build.sh"), encoding: .utf8)
        XCTAssertTrue(build.contains("WhatsNew/"), "build.sh copies them into the app")
        let notices = try String(contentsOf: root.appendingPathComponent("THIRD_PARTY_NOTICES.md"), encoding: .utf8)
        XCTAssertTrue(notices.contains("Bridal Procession on the Hardangerfjord"))
        XCTAssertTrue(notices.contains("Winter Afternoon"))
    }

    // MARK: - who is shown it

    func testANewInstallIsNotShownTheCard() {
        XCTAssertFalse(due("0.1.6", seen: nil, welcoming: true))
        XCTAssertEqual(store.string(forKey: WhatsNew.seenKey), "0.1.6", "and this version counts as seen")
        XCTAssertFalse(WhatsNew.due(prefs: Shared.prefs, welcoming: false, version: "0.1.6", store: store, testing: false))
    }

    func testAnUpdateIsShownItOnceWhateverWasSeenLast() {
        // Nothing: every Lun before 0.1.4, which kept no version. 1.0.20:
        // a store upstream's Search wrote, a later number than any of Lun's.
        for seen in [nil, "0.1.2", "0.1.4", "1.0.20", "1.0.22"] {
            XCTAssertTrue(due("0.1.6", seen: seen), seen ?? "nothing")
            XCTAssertEqual(store.string(forKey: WhatsNew.seenKey), "0.1.6")
            XCTAssertFalse(WhatsNew.due(prefs: Shared.prefs, welcoming: false, version: "0.1.6", store: store, testing: false),
                           "once: \(seen ?? "nothing")")
        }
        XCTAssertFalse(due("0.1.6", seen: "0.1.6"))
    }

    func testAVersionWithNoCardShowsNone() {
        for version in ["0.1.5", "0.1.0", "1.0.20", "dev"] {
            XCTAssertFalse(due(version, seen: "0.1.2"), version)
            XCTAssertEqual(store.string(forKey: WhatsNew.seenKey), "0.1.2", "\(version) is not noted as seen")
        }
        XCTAssertFalse(due("0.1.6", seen: nil, testing: true), "nor a test world")
        XCTAssertNil(store.string(forKey: WhatsNew.seenKey))
    }

    func testACardWithNothingToSayIsNotShown() {
        // 0.1.4's was a card of switches, and they are gone.
        XCTAssertFalse(due("0.1.4", seen: "0.1.3"))
        XCTAssertEqual(store.string(forKey: WhatsNew.seenKey), "0.1.4", "seen all the same: it is not kept for later")
    }

    // MARK: - every change

    func testEveryChangePutsTheCardAwayForTheNotesTab() {
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        browser.newsShowing = true
        WhatsNew.everyChange(in: browser)
        XCTAssertFalse(browser.newsShowing)
        let tab = browser.pageTab(.notes)
        XCTAssertNotNil(tab)
        XCTAssertEqual(browser.activeID, tab?.id)
    }

    func testTheNotesAreTheChangelogNewestFirst() throws {
        // A test run's Bundle.main is xctest's: the checkout's is read.
        let file = try XCTUnwrap(WhatsNew.changelogFile)
        XCTAssertEqual(file.standardizedFileURL, root.appendingPathComponent("CHANGELOG.md").standardizedFileURL)
        let changes = ReleaseNotesPanel {}.changes
        let versions = changes.map(\.version)
        XCTAssertEqual(versions.first, "0.1.6")
        XCTAssertEqual(Array(versions.prefix(3)), ["0.1.6", "0.1.5", "0.1.4"])
        XCTAssertEqual(versions.last, "0.1.0")
        XCTAssertTrue(changes[0].items[0].hasPrefix("Private windows:"), changes[0].items[0])
        XCTAssertEqual(changes.last?.lead, ["The first Lun."])
        for version in changes { XCTAssertFalse(version.items.isEmpty, version.version) }
        let build = try String(contentsOf: root.appendingPathComponent("build.sh"), encoding: .utf8)
        XCTAssertTrue(build.contains("cp CHANGELOG.md \"$APP/Contents/Resources/\""), "build.sh copies it into the app")
    }

    func testUnreleasedIsLeftOutAndADateKept() {
        let changes = WhatsNew.changes(in: """
            # Changelog

            ## Unreleased

            - Not yet.

            ## 0.1.10 (1 December 2026)

            - Ten, with `code` and **bold**,
              on two lines.

            ## 0.1.9

            - Nine.
            """)
        XCTAssertEqual(changes.map(\.version), ["0.1.10", "0.1.9"])
        XCTAssertEqual(changes[0].date, "1 December 2026")
        XCTAssertNil(changes[1].date)
        XCTAssertEqual(changes[0].items, ["Ten, with `code` and **bold**, on two lines."])
    }

    func testCodeAndBoldAreSetAsSuch() {
        let line = WhatsNew.styled("Download `Lun-Intel.dmg`, **once**.")
        XCTAssertEqual(String(line.characters), "Download Lun-Intel.dmg, once.")
        let intents = line.runs.compactMap(\.inlinePresentationIntent)
        XCTAssertTrue(intents.contains(.code))
        XCTAssertTrue(intents.contains(.stronglyEmphasized))
    }
}
