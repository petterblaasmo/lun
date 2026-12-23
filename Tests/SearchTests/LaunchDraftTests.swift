import AppKit
import XCTest
@testable import Search

/// What ⌘T's floating field was left with comes back at the next ⌘T, but
/// words typed over a private page never come back over a regular one
/// (upstream Search #2771, #1752). No window is shown.
@MainActor
final class LaunchDraftTests: XCTestCase {
    private var browser: Browser!
    private var floating = false

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        browser = Browser(record: WindowRecord())
        browser.welcoming = false
        floating = browser.prefs.floatingNewTab
        browser.prefs.floatingNewTab = true
    }

    override func tearDown() async throws {
        browser.prefs.floatingNewTab = floating
        browser.closeAll()
        browser = nil
    }

    private func page(_ name: String, shy: Bool = false) -> Tab {
        let tab = shy ? Tab(shy: true) : Tab(configuration: Web.configuration(space: browser.spaceID))
        tab.restore(url: URL(string: "https://\(name).example/")!, title: name)
        return tab
    }

    private func leave(_ words: String, over tab: Tab) {
        browser.select(tab)
        browser.launch()
        XCTAssertTrue(browser.launching)
        browser.typed = words
        browser.dismiss()
        XCTAssertFalse(browser.launching)
    }

    func testWordsFromAPrivatePageDoNotReachARegularOne() {
        let secret = page("secret", shy: true), regular = page("regular")
        browser.showRow([secret, regular], active: secret.id)
        leave("a private matter", over: secret)
        browser.select(regular)
        browser.launch()
        XCTAssertTrue(browser.launching)
        XCTAssertEqual(browser.typed, "")
        // Nor later, back over the private page: they are let go of.
        browser.dismiss()
        browser.select(secret)
        browser.launch()
        XCTAssertEqual(browser.typed, "")
    }

    func testWordsComeBackOverPrivatePagesAndFromRegularOnes() {
        let secret = page("secret", shy: true), regular = page("regular"), other = page("other")
        browser.showRow([secret, regular, other], active: secret.id)
        leave("a private matter", over: secret)
        browser.launch()
        XCTAssertEqual(browser.typed, "a private matter")
        browser.typed = ""
        browser.dismiss()
        leave("swift actors", over: regular)
        browser.select(other)
        browser.launch()
        XCTAssertEqual(browser.typed, "swift actors")
    }

    /// The window's only tab, private, moved to another space with the field
    /// up: the regular tab left in its place has none of its words, nor a
    /// question for the engine. Each key's field alike.
    func testTheOnlyPrivateTabMovedAwayTakesItsWordsWithIt() {
        let prefs = browser.prefs
        let was = (prefs.usesSpaces, prefs.engineSuggests, browser.spaces)
        prefs.usesSpaces = true
        prefs.engineSuggests = true
        let other = Space(id: UUID(), name: "Other", colour: 0)
        browser.spaces.append(other)
        defer {
            (prefs.usesSpaces, prefs.engineSuggests, browser.spaces) = was
            Disk.drain()
            try? FileManager.default.removeItem(at: Store.file("session-\(other.id.uuidString).json"))
        }
        let raise: [(String, () -> Void)] = [
            ("⌘T", { self.browser.launch() }), ("⌘K", { self.browser.summon() }), ("⌘L", { self.browser.edit() })]
        for (key, up) in raise {
            let secret = page("secret", shy: true)
            browser.showRow([secret], active: secret.id)
            up()
            browser.typed = "a private matter"
            browser.move(secret, toSpace: other.id)
            XCTAssertEqual(browser.active?.shy, false, key)
            XCTAssertEqual(browser.typed, "", key)
            XCTAssertNil(browser.engineQuestion(for: browser.typed), key)
            browser.dismiss()
        }
    }

    /// A page that opens a window in front puts its tab there without
    /// picking it (createWebViewWith): the words of a private new tab stay
    /// that tab's, out of the field over the regular one.
    func testARegularTabPutInFrontHasNoneOfThePrivateWords() {
        let secret = Tab(shy: true), regular = Tab(configuration: Web.configuration(space: browser.spaceID))
        browser.showRow([secret, regular], active: secret.id)
        browser.typed = "a private matter"
        browser.activeID = regular.id
        XCTAssertEqual(browser.typed, "")
        XCTAssertEqual(regular.draft, "")
        browser.select(secret)
        XCTAssertEqual(browser.typed, "a private matter", "its own words, back in it alone")
        XCTAssertEqual(regular.draft, "")
    }

    func testARegularTabsWordsAreStillItsDraft() {
        let one = Tab(configuration: Web.configuration(space: browser.spaceID)), two = page("two"), secret = page("secret", shy: true)
        browser.showRow([one, two, secret], active: one.id)
        browser.typed = "swift actors"
        browser.select(secret)
        browser.select(two)
        browser.select(one)
        XCTAssertEqual(browser.typed, "swift actors")
    }

    /// The field over other apps, raised with a private page in front in
    /// Lun, then with a regular one.
    func testTheFieldFromAnyAppKeepsNoPrivateWordsForARegularPage() {
        let prefs = Shared.prefs, launcher = Launcher.shared, front = Front.shared.browser
        let was = (prefs.launcher, prefs.bench)
        prefs.launcher = true
        // Its panel and key left alone, as the bench has them.
        prefs.bench = true
        Front.shared.set(browser)
        defer {
            launcher.dismiss(keeping: false)
            Front.shared.set(front)
            (prefs.launcher, prefs.bench) = was
        }
        let secret = page("secret", shy: true), regular = page("regular")
        browser.showRow([secret, regular], active: secret.id)
        launcher.show()
        launcher.type("a private matter")
        launcher.dismiss()
        launcher.show()
        XCTAssertEqual(launcher.typed, "a private matter", "the same page")
        launcher.dismiss()
        browser.select(regular)
        launcher.show()
        XCTAssertEqual(launcher.typed, "")
        launcher.type("swift actors")
        launcher.dismiss()
        launcher.show()
        XCTAssertEqual(launcher.typed, "swift actors")
    }
}
