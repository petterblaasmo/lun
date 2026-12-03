import AppKit
import XCTest
@testable import Search

/// The space and profile menus open in their window's view, not on screen
/// with no view, so AppKit fits them on the window's own screen (#495).
@MainActor
final class MenuPlaceTests: XCTestCase {
    private final class Flipped: NSView {
        override var isFlipped: Bool { true }
    }

    /// A window low on a screen with another display above it, as in the
    /// report: the point comes back in the window's content view, and
    /// stands for the same place on screen.
    func testTheMenuOpensInItsWindowsView() throws {
        let window = NSWindow(contentRect: NSRect(x: 40, y: 30, width: 1000, height: 900),
                              styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: true)
        window.contentView = Flipped()
        let click = NSPoint(x: 60, y: 48)
        let (at, view) = NSMenu.place(click, over: window)
        let content = try XCTUnwrap(view)
        XCTAssertTrue(content === window.contentView)
        XCTAssertEqual(window.convertPoint(toScreen: content.convert(at, to: nil)), click)
        // A flipped view counts from the top: the button near the foot.
        XCTAssertEqual(at.y, content.bounds.height - (click.y - window.frame.minY), accuracy: 0.5)
        XCTAssertEqual(at.x, click.x - window.frame.minX, accuracy: 0.5)
    }

    /// With no window there is nothing to anchor to: on screen, as before.
    func testWithNoWindowItStaysOnScreen() {
        let click = NSPoint(x: 12, y: 34)
        let (at, view) = NSMenu.place(click, over: nil)
        XCTAssertNil(view)
        XCTAssertEqual(at, click)
    }
}
