import AppKit
import XCTest
@testable import Search

/// The address field's words stay with the tab they were typed in, and a
/// choice in it opens where Return would open it, whichever of ⌘T, ⌘L and ⌘K
/// raised it (#1752, upstream Search #2771). No window is shown.
@MainActor
final class FieldWordsAndTargetsTests: XCTestCase {
    private var browser: Browser!
    private var was: (floating: Bool, split: Bool, spaces: Bool, command: Bool) = (false, false, false, false)
    private var files: [URL] = []
    private let site = SearchSite(name: "Site", host: "site.example", template: "https://site.example/?q=%s")

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        browser = Browser(record: WindowRecord())
        browser.welcoming = false
        let prefs = browser.prefs
        was = (prefs.floatingNewTab, prefs.splitView, prefs.usesSpaces, prefs.commandBar)
        prefs.floatingNewTab = true
    }

    override func tearDown() async throws {
        browser.closeAll()
        let prefs = browser.prefs
        (prefs.floatingNewTab, prefs.splitView, prefs.usesSpaces, prefs.commandBar) = was
        browser = nil
        Disk.drain()
        for file in files { try? FileManager.default.removeItem(at: file) }
    }

    private func page(_ name: String) -> Tab {
        let tab = Tab(configuration: Web.configuration(space: browser.spaceID))
        browser.prepare(tab)
        tab.restore(url: URL(string: "https://\(name).example/")!, title: name)
        return tab
    }

    private func blank() -> Tab {
        let tab = Tab(configuration: Web.configuration(space: browser.spaceID))
        browser.prepare(tab)
        return tab
    }

    /// Where a tab is, or is on its way to.
    private func place(_ tab: Tab?) -> String? { tab?.address?.absoluteString }

    // MARK: - words typed in an empty tab

    func testWordsInAnEmptyHalfOfASplitAreThereOnComingBack() {
        browser.prefs.splitView = true
        let one = page("one"), empty = blank()
        browser.showRow([one, empty], active: empty.id, splits: [TabSplit(tabs: [one.id, empty.id], focused: empty.id)])
        browser.typed = "fjords"
        browser.focusPane(one)
        XCTAssertEqual(browser.typed, "", "the page beside it has no words of its own")
        browser.focusPane(empty)
        XCTAssertEqual(browser.typed, "fjords")
        // Emptied, it stays empty.
        browser.typed = ""
        browser.focusPane(one)
        browser.focusPane(empty)
        XCTAssertEqual(browser.typed, "")
    }

    func testWordsChangedInAnEmptyTabGoThroughAnotherSpaceAsTheyAre() {
        browser.prefs.usesSpaces = true
        let spaces = browser.spaces, home = browser.spaceID, away = UUID()
        defer { browser.spaces = spaces }
        browser.spaces = [Space(id: home, name: "Home", colour: 0), Space(id: away, name: "Away", colour: 1)]
        files.append(Store.file("session-\(away.uuidString).json"))
        let one = page("one"), empty = blank()
        browser.showRow([one, empty], active: empty.id)
        browser.typed = "fjords"
        for words in ["fjords", "fjords in june"] {
            browser.typed = words
            browser.switchSpace(to: away)
            browser.switchSpace(to: home)
            XCTAssertEqual(browser.activeID, empty.id)
            XCTAssertEqual(browser.typed, words)
        }
        // ⌘K's words, looking for a tab, are not the empty tab's.
        browser.summon()
        browser.typed = "one"
        browser.switchSpace(to: away)
        browser.switchSpace(to: home)
        XCTAssertEqual(browser.typed, "fjords in june")
        // Cleared, it is an empty tab like any other, and goes.
        browser.typed = ""
        browser.switchSpace(to: away)
        XCTAssertFalse(browser.parked[home]?.tabs.contains { $0 === empty } ?? true)
        browser.switchSpace(to: home)
    }

    /// ⌘K on an empty tab, its words forgotten once they found a tab, by
    /// Return or by a click. An empty tab with nothing typed goes when left.
    func testWordsThatFoundATabAreNotTheEmptyTabsOwn() throws {
        for click in [false, true] {
            let one = page("one"), empty = blank()
            browser.showRow([one, empty], active: empty.id)
            empty.draft = "on"
            browser.typed = "on"
            browser.summon()
            browser.typed = "one"
            let row = try XCTUnwrap(browser.offers.first)
            XCTAssertEqual(row.tab, one.id)
            if click { browser.take(row) } else { browser.submit() }
            XCTAssertEqual(browser.activeID, one.id)
            XCTAssertEqual(browser.typed, "")
            XCTAssertEqual(empty.draft, "")
        }
    }

    /// "new tab" typed in an empty tab: that tab is the new one, rather than
    /// left behind with the command in its field.
    func testACommandsWordsStayInNoTab() throws {
        browser.prefs.floatingNewTab = false
        browser.prefs.commandBar = true
        for click in [false, true] {
            let one = page("one"), empty = blank()
            browser.showRow([one, empty], active: empty.id)
            browser.typed = "new tab"
            let row = try XCTUnwrap(browser.offers.first)
            XCTAssertEqual(row.kind, .command(.newTab))
            if click { browser.take(row) } else { browser.submit() }
            XCTAssertEqual(browser.typed, "")
            XCTAssertEqual(browser.tabs.filter(\.isBlank).map(\.draft), [""])
        }
    }

    /// Nor in ⌘T's field, for the next ⌘T.
    func testACommandsWordsDoNotComeBackAtTheNextCommandT() {
        browser.prefs.commandBar = true
        browser.showRow([page("one")], active: nil)
        browser.launch()
        browser.typed = "history"
        browser.submit()
        XCTAssertEqual(browser.active?.page?.kind, .history)
        browser.launch()
        XCTAssertTrue(browser.launching)
        XCTAssertEqual(browser.typed, "")
    }

    // MARK: - where a choice goes

    /// ⌘L over a peek is about the peek: a row clicked goes there, as Return
    /// does, and the page under it stays.
    func testAClickedRowGoesToThePeekTheFieldIsAbout() {
        let one = page("one"), peek = page("peek")
        browser.showRow([one], active: one.id)
        browser.peekTab = peek
        browser.peekFrom = one.id
        defer { browser.closePeek() }
        browser.edit()
        XCTAssertTrue(browser.editingPeek)
        browser.take(Suggestion(key: "two.example", title: "", url: URL(string: "https://two.example/")!, kind: .visited))
        XCTAssertEqual(peek.address?.host(), "two.example")
        XCTAssertEqual(one.address?.host(), "one.example")
        XCTAssertFalse(browser.editing)
    }

    /// search://history clicked is History in its own tab, as with Return:
    /// not in the empty tab ⌘K was pressed on, nor over ⌘L's page.
    func testAClickedPageOfLunsGetsItsOwnTab() throws {
        let one = page("one"), empty = blank()
        browser.showRow([one, empty], active: empty.id)
        browser.summon()
        browser.typed = "search://history"
        browser.take(try XCTUnwrap(browser.offers.last))
        XCTAssertNil(empty.page, "not in the empty tab")
        let history = try XCTUnwrap(browser.active)
        XCTAssertEqual(history.page?.kind, .history)

        browser.select(one)
        browser.edit()
        browser.typed = "search://history"
        browser.take(Suggestion(key: "search://history", title: "", url: InternalPage(.history).url, kind: .known))
        XCTAssertNil(one.page)
        XCTAssertEqual(browser.activeID, history.id, "one of each")
    }

    /// ⌘Return in ⌘T's field opens in front, with a site to search in it as
    /// without one. In ⌘L's it still opens behind the page.
    func testCommandReturnInCommandTsFieldOpensASitesSearchInFront() {
        let one = page("one")
        browser.showRow([one], active: one.id)
        browser.launch()
        browser.siteChip = site
        browser.typed = "pandas"
        browser.submit(aside: true)
        XCTAssertEqual(browser.tabs.count, 2)
        XCTAssertNotEqual(browser.activeID, one.id)
        XCTAssertEqual(place(browser.active), "https://site.example/?q=pandas")

        browser.select(one)
        browser.edit()
        browser.siteChip = site
        browser.typed = "llamas"
        browser.submit(aside: true)
        XCTAssertEqual(browser.tabs.count, 3)
        XCTAssertEqual(browser.activeID, one.id)
    }

    /// The site in ⌘L's field is that field's: words typed as a tab's
    /// address are searched for with your engine.
    func testASiteInTheFieldIsNotForATabsOwnAddress() {
        let prefs = browser.prefs, engine = (prefs.engine, prefs.customEngine)
        prefs.engine = .custom
        prefs.customEngine = "https://engine.example/?q=%s"
        defer { (prefs.engine, prefs.customEngine) = engine }
        let one = page("one"), two = page("two")
        browser.showRow([one, two], active: one.id)
        browser.edit()
        browser.siteChip = site
        XCTAssertEqual(browser.fieldDestination(for: "pandas"), site.url(for: "pandas"))
        XCTAssertEqual(browser.destination(for: "pandas"), browser.searchURL(for: "pandas"))
        browser.beginTabEdit(two, card: false)
        XCTAssertEqual(browser.editingTab, two.id)
        browser.tabDraft = "pandas"
        browser.commitTabEdit()
        XCTAssertEqual(place(two), "https://engine.example/?q=pandas")
    }

    // MARK: - what the field is up for

    /// ⌘T's or ⌘K's field up, and a space with an empty tab in front gone to:
    /// that tab's own field.
    func testAnotherSpacesEmptyTabHasItsOwnField() {
        browser.prefs.usesSpaces = true
        let spaces = browser.spaces, home = browser.spaceID, away = UUID()
        defer { browser.spaces = spaces }
        browser.spaces = [Space(id: home, name: "Home", colour: 0), Space(id: away, name: "Away", colour: 1)]
        files.append(Store.file("session-\(away.uuidString).json"))
        let one = page("one")
        for (key, up) in [("⌘T", { self.browser.launch() }), ("⌘K", { self.browser.summon() })] {
            browser.showRow([one], active: one.id)
            up()
            XCTAssertNotEqual(browser.fieldMode, .thisTab, key)
            browser.switchSpace(to: away)
            XCTAssertEqual(browser.active?.isBlank, true, key)
            XCTAssertEqual(browser.fieldMode, .blank, key)
            XCTAssertTrue(browser.editing, key)
            browser.switchSpace(to: home)
        }
    }

    /// ⌘ held, K twice, then T, and ⌘ let go of: ⌘T's field stays up, where
    /// the walk down ⌘K's list took its New Tab row.
    func testLettingGoOfCommandAfterCommandTTakesNothing() {
        let one = page("one"), two = page("two")
        browser.showRow([one, two], active: one.id)
        browser.summon()
        browser.stepSummon()
        browser.launch()
        browser.landSummon()
        XCTAssertTrue(browser.launching)
        XCTAssertEqual(browser.tabs.count, 2)
        XCTAssertEqual(browser.activeID, one.id)
        // The walk still lands where it stopped without ⌘T.
        browser.dismiss()
        browser.summon()
        browser.picked = nil
        browser.stepSummon()
        browser.landSummon()
        XCTAssertEqual(browser.activeID, two.id)
    }
}
