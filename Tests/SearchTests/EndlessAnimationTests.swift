import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The glow under an empty tab's field (Breath) never ends on its own. It
/// went on in a window nobody could be looking at: behind another app's,
/// covered, minimised. It rests there now, goes on from where it rested, and
/// asks for no more frames than a breath that slow needs. In front, it takes
/// a few breaths and rests too: breathing for ever kept the window server
/// drawing the window while an empty tab was in front (#493).
@MainActor
final class EndlessAnimationTests: XCTestCase {
    private var windows: [NSWindow] = []
    private var looked = Breath.looked

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        looked = Breath.looked
        // CI's runners have Reduce Motion on, and under it there is no breath
        // to look for (as PeekSkeletonTests' sweep, Tests/known-failures.txt).
        Motion.testReduceMotion = false
    }

    override func tearDown() async throws {
        Breath.looked = looked
        Motion.testReduceMotion = nil
        Motion.breaths = 3
        for window in windows { window.contentView = nil; window.close() }
        windows.removeAll()
        try await super.tearDown()
    }

    func testTheBreathAsksForThirtyFramesASecond() throws {
        let breath = try XCTUnwrap(Motion.loop(.breathe, CAAnimationGroup()))
        XCTAssertEqual(breath.preferredFrameRateRange.maximum, 30)
        XCTAssertEqual(breath.preferredFrameRateRange.preferred, 30)
        // The ring says a page is coming: it keeps the screen's own pace.
        let spin = try XCTUnwrap(Motion.loop(.spin, CABasicAnimation(keyPath: "transform.rotation.z")))
        XCTAssertEqual(spin.preferredFrameRateRange.maximum, 0)
    }

    /// A test's window is far off every screen and its app is never the one
    /// in use: as a window behind another app's, or minimised.
    func testNoBreathInAWindowNobodyCanSee() async throws {
        let window = makeWindow()
        try await settle()
        XCTAssertFalse(Breath.looked(window))
        XCTAssertNotNil(glow(in: window), "the glow is there")
        XCTAssertNil(animation(in: window), "and holds still")
    }

    func testTheBreathRestsAndGoesOnFromWhereItWas() async throws {
        var seen = true
        Breath.looked = { _ in seen }
        let window = makeWindow()
        try await settle()
        let running = try XCTUnwrap(animation(in: window), "Looked at, it breathes")
        XCTAssertEqual(running.preferredFrameRateRange.maximum, 30)
        XCTAssertEqual(running.timeOffset, 0)

        // Another app comes to the front: it rests, as strong as it was.
        try await Task.sleep(for: .milliseconds(700))
        seen = false
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        XCTAssertNil(animation(in: window), "Not looked at, the breath rests")
        let resting = try XCTUnwrap(glow(in: window))
        XCTAssertGreaterThanOrEqual(resting.opacity, 0.65)
        XCTAssertLessThanOrEqual(resting.opacity, 1)

        // Back: it breathes on, not from the start.
        seen = true
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        let again = try XCTUnwrap(animation(in: window), "Looked at again, it breathes again")
        XCTAssertGreaterThan(again.timeOffset, 0.5, "from where it rested")
        XCTAssertLessThan(again.timeOffset, 5.2)
        // Told twice, one breath: the one going is left alone.
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        XCTAssertEqual(animation(in: window)?.timeOffset, again.timeOffset)

        // Covered, minimised or on another Space: it rests too.
        seen = false
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        XCTAssertNil(animation(in: window))
        seen = true
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        XCTAssertNotNil(animation(in: window))
    }

    /// Looked at, it takes its breaths and rests at the top of the last:
    /// as strong and as large as a breath goes. A change of size doesn't
    /// wake it; a look away and back does, from the top.
    func testInFrontItRestsAtTheTopOfItsLastBreath() async throws {
        Motion.breaths = 0
        var seen = true
        Breath.looked = { _ in seen }
        let window = makeWindow()
        try await settle()
        XCTAssertNotNil(animation(in: window), "Looked at, it breathes")
        try await Task.sleep(for: .milliseconds(2_700))
        XCTAssertNil(animation(in: window), "Its breaths taken, it rests")
        let still = try XCTUnwrap(glow(in: window))
        XCTAssertEqual(still.opacity, 1, accuracy: 0.01)
        XCTAssertEqual(still.transform.m11, 1.03, accuracy: 0.003)

        window.setContentSize(NSSize(width: 360, height: 70))
        (window.contentView as? NSHostingView<AnyView>)?.rootView = AnyView(Breath().frame(width: 340, height: 50))
        window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertNil(animation(in: window), "A new size doesn't wake it")

        seen = false
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        seen = true
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        let again = try XCTUnwrap(animation(in: window), "Looked at again, it breathes again")
        XCTAssertEqual(again.timeOffset, 2.6, accuracy: 0.2, "from the top, where it rested")
    }

    func testItRestsAtATop() {
        XCTAssertEqual(Breath.untilRest(from: 0, stroke: 2.6, breaths: 3), 18.2, accuracy: 1e-9)
        XCTAssertEqual(Breath.untilRest(from: 2.6, stroke: 2.6, breaths: 3), 15.6, accuracy: 1e-9)
        XCTAssertEqual(Breath.untilRest(from: 4, stroke: 2.6, breaths: 1), 9, accuracy: 1e-9)
        XCTAssertEqual(Breath.untilRest(from: 1, stroke: 2.6, breaths: 0), 1.6, accuracy: 1e-9)
    }

    /// As before: with Reduce Motion on it holds still at its full strength,
    /// wherever a rest had left it.
    func testReduceMotionStillsItAtFullStrength() async throws {
        var seen = true
        Breath.looked = { _ in seen }
        let window = makeWindow()
        try await settle()
        XCTAssertNotNil(animation(in: window))
        try await Task.sleep(for: .milliseconds(400))
        seen = false
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        seen = true
        Motion.testReduceMotion = true
        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        XCTAssertNil(animation(in: window))
        let still = try XCTUnwrap(glow(in: window))
        XCTAssertEqual(still.opacity, 1)
        XCTAssertTrue(CATransform3DIsIdentity(still.transform))
    }

    // MARK: - helpers

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 320, height: 60),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: AnyView(Breath().frame(width: 300, height: 40)))
        window.orderFrontRegardless()
        windows.append(window)
        return window
    }

    /// The glow's layer: the one that casts the breath's shadow.
    private func glow(in window: NSWindow) -> CALayer? {
        func find(_ layer: CALayer) -> CALayer? {
            if layer.shadowOpacity == Breath.strength, layer.shadowRadius == 26 { return layer }
            for sub in layer.sublayers ?? [] { if let found = find(sub) { return found } }
            return nil
        }
        return window.contentView?.layer.flatMap(find)
    }

    private func animation(in window: NSWindow) -> CAAnimation? {
        glow(in: window)?.animation(forKey: "breath")
    }

    private func settle() async throws {
        for window in windows { window.contentView?.layoutSubtreeIfNeeded() }
        try await Task.sleep(for: .milliseconds(300))
    }
}
