import XCTest
@testable import Search

/// Idea 1350: with Search in front, the tab paused last keeps the media keys
/// with no time limit; in the background, the ten-second hand-back stays, and
/// starts over on leaving (#1731). Nothing here waits: the keeper's timer is
/// fired by hand.
@MainActor
final class MediaKeysKeeperTests: XCTestCase {
    final class FakeTab: HandsKeysBack {
        var handed = 0
        func handBack() { handed += 1 }
    }

    private func keeper(active: Bool, keepsInBackground: Bool = false) -> (MediaKeysKeeper, () -> Void) {
        var on = active
        let keeper = MediaKeysKeeper(watching: false)
        keeper.active = { on }
        keeper.keepsInBackground = { keepsInBackground }
        return (keeper, { on.toggle() })
    }

    func testInFrontThePausedTabKeepsTheKeysForGood() {
        let (keeper, _) = keeper(active: true)
        let tab = FakeTab()
        XCTAssertNil(keeper.paused(tab))
        XCTAssertFalse(keeper.handsBack(tab), "ten seconds up, Search in front: kept")
        XCTAssertTrue(keeper.keeping)
    }

    func testInTheBackgroundTheTenSecondsStillHandThemBack() {
        let (keeper, _) = keeper(active: false)
        let tab = FakeTab()
        _ = keeper.paused(tab)
        XCTAssertTrue(keeper.handsBack(tab))
        keeper.left()
        XCTAssertNil(keeper.grace, "nothing was kept: no timer for it")
    }

    func testStayingInTheBackgroundHandsBackTheKeptTab() throws {
        let (keeper, flip) = keeper(active: true)
        let tab = FakeTab()
        _ = keeper.paused(tab)
        XCTAssertFalse(keeper.handsBack(tab))
        flip()
        keeper.left()
        XCTAssertEqual(tab.handed, 0, "only just left")
        let grace = try XCTUnwrap(keeper.grace)
        XCTAssertEqual(grace.fireDate.timeIntervalSinceNow, MediaKeys.wait, accuracy: 2)
        grace.fire()
        XCTAssertEqual(tab.handed, 1)
        XCTAssertFalse(keeper.keeping)
        XCTAssertNil(keeper.grace)
        keeper.left()
        XCTAssertNil(keeper.grace, "handed back once")
    }

    /// Through the app's own notifications, as in use.
    func testAShortSwitchToAnotherAppChangesNothing() throws {
        _ = NSApplication.shared
        var active = true
        let keeper = MediaKeysKeeper()
        keeper.active = { active }
        keeper.keepsInBackground = { false }
        let tab = FakeTab()
        _ = keeper.paused(tab)
        XCTAssertFalse(keeper.handsBack(tab))
        for _ in 1...2 {
            active = false
            NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
            let grace = try XCTUnwrap(keeper.grace)
            active = true
            NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
            XCTAssertFalse(grace.isValid, "back in front: called off")
            XCTAssertNil(keeper.grace)
        }
        XCTAssertEqual(tab.handed, 0)
        XCTAssertTrue(keeper.keeping)
    }

    func testTheTenSecondsRunningOutJustAfterLeavingWait() {
        let (keeper, flip) = keeper(active: true)
        let tab = FakeTab()
        _ = keeper.paused(tab)
        flip()
        keeper.left()
        XCTAssertFalse(keeper.handsBack(tab), "a second after leaving: kept a little longer")
        keeper.grace?.fire()
        XCTAssertEqual(tab.handed, 1)
    }

    func testLeavingTwiceStartsTheTenSecondsOver() throws {
        let (keeper, flip) = keeper(active: true)
        let tab = FakeTab()
        _ = keeper.paused(tab)
        XCTAssertFalse(keeper.handsBack(tab))
        flip()
        keeper.left()
        let first = try XCTUnwrap(keeper.grace)
        keeper.left()
        XCTAssertFalse(first.isValid, "one timer at most")
        XCTAssertEqual(keeper.grace?.isValid, true)
        XCTAssertEqual(tab.handed, 0)
    }

    func testAnotherTabPausedJustAfterLeavingHasItsOwnTenSeconds() {
        let (keeper, flip) = keeper(active: true)
        let first = FakeTab(), second = FakeTab()
        _ = keeper.paused(first)
        XCTAssertFalse(keeper.handsBack(first))
        flip()
        keeper.left()
        XCTAssertTrue(keeper.paused(second) === first, "a newer pause takes the keys at once")
        XCTAssertNil(keeper.grace)
        XCTAssertTrue(keeper.handsBack(second))
    }

    func testPlayedOrClosedJustAfterLeavingLeavesNoTimer() throws {
        let (keeper, flip) = keeper(active: true)
        let tab = FakeTab(), other = FakeTab()
        _ = keeper.paused(tab)
        XCTAssertFalse(keeper.handsBack(tab))
        flip()
        keeper.left()
        let grace = try XCTUnwrap(keeper.grace)
        keeper.forget(other)
        XCTAssertTrue(grace.isValid, "another tab playing: this one is still paused last")
        keeper.forget(tab)
        XCTAssertFalse(grace.isValid)
        XCTAssertNil(keeper.grace)
        XCTAssertEqual(tab.handed, 0)
    }

