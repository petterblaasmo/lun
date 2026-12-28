import XCTest
@testable import Search

/// A whole site muted from its card (MutedSites.swift), and how that goes
/// with a tab muted by hand: the rules, on the value alone, then what a tab
/// with no page yet says of itself. What WebKit is told, and when, is
/// Tests/mute_a_site.py's.
@MainActor
final class TabSoundTests: XCTestCase {
    private let sites: Set<String> = ["news.no", "loud.no"]

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for site in MutedSites.all { MutedSites.mute(site, false) }
        try await super.tearDown()
    }

    /// At rest on a site, or on none.
    private func tab(on site: String?, byHand: Bool = false) -> TabSound {
        var sound = TabSound(byHand: byHand)
        sound.at(site, goingTo: site, muted: sites)
        return sound
    }

    func testHeardUnlessItsSiteIsMuted() {
        XCTAssertFalse(tab(on: "quiet.no").muted)
        XCTAssertFalse(tab(on: nil).muted)
        let sound = tab(on: "news.no")
        XCTAssertTrue(sound.muted)
        XCTAssertFalse(sound.byHand, "its site's doing, nothing to save")
    }

    func testSilentOnTheWayThereAndHeardOnceAway() {
        var sound = tab(on: "quiet.no")
        sound.at("quiet.no", goingTo: "news.no", muted: sites)
        XCTAssertTrue(sound.muted, "before the page is there to play")
        sound.at("news.no", goingTo: "quiet.no", muted: sites)
        XCTAssertTrue(sound.muted, "the page left plays until the next is in")
        sound.at("quiet.no", goingTo: "quiet.no", muted: sites)
        XCTAssertFalse(sound.muted)
    }

    func testFromOneMutedSiteToAnother() {
        var sound = tab(on: "news.no")
        sound.press()
        XCTAssertFalse(sound.muted)
        sound.at("news.no", goingTo: "loud.no", muted: sites)
        XCTAssertTrue(sound.muted, "let in on the one, not the other")
        sound.at("loud.no", goingTo: "loud.no", muted: sites)
        XCTAssertEqual(sound.site, "loud.no")
        XCTAssertNil(sound.letIn)
    }

    func testAPressHoldsForAsLongAsItStays() {
        var sound = tab(on: "news.no")
        sound.press()
        XCTAssertFalse(sound.muted)
        sound.at("news.no", goingTo: "news.no", muted: sites)
        XCTAssertFalse(sound.muted, "the next link on the same site")
        sound.press()
        XCTAssertTrue(sound.muted)
        XCTAssertFalse(sound.byHand, "silent as its site is, not by hand")
        sound.press()
        sound.at("quiet.no", goingTo: "quiet.no", muted: sites)
        sound.at("news.no", goingTo: "news.no", muted: sites)
        XCTAssertTrue(sound.muted, "gone and back: as silent as the site")
    }

    /// Off to another site and stopped before it came: it never left.
    func testAPressOutlivesALinkThatWentNowhere() {
        var sound = tab(on: "news.no")
        sound.press()
        sound.at("news.no", goingTo: "quiet.no", muted: sites)
        sound.at("news.no", goingTo: "news.no", muted: sites)
        XCTAssertFalse(sound.muted)
    }

    func testMutedByHandGoesEverywhere() {
        var sound = tab(on: "quiet.no")
        sound.press()
        XCTAssertTrue(sound.byHand)
        for site in ["news.no", "quiet.no", nil] {
            sound.at(site, goingTo: site, muted: sites)
            XCTAssertTrue(sound.muted)
            XCTAssertTrue(sound.byHand)
        }
        sound.press()
        XCTAssertEqual(sound, TabSound(), "and one press is enough")
    }

    func testMutedBothWaysOnePressIsHeard() {
        var sound = tab(on: "news.no", byHand: true)
        sound.press()
        XCTAssertFalse(sound.muted)
        XCTAssertFalse(sound.byHand)
        XCTAssertEqual(sound.letIn, "news.no")
    }

    func testTheSwitchOnAgain() {
        var silent = tab(on: "news.no"), byHand = tab(on: "news.no", byHand: true), letIn = tab(on: "news.no")
        letIn.press()
        silent.at("news.no", goingTo: "news.no", muted: [])
        byHand.at("news.no", goingTo: "news.no", muted: [])
        letIn.at("news.no", goingTo: "news.no", muted: [])
        XCTAssertFalse(silent.muted)
        XCTAssertTrue(byHand.muted, "muted by hand, it stays")
        letIn.at("news.no", goingTo: "news.no", muted: sites)
        XCTAssertTrue(letIn.muted, "off once more, every tab is silent")
    }

    func testWhatTheSpeakerSays() {
        XCTAssertEqual(tab(on: "quiet.no").says, "Mute Tab")
        XCTAssertEqual(tab(on: "quiet.no", byHand: true).says, "Unmute Tab")
        XCTAssertEqual(tab(on: "news.no").says, "This site is muted. Press to hear it in this tab.")
        var sound = tab(on: "news.no")
        sound.press()
        XCTAssertEqual(sound.says, "Mute Tab")
    }

    func testWhichSiteAPageIsOn() {
        func site(_ url: String) -> String? { MutedSites.site(of: URL(string: url)) }
        XCTAssertEqual(site("https://www.News.no/a?b"), "news.no")
        XCTAssertEqual(site("http://news.no:8080"), "news.no")
        XCTAssertEqual(site("https://music.news.no"), "music.news.no", "a site of its own, as its card says")
        XCTAssertNil(site("about:blank"))
        XCTAssertNil(site("file:///tmp/a.html"))
        XCTAssertNil(MutedSites.site(of: nil))
    }

    func testTheListIsKept() {
        MutedSites.mute("news.no", true)
        XCTAssertEqual(Store.settings.stringArray(forKey: "sites.muted"), ["news.no"])
        XCTAssertTrue(MutedSites.holds(URL(string: "https://www.news.no/a")))
        MutedSites.mute("news.no", false)
        XCTAssertNil(Store.settings.object(forKey: "sites.muted"))
    }

    // A tab with no page yet.

    private func asleep(_ url: String, shy: Bool = false) -> Search.Tab {
        let tab = Search.Tab(shy: shy, configuration: Web.configuration(shy: shy))
        tab.restore(url: URL(string: url)!, title: "")
        return tab
    }

    func testATabNeverOpenedSaysSo() {
        MutedSites.mute("news.no", true)
        let tab = asleep("https://www.news.no/a")
        XCTAssertTrue(tab.muted)
        XCTAssertFalse(tab.mutedByHand, "not what the session keeps")
        XCTAssertNil(tab.built, "and it is not woken for it")
        XCTAssertFalse(asleep("https://quiet.no").muted)
    }

    func testAPrivateTabGoesByTheListAndAddsNothing() {
        MutedSites.mute("news.no", true)
        let tab = asleep("https://news.no", shy: true)
        XCTAssertTrue(tab.muted)
        XCTAssertNil(MutedSites.offered(for: tab), "no line on its card")
        tab.toggleMute()
        XCTAssertFalse(tab.muted)
        XCTAssertEqual(MutedSites.all, ["news.no"])
    }

    /// A window a page opens blank and writes into is that page's.
    func testABlankWindowIsAsQuietAsItsOpener() {
        MutedSites.mute("news.no", true)
        let tab = Search.Tab(configuration: Web.configuration(space: Space.firstID))
        tab.openerSite = "news.no"
        tab.settleSound()
        XCTAssertTrue(tab.muted)
        tab.setAddressOptimistically(URL(string: "https://quiet.no")!)
        XCTAssertFalse(tab.muted)
    }
}
