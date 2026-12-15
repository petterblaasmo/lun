import XCTest
@testable import Search

/// ⌘R reloads even on a page that takes the key itself, as Google Sheets
/// does for Fill Right (#500): it is one of the keys a page never gets
/// first. ⇧⌘R and ⌥⌘R still go to the page first.
@MainActor
final class ReloadKeyFirstTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testReloadIsNeverThePagesFirst() {
        XCTAssertTrue(ContentView.keptFromPage("r", shifted: false, option: false))
    }

    func testTheOtherKeysOnRAreThePagesFirst() {
        XCTAssertFalse(ContentView.keptFromPage("r", shifted: true, option: false))
        XCTAssertFalse(ContentView.keptFromPage("r", shifted: false, option: true))
    }

    func testTheKeysKeptBeforeAreKeptStill() {
        XCTAssertTrue(ContentView.keptFromPage("t", shifted: false, option: false))
        XCTAssertTrue(ContentView.keptFromPage("w", shifted: true, option: false))
        XCTAssertTrue(ContentView.keptFromPage("n", shifted: true, option: false))
        XCTAssertTrue(ContentView.keptFromPage("[", shifted: true, option: false))
        XCTAssertFalse(ContentView.keptFromPage("f", shifted: false, option: false))
        XCTAssertFalse(ContentView.keptFromPage("[", shifted: false, option: false))
    }

    /// Slack, GitHub and others have a menu of their own on ⌘K: theirs on
    /// the first press, Search Tabs on the second (PressAgain).
    func testSearchTabsIsThePagesFirst() {
        XCTAssertFalse(ContentView.keptFromPage("k", shifted: false, option: false))
    }

    /// Cleared in Settings › Shortcuts, ⌘R is freed before the page's turn
    /// is decided, and goes to the page.
    func testClearedReloadFreesTheKey() throws {
        let store = ShortcutStore.shared
        let reload = try XCTUnwrap(Command.named("view.reload"))
        let combo = KeyCombo("r")
        XCTAssertFalse(store.isFreed(combo))
        store.clear(reload.id)
        defer { store.reset(reload.id) }
        XCTAssertTrue(store.isFreed(combo))
    }
}
