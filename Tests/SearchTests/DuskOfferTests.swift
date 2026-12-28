import AppKit
import XCTest
@testable import Search

/// "Darken this page?": over which page it may come up, that it only ever
/// does once, and what its three answers do (DuskOffer.swift).
@MainActor
final class DuskOfferTests: XCTestCase {
    private var store: UserDefaults!
    /// One for the whole class, emptied before each test: every name keeps a
    /// place in macOS's settings service.
    private let suite = "dusk-offer"

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        try await super.setUp()
        store = try XCTUnwrap(UserDefaults(suiteName: suite))
        store.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws {
        store.removePersistentDomain(forName: suite)
        try await super.tearDown()
    }

    func testOnlyOverAPlainPageInADarkFrameWithNothingElseUp() {
        XCTAssertTrue(DuskOffer.allows(.init()))
        var nots: [(String, DuskOffer.Scene)] = []
        func not(_ why: String, _ change: (inout DuskOffer.Scene) -> Void) {
            var scene = DuskOffer.Scene()
            change(&scene)
            nots.append((why, scene))
        }
        not("a private tab, Lun's own page, a file") { $0.host = nil }
        not("Google's editors, which the filter only half darkens") { $0.host = "docs.google.com" }
        not("a light Lun, or a space that is light in a dark one") { $0.dark = false }
        not("bright pages darkened already") { $0.darkens = true }
        not("a site answered for by hand") { $0.chosen = true }
        not("an agent's tab, a pop-up, a PDF") { $0.plain = false }
        not("another offer, the field, the find bar") { $0.clear = false }
        not("a window behind") { $0.front = false }
        for (why, scene) in nots { XCTAssertFalse(DuskOffer.allows(scene), why) }
    }

    func testItWaitsForThePageAndLongerForTheFirst() {
        XCTAssertEqual(DuskOffer.wait(since: 0, (3, 20)), 20, "the first page of the run")
        XCTAssertEqual(DuskOffer.wait(since: 12, (3, 20)), 8, "a second one soon after")
        XCTAssertEqual(DuskOffer.wait(since: 19, (3, 20)), 3)
        XCTAssertEqual(DuskOffer.wait(since: 600, (3, 20)), 3)
    }

    func testOnlyAKeyThatWritesPutsItAway() {
        for key in ["a", "Å", "7", "/", "é"] { XCTAssertTrue(DuskOffer.writes(key, []), key) }
        XCTAssertTrue(DuskOffer.writes("A", .shift))
        XCTAssertTrue(DuskOffer.writes("@", .option))
        for key in [" ", "\r", "\t", "\u{1B}", "\u{7F}", "\u{F700}", "\u{F72C}", ""] {
            XCTAssertFalse(DuskOffer.writes(key, []), "scrolls, moves or answers")
        }
        XCTAssertFalse(DuskOffer.writes("c", .command))
        XCTAssertFalse(DuskOffer.writes("a", .control))
        XCTAssertFalse(DuskOffer.writes(nil, []))
    }

    func testItComesUpOnceEver() throws {
        let (browser, tab) = window()
        defer { browser.closeAll() }
        let offer = DuskOffer(store: store)
        XCTAssertFalse(offer.offered)
        offer.show("once.example", tab, in: browser)
        XCTAssertEqual(offer.up?.host, "once.example")
        XCTAssertTrue(offer.offered)
        offer.answer(.no)
        XCTAssertNil(offer.up)
        XCTAssertFalse(browser.prefs.darkensPages)
        XCTAssertFalse(SiteStyles.shared.darkens("once.example"))
        XCTAssertTrue(DuskOffer(store: store).offered, "remembered by the next run")
    }

    /// Try is View › Boost › Darken This Site: the site's Boost, dark, which ⇧⌘D
    /// takes back. Nothing else is turned on.
    func testTryDarkensTheSiteAlone() {
        let (browser, tab) = window()
        let host = "try-offer.example"
        defer { SiteStyles.shared.remove(on: host); browser.closeAll() }
        let offer = DuskOffer(store: store)
        offer.show(host, tab, in: browser)
        offer.answer(.once)
        XCTAssertTrue(SiteStyles.shared.darkens(host))
        XCTAssertFalse(browser.prefs.darkensPages)
        XCTAssertEqual(offer.up?.said, DuskOffer.tried(host, key: ShortcutStore.shared.display(Command.darken)))
        // Answered: another press of anything changes nothing more.
        offer.answer(.always)
        XCTAssertFalse(browser.prefs.darkensPages)
        XCTAssertNil(offer.up)
        XCTAssertFalse(SiteStyles.shared.toggleDark(on: host), "taken back as it is from the menu")
    }

    func testAlwaysTurnsTheDarkeningOnWithItsRow() {
        let (browser, tab) = window()
        let was = browser.prefs.darkensPages
        defer { browser.prefs.darkensPages = was; browser.closeAll() }
        browser.prefs.darkensPages = false
        XCTAssertFalse(SettingsIndex.items(in: "theme", browser.prefs).contains { $0.id == "pages.dusk" })
        let offer = DuskOffer(store: store)
        offer.show("always-offer.example", tab, in: browser)
        offer.answer(.always)
        XCTAssertTrue(browser.prefs.darkensPages)
        XCTAssertFalse(SiteStyles.shared.darkens("always-offer.example"), "the pages' own darkening, not a Boost")
        XCTAssertEqual(offer.up?.said, DuskOffer.turnedOn)
        XCTAssertTrue(SettingsIndex.items(in: "theme", browser.prefs).contains { $0.id == "pages.dusk" })
        offer.away()
    }

    /// Its row is one more than Settings draws only while it is on; off, the
    /// find field has it, by the words someone looking for it would type.
    func testOffOnlyTheFindFieldHasTheRow() throws {
        let item = try XCTUnwrap(SettingsIndex.item("pages.dusk"))
        XCTAssertTrue(item.findOnly)
        XCTAssertFalse(SettingsIndex.items(in: item.group).contains { $0.id == item.id })
        for words in ["darken", "dark pages", "bright"] {
            XCTAssertTrue(SettingsIndex.find(words).contains { $0.id == item.id }, words)
        }
    }

    func testItGoesWithItsTab() {
        let (browser, tab) = window()
        defer { browser.closeAll() }
        let offer = DuskOffer(store: store)
        offer.show("leaves.example", tab, in: browser)
        let other = browser.benchOpen(URL(string: "about:blank")!)
        browser.activeID = other.id
        XCTAssertNil(offer.up)
    }

    func testWhatItSaysAfterwards() {
        XCTAssertEqual(DuskOffer.tried("ekte.no", key: "⇧⌘D"), "ekte.no is dark now. ⇧⌘D turns it back")
        XCTAssertEqual(DuskOffer.tried("ekte.no", key: nil), "ekte.no is dark now. View › Boost › Darken This Site turns it back",
                       "with its shortcut taken away")
    }

    private func window() -> (Browser, Search.Tab) {
        let browser = Browser(record: WindowRecord())
        let tab = browser.benchOpen(URL(string: "about:blank")!)
        browser.activeID = tab.id
        return (browser, tab)
    }
}
