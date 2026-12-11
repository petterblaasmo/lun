import XCTest
@testable import Search

/// ⌘T raises the floating field for a new Lun, and goes on opening a tab
/// for anybody already using one (NewTabDefault in Prefs.swift).
final class NewTabDefaultTests: XCTestCase {
    private var suite = ""
    private var store: UserDefaults!

    override func setUpWithError() throws {
        suite = "NewTabDefaultTests.\(UUID().uuidString)"
        store = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() {
        store.removePersistentDomain(forName: suite)
    }

    /// What Preferences.init reads after settling.
    private func launch(testing: Bool = false, ranBefore: Bool = false) -> Bool {
        NewTabDefault.settle(store, testing: testing, ranBefore: ranBefore)
        return store.object(forKey: "newtab.floating") as? Bool ?? NewTabDefault.fresh(testing: testing)
    }

    func testFreshInstallGetsTheFloatingFieldAndWritesNoLine() {
        XCTAssertTrue(launch())
        XCTAssertNil(store.object(forKey: "newtab.floating"))
        XCTAssertTrue(store.bool(forKey: NewTabDefault.settledKey))
    }

    func testFreshInstallKeepsTheFieldAtItsSecondLaunch() {
        XCTAssertTrue(launch())
        // What the first run leaves: the welcome walked through, a session.
        store.set(true, forKey: "welcomed")
        XCTAssertTrue(launch(ranBefore: true))
        XCTAssertNil(store.object(forKey: "newtab.floating"))
    }

    func testExistingInstallWithNoLineKeepsATabOfItsOwn() {
        for trace in SidebarDefault.traces {
            store.removePersistentDomain(forName: suite)
            store.set(true, forKey: trace)
            XCTAssertFalse(launch(), trace)
            XCTAssertEqual(store.object(forKey: "newtab.floating") as? Bool, false, trace)
            // And it stays so at every launch after.
            XCTAssertFalse(launch(), trace)
        }
    }

    func testExistingInstallFoundByItsFilesAlone() {
        XCTAssertFalse(launch(ranBefore: true))
        XCTAssertEqual(store.object(forKey: "newtab.floating") as? Bool, false)
    }

    func testAChoiceAlreadyMadeIsLeftAlone() {
        store.set(true, forKey: "welcomed")
        store.set(true, forKey: "newtab.floating")
        XCTAssertTrue(launch(ranBefore: true))
        store.removePersistentDomain(forName: suite)
        store.set(true, forKey: "welcomed")
        store.set(false, forKey: "newtab.floating")
        XCTAssertFalse(launch(ranBefore: true))
    }

    func testTestWorldsKeepATabOfItsOwnAndWriteNothing() {
        XCTAssertFalse(launch(testing: true))
        store.set(true, forKey: "welcomed")
        store.removeObject(forKey: NewTabDefault.settledKey)
        XCTAssertFalse(launch(testing: true, ranBefore: true))
        XCTAssertNil(store.object(forKey: "newtab.floating"))
    }

    /// One settling does not stand in for the other: a Lun that settled
    /// where its tabs go under an earlier build still has ⌘T settled.
    func testSettledApartFromTheTabsPlace() {
        store.set(true, forKey: SidebarDefault.settledKey)
        XCTAssertFalse(launch(ranBefore: true))
        XCTAssertEqual(store.object(forKey: "newtab.floating") as? Bool, false)
    }
}
