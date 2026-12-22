import AppKit
import SwiftUI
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

    func testEveryVersionOfLunHasACardNewestFirst() {
        let versions = WhatsNew.releases.map(\.version)
        XCTAssertEqual(versions, ["0.6.9", "0.6.8", "0.6.7", "0.6.6", "0.6.5", "0.6.4", "0.6.3", "0.6.2", "0.6.1", "0.6.0", "0.5.3", "0.5.2", "0.5.1", "0.5.0", "0.4.11", "0.4.10", "0.4.9", "0.4.8", "0.4.7", "0.4.6", "0.4.5", "0.4.4", "0.4.3", "0.4.2", "0.4.1", "0.4.0", "0.3.11", "0.3.10", "0.3.9", "0.3.8", "0.3.7", "0.3.6", "0.3.5", "0.3.4", "0.3.3", "0.3.2", "0.3.1", "0.3.0", "0.2.2", "0.2.1", "0.2.0", "0.1.13", "0.1.12", "0.1.11", "0.1.10", "0.1.9", "0.1.8", "0.1.7", "0.1.6", "0.1.5", "0.1.4", "0.1.3", "0.1.2", "0.1.1", "0.1.0"])
        for (newer, older) in zip(versions, versions.dropFirst()) {
            XCTAssertTrue(WhatsNew.older(older, than: newer), "\(older) before \(newer)")
        }
        XCTAssertTrue(WhatsNew.older("0.1.9", than: "0.1.10"))
        // Why nothing may ask which of a Lun and an upstream version is later.
        XCTAssertTrue(WhatsNew.older("0.1.4", than: "1.0.4"))
    }

    func testEveryVersionSaysSomething() {
        for release in WhatsNew.releases {
            let v = release.version
            XCTAssertTrue(release.says, v)
            XCTAssertTrue(release.headline.hasSuffix("."), "\(v): a short sentence")
            XCTAssertLessThanOrEqual(release.headline.count, 32, v)
            XCTAssertFalse(release.lead.isEmpty, v)
            XCTAssertLessThanOrEqual(release.lead.count, 130, "\(v): one or two lines")
            XCTAssertEqual(release.features.count, 3, v)
            for feature in release.features {
                XCTAssertFalse(feature.title.isEmpty, v)
                XCTAssertFalse(feature.line.isEmpty, v)
                XCTAssertFalse(feature.line.hasSuffix("."), "\(v): \(feature.title)")
            }
            XCTAssertFalse(release.more.isEmpty, v)
            // The full stop is the card's to add.
            XCTAssertTrue(release.more.allSatisfy { !$0.hasSuffix(".") }, v)
            // A chip is one line: wider than the card's text, it ran out of
            // the card (0.4.2's).
            let room = WhatsNewCard.width - 2 * WhatsNewCard.side
            for item in release.more {
                let wide = (item as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12.5)]).width + 20
                XCTAssertLessThanOrEqual(wide, room, "\(v): \(item)")
            }
        }
    }

    func testEachVersionsDateAsItCameOut() {
        XCTAssertEqual(WhatsNew.releases.map(\.date),
                       ["22 December", "21 December", "21 December", "21 December", "19 December", "19 December", "18 December", "17 December", "17 December", "16 December", "16 December", "16 December", "14 December", "14 December", "13 December", "13 December", "11 December", "10 December", "10 December", "9 December", "9 December", "9 December", "9 December", "8 December", "7 December", "7 December", "7 December", "7 December", "6 December", "6 December", "6 December", "6 December", "6 December", "6 December", "5 December", "5 December", "4 December", "4 December", "4 December", "4 December", "4 December", "3 December", "3 December", "3 December", "2 December", "2 December", "1 December", "1 December", "30 November", "29 November", "29 November", "28 November", "28 November", "26 November", nil])
    }

    func testTheMockedUpCardsSayWhatTheMockupSays() throws {
        XCTAssertEqual(try release("0.1.5").headline, "Your settings, anywhere.")
        XCTAssertEqual(try release("0.1.4").headline, "On every Mac.")
        XCTAssertEqual(try release("0.1.4").features.map(\.title), ["Intel Macs", "Sync with iCloud", "Downloads, always in reach"])
    }

    // MARK: - what 0.1.6's card says

    func testTheNewestCardSaysWhatItsDesignSays() throws {
        let card = try release("0.1.6")
        XCTAssertEqual(card.headline, "A window that keeps nothing.")
        XCTAssertEqual(card.lead, "Private browsing now has a window of its own. Close it, and every page, cookie and search in it is gone.")
        XCTAssertEqual(card.features.map(\.title), ["Private windows", "Favorites", "A colour for each space"])
        XCTAssertEqual(card.features.map(\.symbol), ["eye.slash", "star.square.on.square", "paintpalette"])
        XCTAssertEqual(card.features[0].keys, ["⇧", "⌘", "N"])
        XCTAssertEqual(card.features[0].keys.joined() + card.features[0].line, "⇧⌘N, or Open in Private Window on any link")
        XCTAssertEqual(card.more, ["Folders in folders", "Clear history by the hour", "Share and AirDrop",
                                   "Previews on rows", "Passkeys on Meta"])
    }

    func testEveryFeaturesSymbolIsTheMacs() {
        for release in WhatsNew.releases {
            for feature in release.features {
                XCTAssertNotNil(NSImage(systemSymbolName: feature.symbol, accessibilityDescription: nil),
                                "\(release.version): \(feature.symbol)")
            }
        }
    }

    // MARK: - stepping through the versions

    func testStepsGoBackAndForthAndStopAtTheEnds() {
        var version = "0.6.9"
        XCTAssertNil(WhatsNew.step(from: version, back: false), "nothing newer than the newest")
        var seen = [version]
        while let older = WhatsNew.step(from: version, back: true) {
            version = older.version
            seen.append(version)
        }
        XCTAssertEqual(seen, WhatsNew.releases.map(\.version), "‹ goes down every version")
        XCTAssertEqual(version, "0.1.0")
        XCTAssertNil(WhatsNew.step(from: "0.1.0", back: true), "nothing before the first")
        var back = [version]
        while let newer = WhatsNew.step(from: version, back: false) {
            version = newer.version
            back.append(version)
        }
        XCTAssertEqual(back, seen.reversed(), "› comes back up")
        XCTAssertNil(WhatsNew.step(from: "1.0.20", back: true), "no steps from a version with no card")
    }

    func testTheCardOpensOnTheNewest() {
        XCTAssertEqual(WhatsNew.latest.version, WhatsNew.current?.version ?? WhatsNew.releases[0].version)
    }

    // MARK: - the pills

    /// The choices a pill may stand for: those Settings keeps after the
    /// switches PR 388 retires.
    private let offered: Set<String> = ["address.shown", "pins.favorites", "icloud", "handoff", "space.colour", "launcher.on", "spaces"]

    func testEveryPillIsAChoiceSettingsStillHas() throws {
        var rows: [String] = []
        for release in WhatsNew.releases {
            for feature in release.features {
                guard let action = feature.action else { continue }
                XCTAssertTrue(offered.contains(action.row), "\(release.version): \(feature.title) → \(action.row)")
                let row = try XCTUnwrap(SettingsIndex.item(action.row), action.row)
                XCTAssertFalse(RetiredSettings.rows.contains(row.id), row.id)
                rows.append(row.id)
            }
        }
        XCTAssertEqual(rows, ["address.shown", "space.colour", "pins.favorites", "space.colour", "icloud", "spaces", "launcher.on"])
    }

    func testOnlyAFeatureWithSomethingToDoHasAPill() throws {
        let features = try release("0.1.6").features
        XCTAssertNil(features[0].action, "a private window is a key away, nothing to turn on")
        XCTAssertNotNil(features[1].action)
        XCTAssertNotNil(features[2].action)
        XCTAssertTrue(try release("0.1.5").features.allSatisfy { $0.action == nil }, "Peek's key is no longer offered")
        XCTAssertTrue(try release("0.1.1").features.allSatisfy { $0.action == nil })
        XCTAssertTrue(try release("0.1.0").features.allSatisfy { $0.action == nil })
    }

    func testTurnOnIsFavoritesOwnSwitch() throws {
        let action = try XCTUnwrap(try release("0.1.6").features[1].action)
        guard case .turnOn(_, let get, let set) = action else { return XCTFail("\(action)") }
        let prefs = Shared.prefs
        prefs.favorites = false
        XCTAssertFalse(get(prefs))
        set(prefs, !get(prefs))
        XCTAssertTrue(prefs.favorites, "Turn on turns Favorites on")
        XCTAssertTrue(get(prefs), "and the pill says it is on")
        set(prefs, !get(prefs))
        XCTAssertFalse(prefs.favorites, "and a second press off again")
    }

    func testTurnOnIsSpacesOwnSwitch() throws {
        let action = try XCTUnwrap(try release("0.1.3").features[2].action)
        guard case .turnOn(let row, let get, let set) = action else { return XCTFail("\(action)") }
        XCTAssertEqual(row, "spaces")
        let prefs = Shared.prefs
        let was = prefs.usesSpaces
        defer { prefs.usesSpaces = was }
        set(prefs, true)
        XCTAssertTrue(prefs.usesSpaces)
        XCTAssertTrue(get(prefs))
        set(prefs, false)
        XCTAssertFalse(prefs.usesSpaces)
    }

    func testSyncWithICloudIsICloudsOwnSwitch() throws {
        let action = try XCTUnwrap(try release("0.1.4").features[1].action)
        guard case .turnOn(let row, let get, _) = action else { return XCTFail("\(action)") }
        XCTAssertEqual(row, "icloud")
        XCTAssertEqual(get(Shared.prefs), ICloudSync.shared.on)
    }

    func testChooseOpensTheSpacesColour() throws {
        let action = try XCTUnwrap(try release("0.1.6").features[2].action)
        guard case .open(let title, _, let opening) = action else { return XCTFail("\(action)") }
        XCTAssertEqual(title, "Choose")
        XCTAssertEqual(opening, .spaceColour)
    }

    func testChooseAKeyOpensSettingsWhereTheKeyIs() throws {
        let action = try XCTUnwrap(try release("0.1.2").features[2].action)
        guard case .open(let title, _, let opening) = action else { return XCTFail("\(action)") }
        XCTAssertEqual(title, "Choose a key")
        XCTAssertEqual(opening, .settings("launcher.on"))
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        browser.newsShowing = true
        WhatsNew.open(opening, in: browser)
        XCTAssertFalse(browser.newsShowing, "the card is put away")
        let settings = try XCTUnwrap(browser.pageTab(.settings))
        XCTAssertEqual(browser.activeID, settings.id)
        XCTAssertEqual(SettingsIndex.item("launcher.on")?.page, .browsing)
    }

    func testOpeningPutsTheCardAway() {
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        browser.newsShowing = true
        // No window on screen: the popover is not shown, the card still goes.
        WhatsNew.open(.spaceColour, in: browser)
        XCTAssertFalse(browser.newsShowing)
    }

    func testSettingsWhatsNewOpensTheCard() {
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        browser.newsShowing = false
        WhatsNew.showAgain(in: browser)
        XCTAssertTrue(browser.newsShowing)
        XCTAssertNil(browser.pageTab(.notes), "no page of notes")
    }

    // MARK: - the space's colour

    func testTheCardTakesTheSpacesColour() throws {
        XCTAssertNil(WhatsNew.tint(nil), "no colour: Lun's own")
        XCTAssertNil(WhatsNew.tint(.colour(0)))
        // A colour: the dot's, the same.
        let green = try XCTUnwrap(WhatsNew.tint(.colour(2)))
        let dot = try XCTUnwrap(NSColor(Spaces.colours[2]).usingColorSpace(.sRGB))
        XCTAssertEqual(green.L, OKLab(r: dot.redComponent, g: dot.greenComponent, b: dot.blueComponent).L, accuracy: 1e-9)
        // A gradient: its first colour, as the dot wears.
        let aurora = try XCTUnwrap(SpaceGradient.presets.first { $0.name == "Aurora" }?.gradient)
        XCTAssertEqual(WhatsNew.tint(.gradient(aurora)), aurora.drawn.first)
        // A private window: its violet.
        XCTAssertEqual(WhatsNew.tint(.gradient(Palette.privateWash)), Palette.privateWash.drawn.first)
    }

    func testTheSmallWordReadsInTheSpacesColour() throws {
        let aurora = try XCTUnwrap(SpaceGradient.presets.first { $0.name == "Aurora" }?.gradient)
        for dark in [false, true] {
            let plain = NSColor(WhatsNew.eyebrow(nil, dark: dark)).usingColorSpace(.sRGB)
            let eyebrow = NSColor(Palette.eyebrow).usingColorSpace(.sRGB)
            XCTAssertNotNil(plain)
            XCTAssertNotNil(eyebrow)
            for look: SpaceLook in [.colour(3), .gradient(aurora), .gradient(Palette.privateWash)] {
                let c = try XCTUnwrap(NSColor(WhatsNew.eyebrow(look, dark: dark)).usingColorSpace(.sRGB))
                let lab = OKLab(r: c.redComponent, g: c.greenComponent, b: c.blueComponent)
                let hue = try XCTUnwrap(WhatsNew.tint(look))
                // The space's hue, at no lighter (or, dark, no darker) than the plain word.
                XCTAssertEqual(atan2(lab.b, lab.a), atan2(hue.b, hue.a), accuracy: 0.2, "\(look)")
                if dark { XCTAssertGreaterThan(lab.L, 0.74, "\(look)") } else { XCTAssertLessThan(lab.L, 0.6, "\(look)") }
            }
        }
    }

    func testTheWindowHandsTheCardItsSpace() {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        let was = (browser.prefs.usesSpaces, browser.spaces)
        defer {
            browser.closeAll()
            browser.prefs.usesSpaces = was.0
            browser.spaces = was.1
        }
        browser.prefs.usesSpaces = true
        browser.spaces = [Space(id: browser.spaceID, name: "Plain", colour: 0)]
        XCTAssertNil(WhatsNew.tint(browser.wash), "a space without a colour leaves the card plain")
        browser.setSpaceColour(browser.spaceID, to: 5)
        XCTAssertEqual(browser.wash, .colour(5))
        XCTAssertNotNil(WhatsNew.tint(browser.wash))
    }

    // MARK: - the pictures

    func testEveryVersionsPaintingLoads() throws {
        // A test run's Bundle.main is xctest's: the checkout's are read.
        let folder = try XCTUnwrap(WhatsNew.pictures)
        XCTAssertEqual(folder.standardizedFileURL, root.appendingPathComponent("WhatsNew").standardizedFileURL)
        let paintings = WhatsNew.releases.map(\.painting)
        XCTAssertEqual(paintings, ["astrup-moonlight-900.webp", "kittelsen-sledge-900.webp", "thaulow-night-900.webp", "munthe-evening-900.webp", "ekenaes-laundry-900.webp", "wentzel-evening-900.webp", "borgen-evening-900.webp", "sohlberg-akershus-900.webp", "kittelsen-road-900.webp", "astrup-kollen-900.webp", "backer-blue-900.webp", "balke-lighthouse-900.webp", "backer-lamplight-900.webp", "munch-winter-900.webp", "fearnley-winter-900.webp", "dahl-sognefjord-900.webp", "thaulow-river-900.webp", "thaulow-aker-900.jpg", "nielsen-hvaler-900.jpg", "sohlberg-roros-900.jpg", "jorde-christmas-900.jpg", "hansteen-snow-900.jpg", "munthe-snow-900.jpg", "wentzel-thaw-900.jpg", "sinding-reine-900.jpg", "collett-mesna-900.jpg", "eckersberg-valley-900.jpg", "backer-einabu-900.jpg", "ulfsten-harbour-900.jpg", "gloersen-vagsli-900.jpg", "baade-moonlight-900.jpg", "cappelen-holden-900.jpg", "kittelsen-sprite-900.jpg", "heyerdahl-mill-900.jpg", "krohg-leiv-900.jpg", "backer-evening-900.jpg", "egedius-storm-900.jpg", "skredsvig-grez-900.jpg", "normann-fishing-village-900.jpg", "munthe-courtyard-900.jpg", "werenskiold-september-900.jpg", "hertervig-tarn-900.jpg", "peterssen-summer-900.jpg", "sohlberg-rondane-900.jpg", "kittelsen-soria-900.jpg", "thaulow-simoa-900.jpg", "astrup-midsummer-900.jpg", "fearnley-labro-900.jpg", "gude-bridal-900.webp", "kielland-summer-900.webp", "gude-winter-900.webp",
                                   "dahl-stalheim-900.webp", "nielsen-hellesund-900.webp", "balke-nordkapp-900.webp",
                                   "munch-starry-900.webp"])
        XCTAssertEqual(Set(paintings).count, paintings.count, "one painting each")
        for painting in paintings { XCTAssertNotNil(WhatsNew.image(painting), painting) }
        XCTAssertNil(WhatsNew.image("nothing-here.jpg"))
    }

    func testOnlyTheNewestHasAPictureOfItsOwn() throws {
        let hero = try XCTUnwrap(try release("0.6.9").hero)
        XCTAssertNotNil(WhatsNew.image(hero.light))
        XCTAssertNotNil(WhatsNew.image(hero.dark))
        XCTAssertTrue(WhatsNew.releases.dropFirst().allSatisfy { $0.hero == nil })
    }

    func testThePicturesAreSmallCreditedAndGoInTheApp() throws {
        let folder = root.appendingPathComponent("WhatsNew")
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        var bytes = 0
        for file in files {
            let size = try XCTUnwrap(try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(file).path)[.size] as? Int)
            XCTAssertLessThan(size, 60_000, file)
            bytes += size
        }
        // A painting and a picture of its own for each release: the newest
        // only keeps its picture, so it grows by about a painting a version.
        XCTAssertLessThan(bytes, 2_350_000)
        let build = try String(contentsOf: root.appendingPathComponent("build.sh"), encoding: .utf8)
        XCTAssertTrue(build.contains("WhatsNew/"), "build.sh copies them into the app")
        XCTAssertFalse(build.contains("CHANGELOG.md"), "the changelog is no longer in the app")
        let notices = try String(contentsOf: root.appendingPathComponent("THIRD_PARTY_NOTICES.md"), encoding: .utf8)
        for release in WhatsNew.releases {
            XCTAssertTrue(notices.contains("`\(release.painting)`"), release.painting)
        }
        for credit in ["Bridal Procession on the Hardangerfjord", "Summer Night, by Kitty Kielland, 1886",
                       "Winter Afternoon, by Hans Gude, 1847", "View from Stalheim, by Johan Christian Dahl, 1842",
                       "Morning in Ny-Hellesund", "North Cape, by Peder Balke, 1845", "Starry Night, by Edvard Munch, 1893"] {
            XCTAssertTrue(notices.contains(credit), credit)
        }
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

    // MARK: - versions an update jumped over

    func testAnUpdateThatJumpedSaysWhichItMissedNewestFirst() {
        WhatsNew.missed = []
        XCTAssertTrue(due("0.1.8", seen: "0.1.5"))
        XCTAssertEqual(WhatsNew.missed.map(\.version), ["0.1.7", "0.1.6"])
        XCTAssertEqual(WhatsNew.missed(from: "0.1.0", to: "0.1.3").map(\.version), ["0.1.2", "0.1.1"])
    }

    func testOneStepMissesNothing() {
        XCTAssertTrue(due("0.1.8", seen: "0.1.7"))
        XCTAssertEqual(WhatsNew.missed.map(\.version), [])
    }

    func testOnlyOneOfLunsOwnVersionsCountsFromWhereItWas() {
        // Nothing kept (before 0.1.4), upstream's numbers, a build with no
        // card: the card is still shown, with no line about missed ones.
        for seen in [nil, "1.0.20", "0.1.99", "dev"] {
            XCTAssertEqual(WhatsNew.missed(from: seen, to: "0.1.8").map(\.version), [], seen ?? "nothing")
        }
        XCTAssertEqual(WhatsNew.missed(from: "0.1.8", to: "0.1.5").map(\.version), [], "nothing missed going back")
    }

    func testANewInstallMissesNothing() {
        WhatsNew.missed = []
        XCTAssertFalse(due("0.1.8", seen: "0.1.5", welcoming: true))
        XCTAssertEqual(WhatsNew.missed.map(\.version), [])
    }

    func testTheCardDrawsTheLineOnlyWhenSomethingWasMissed() {
        let newest = WhatsNew.releases[0]
        func height(_ missed: [WhatsNew.Release], listing: Bool = false) -> CGFloat {
            let card = WhatsNewCard(release: newest, prefs: Shared.prefs, close: {}, missed: missed, listing: listing)
            return NSHostingView(rootView: card).fittingSize.height
        }
        let two = WhatsNew.missed(from: "0.1.5", to: "0.1.8")
        let plain = height([])
        let shut = height(two)
        let open = height(two, listing: true)
        XCTAssertGreaterThan(shut, plain, "the line is drawn")
        XCTAssertGreaterThan(open, shut + 50, "and its list, a row a version, once opened")
    }

    func testAVersionWithNoCardShowsNone() {
        for version in ["0.1.99", "1.0.20", "dev"] {
            XCTAssertFalse(due(version, seen: "0.1.2"), version)
            XCTAssertEqual(store.string(forKey: WhatsNew.seenKey), "0.1.2", "\(version) is not noted as seen")
        }
        XCTAssertFalse(due("0.1.6", seen: nil, testing: true), "nor a test world")
        XCTAssertNil(store.string(forKey: WhatsNew.seenKey))
    }
}
