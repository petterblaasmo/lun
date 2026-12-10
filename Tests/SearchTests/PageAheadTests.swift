import AppKit
import Combine
import XCTest
@testable import Search

/// The page of a space on its way in, on the stage halfway through the
/// slide (Browser.showAhead), whatever is in front there: a web page,
/// Search's own page, an empty tab or a pair of Split View (#358). The
/// stage is told, and only the stage: SplitStage draws the page from what
/// `ahead` holds, and nothing publishes from the window itself.
@MainActor
final class PageAheadTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testSettingsInFrontComesAheadAndTellsTheStageAlone() throws {
        try withSpaces { browser, other in
            let settings = tab(in: other, browser)
            settings.show(InternalPage(.settings))
            browser.parked[other.id] = Parked(tabs: [settings], active: settings.id)
            try assertAhead(browser, other, shows: [settings], split: nil)
        }
    }

    func testAnEmptyTabInFrontComesAhead() throws {
        try withSpaces { browser, other in
            // From a page: from an empty tab, the one on screen stays (BlankAheadTests).
            let page = tab(in: browser.space, browser)
            page.show(InternalPage(.history))
            browser.showRow([page], active: page.id)
            let blank = tab(in: other, browser)
            XCTAssertTrue(blank.isBlank)
            browser.parked[other.id] = Parked(tabs: [blank], active: blank.id)
            try assertAhead(browser, other, shows: [blank], split: nil)
        }
    }

    func testAPairInFrontComesAheadAsAPair() throws {
        try withSpaces { browser, other in
            let left = tab(in: other, browser), right = tab(in: other, browser)
            right.show(InternalPage(.history))
            let pair = TabSplit(tabs: [left.id, right.id], sizes: [0.3, 0.7], focused: right.id)
            browser.parked[other.id] = Parked(tabs: [left, right], active: right.id, splits: [pair])
            try assertAhead(browser, other, shows: [left, right], split: pair)
            XCTAssertEqual(SplitStage.shown(browser.ahead.shown, in: browser).focused, right.id,
                           "The page in front of the pair is the one focused")
        }
    }

    func testWithSplitViewOffAPairsPageComesAlone() throws {
        try withSpaces(splitView: false) { browser, other in
            let left = tab(in: other, browser), right = tab(in: other, browser)
            left.show(InternalPage(.history))
            let pair = TabSplit(tabs: [left.id, right.id])
            browser.parked[other.id] = Parked(tabs: [left, right], active: left.id, splits: [pair])
            browser.showAhead(other.id)
            let shown = try XCTUnwrap(browser.ahead.shown)
            XCTAssertEqual(shown.tabs.map(\.id), [left.id])
            XCTAssertNil(shown.split)
        }
    }

    func testBroughtBackShortTheStageShowsItsOwnAgain() throws {
        try withSpaces { browser, other in
            let mine = try XCTUnwrap(browser.active)
            let settings = tab(in: other, browser)
            settings.show(InternalPage(.settings))
            browser.parked[other.id] = Parked(tabs: [settings], active: settings.id)
            browser.showAhead(other.id)
            XCTAssertNotNil(browser.ahead.shown)

            var told = 0
            let watch = browser.ahead.objectWillChange.sink { _ in told += 1 }
            defer { watch.cancel() }
            browser.showAhead(browser.spaceID)
            XCTAssertEqual(told, 1, "The stage is told it is its own space's again")
            XCTAssertNil(browser.pageAhead)
            XCTAssertEqual(SplitStage.shown(browser.ahead.shown, in: browser).tabs.map(\.id), [mine.id])

            // Taking a space clears it whether or not anything was ahead:
            // only a change is told.
            browser.pageAhead = nil
            XCTAssertEqual(told, 1)
        }
    }

    // MARK: - helpers

    /// Halfway through the slide to `space`: the stage is told, once, and
    /// shows `tabs` (in `split`); the window publishes nothing.
    private func assertAhead(_ browser: Browser, _ space: Space, shows tabs: [Tab], split: TabSplit?,
                             file: StaticString = #filePath, line: UInt = #line) throws {
        var stageTold = 0, windowTold = 0
        let stage = browser.ahead.objectWillChange.sink { _ in stageTold += 1 }
        let window = browser.objectWillChange.sink { _ in windowTold += 1 }
        defer {
            stage.cancel()
            window.cancel()
        }
        browser.showAhead(space.id)
        XCTAssertEqual(stageTold, 1, "The stage is told of the page ahead", file: file, line: line)
        XCTAssertEqual(windowTold, 0, "…and the window isn't drawn again for it", file: file, line: line)
        let shown = SplitStage.shown(browser.ahead.shown, in: browser)
        XCTAssertEqual(shown.tabs.map(\.id), tabs.map(\.id), "The stage shows the coming space's page", file: file, line: line)
        XCTAssertEqual(shown.split, split, file: file, line: line)
        XCTAssertTrue(browser.pageAhead === shown.tabs.first { $0.id == shown.focused }, file: file, line: line)

        // Said again by the slide (a swipe back and on): nothing new to draw.
        browser.showAhead(space.id)
        XCTAssertEqual(stageTold, 1, "Told once", file: file, line: line)
    }

    private func withSpaces(splitView: Bool = true, _ body: (Browser, Space) throws -> Void) throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        browser.leaveFiles()
        let prefs = browser.prefs
        let saved = (prefs.usesSpaces, prefs.splitView)
        prefs.usesSpaces = true
        prefs.splitView = splitView
        let other = Space(id: UUID(), name: "Other", colour: 1, sharesSignIns: true)
        Spaces.known[other.id] = other
        browser.spaces.append(other)
        defer {
            browser.pageAhead = nil
            browser.parked[other.id] = nil
            browser.closeAll()
            Spaces.known[other.id] = nil
            prefs.usesSpaces = saved.0
            prefs.splitView = saved.1
        }
        try body(browser, other)
    }

    private func tab(in space: Space, _ browser: Browser) -> Tab {
        let tab = Tab(configuration: Web.configuration(space: space.id))
        browser.prepare(tab)
        return tab
    }
}
