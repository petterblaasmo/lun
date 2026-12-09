import AppKit
import XCTest
@testable import Search

/// A slot whose browser's live view waits for its window: the scene's on
/// macOS 14, where making it with the slot, while SwiftUI builds the App's
/// scenes, traps at launch (#1370). Taken here on any macOS. Nothing
/// reaches the screen: the windows are never ordered in.
@MainActor
final class SceneViewLateTests: XCTestCase {
    override class func setUp() { TestWorld.enter(); super.setUp() }

    private func window() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
                              styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        return window
    }

    /// The slot in a view of its own, as SceneRoot puts it, and that view
    /// in `window`.
    private func join(_ slot: WindowSlot, _ window: NSWindow) {
        let around = NSView(frame: NSRect(origin: .zero, size: slot.frame.size))
        around.addSubview(slot)
        window.contentView = around
    }

    func testNoViewUntilItsWindowThenOne() throws {
        let browser = Browser(record: WindowRecord())
        let slot = WindowSlot(browser, later: true)
        XCTAssertTrue(slot.shown.isEmpty, "nothing made with the slot")
        let around = NSView(frame: slot.frame)
        around.addSubview(slot)
        XCTAssertTrue(slot.shown.isEmpty, "nothing made in a view that has no window")
        let first = window()
        first.contentView = around
        XCTAssertEqual(slot.shown.map(\.browser), [browser])
        let view = try XCTUnwrap(slot.shown.first)
        XCTAssertEqual(view.frame.size, slot.bounds.size, "filling the slot")

        // SwiftUI making its window again: the same view goes along.
        let second = window()
        join(slot, second)
        XCTAssertEqual(slot.shown.count, 1)
        XCTAssertTrue(slot.shown.first === view, "never made again")
    }

    func testMadeAtOnceUnlessLater() {
        let browser = Browser(record: WindowRecord())
        let slot = WindowSlot(browser)
        XCTAssertEqual(slot.shown.map(\.browser), [browser])
        join(slot, window())
        XCTAssertEqual(slot.shown.count, 1, "no second view as it joins its window")
    }

    /// The scene given another browser before its window was there (a
    /// trade, SceneSlot.refresh): that one's view alone.
    func testAHeldViewIsTheOnlyOne() {
        let first = Browser(record: WindowRecord()), next = Browser(record: WindowRecord())
        let slot = WindowSlot(first, later: true)
        slot.hold(next)
        XCTAssertEqual(slot.shown.map(\.browser), [next])
        join(slot, window())
        XCTAssertEqual(slot.shown.map(\.browser), [next])
    }

    /// Its browser in another window by the time the slot joins this one
    /// (traded away first): no view of it here, where the other window's
    /// slot holds it.
    func testNoViewForABrowserInAnotherWindow() {
        let browser = Browser(record: WindowRecord())
        let elsewhere = window()
        browser.window = elsewhere
        defer { browser.window = nil }
        let slot = WindowSlot(browser, later: true)
        join(slot, window())
        XCTAssertTrue(slot.shown.isEmpty)
    }

    /// Its browser's window set to this one first (WindowSetup can come
    /// before the slot is in it): the view is made.
    func testAViewForABrowserAlreadyInThisWindow() {
        let browser = Browser(record: WindowRecord())
        let here = window()
        browser.window = here
        defer { browser.window = nil }
        let slot = WindowSlot(browser, later: true)
        join(slot, here)
        XCTAssertEqual(slot.shown.map(\.browser), [browser])
    }

    /// Profiles in one window, in full screen, through a slot whose view
    /// came late: the two browsers trade windows and each view moves, as
    /// with one made at once (OneWindowRehostTests).
    func testALateSlotTradesWindows() throws {
        let (a, b) = tuckedPair()
        let wa = try XCTUnwrap(a.window), wb = try XCTUnwrap(b.window)
        // a's window's slot made late, as the scene's is on macOS 14.
        let late = WindowSlot(a, later: true)
        late.frame = NSRect(origin: .zero, size: wa.contentLayoutRect.size)
        wa.contentView = late
        XCTAssertEqual(late.shown.map(\.browser), [a])
        let view = try XCTUnwrap(late.shown.first)

        Browsers.rehost(b, over: a)
        wb.contentView.flatMap { $0 as? WindowSlot }?.endMove()
        late.endMove()
        XCTAssertEqual(Browsers.slot(of: wa)?.shown.map(\.browser), [b])
        XCTAssertEqual(Browsers.slot(of: wb)?.shown.map(\.browser), [a])
        XCTAssertTrue(Browsers.slot(of: wb)?.shown.first === view, "a's view moved, not made again")

        Browsers.rehost(a, over: b)
        late.endMove()
        XCTAssertEqual(Browsers.slot(of: wa)?.shown.map(\.browser), [a])
        XCTAssertTrue(late.shown.first === view)
        XCTAssertEqual(Browsers.slot(of: wb)?.shown.map(\.browser), [b])
    }
}
