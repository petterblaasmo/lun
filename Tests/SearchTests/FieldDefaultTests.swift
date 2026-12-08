import AppKit
import XCTest
@testable import Search

/// What Return does in ⌘T's field, as Firefox's address bar decides it: the
/// words typed, or the address they are the start of. A page found only by
/// forgiving a typo, or with the words inside one of its words, is listed
/// but never taken unasked, and an open tab is taken only when its name or
/// address starts with what was typed. "smootify" is Smootify, not Spotify.
@MainActor
final class FieldDefaultTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private let player = URL(string: "https://open.spotify.com/")!
    private let spotify = URL(string: "https://spotify.com/")!
    private let github = URL(string: "https://github.com/petterblaasmo/lun")!
    private let article = URL(string: "https://news.example/despotify-story")!
    /// The page ⌘T is pressed over, which is never offered.
    private let front = URL(string: "https://front.example/")!

    // MARK: - a typo is no answer

    func testATypoNeverRanksAboveTheSearch() throws {
        try withField { browser in
            browser.typed = "smootify"
            XCTAssertEqual(browser.offers.first?.kind, .search, "the words first, got \(browser.offers.map(\.key))")
            XCTAssertNil(browser.picked)
            XCTAssertNil(browser.ending)
        }
    }

    func testATypoIsNeverPickedWithReturnTakesTop() throws {
        try withField(top: true) { browser in
            browser.typed = "smootify"
            XCTAssertEqual(browser.offers.first?.kind, .search)
            XCTAssertNil(browser.picked, "Return searches for Smootify")
            browser.submit()
            let went = try XCTUnwrap(browser.active?.address)
            XCTAssertNotEqual(went.host(), player.host())
            XCTAssertTrue(went.absoluteString.contains("smootify"), "searched, got \(went)")
        }
    }

    func testATypoIsNeverPickedInTheArcPopup() throws {
        try withField(top: true, arc: true, open: [player]) { browser in
            browser.typed = "smootify"
            XCTAssertNil(browser.picked, "neither the open player nor its history")
            XCTAssertEqual(browser.offers.first?.kind, .search, "got \(browser.offers.map(\.key))")
        }
    }

    func testTwoLettersWrongInAnEightLetterWordAreNotATypo() {
        XCTAssertFalse(Fuzzy.nearly(Array("smootify".utf8), in: "spotify"))
        XCTAssertFalse(Fuzzy.nearly(Array("smootify".utf8), in: "spotify - web player: music for everyone open.spotify.com"))
        XCTAssertTrue(Fuzzy.nearly(Array("spotfiy".utf8), in: "spotify"), "one slip still finds it")
    }

    // MARK: - a prefix still finishes

    func testAPrefixOfAVisitedSiteStillAutofills() throws {
        try withField(top: true) { browser in
            browser.typed = "spo"
            XCTAssertEqual(browser.ending, "tify.com")
            browser.submit()
            XCTAssertEqual(browser.active?.address?.host(), "spotify.com")
        }
    }

    func testAWordOfTheTitleIsStillPickedWithReturnTakesTop() throws {
        try withField(top: true) { browser in
            browser.typed = "web player"
            XCTAssertEqual(browser.offers.first.map { History.identity(for: $0.url) }, History.identity(for: player))
            XCTAssertEqual(browser.picked, 0, "every word starts a word of the title")
        }
    }

    func testInsideAWordIsListedButNotPicked() throws {
        try withField(top: true) { browser in
            browser.typed = "potify story"
            XCTAssertTrue(browser.offers.contains { History.identity(for: $0.url) == History.identity(for: article) },
                          "got \(browser.offers.map(\.key))")
            XCTAssertNil(browser.picked, "\"potify\" starts no word")
        }
    }

    // MARK: - open tabs

    func testAnOpenTabIsPickedWhenItsAddressStartsWithTheWords() throws {
        try withField(arc: true, open: [github]) { browser in
            browser.typed = "git"
            XCTAssertNotNil(browser.offers.first?.tab, "got \(browser.offers.map(\.key))")
            XCTAssertEqual(browser.picked, 0)
            XCTAssertEqual(browser.ending, "hub.com/petterblaasmo/lun")
        }
    }

    func testAnOpenTabWithTheWordsInsideIsNotPicked() throws {
        try withField(top: true, arc: true, open: [article, github]) { browser in
            browser.typed = "story"
            XCTAssertTrue(browser.offers.contains { $0.tab != nil }, "the tab is listed, got \(browser.offers.map(\.key))")
            XCTAssertNil(browser.picked, "and Return searches")
        }
    }

    func testAWeakOpenTabSitsUnderTheStrongPlaces() throws {
        try withField(arc: true, open: [article]) { browser in
            browser.typed = "spotify"
            let rows = browser.offers.map { $0.tab != nil ? "tab" : $0.kind == .search ? "search" : "place" }
            XCTAssertEqual(rows.first, "place", "the site the words start, got \(rows)")
            let tab = try XCTUnwrap(rows.firstIndex(of: "tab"), "got \(rows)")
            let search = try XCTUnwrap(rows.firstIndex(of: "search"), "got \(rows)")
            XCTAssertLessThan(tab, search, "still above the search")
            XCTAssertNil(browser.picked)
        }
    }

    // MARK: - the world

    /// ⌘T's floating field over `front`, with `open` in tabs behind it.
    private func withField(top: Bool = false, arc: Bool = false, open: [URL] = [],
                           _ body: (Browser) throws -> Void) throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        browser.welcoming = false
        browser.newsShowing = false
        let prefs = browser.prefs
        let saved = (prefs.returnTakesTop, prefs.arcTabPopup, prefs.engineSuggests, prefs.commandBar, prefs.floatingNewTab)
        let pages: [(URL, String)] = [
            (player, "Spotify - Web Player: Music for everyone"),
            (spotify, "Spotify"),
            (github, "petterblaasmo/lun: A browser"),
            (article, "Despotify story"),
        ]
        for (url, title) in pages { browser.history.record(url, title: title) }
        defer {
            for (url, _) in pages { browser.history.forget(History.identity(for: url)) }
            browser.closeAll()
            (prefs.returnTakesTop, prefs.arcTabPopup, prefs.engineSuggests, prefs.commandBar, prefs.floatingNewTab) = saved
        }
        prefs.returnTakesTop = top
        prefs.arcTabPopup = arc
        prefs.engineSuggests = false
        prefs.commandBar = false
        prefs.floatingNewTab = true
        for url in open + [front] {
            browser.newTab()
            try XCTUnwrap(browser.active).go(to: url)
        }
        browser.launch()
        XCTAssertTrue(browser.launching, "⌘T's field is up")
        try body(browser)
    }
}