    /// Its page went to another before its ten seconds were up: they never
    /// run out (Tab.leaving).
    func testATabThatWentElsewhereIsLetGoOf() {
        let (keeper, flip) = keeper(active: true)
        let tab = FakeTab()
        _ = keeper.paused(tab)
        flip()
        keeper.left()
        keeper.grace?.fire()
        XCTAssertEqual(tab.handed, 0)
        keeper.left()
        XCTAssertNil(keeper.grace, "no timer each time Search is left")
    }

    func testTheSettingSwitchedJustAfterLeaving() {
        var keep = false, active = true
        let keeper = MediaKeysKeeper(watching: false)
        keeper.active = { active }
        keeper.keepsInBackground = { keep }
        let tab = FakeTab()
        _ = keeper.paused(tab)
        XCTAssertFalse(keeper.handsBack(tab))
        active = false
        keeper.left()
        keep = true
        keeper.grace?.fire()
        XCTAssertEqual(tab.handed, 0, "on by now: kept")
        XCTAssertTrue(keeper.keeping)
        XCTAssertNil(keeper.grace)
        keep = false
        keeper.settingChanged()
        XCTAssertEqual(tab.handed, 1, "off again, in the background: handed back at once")
    }

    func testOnlyTheTabPausedLastKeepsThem() {
        let (keeper, _) = keeper(active: true)
        let first = FakeTab(), second = FakeTab()
        _ = keeper.paused(first)
        XCTAssertNil(keeper.paused(second), "the first's ten seconds weren't up: nothing kept yet")
        XCTAssertTrue(keeper.handsBack(first), "paused before another: hands back as before")
        XCTAssertFalse(keeper.handsBack(second))
        let third = FakeTab()
        XCTAssertTrue(keeper.paused(third) === second, "a newer pause takes the keys from the one that kept them")
        XCTAssertFalse(keeper.keeping)
    }

    func testPlayingAgainEndsTheKeeping() {
        let (keeper, flip) = keeper(active: true)
        let tab = FakeTab()
        _ = keeper.paused(tab)
        XCTAssertFalse(keeper.handsBack(tab))
        keeper.forget(tab)
        XCTAssertFalse(keeper.keeping)
        flip()
        keeper.left()
        XCTAssertNil(keeper.grace, "playing: nothing to hand back on leaving")
    }

    func testAPauseWhileAnotherAppIsInFrontHandsBackAfterItsTenSeconds() {
        let (keeper, flip) = keeper(active: false)
        let tab = FakeTab()
        _ = keeper.paused(tab)
        flip()
        XCTAssertFalse(keeper.handsBack(tab), "Search in front again when they ran out: kept")
    }

    func testKeepMediaKeysKeepsLastPausedTabInTheBackground() {
        var keep = true
        var active = false
        let keeper = MediaKeysKeeper(watching: false)
        keeper.active = { active }
        keeper.keepsInBackground = { keep }

        let first = FakeTab(), second = FakeTab()
        XCTAssertNil(keeper.paused(first))
        XCTAssertFalse(keeper.handsBack(first), "with keep-in-background on, ten seconds in the background still keeps the keys")
        XCTAssertTrue(keeper.keeping)
        keeper.left()
        XCTAssertNil(keeper.grace, "going to the background does not hand back while the setting is on")
        XCTAssertTrue(keeper.keeping)

        // A newer paused tab still hands back the older kept tab.
        XCTAssertTrue(keeper.paused(second) === first)
        XCTAssertFalse(keeper.handsBack(second))
        XCTAssertTrue(keeper.keeping)

        // Turning the setting off while in the background hands back the kept tab.
        keep = false
        keeper.settingChanged()
        XCTAssertEqual(second.handed, 1)
        XCTAssertFalse(keeper.keeping)

        // Turning it off while Search is active waits until Search leaves.
        keep = true
        active = true
        _ = keeper.paused(first)
        XCTAssertFalse(keeper.handsBack(first))
        keep = false
        keeper.settingChanged()
        XCTAssertEqual(first.handed, 0)
        active = false
        keeper.left()
        keeper.grace?.fire()
        XCTAssertEqual(first.handed, 1)
    }

    func testKeepMediaKeysSettingIsOffByDefaultAndFindable() {
        TestWorld.enter()
        Store.settings.removeObject(forKey: "media.keepKeys")
        defer { Store.settings.removeObject(forKey: "media.keepKeys") }

        let prefs = Preferences()
        XCTAssertFalse(prefs.keepsMediaKeys)
        XCTAssertTrue(SettingsIndex.find("media keys").contains { $0.id == "media.keepKeys" && $0.findOnly && $0.group == "video" })
        XCTAssertTrue(SettingsIndex.find("apple music").contains { $0.id == "media.keepKeys" })
        XCTAssertTrue(SettingsIndex.apply("media.keepKeys", true, to: prefs))
        XCTAssertTrue(prefs.keepsMediaKeys)
        XCTAssertEqual(SettingsIndex.values(prefs)["media.keepKeys"] as? Bool, true)
        XCTAssertTrue(SettingsIndex.apply("media.keepKeys", false, to: prefs))
        XCTAssertFalse(prefs.keepsMediaKeys)
    }
}
