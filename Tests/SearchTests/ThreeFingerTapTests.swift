import AppKit
import XCTest
@testable import Search

/// A three-finger tap on a tab closes it, as the middle button does (#1474).
/// macOS sends that tap as Look Up, an event of its own type that can't be
/// made here, so what is asked is which events the row's catcher takes.
@MainActor
final class ThreeFingerTapTests: XCTestCase {
    private func takes(_ type: NSEvent.EventType, button: Int = 0, flags: NSEvent.ModifierFlags = [],
                       command: Bool = false, tap: Bool) -> Bool {
        MiddleClick.Catch.takes(type, button: button, flags: flags, command: command, tap: tap)
    }

    func testATabRowTakesTheTap() {
        XCTAssertTrue(takes(.quickLook, tap: true))
    }

    /// A bookmark or a back button keeps Look Up as it was.
    func testOthersLetTheTapBy() {
        XCTAssertFalse(takes(.quickLook, tap: false))
        XCTAssertFalse(takes(.quickLook, command: true, tap: false))
    }

    /// The middle button goes on closing, tap or not.
    func testTheMiddleButtonIsUnchanged() {
        for tap in [false, true] {
            XCTAssertTrue(takes(.otherMouseDown, button: 2, tap: tap))
            XCTAssertTrue(takes(.otherMouseUp, button: 2, tap: tap))
            XCTAssertFalse(takes(.otherMouseDown, button: 3, tap: tap))
        }
    }

    /// A force click's Look Up comes with a left press: that, and every
    /// other left click, goes through to the tab under it.
    func testALeftPressGoesThrough() {
        XCTAssertFalse(takes(.leftMouseDown, tap: true))
        XCTAssertFalse(takes(.leftMouseUp, tap: true))
        XCTAssertFalse(takes(.pressure, tap: true))
        XCTAssertFalse(takes(.rightMouseDown, tap: true))
        XCTAssertFalse(takes(.mouseMoved, tap: true))
    }

    func testCommandClickIsUnchanged() {
        XCTAssertTrue(takes(.leftMouseDown, flags: .command, command: true, tap: false))
        XCTAssertFalse(takes(.leftMouseDown, flags: [.command, .shift], command: true, tap: false))
        XCTAssertFalse(takes(.leftMouseDown, flags: .command, command: false, tap: true))
    }

    /// No event, nothing taken.
    func testNoEvent() {
        XCTAssertFalse(MiddleClick.Catch.takes(nil, command: false, tap: true))
    }
}
