import AppKit
import XCTest
@testable import Search

/// Telling a page from its picture from before (BeforeAfter.differ): what you
/// could see is a change, a blinking caret is not. The rest is in
/// Tests/agent_before.py.
@MainActor
final class BeforeAfterTests: XCTestCase {
    private func page(_ rects: [(NSRect, NSColor)]) throws -> [UInt8] {
        let image = NSImage(size: NSSize(width: 1200, height: 800), flipped: true) { bounds in
            NSColor.white.setFill()
            bounds.fill()
            for (rect, colour) in rects {
                colour.setFill()
                rect.fill()
            }
            return true
        }
        return try XCTUnwrap(BeforeAfter.small(image))
    }

    func testWhatIsAChange() throws {
        let button = NSRect(x: 100, y: 100, width: 140, height: 36)
        let was = try page([(button, .black)])
        XCTAssertFalse(BeforeAfter.differ(was, try page([(button, .black)])))
        XCTAssertFalse(BeforeAfter.differ(was, try page([(button, .black), (NSRect(x: 400, y: 100, width: 1, height: 18), .black)])), "a caret")
        XCTAssertTrue(BeforeAfter.differ(was, try page([(button.insetBy(dx: -8, dy: -4), .black)])), "a bigger button")
        XCTAssertTrue(BeforeAfter.differ(was, try page([(button, .blue)])), "another colour")
    }
}
