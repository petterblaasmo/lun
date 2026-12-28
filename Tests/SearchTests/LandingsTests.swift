import AppKit
import XCTest
@testable import Search

/// What lands without coming to the front warms its place once (Landings):
/// a link opened behind its row, one that went into a folded group that
/// group's heading, a tab sent to another space that space's button. What no
/// hand did warms nothing.
@MainActor
final class LandingsTests: XCTestCase {
    private var browser: Browser!
    private var restore: (() -> Void)?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        browser = Browser(record: WindowRecord())
        browser.leaveFiles()
        browser.welcoming = false
        let prefs = browser.prefs
        let was = (prefs.lazyTabs, prefs.usesTabGroups, prefs.usesSpaces, Motion.instant)
        restore = { (prefs.lazyTabs, prefs.usesTabGroups, prefs.usesSpaces, Motion.instant) = was }
        // A tab behind waits to be looked at: nothing is loaded here.
        prefs.lazyTabs = true
        prefs.usesTabGroups = true
        Motion.instant = false
        try XCTUnwrap(browser.active ?? browser.tabs.last).restore(url: link("page"), title: "page")
    }

    override func tearDown() async throws {
        browser.closeAll()
        browser = nil
        restore?()
        try await super.tearDown()
    }

    private func link(_ name: String) -> URL { URL(string: "https://\(name).example/")! }
    private func glows(_ place: UUID) -> Bool { browser.landings.beat(on: place) != nil }

    func testAGlowIsBegunOnceAndIsOverInItsTime() throws {
        let landings = Landings()
        var now: TimeInterval = 100
        landings.now = { now }
        let place = UUID()
        XCTAssertNil(landings.beat(on: place))
        landings.land(on: place)
        let first = try XCTUnwrap(landings.beat(on: place))
        XCTAssertTrue(landings.begin(first, on: place))
        XCTAssertFalse(landings.begin(first, on: place), "a row made again while it glows doesn't start over")
        XCTAssertEqual(landings.beat(on: place), first, "it is still the same glow")
        now += 0.3
        landings.land(on: place)
        let second = try XCTUnwrap(landings.beat(on: place))
        XCTAssertNotEqual(second, first, "another landing there is another glow")
        XCTAssertFalse(landings.begin(first, on: place))
        XCTAssertTrue(landings.begin(second, on: place))
        now += Motion.warmth
        XCTAssertNil(landings.beat(on: place))
    }

    /// A fade with nothing moving: Reduce Motion keeps it, Reduce animations
    /// takes it.
    func testReduceMotionKeepsItAndReduceAnimationsDoesNot() {
        let was = Motion.testReduceMotion
        defer { Motion.testReduceMotion = was }
        let place = UUID()
        Motion.testReduceMotion = true
        browser.landings.land(on: place)
        XCTAssertTrue(glows(place))
        Motion.instant = true
        XCTAssertFalse(glows(place))
    }

    func testEveryLinkOpenedBehindGlowsAndOneInFrontDoesNot() throws {
        let page = try XCTUnwrap(browser.active)
        let one = browser.openFromHistory(link("one"), from: page, foreground: false)
        let two = browser.openFromHistory(link("two"), from: page, foreground: false)
        XCTAssertTrue(glows(one.id) && glows(two.id), "each its own")
        XCTAssertNotEqual(browser.landings.beat(on: one.id), browser.landings.beat(on: two.id))
        browser.openBookmark(link("three"), behind: true)
        XCTAssertTrue(glows(try XCTUnwrap(browser.tabs.first { $0.address == link("three") }).id), "a bookmark's too")
        let front = browser.openFromHistory(link("front"), from: page, foreground: true)
        XCTAssertFalse(glows(front.id))
    }

    /// A tab opened with no hand behind it (a script's, an extension's, one
    /// brought back) goes by `open` alone, and a script's never glows.
    func testWhatNoHandDidGlowsNothing() throws {
        let page = try XCTUnwrap(browser.active)
        let quiet = browser.open(link("quiet"), foreground: false, from: page, mayWait: true)
        XCTAssertFalse(glows(quiet.id))
        let scripts = Tab(bench: true)
        browser.insert(scripts, at: browser.tabs.count)
        browser.landed(scripts)
        XCTAssertFalse(glows(scripts.id))
        let elsewhere = Tab()
        browser.landed(elsewhere)
        XCTAssertFalse(glows(elsewhere.id), "not one of this window's")
        browser.landed(page)
        XCTAssertFalse(glows(page.id), "the page on screen is its own sign")
    }

    func testInAFoldedGroupItsHeadingGlows() throws {
        let page = try XCTUnwrap(browser.active)
        let group = browser.addTabGroup(containing: page)
        let open = browser.openFromHistory(link("open"), from: page, foreground: false)
        XCTAssertTrue(glows(open.id))
        XCTAssertFalse(glows(group))
        browser.toggleTabGroup(group)
        XCTAssertEqual(browser.tabGroups.first { $0.id == group }?.collapsed, true)
        let folded = browser.openFromHistory(link("folded"), from: page, foreground: false)
        XCTAssertFalse(glows(folded.id))
        XCTAssertTrue(glows(group))
    }

    func testAPeekKeptGlows() throws {
        let peek = Tab()
        peek.restore(url: link("peek"), title: "peek")
        browser.peekTab = peek
        browser.peekFrom = browser.activeID
        browser.keepPeek()
        XCTAssertEqual(browser.activeID, peek.id)
        XCTAssertTrue(glows(peek.id))
    }

    func testATabSentToAnotherSpaceGlowsOnThatSpacesButton() throws {
        browser.prefs.usesSpaces = true
        let other = Space(id: UUID(), name: "Other", colour: 1, sharesSignIns: true)
        Spaces.known[other.id] = other
        browser.spaces.append(other)
        browser.parked[other.id] = Parked(tabs: [], active: nil)
        defer {
            browser.parked[other.id] = nil
            Spaces.known[other.id] = nil
        }
        let tab = Tab(configuration: Web.configuration(space: browser.spaceID))
        tab.restore(url: URL(string: "about:blank#going")!, title: "going")
        browser.insert(tab, at: browser.tabs.count)
        browser.move(tab, toSpace: other.id)
        XCTAssertTrue(browser.parked[other.id]?.tabs.contains { $0.id == tab.id } == true)
        XCTAssertTrue(glows(other.id))
        XCTAssertFalse(glows(tab.id))
        XCTAssertFalse(glows(browser.spaceID))
    }
}
