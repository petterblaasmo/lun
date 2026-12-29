import AppKit
import XCTest
@testable import Search

/// The first time the tabs are put away with ⌘S, and never again, a line
/// says what brings them back: pressed by mistake, as Save is everywhere
/// else, it left a window with no tabs and no buttons at every launch
/// (Search #2835, #1793).
@MainActor
final class FoldToldTests: XCTestCase {
    private var browser: Browser!

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        ShortcutStore.shared.resetAll()
        browser = opened()
        Store.settings.removeObject(forKey: Browser.foldTold)
    }

    override func tearDown() async throws {
        browser.closeAll()
        ShortcutStore.shared.resetAll()
        // The tests' world is someone who knows (TestWorld.enter).
        Store.settings.set(true, forKey: Browser.foldTold)
    }

    private func opened(_ layout: TabsLayout = .left) -> Browser {
        Shared.prefs.tabsLayout = layout
        let browser = Browser(record: WindowRecord())
        browser.folded = false
        return browser
    }

    func testTheFirstFoldSaysWhatBringsTheTabsBackOnce() {
        browser.toggleFold()
        XCTAssertTrue(browser.folded)
        XCTAssertEqual(browser.announcement, "Sidebar hidden. ⌘S brings it back")
        browser.toggleFold()
        XCTAssertFalse(browser.folded)
        XCTAssertNil(browser.announcement, "back: hidden no more")
        browser.toggleFold()
        XCTAssertTrue(browser.folded)
        XCTAssertNil(browser.announcement, "said once")
    }

    func testWithTheTabsAcrossTheTop() {
        browser.closeAll()
        browser = opened(.top)
        XCTAssertFalse(browser.sidebar)
        browser.toggleFold()
        XCTAssertTrue(browser.folded)
        XCTAssertEqual(browser.announcement, "Tabs hidden. ⌘S brings them back")
    }

    func testTheKeyIsTheOneItHasNow() {
        ShortcutStore.shared.assign(KeyCombo("s", option: true), to: "view.fold")
        browser.toggleFold()
        XCTAssertEqual(browser.announcement, "Sidebar hidden. ⌥⌘S brings it back")
    }

    func testWithNoKeyTheMenuIsNamed() {
        XCTAssertEqual(Browser.foldedLine(sidebar: true, key: nil), "Sidebar hidden. View › Show Sidebar brings it back")
        XCTAssertEqual(Browser.foldedLine(sidebar: false, key: nil), "Tabs hidden. View › Show Tab Bar brings them back")
    }

    func testBringingThemOutSaysNothing() {
        browser.folded = true
        browser.toggleFold()
        XCTAssertFalse(browser.folded)
        XCTAssertNil(browser.announcement)
        XCTAssertFalse(Store.settings.bool(forKey: Browser.foldTold), "still to be told")
    }

    /// ⌘S has the column out or away before it returns, sliding or fading.
    func testItIsDoneAtOnceWithAndWithoutReduceMotion() {
        defer { Motion.testReduceMotion = nil }
        for reduced in [false, true] {
            Motion.testReduceMotion = reduced
            browser.folded = true
            browser.toggleFold()
            XCTAssertFalse(browser.folded, "Reduce Motion \(reduced)")
            browser.toggleFold()
            XCTAssertTrue(browser.folded, "Reduce Motion \(reduced)")
        }
    }

    func testAColumnThatOnlyNarrowsSaysNothing() {
        let was = Shared.prefs.foldsToIcons
        defer { Shared.prefs.foldsToIcons = was }
        Shared.prefs.foldsToIcons = true
        XCTAssertTrue(browser.layout.shrinks)
        browser.toggleFold()
        XCTAssertFalse(browser.folded)
        XCTAssertNil(browser.announcement)
        XCTAssertFalse(Store.settings.bool(forKey: Browser.foldTold))
    }

    func testAWindowThatOpensFoldedNeedsNoTelling() {
        var record = WindowRecord()
        record.folded = true
        let lived = Browser(record: record)
        defer { lived.closeAll() }
        XCTAssertTrue(lived.folded)
        XCTAssertTrue(Store.settings.bool(forKey: Browser.foldTold))
        browser.toggleFold()
        XCTAssertTrue(browser.folded)
        XCTAssertNil(browser.announcement)
    }

    /// What the reporter tried: Settings › the layout they already had.
    func testTheLayoutPickedAgainBringsTheTabsOut() {
        Browsers.register(browser)
        defer { Browsers.discard(browser) }
        browser.toggleFold()
        XCTAssertTrue(browser.folded)
        Browser.showTabs()
        XCTAssertFalse(browser.folded)
        XCTAssertNil(browser.announcement)
        // Kept out of sight by Settings, it stays there.
        let was = Shared.prefs.sideHides
        defer { Shared.prefs.sideHides = was }
        Shared.prefs.sideHides = true
        browser.folded = true
        Browser.showTabs()
        XCTAssertTrue(browser.folded)
    }
}
