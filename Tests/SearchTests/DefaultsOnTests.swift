import AppKit
import WebKit
import XCTest
@testable import Search

/// The switches on for everyone who never touched them (Drice, 25 Nov 2026):
/// on with no line in the settings, off with a line saying off, and the
/// reads outside Preferences agreeing. Lun keeps some of upstream's off
/// (`lunOffKeys`): Try HTTPS first, minimizing the floating video and
/// taking click IDs off links.
@MainActor
final class DefaultsOnTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    static let keys = ["tabs.undoReopens", "video.keys", "tabs.popupWindows", "tabs.frontBeside",
                       "tabs.swipeBackCloses", "wheel.smooth", "reader.follows", "pages.capture", "sites.styles",
                       "home.grid", Motion.lightKey, "pins.folders", "commandbar",
                       "sidebar.player", "tabs.pinCounts", "links.little"]
    /// Still off unless turned on. The loading line was on from 25 Nov
    /// 2026 until 27 Nov (221e0ba7): it showed by itself.
    static let offKeys = ["fold.loadingLine", "search.suggest", "pages.bounce", "passwords.fill.prove", "tabs.lazy", "links.little.tabs"]
    /// On upstream, off in Lun (RetiredSettings): a site with no HTTPS
    /// waited for the attempt over HTTPS to run out, and the floating
    /// video's minimize was retired at its default. Taking click IDs off
    /// links broke newsletters' unsubscribe links (Privacy.swift).
    static let lunOffKeys = ["privacy.httpsFirst", "float.minimize", "privacy.clickIDs"]

    private func read(_ prefs: Preferences) -> [String: Bool] {
        ["tabs.undoReopens": prefs.undoReopensTab,
         "video.keys": prefs.videoKeys && VideoKeys.on,
         "tabs.popupWindows": prefs.popupWindows,
         "tabs.frontBeside": prefs.frontLinksBeside,
         "tabs.swipeBackCloses": prefs.swipeBackCloses,
         "wheel.smooth": prefs.wheelGlides && WheelGlide.on,
         "reader.follows": prefs.readerFollowsLook,
         "pages.capture": prefs.capturesPages,
         "sites.styles": prefs.sitesStyles && SiteStyles.shared.on,
         "home.grid": prefs.homeGrid,
         Motion.lightKey: prefs.lightMotion,
         "pins.folders": prefs.pinFolders,
         "commandbar": prefs.commandBar,
         "sidebar.player": prefs.showsPlayer,
         "tabs.pinCounts": prefs.showsPinCounts,
         "links.little": prefs.littleLinks]
    }

    func testOnWithNoLineOffWithALineSayingOff() {
        let store = Store.settings
        let all = Self.keys + Self.offKeys + Self.lunOffKeys
        let saved = Dictionary(uniqueKeysWithValues: all.map { ($0, store.object(forKey: $0)) })
        let savedLowPower = Motion.testLowPower
        defer {
            for (key, value) in saved {
                if let value { store.set(value, forKey: key) } else { store.removeObject(forKey: key) }
            }
            Motion.testLowPower = savedLowPower
            _ = Preferences()
        }

        all.forEach(store.removeObject(forKey:))
        let fresh = Preferences()
        XCTAssertEqual(read(fresh), Dictionary(uniqueKeysWithValues: Self.keys.map { ($0, true) }))
        XCTAssertFalse(fresh.engineSuggests)
        XCTAssertFalse(fresh.bounces)
        XCTAssertFalse(fresh.asksBeforeFilling)
        XCTAssertFalse(fresh.lazyTabs)
        XCTAssertFalse(fresh.showsLoadingLine, "the loading line, off unless turned on")
        XCTAssertFalse(fresh.linksFindTabs)
        XCTAssertFalse(fresh.triesHTTPSFirst || HTTPSFirst.on, "Try HTTPS first, off in Lun")
        XCTAssertFalse(fresh.floatMinimizes || Float.minimizes, "minimize the floating video, off in Lun")
        XCTAssertFalse(fresh.removesClickIDs || ClickIDs.on, "take click IDs off links, off in Lun")
        // Read where they are used, outside Preferences, the same way.
        Motion.testLowPower = true
        XCTAssertTrue(Motion.savingPower, "Save power in Low Power Mode, on")
        store.set("dark", forKey: "reader.look")
        XCTAssertEqual(Reader.look, .dark, "reading mode follows the look chosen")
        store.removeObject(forKey: "reader.look")
        // Nothing is written for a default.
        XCTAssertTrue((Self.keys + Self.lunOffKeys).allSatisfy { store.object(forKey: $0) == nil })

        Self.keys.forEach { store.set(false, forKey: $0) }
        let off = Preferences()
        XCTAssertEqual(read(off), Dictionary(uniqueKeysWithValues: Self.keys.map { ($0, false) }))
        XCTAssertFalse(Motion.savingPower, "turned off, it stays off")
        XCTAssertEqual(Reader.look, .light, "turned off, the article is light")
    }

    func testInlinePredictionsFollowTheMacUntilChosen() {
        let store = Store.settings
        let saved = store.object(forKey: "inlinePredictions")
        let kept = UserDefaults.standard.object(forKey: Preferences.inlinePredictionsKey)
        defer {
            if let saved { store.set(saved, forKey: "inlinePredictions") } else { store.removeObject(forKey: "inlinePredictions") }
            if let kept { UserDefaults.standard.set(kept, forKey: Preferences.inlinePredictionsKey) }
            else { UserDefaults.standard.removeObject(forKey: Preferences.inlinePredictionsKey) }
        }
        store.removeObject(forKey: "inlinePredictions")
        // An earlier build's false, written with no choice made, goes.
        UserDefaults.standard.set(false, forKey: Preferences.inlinePredictionsKey)
        let fresh = Preferences()
        XCTAssertEqual(fresh.inlinePredictions, Preferences.macPredicts)
        XCTAssertNil(UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")?[Preferences.inlinePredictionsKey])
        XCTAssertNil(store.object(forKey: "inlinePredictions"))

        store.set(false, forKey: "inlinePredictions")
        let chosen = Preferences()
        XCTAssertFalse(chosen.inlinePredictions)
        XCTAssertEqual(UserDefaults.standard.object(forKey: Preferences.inlinePredictionsKey) as? Bool, false)
    }

    func testWheelGlideSpringIsMonotonicConservesDistanceAndClampsFrameDrops() {
        var spring = WheelGlide.Spring()
        spring.add(CGVector(dx: 0, dy: -WheelGlide.line))
        var deltas: [CGFloat] = []
        var settled = false
        for _ in 0..<120 {
            let result = spring.step(dt: 1.0 / 120)
            deltas.append(result.delta.dy)
            if result.settled {
                settled = true
                break
            }
        }
        XCTAssertTrue(settled, "Single notch settles cleanly")
        XCTAssertEqual(deltas.reduce(0, +), -WheelGlide.line, "Exact pixel distance conserved")
        XCTAssertTrue(deltas.allSatisfy { $0 <= 0 }, "No overshoot or reverse step")
        // Smooth ramp-in: first 120 Hz frame does not spike higher than the peak frame.
        let peak = deltas.map { abs($0) }.max() ?? 0
        XCTAssertLessThan(abs(deltas.first ?? 0), peak, "Spring ramps in smoothly instead of spiking on frame 1")

        // A heavy-page main-thread stall (e.g. 150 ms) is clamped to maxFrame so it cannot jump.
        var stalled = WheelGlide.Spring()
        stalled.add(CGVector(dx: 0, dy: -WheelGlide.line * 3))
        let firstJump = stalled.step(dt: 0.15)
        XCTAssertFalse(firstJump.settled)
        XCTAssertLessThan(abs(firstJump.delta.dy), WheelGlide.line, "Frame-drop clamp prevents huge jumps on stalled frames")

        // Chaining notches mid-glide conserves total distance; reversing direction drops leftover momentum.
        var chained = WheelGlide.Spring()
        chained.add(CGVector(dx: 0, dy: -WheelGlide.line))
        for _ in 0..<6 { _ = chained.step(dt: 1.0 / 120) }
        chained.add(CGVector(dx: 0, dy: -WheelGlide.line))
        var total = chained.done.dy
        for _ in 0..<160 {
            let r = chained.step(dt: 1.0 / 120)
            total += r.delta.dy
            if r.settled { break }
        }
        XCTAssertEqual(total, -WheelGlide.line * 2, "Chained notches conserve full distance")

        var reversed = WheelGlide.Spring()
        reversed.add(CGVector(dx: 0, dy: -WheelGlide.line * 2))
        for _ in 0..<4 { _ = reversed.step(dt: 1.0 / 120) }
        let atTurn = reversed.moved.dy
        reversed.add(CGVector(dx: 0, dy: WheelGlide.line))
        XCTAssertEqual(reversed.velocity.dy, 0, "Reversing scroll direction resets momentum immediately")
        XCTAssertEqual(reversed.target.dy, atTurn + WheelGlide.line, accuracy: 0.001)
    }

    /// A step plays one frame of the screen's, however late it comes: a hitch
    /// has the glide wait, not catch up in one jump.
    func testAWheelGlideStepIsOneFrameHoweverLateItComes() {
        XCTAssertEqual(WheelGlide.stepInterval(nominal: 1.0 / 60), 1.0 / 60)
        XCTAssertEqual(WheelGlide.stepInterval(nominal: 1.0 / 120), 1.0 / 120)
        XCTAssertEqual(WheelGlide.stepInterval(nominal: nil), WheelGlide.timerStep, "no screen to keep time with")
        XCTAssertEqual(WheelGlide.stepInterval(nominal: 0), WheelGlide.timerStep)
        XCTAssertEqual(WheelGlide.stepInterval(nominal: 1), WheelGlide.maxFrame)
        XCTAssertEqual(WheelGlide.stepInterval(nominal: 0.001), WheelGlide.minFrame)
    }

    /// Fingers landing on a trackpad stop what is left of a notch.
    func testAWheelGlideStopsWhenATrackpadTakesOver() throws {
        let on = WheelGlide.on
        defer { WheelGlide.on = on }
        WheelGlide.on = true
        try XCTSkipIf(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, "nothing glides with Reduce Motion")
        let page = PageView(frame: CGRect(x: 0, y: 0, width: 600, height: 400), configuration: WKWebViewConfiguration())
        func event(_ units: CGScrollEventUnit, _ change: (CGEvent) -> Void) throws -> NSEvent {
            let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: units, wheelCount: 1, wheel1: 0, wheel2: 0, wheel3: 0))
            change(cg)
            return try XCTUnwrap(NSEvent(cgEvent: cg))
        }
        func notch() throws -> NSEvent {
            try event(.line) {
                $0.setIntegerValueField(.scrollWheelEventIsContinuous, value: 0)
                $0.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: -1)
                $0.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: -1)
            }
        }
        func trackpad(phase: Int64, momentum: Int64) throws -> NSEvent {
            try event(.pixel) {
                $0.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
                $0.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
                $0.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
            }
        }
        page.scrollWheel(with: try notch())
        XCTAssertTrue(page.glider.gliding)
        page.scrollWheel(with: try trackpad(phase: 0, momentum: 2))
        XCTAssertTrue(page.glider.gliding, "the end of an earlier glide of the trackpad's isn't fingers")
        page.scrollWheel(with: try trackpad(phase: 128, momentum: 0))
        XCTAssertFalse(page.glider.gliding, "fingers resting on it are")
        page.scrollWheel(with: try notch())
        XCTAssertTrue(page.glider.gliding, "and the next notch glides again")
        page.glider.stop()
    }
}
