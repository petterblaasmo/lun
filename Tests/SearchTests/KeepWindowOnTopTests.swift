import AppKit
import XCTest
@testable import Search

/// Window › Keep Window on Top (#1974): off unless chosen, the window's
/// level floating over other apps' windows while it is on, never in full
/// screen. The window is never ordered in.
@MainActor
final class KeepWindowOnTopTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testTogglesTheFloatingWindowLevel() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)

        let browser = Browser(record: WindowRecord())
        let window = NSWindow(
            contentRect: NSRect(x: -30_000, y: -30_000, width: 640, height: 400),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        window.isReleasedWhenClosed = false
        defer {
            browser.window = nil
            browser.closeAll()
            window.close()
        }

        // Chosen before the window is there: applied once it is.
        XCTAssertFalse(browser.alwaysOnTop)
        browser.toggleAlwaysOnTop()
        XCTAssertTrue(browser.alwaysOnTop)
        browser.window = window
        XCTAssertEqual(window.level, .floating)

        // Full screen drops back to the normal level, and out of it floats again.
        browser.fullScreen = true
        XCTAssertEqual(window.level, .normal)
        browser.fullScreen = false
        XCTAssertEqual(window.level, .floating)

        // The command, with no key of its own, turns it off again.
        let command = try XCTUnwrap(Command.all.first { $0.id == "view.alwaysOnTop" })
        XCTAssertNil(command.defaultKey)
        command.run(browser)
        XCTAssertFalse(browser.alwaysOnTop)
        XCTAssertEqual(window.level, .normal)
    }
}
