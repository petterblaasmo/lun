import AppKit
import WebKit
import XCTest
@testable import Search

/// The page a link to another app leaves behind closes by itself
/// (LeftoverTabs.swift): which links leave one over, which pages may go,
/// when, and what is left after it. No test run opens an app: the answer it
/// would have given is LeftoverTabs.appTakes.
@MainActor
final class LeftoverTabsTests: XCTestCase {
    private let zoom = URL(string: "zoommtg://meeting.example/join?confno=1")!

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        LeftoverTabs.wait = 0.2
        LeftoverTabs.appTakes = true
    }

    override func tearDown() {
        LeftoverTabs.wait = 5
        LeftoverTabs.appTakes = true
        super.tearDown()
    }

    // MARK: - which pages

    func testAppLinksLeaveTheirPageOverButEmailAndPhoneLinksDont() {
        for scheme in ["zoommtg", "msteams", "slack", "figma", "x-apple.systempreferences", "ZOOMMTG"] {
            XCTAssertTrue(LeftoverTabs.leaves(scheme: scheme), scheme)
        }
        for scheme in ["mailto", "tel", "sms", "facetime", "facetime-audio", "TEL"] {
            XCTAssertFalse(LeftoverTabs.leaves(scheme: scheme), scheme)
        }
    }

    /// A server's redirect to an app's link was taken for the tab's address,
    /// and the tab came back on that, white.
    func testAnAppsLinkIsNoTabsAddress() {
        for scheme in ["https", "HTTP", "file", "about", "data", "blob", "webkit-extension"] {
            XCTAssertTrue(Web.shows(scheme: scheme), scheme)
        }
        for scheme in ["zoommtg", "msteams", "mailto", "tel", "javascript", "", nil] {
            XCTAssertFalse(Web.shows(scheme: scheme), scheme ?? "none")
        }
    }

    /// Kept, the empty history of a page that never came was all the tab
    /// came back with, and its address was never asked for.
    func testATabWhosePageNeverCameKeepsNoHistory() {
        let tab = linked()
        XCTAssertNil(tab.web.backForwardList.currentItem)
        XCTAssertNil(tab.keepsake)
    }

    /// A tab whose page has handed its link over, `changed` from there.
    private func linked(bench: Bool = false, shy: Bool = false, _ changed: (Tab) -> Void = { _ in }) -> Tab {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let tab = Tab(shy: shy, bench: bench, configuration: configuration)
        tab.errand = Errand(link: true, asked: 1)
        changed(tab)
        return tab
    }

    func testOnlyAPageALinkOpenedGoes() {
        XCTAssertTrue(LeftoverTabs.closes(linked()), "a link from another app, or a ⌘-click")
        XCTAssertFalse(LeftoverTabs.closes(linked { $0.errand.link = false }), "one you opened yourself")
        XCTAssertTrue(LeftoverTabs.closes(linked { $0.errand.link = false; $0.opener = UUID() }), "one a page opened")
        XCTAssertFalse(LeftoverTabs.closes(linked { $0.pin = "Z" }), "a pin")
        XCTAssertFalse(LeftoverTabs.closes(linked { $0.name = "Mandagsmøtet" }), "one you named")
        XCTAssertFalse(LeftoverTabs.closes(linked { $0.agent = true }), "a coding agent's")
        XCTAssertFalse(LeftoverTabs.closes(linked { $0.asYou = true }), "a coding agent's, signed in as you")
        XCTAssertFalse(LeftoverTabs.closes(linked(bench: true)), "a script's")
        XCTAssertFalse(LeftoverTabs.closes(linked(shy: true)), "a private one: nothing could bring it back")
    }

    func testNotOneYouHaveUsedNorOneAskedAboutTwice() {
        XCTAssertFalse(LeftoverTabs.closes(linked { $0.errand.used = true }))
        XCTAssertFalse(LeftoverTabs.closes(linked { $0.errand.asked = 2 }))
        XCTAssertFalse(LeftoverTabs.closes(linked { $0.errand.asked = 0 }), "nothing handed over")
    }

    func testAPressAScrollOrAReloadIsUsingIt() {
        let touched = linked(), reloaded = linked()
        let page = touched.web
        XCTAssertFalse(touched.errand.used)
        // What a press on the page and two fingers over it both call.
        page.onTouch?()
        XCTAssertTrue(touched.errand.used)
        reloaded.reload(byHand: false)
        XCTAssertFalse(reloaded.errand.used, "a load Lun tries again by itself")
        reloaded.reload()
        XCTAssertTrue(reloaded.errand.used)
    }

    func testAPageGoneFurtherInIsYoursButItsOwnFragmentIsNot() {
        let meeting = URL(string: "https://meeting.example/j/1?pwd=fake")!
        let handed = URL(string: "https://meeting.example/j/1?pwd=fake#success")!
        let other = URL(string: "https://meeting.example/help")!
        XCTAssertFalse(LeftoverTabs.wentOn(back: [], here: meeting, forward: []))
        XCTAssertFalse(LeftoverTabs.wentOn(back: [meeting], here: handed, forward: []), "the page saying it is done")
        XCTAssertTrue(LeftoverTabs.wentOn(back: [meeting], here: other, forward: []))
        XCTAssertTrue(LeftoverTabs.wentOn(back: [], here: meeting, forward: [other]), "been further in, and back")
        XCTAssertFalse(LeftoverTabs.wentOn(back: [], here: nil, forward: []), "no page at all: a link sent straight on")
    }

    func testTheLineSaysWhichAppAndWhatUndoesIt() {
        XCTAssertEqual(LeftoverTabs.said("Zoom", key: "⇧⌘T"), "Closed the page that opened Zoom. ⇧⌘T brings it back")
        XCTAssertTrue(LeftoverTabs.said("Zoom", key: nil).contains("Reopen Closed Tab"), "with no key of its own")
    }

    // MARK: - in a window

    private func window() -> Browser {
        let browser = Browser(record: WindowRecord())
        addTeardownBlock { @MainActor in browser.closeAll() }
        return browser
    }

    /// A page of its own in the row, there and quiet; one `from` another has
    /// asked for its app.
    private func add(_ name: String, to browser: Browser, from opener: Tab? = nil) async -> Tab {
        let tab = Tab(configuration: Web.configuration(space: browser.spaceID))
        tab.restore(url: URL(string: "about:blank#\(name)")!, title: name)
        browser.prepare(tab)
        tab.opener = opener?.id
        if opener != nil { tab.errand.asked = 1 }
        browser.insert(tab, at: browser.tabs.count)
        _ = tab.wake()
        _ = tab.web
        _ = await until { !tab.loading }
        return tab
    }

    private func open(_ tab: Tab, in browser: Browser) -> Bool { browser.tabs.contains { $0 === tab } }

    private func until(_ done: () -> Bool, within seconds: TimeInterval = 5) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { try? await Task.sleep(for: .milliseconds(20)) }
        return done()
    }

    private func settle() async { try? await Task.sleep(for: .milliseconds(800)) }

    /// The page itself goes, never another, and you are where you were; from
    /// behind, it moves nobody.
    func testThePageThatHandedItsLinkOnGoesAndNothingElse() async {
        let browser = window()
        let invite = await add("invite", to: browser), reading = await add("reading", to: browser)
        browser.select(reading)
        browser.select(invite)
        let front = await add("front", to: browser, from: invite)
        browser.select(front)
        browser.openApp(zoom, name: "Zoom", from: front.web)
        let gone = await until { !self.open(front, in: browser) }
        XCTAssertTrue(gone)
        XCTAssertEqual(browser.activeID, invite.id, "back on the page with the link")
        XCTAssertEqual(browser.announcement?.hasPrefix("Closed the page that opened Zoom."), true)

        let behind = await add("behind", to: browser, from: invite)
        browser.select(reading)
        browser.openApp(zoom, name: "Zoom", from: behind.web)
        let goneToo = await until { !self.open(behind, in: browser) }
        XCTAssertTrue(goneToo)
        XCTAssertEqual(browser.activeID, reading.id, "one behind doesn't take you from what you read")
        XCTAssertTrue(open(invite, in: browser))
    }

    func testAPhoneLinkANoFromTheAppOrAHandOnThePageKeepsIt() async {
        let browser = window()
        let home = await add("home", to: browser)
        let call = await add("call", to: browser, from: home)
        browser.openApp(URL(string: "tel:+10000000000")!, name: "FaceTime", from: call.web)

        LeftoverTabs.appTakes = false
        let refused = await add("refused", to: browser, from: home)
        browser.openApp(zoom, name: "Zoom", from: refused.web)

        LeftoverTabs.appTakes = true
        let used = await add("used", to: browser, from: home)
        browser.openApp(zoom, name: "Zoom", from: used.web)
        used.errand.used = true

        await settle()
        for tab in [call, refused, used] { XCTAssertTrue(open(tab, in: browser), tab.title) }
        XCTAssertTrue(browser.ghosts.isEmpty)
    }

    /// Not while it plays: once it has gone quiet, it goes.
    func testAPageWithSoundIsLeftUntilItIsQuiet() async {
        let browser = window()
        let home = await add("home", to: browser)
        let playing = await add("playing", to: browser, from: home)
        browser.select(home)
        playing.noisy = true
        browser.openApp(zoom, name: "Zoom", from: playing.web)
        await settle()
        XCTAssertTrue(open(playing, in: browser))
        playing.noisy = false
        let gone = await until { !self.open(playing, in: browser) }
        XCTAssertTrue(gone)
    }

    /// The last tab: what closing the last tab does, an empty one in its place.
    func testTheLastTabLeavesAnEmptyOne() async {
        let browser = window()
        let only = await add("only", to: browser)
        only.errand = Errand(link: true, asked: 1)
        browser.showRow([only], active: only.id)
        browser.openApp(zoom, name: "Zoom", from: only.web)
        let gone = await until { !self.open(only, in: browser) }
        XCTAssertTrue(gone)
        XCTAssertEqual(browser.tabs.count, 1)
        XCTAssertEqual(browser.tabs.first?.isBlank, true)
    }

    /// ⇧⌘T brings it back, and back, it is an ordinary tab that waits for you.
    func testBroughtBackItDoesNotHandOverOrCloseAgain() async {
        let browser = window()
        let home = await add("home", to: browser)
        let page = await add("page", to: browser, from: home)
        browser.select(page)
        browser.openApp(zoom, name: "Zoom", from: page.web)
        let gone = await until { !self.open(page, in: browser) }
        XCTAssertTrue(gone)
        XCTAssertEqual(browser.ghosts.last?.left, true)

        browser.reopen()
        let back = browser.tabs.first { $0.address?.fragment() == "page" }
        guard let back else { return XCTFail("not brought back") }
        XCTAssertTrue(LeftoverTabs.holds(back), "it asks for no app by itself")
        XCTAssertFalse(LeftoverTabs.closes(back))
        back.errand.used = true
        XCTAssertFalse(LeftoverTabs.holds(back), "until you do something with it")
        XCTAssertFalse(LeftoverTabs.closes(back), "and it is yours from here on")
    }

    func testASessionFileOnlyNamesAPageThatLeft() throws {
        var entry = Session.Entry(url: "https://page.example/", title: "Page")
        let plain = String(decoding: try JSONEncoder().encode(entry), as: UTF8.self)
        XCTAssertFalse(plain.contains("left"), "the file is what it always was")
        entry.left = true
        XCTAssertEqual(try JSONDecoder().decode(Session.Entry.self, from: JSONEncoder().encode(entry)).left, true)
    }

    /// A small window opened for a link from another app goes whole; ⇧⌘T
    /// brings its page back into the row.
    func testASmallWindowGoesWithItsPage() async throws {
        let browser = window()
        let before = LittleWindow.all.count
        LittleWindow.show(try XCTUnwrap(URL(string: "about:blank#meeting")), for: browser, front: false)
        let little = try XCTUnwrap(LittleWindow.all.last)
        let web = little.tab.web
        XCTAssertTrue(little.tab.errand.link)
        let loaded = await until { !little.tab.loading }
        XCTAssertTrue(loaded)
        little.tab.errand.asked = 1
        browser.openApp(zoom, name: "Zoom", from: web)
        let gone = await until { LittleWindow.all.count == before }
        XCTAssertTrue(gone)
        XCTAssertEqual(browser.ghosts.last?.left, true)
    }

    func testAnAddressTypedOverAnotherAppIsYours() throws {
        let browser = window()
        LittleWindow.show(try XCTUnwrap(URL(string: "about:blank")), for: browser, front: false, typed: true)
        let little = try XCTUnwrap(LittleWindow.all.last)
        XCTAssertFalse(little.tab.errand.link)
        little.close()
    }

    // MARK: - from a real page

    /// All the way from a page's script: handed on once, closed, brought
    /// back, and not handed on again until it is pressed.
    func testARealPageIsClosedOnceAndNeverHandsItsLinkOnTwice() async throws {
        let server = try LocalPageServer(["/meeting": .init(type: "text/html", body: """
        <title>Meeting</title><script>location.href = 'x-apple.systempreferences:com.apple.preference.security'</script>
        """)])
        let browser = window()
        let savedSites = browser.prefs.appSites, savedHanded = Browser.handedOff
        browser.prefs.appSites = ["127.0.0.1": ["com.apple.systempreferences"]]
        Browser.handedOff = []
        defer {
            browser.prefs.appSites = savedSites
            Browser.handedOff = savedHanded
            server.stop()
        }
        let home = await add("home", to: browser)
        browser.select(home)
        // As a link from another app.
        browser.arrive(server.url("/meeting"))
        let page = try XCTUnwrap(browser.active)
        XCTAssertNotEqual(page.id, home.id)
        let gone = await until({ !self.open(page, in: browser) }, within: 10)
        XCTAssertTrue(gone)
        XCTAssertEqual(Browser.handedOff, ["x-apple.systempreferences: allowed"])
        XCTAssertEqual(browser.activeID, home.id)

        browser.reopen()
        let held = await until({ Browser.handedOff.count == 2 }, within: 10)
        XCTAssertTrue(held)
        XCTAssertEqual(Browser.handedOff.last, "x-apple.systempreferences: held")
        await settle()
        XCTAssertEqual(browser.active?.address?.path(), "/meeting", "and it stays")
        // Closed with its window and brought back with that, the same.
        let kept = browser.session(browser.tabs, active: browser.activeID)
        XCTAssertEqual(kept.tabs.filter { $0.left == true }.map(\.url), [server.url("/meeting").absoluteString])
    }
}
