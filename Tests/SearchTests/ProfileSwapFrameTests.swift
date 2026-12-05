import AppKit
import XCTest
@testable import Search

/// Profiles in one window: the profile's window coming in keeps the frame of
/// the one it replaces (#471). Ordered in, it was sized again by macOS or
/// SwiftUI, back to a new window's size: a window made larger came back
/// smaller at every switch.
@MainActor
final class ProfileSwapFrameTests: XCTestCase {
    /// A window that, ordered in, goes back to the size a new window has,
    /// as the profile's window did.
    final class Shrinks: NSWindow {
        var shown = false
        convenience init(_ shown: Bool, frame: NSRect) {
            self.init(contentRect: frame, styleMask: [.titled, .resizable], backing: .buffered, defer: true)
            setFrame(frame, display: false)
            self.shown = shown
            isReleasedWhenClosed = false
        }
        override var isVisible: Bool { shown }
        /// Shown, a window is kept on its screen by macOS: CI's runner has a
        /// small one, which moved and shortened these large frames. The
        /// frames here are the test's, whatever screen it runs on.
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
        override func makeKeyAndOrderFront(_ sender: Any?) {
            shown = true
            setFrame(NSRect(x: frame.minX + 60, y: frame.minY + 40, width: 1180, height: 780), display: false)
        }
        override func orderFront(_ sender: Any?) { shown = true }
        override func order(_ place: NSWindow.OrderingMode, relativeTo other: Int) { shown = place != .out }
        override func orderOut(_ sender: Any?) { shown = false }
    }

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
    }

    func testTheWindowComingInKeepsTheFrameOfTheOneItReplaces() {
        let large = NSRect(x: 0, y: 0, width: 1700, height: 1040)
        let old = Shrinks(true, frame: large), next = Shrinks(false, frame: NSRect(x: 80, y: 80, width: 1180, height: 780))
        defer { old.close(); next.close() }
        OneWindow.swap(next, over: old, leaving: { true }, coming: { true })
        XCTAssertTrue(next.shown && !old.shown)
        XCTAssertEqual(next.frame, large, "at the frame of the one it replaced, not a new window's")
    }

    func testAResizeAsItComesInIsUndone() {
        let window = Shrinks(true, frame: NSRect(x: 0, y: 0, width: 1400, height: 860))
        defer { window.close() }
        let place = window.frame
        FrameHold.hold(window, at: place)
        XCTAssertTrue(FrameHold.isHeld(window))
        window.setFrame(NSRect(x: place.minX + 60, y: place.minY + 40, width: 1180, height: 780), display: false)
        XCTAssertEqual(window.frame, place, "put straight back")
    }

    func testOnceTheMomentIsOverTheWindowIsFree() async throws {
        let window = Shrinks(true, frame: NSRect(x: 0, y: 0, width: 1400, height: 860))
        defer { window.close() }
        let place = window.frame
        FrameHold.hold(window, at: place, for: 0.1)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertFalse(FrameHold.isHeld(window))
        let smaller = NSRect(x: place.minX, y: place.minY, width: 1000, height: 700)
        window.setFrame(smaller, display: false)
        XCTAssertEqual(window.frame, smaller, "a resize later is kept")
    }

    func testInFullScreenNothingIsHeld() {
        let old = OneWindowFullScreenTests.Stand(true, full: true), next = OneWindowFullScreenTests.Stand(false)
        defer { old.close(); next.close() }
        OneWindow.swap(next, over: old, leaving: { true }, coming: { true })
        XCTAssertTrue(next.full && next.shown, "the one coming went into full screen in its place")
        XCTAssertFalse(FrameHold.isHeld(next), "full screen is macOS's to size")
    }
}
