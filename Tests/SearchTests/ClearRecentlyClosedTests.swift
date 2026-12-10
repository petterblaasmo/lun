import AppKit
import XCTest
@testable import Search

/// Clearing history takes the tabs and windows closed in the same range, of
/// the same spaces and profile, from History › Recently Closed, ⇧⌘T and ⌘Z
/// (#1391), and leaves every other one there to come back.
@MainActor
final class ClearRecentlyClosedTests: XCTestCase {
    private var made: [Browser] = []
    private var kept: (spaces: Bool, groups: Bool)?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        kept = (prefs.usesSpaces, prefs.usesTabGroups)
        prefs.usesSpaces = true
        prefs.usesTabGroups = true
        // Nor anything an earlier test closed.
        for profile in Set(Browsers.closed.map(\.profile)) { Browsers.forgetClosed(of: profile, since: .distantPast) }
    }

    override func tearDown() async throws {
        // Nothing closed here left for another test's ⇧⌘T.
        for profile in Set(made.map(\.profileID)) { made.first { $0.profileID == profile }?.clearHistory() }
        for browser in made {
            let window = browser.window
            if Browsers.all.contains(where: { $0 === browser }) { Browsers.discard(browser) }
            browser.closeAll()
            browser.window = nil
            window?.contentView = nil
            window?.close()
        }
        made.removeAll()
        if let kept { (Shared.prefs.usesSpaces, Shared.prefs.usesTabGroups) = kept }
        try await super.tearDown()
    }

    // MARK: - tabs

    func testClearingAllHistoryEmptiesRecentlyClosed() throws {
        let browser = window()
        let tabs = pages(["a", "b", "c", "d"], in: browser)
        browser.close(tabs[1])
        browser.closingTogether(.tabs) { _ in tabs[2...].forEach { browser.close($0) } }
        XCTAssertEqual(browser.recentlyClosed.count, 2)
        XCTAssertTrue(browser.canUndoClose, "⌘Z would bring the last close back")

        browser.clearHistory()

        XCTAssertEqual(browser.ghosts.map(\.url), [])
        XCTAssertTrue(browser.recentlyClosed.isEmpty)
        XCTAssertFalse(browser.canUndoClose, "⌘Z has nothing cleared to bring back")
        XCTAssertNil(Browser.lastClose)
        let count = browser.tabs.count
        browser.reopen()
        XCTAssertEqual(browser.tabs.count, count, "⇧⌘T brings back nothing cleared")
    }

    func testClearingARangeKeepsWhatWasClosedBefore() throws {
        let browser = window()
        let tabs = pages(["a", "b", "c", "d"], in: browser)
        browser.close(tabs[1])
        let cutoff = pause()
        browser.closingTogether(.tabs) { _ in tabs[2...].forEach { browser.close($0) } }

        clear(browser, since: cutoff)

        XCTAssertEqual(names(browser.ghosts), ["b"], "only the tab closed before the range stays")
        browser.reopen()
        XCTAssertEqual(browser.active?.address, url("b"), "⇧⌘T still brings back what wasn't cleared")
    }

    /// A bulk close comes back whole or not at all: one that began before
    /// the range and ended in it goes whole.
    func testABulkCloseAcrossTheCutoffGoesWhole() throws {
        let browser = window()
        let tabs = pages(["a", "b", "c", "d"], in: browser)
        browser.close(tabs[1])
        var cutoff = Date()
        browser.closingTogether(.tabs) { _ in
            browser.close(tabs[2])
            cutoff = pause()
            browser.close(tabs[3])
        }

        clear(browser, since: cutoff)

        XCTAssertEqual(names(browser.ghosts), ["b"])
    }

    /// A pin taken away with its row's cross, which ⌘Z alone puts back.
    func testClearingForgetsAPinTakenAway() throws {
        let browser = window()
        let tabs = pages(["a", "b"], in: browser)
        browser.pin(tabs[1])
        tabs[1].rest(at: nil)
        browser.removePin(tabs[1])
        XCTAssertNotNil(Browser.removedPin)

        browser.clearHistory()

        XCTAssertNil(Browser.removedPin)
        XCTAssertFalse(browser.canUndoClose)
    }

    /// A closed group is remembered by name while its tabs can come back.
    func testAGroupClosedBeforeTheRangeStillComesBack() throws {
        let browser = window()
        let tabs = pages(["a", "b", "c"], in: browser)
        let group = browser.addTabGroup(containing: tabs[1])
        browser.renameTabGroup(group, to: "Trip")
        browser.closeTabGroup(group)
        let cutoff = pause()
        browser.close(tabs[2])

        clear(browser, since: cutoff)

        XCTAssertEqual(names(browser.ghosts), ["b"])
        browser.reopen()
        XCTAssertEqual(browser.tabGroups.map(\.name), ["Trip"])
    }

    /// The windows of a profile share its history: what was closed in
    /// another of them goes too.
    func testClearingEmptiesThisProfilesOtherWindows() throws {
        let browser = window(), other = window()
        other.close(pages(["a", "b"], in: other)[1])

        browser.clearHistory()

        XCTAssertEqual(names(other.ghosts), [])
    }

    // MARK: - windows

    func testClearingAllHistoryForgetsClosedWindows() throws {
        let browser = window()
        _ = pages(["a"], in: browser)
        closed(with: ["w1"])
        closed(with: ["w2"])
        XCTAssertNotNil(Browsers.lastClosedAt)

        browser.clearHistory()

        XCTAssertNil(Browsers.lastClosedAt, "⇧⌘T has no closed window to bring back")
    }

    func testClearingARangeKeepsTheWindowClosedBefore() throws {
        let browser = window()
        _ = pages(["a"], in: browser)
        closed(with: ["w1"])
        let cutoff = pause()
        closed(with: ["w2"])

        clear(browser, since: cutoff)

        XCTAssertEqual(closedPages, [["w1"]])
        XCTAssertEqual(try reopened().tabs.map(\.address), [url("w1")])
    }

    // MARK: - one space's history

    func testClearingOneSpaceTakesOnlyItsClosedTabs() throws {
        let apart = space("Apart")
        let browser = window()
        browser.close(pages(["a", "b"], in: browser)[1])
        browser.enter(apart)
        browser.close(pages(["secret", "secret-2"], in: browser)[1])
        XCTAssertEqual(names(browser.ghosts), ["b", "secret-2"])

        browser.clearHistory(in: apart)
        XCTAssertEqual(names(browser.ghosts), ["b"], "the space's own go, the others' stay")
        browser.enter(Space.firstID)
        browser.reopen()
        XCTAssertTrue(browser.tabs.contains { $0.address == self.url("b") }, "and still come back")
    }

    /// The other way round: the history the first space keeps with the
    /// spaces signed in with it.
    func testClearingTheSharedHistoryLeavesASignedOutSpacesClosedTabs() throws {
        let apart = space("Apart"), shared = space("Shared", shares: true)
        let browser = window()
        browser.close(pages(["a", "b"], in: browser)[1])
        browser.enter(shared)
        browser.close(pages(["c", "d"], in: browser)[1])
        browser.enter(apart)
        browser.close(pages(["secret", "secret-2"], in: browser)[1])

        browser.clearHistory(in: Space.firstID)

        XCTAssertEqual(names(browser.ghosts), ["secret-2"])
    }

    func testARangeOfOneSpaceTakesOnlyWhatWasClosedInBoth() throws {
        let apart = space("Apart")
        let browser = window()
        browser.enter(apart)
        browser.close(pages(["secret", "early"], in: browser)[1])
        let cutoff = pause()
        browser.close(pages(["secret", "late"], in: browser)[1])
        browser.enter(Space.firstID)
        browser.close(pages(["a", "b"], in: browser)[1])

        clear(browser, in: apart, since: cutoff)

        XCTAssertEqual(names(browser.ghosts), ["early", "b"])
    }

    /// A closed window with tabs in two spaces: the cleared space's go, and
    /// the window still comes back with the other's.
    func testClearingOneSpaceTakesOnlyItsTabsFromAClosedWindow() throws {
        let apart = space("Apart")
        let browser = window()
        _ = pages(["a"], in: browser)
        closed(with: ["w1"], and: ["secret"], in: apart)
        XCTAssertEqual(closedPages, [["secret", "w1"]])

        browser.clearHistory(in: apart)

        XCTAssertEqual(closedPages, [["w1"]])
        let back = try reopened()
        back.enter(Space.firstID)
        XCTAssertTrue(back.tabs.contains { $0.address == self.url("w1") })
        back.enter(apart)
        XCTAssertFalse(back.tabs.contains { $0.address == self.url("secret") })
    }

    func testAClosedWindowWithOnlyTheClearedSpacesTabsGoes() throws {
        let apart = space("Apart")
        let browser = window()
        _ = pages(["a"], in: browser)
        closed(with: ["w1"])
        closed(with: [], and: ["secret"], in: apart)

        browser.clearHistory(in: apart)

        XCTAssertEqual(closedPages, [["w1"]])
    }

    // MARK: - profiles

    func testClearingOneProfileLeavesAnothersClosedTabsAndWindows() throws {
        let work = Profiles.shared.add(named: "Work")
        defer { Profiles.shared.delete(work.id) }
        let browser = window(), theirs = window(in: work.home)
        XCTAssertEqual(theirs.profileID, work.id)
        browser.close(pages(["a", "b"], in: browser)[1])
        theirs.close(pages(["x", "y"], in: theirs)[1])
        closed(with: ["w1"])
        closed(with: ["work"], from: work.home)

        browser.clearHistory()
        XCTAssertEqual(names(browser.ghosts), [])
        XCTAssertEqual(names(theirs.ghosts), ["y"])
        XCTAssertEqual(closedPages, [["work"]])

        theirs.clearHistory()
        XCTAssertEqual(names(theirs.ghosts), [])
        XCTAssertEqual(closedPages, [])
    }

    // MARK: - the pieces

    private func url(_ name: String) -> URL { URL(string: "https://example.com/\(name)")! }
    private func names(_ ghosts: [Browser.Ghost]) -> [String] { ghosts.map(\.url.lastPathComponent) }

    /// The pages in each closed window, pins apart.
    private var closedPages: [[String]] {
        Browsers.closed.map { window in
            window.record.rows.values.flatMap(\.tabs).filter { $0.pin == nil }
                .compactMap { URL(string: $0.url)?.lastPathComponent }.sorted()
        }
    }

    /// A moment that nothing before it and nothing after it shares.
    private func pause() -> Date {
        Thread.sleep(forTimeInterval: 0.02)
        defer { Thread.sleep(forTimeInterval: 0.02) }
        return Date()
    }

    /// The last hour, at a time that has it start at `cutoff`.
    private func clear(_ browser: Browser, in space: UUID? = nil, since cutoff: Date) {
        browser.clearHistory(in: space, range: .lastHour, now: cutoff.addingTimeInterval(3_600))
    }

    /// Signed out of the others, with a history of its own, or sharing it.
    private func space(_ name: String, shares: Bool = false) -> UUID {
        let space = Space(id: UUID(), name: name, colour: 1, sharesSignIns: shares)
        Spaces.write(Spaces.read() + [space])
        return space.id
    }

    /// A browser with a window of its own far off every screen, never
    /// ordered in, known to Browsers as a window made by Browsers.open is.
    @discardableResult
    private func window(in space: UUID = Space.firstID) -> Browser {
        let browser = Browser(record: WindowRecord(space: space))
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 800, height: 500),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        browser.window = window
        Browsers.register(browser)
        made.append(browser)
        return browser
    }

    /// The space on screen's row, these pages alone, asleep.
    @discardableResult
    private func pages(_ names: [String], in browser: Browser) -> [Tab] {
        let tabs = names.map { name in
            let tab = Tab(configuration: Web.configuration(space: browser.spaceID))
            tab.restore(url: url(name), title: name)
            return tab
        }
        browser.showRow(tabs, active: tabs[0].id)
        return tabs
    }

    /// A window of `from`'s with these pages, and `others` in another of its
    /// spaces, closed while others stay open.
    private func closed(with names: [String], from home: UUID = Space.firstID, and others: [String] = [], in other: UUID? = nil) {
        let browser = window(in: home)
        if !names.isEmpty { pages(names, in: browser) }
        if let other {
            browser.enter(other)
            pages(others, in: browser)
        }
        let count = Browsers.closed.count
        if let window = browser.window { Browsers.closing(window) }
        XCTAssertEqual(Browsers.closed.count, count + 1)
    }

    /// The last closed window, as ⇧⌘T opens it, without a window made.
    private func reopened() throws -> Browser {
        let browser = Browser(record: try XCTUnwrap(Browsers.closed.last).record)
        made.append(browser)
        return browser
    }
}
