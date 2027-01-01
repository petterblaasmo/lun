import AppKit
import SwiftUI
import XCTest
@testable import Search

/// What's new after an update, for Lun's own versions (WhatsNew.swift): which
/// versions have an entry, what each says, who gets the
/// changelog opened and when. Lun's numbers (0.1.x) are lower than upstream's (1.0.x), so nothing here may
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
        return WhatsNew.due(welcoming: welcoming, version: version, store: store, testing: testing)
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
        XCTAssertEqual(versions, ["0.7.6", "0.7.5", "0.7.4", "0.7.3", "0.7.2", "0.7.1", "0.7.0", "0.6.14", "0.6.13", "0.6.12", "0.6.11", "0.6.10", "0.6.9", "0.6.8", "0.6.7", "0.6.6", "0.6.5", "0.6.4", "0.6.3", "0.6.2", "0.6.1", "0.6.0", "0.5.3", "0.5.2", "0.5.1", "0.5.0", "0.4.11", "0.4.10", "0.4.9", "0.4.8", "0.4.7", "0.4.6", "0.4.5", "0.4.4", "0.4.3", "0.4.2", "0.4.1", "0.4.0", "0.3.11", "0.3.10", "0.3.9", "0.3.8", "0.3.7", "0.3.6", "0.3.5", "0.3.4", "0.3.3", "0.3.2", "0.3.1", "0.3.0", "0.2.2", "0.2.1", "0.2.0", "0.1.13", "0.1.12", "0.1.11", "0.1.10", "0.1.9", "0.1.8", "0.1.7", "0.1.6", "0.1.5", "0.1.4", "0.1.3", "0.1.2", "0.1.1", "0.1.0"])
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
            // The full stop is the changelog page's to add.
            XCTAssertTrue(release.more.allSatisfy { !$0.hasSuffix(".") }, v)
        }
    }

    func testEachVersionsDateAsItCameOut() {
        XCTAssertEqual(WhatsNew.releases.map(\.date),
                       ["1 January", "31 December", "30 December", "30 December", "30 December", "30 December", "29 December", "27 December", "25 December", "24 December", "24 December", "23 December", "23 December", "21 December", "21 December", "21 December", "19 December", "19 December", "18 December", "17 December", "17 December", "16 December", "16 December", "16 December", "14 December", "14 December", "13 December", "13 December", "11 December", "10 December", "10 December", "9 December", "9 December", "9 December", "9 December", "8 December", "7 December", "7 December", "7 December", "7 December", "6 December", "6 December", "6 December", "6 December", "6 December", "6 December", "5 December", "5 December", "4 December", "4 December", "4 December", "4 December", "4 December", "3 December", "3 December", "3 December", "2 December", "2 December", "1 December", "1 December", "30 November", "29 November", "29 November", "28 November", "28 November", "26 November", nil])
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
        XCTAssertEqual(SettingsIndex.item("launcher.on")?.page, .browsing)
    }

    func testTheChangelogIsAtThisVersionsEntry() {
        XCTAssertEqual(WhatsNew.page(for: "0.6.3").absoluteString, "https://lunbrowser.com/changelog#0.6.3")
        XCTAssertEqual(WhatsNew.page().fragment, Updater.version)
    }

    func testWhatsNewOpensTheChangelogInATab() {
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        let before = browser.activeID
        WhatsNew.showAgain(in: browser)
        XCTAssertNotEqual(browser.activeID, before, "a new tab, in front")
        XCTAssertEqual(address(browser.active), WhatsNew.page().absoluteString)
        XCTAssertNil(browser.pageTab(.notes), "no page of notes")
    }

    func testAfterAnUpdateItOpensBehindWithALineThatGoesToItAndOnlyOnce() throws {
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        let before = browser.activeID
        XCTAssertTrue(due("0.6.9", seen: "0.6.8"))
        WhatsNew.arrive(in: browser, version: "0.6.9", store: store)
        XCTAssertEqual(browser.activeID, before, "you stay where you were")
        let tab = try XCTUnwrap(browser.tabs.first { address($0) == "https://lunbrowser.com/changelog#0.6.9" })
        XCTAssertEqual(browser.said?.text, "Updated to Lun 0.6.9")
        XCTAssertEqual(browser.said?.going, "What's new")
        XCTAssertEqual(browser.announcedTab, tab.id)
        XCTAssertFalse(WhatsNew.due(welcoming: false, version: "0.6.9", store: store, testing: false))
        browser.goToAnnounced()
        XCTAssertEqual(browser.activeID, tab.id, "a click on the line goes to it")
        XCTAssertNil(browser.announcement)
    }

    func testItOpensBehindWhatIsBeingTyped() {
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        browser.newTab()
        browser.typed = "half an addr"
        let before = browser.activeID
        WhatsNew.arrive(in: browser, version: "0.6.9", store: store)
        XCTAssertEqual(browser.activeID, before)
        XCTAssertEqual(browser.typed, "half an addr")
        XCTAssertTrue(browser.tabs.contains { address($0) == "https://lunbrowser.com/changelog#0.6.9" })
    }

    /// The site is written after the release is out: until then its page is
    /// missing, or ends at the version before.
    func testItWaitsForTheSiteToHaveTheVersion() {
        let page = Data("<article class=\"cl-rel\" id=\"0.6.10\">".utf8)
        XCTAssertTrue(WhatsNew.lists("0.6.10", status: 200, body: page))
        XCTAssertFalse(WhatsNew.lists("0.6.11", status: 200, body: page))
        XCTAssertFalse(WhatsNew.lists("0.6.1", status: 200, body: page), "not the start of another's")
        XCTAssertFalse(WhatsNew.lists("0.6.10", status: 404, body: page))
    }

    func testTheChangelogIsAskedThroughTheProxyInSettings() throws {
        let suite = "SearchChangelogProxyTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let proxy = BrowserProxy(defaults: defaults, password: "", keep: { _ in }, forget: {})
        defer { try? proxy.save(ProxySettingsValue(mode: .system), password: "") }
        let before = WhatsNew.session
        XCTAssertTrue(before.configuration.proxyConfigurations.isEmpty)
        try proxy.save(ProxySettingsValue(mode: .socks5, host: "127.0.0.1", port: "1080"), password: "")
        XCTAssertFalse(WhatsNew.session === before, "one made before the proxy isn't used after it")
        XCTAssertEqual(WhatsNew.session.configuration.proxyConfigurations.count, 1)
    }

    /// Whether the site has the version is asked without saying who asks: no
    /// cookies, no build, no languages, and nothing of it kept here.
    func testTheSiteIsAskedInFixedWordsWithNothingKept() async throws {
        let config = WhatsNew.session.configuration
        XCTAssertNil(config.httpCookieStorage)
        XCTAssertFalse(config.httpShouldSetCookies)
        XCTAssertNil(config.urlCache)
        XCTAssertNil(config.urlCredentialStorage)

        // The same session, answered by a stand-in for the site.
        config.protocolClasses = [Site.self]
        Site.seen = []
        let out = await WhatsNew.isOut("0.6.10", session: URLSession(configuration: config))
        XCTAssertTrue(out)
        XCTAssertEqual(Site.seen.count, 1, "asked once")
        let request = try XCTUnwrap(Site.seen.first)
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.url?.host, "lunbrowser.com")
        XCTAssertEqual(request.url?.path, "/changelog")
        XCTAssertNil(request.url?.query)
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "Lun")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept-Language"), "en")
        XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
        XCTAssertFalse(request.httpShouldHandleCookies)
    }

    private func address(_ tab: Search.Tab?) -> String? { (tab?.pending ?? tab?.address)?.absoluteString }

    // MARK: - the pictures

    func testEveryVersionsPaintingIsInTheCheckout() {
        // lunbrowser.com's changelog copies them from WhatsNew/.
        let folder = root.appendingPathComponent("WhatsNew")
        let paintings = WhatsNew.releases.map(\.painting)
        XCTAssertEqual(paintings, ["balke-moonlight-900.webp", "hertervig-coast-900.webp", "dahl-birch-900.webp", "baade-clouds-900.webp", "eckersberg-sunset-900.webp", "kielland-peat-900.webp", "balke-vardohus-900.webp", "baade-winter-900.webp", "skredsvig-snow-900.webp", "gude-inlet-900.webp", "balke-stetind-900.jpg", "hertervig-borgoya-900.webp", "astrup-moonlight-900.webp", "kittelsen-sledge-900.webp", "thaulow-night-900.webp", "munthe-evening-900.webp", "ekenaes-laundry-900.webp", "wentzel-evening-900.webp", "borgen-evening-900.webp", "sohlberg-akershus-900.webp", "kittelsen-road-900.webp", "astrup-kollen-900.webp", "backer-blue-900.webp", "balke-lighthouse-900.webp", "backer-lamplight-900.webp", "munch-winter-900.webp", "fearnley-winter-900.webp", "dahl-sognefjord-900.webp", "thaulow-river-900.webp", "thaulow-aker-900.jpg", "nielsen-hvaler-900.jpg", "sohlberg-roros-900.jpg", "jorde-christmas-900.jpg", "hansteen-snow-900.jpg", "munthe-snow-900.jpg", "wentzel-thaw-900.jpg", "sinding-reine-900.jpg", "collett-mesna-900.jpg", "eckersberg-valley-900.jpg", "backer-einabu-900.jpg", "ulfsten-harbour-900.jpg", "gloersen-vagsli-900.jpg", "baade-moonlight-900.jpg", "cappelen-holden-900.jpg", "kittelsen-sprite-900.jpg", "heyerdahl-mill-900.jpg", "krohg-leiv-900.jpg", "backer-evening-900.jpg", "egedius-storm-900.jpg", "skredsvig-grez-900.jpg", "normann-fishing-village-900.jpg", "munthe-courtyard-900.jpg", "werenskiold-september-900.jpg", "hertervig-tarn-900.jpg", "peterssen-summer-900.jpg", "sohlberg-rondane-900.jpg", "kittelsen-soria-900.jpg", "thaulow-simoa-900.jpg", "astrup-midsummer-900.jpg", "fearnley-labro-900.jpg", "gude-bridal-900.webp", "kielland-summer-900.webp", "gude-winter-900.webp",
                                   "dahl-stalheim-900.webp", "nielsen-hellesund-900.webp", "balke-nordkapp-900.webp",
                                   "munch-starry-900.webp"])
        XCTAssertEqual(Set(paintings).count, paintings.count, "one painting each")
        for painting in paintings {
            XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent(painting).path), painting)
        }
        for hero in WhatsNew.releases.compactMap(\.hero) {
            XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent(hero.light).path), hero.light)
        }
    }

    /// Not every one has: a release with nothing new to see has only its
    /// painting.
    func testOnlyTheNewestMayHaveAPictureOfItsOwn() {
        let folder = root.appendingPathComponent("WhatsNew")
        for file in WhatsNew.releases[0].hero.map({ [$0.light, $0.dark] }) ?? [] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent(file).path), file)
        }
        XCTAssertTrue(WhatsNew.releases.dropFirst().allSatisfy { $0.hero == nil })
    }

    func testThePicturesAreSmallCreditedAndStayOutOfTheApp() throws {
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
        XCTAssertLessThan(bytes, 2_700_000)
        let build = try String(contentsOf: root.appendingPathComponent("build.sh"), encoding: .utf8)
        XCTAssertFalse(build.contains("WhatsNew/"), "the app doesn't carry them: the site shows them")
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

    func testANewInstallIsNotShownIt() {
        XCTAssertFalse(due("0.1.6", seen: nil, welcoming: true))
        XCTAssertEqual(store.string(forKey: WhatsNew.seenKey), "0.1.6", "and this version counts as seen")
        XCTAssertFalse(WhatsNew.due(welcoming: false, version: "0.1.6", store: store, testing: false))
    }

    func testAnUpdateIsShownItWhateverWasSeenLastUntilItHasBeen() {
        // Nothing: every Lun before 0.1.4, which kept no version. 1.0.20:
        // a store upstream's Search wrote, a later number than any of Lun's.
        for seen in [nil, "0.1.2", "0.1.4", "1.0.20", "1.0.22"] {
            XCTAssertTrue(due("0.1.6", seen: seen), seen ?? "nothing")
            XCTAssertEqual(store.string(forKey: WhatsNew.seenKey), seen, "not seen before it has opened")
            XCTAssertTrue(WhatsNew.due(welcoming: false, version: "0.1.6", store: store, testing: false), "so asked again")
        }
        XCTAssertFalse(due("0.1.6", seen: "0.1.6"))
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

/// lunbrowser.com, as far as these tests go: it notes what it was asked and
/// answers with a changelog that ends at 0.6.10.
private final class Site: URLProtocol {
    nonisolated(unsafe) static var seen: [URLRequest] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Site.seen.append(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "text/html"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("<article class=\"cl-rel\" id=\"0.6.10\">".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
