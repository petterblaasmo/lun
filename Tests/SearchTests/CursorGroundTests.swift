import AppKit
import XCTest
@testable import Search

/// The ground under the New Tab page and the field's cover puts the arrow
/// back as the pointer leaves the field, and lets clicks through (#881).
/// Its window is never shown.
@MainActor
final class CursorGroundTests: XCTestCase {
    func testCursorGroundResetsIBeamToArrowAndPassesHitsThrough() throws {
        _ = NSApplication.shared
        let policy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.prohibited)
        defer { NSApp.setActivationPolicy(policy) }

        let window = NSWindow(contentRect: NSRect(x: -30_000, y: -30_000, width: 800, height: 600),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }

        let ground = CursorGroundView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        window.contentView?.addSubview(ground)
        ground.updateTrackingAreas()

        XCTAssertNil(ground.hitTest(NSPoint(x: 100, y: 100)), "the ground must let clicks through")
        XCTAssertTrue(ground.trackingAreas.contains { $0.options.contains(.cursorUpdate) },
                      "the ground must have a cursorUpdate tracking area")

        NSCursor.iBeam.set()
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: NSPoint(x: 100, y: 100), modifierFlags: [],
                                                     timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                     eventNumber: 0, clickCount: 0, pressure: 0))
        ground.cursorUpdate(with: event)
        XCTAssertEqual(NSCursor.current, NSCursor.arrow, "leaving the field onto the ground must put the arrow back")
    }
}
