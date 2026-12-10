import AppKit
import XCTest
@testable import Search

/// The floating video dragged from one display to the next (#1398), on
/// displays made up far off the real ones: it goes over with the pointer,
/// is held at every edge with nothing past it, and let go between two
/// settles wholly on the one the pointer is on.
@MainActor
final class FloatDisplaysTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private let size = NSSize(width: 440, height: 247)
    private let main = NSRect(x: -30000, y: -30000, width: 1440, height: 900)
    private var right: NSRect { main.offsetBy(dx: main.width, dy: 0) }
    private var above: NSRect { main.offsetBy(dx: 0, dy: main.height) }
    /// To the right and 200 points lower, its top 300 below the main one's.
    private var lower: NSRect { NSRect(x: main.maxX, y: main.minY - 200, width: 1920, height: 800) }
    /// Touching the main one at its top right corner and nowhere else.
    private var corner: NSRect { main.offsetBy(dx: main.width, dy: main.height) }

    func testBesideItTheWindowGoesOverWithThePointer() throws {
        try drag("right", on: [main, right], by: CGVector(dx: 1440, dy: 0)) { XCTAssertEqual($0.off, 0, accuracy: 1) }
        try drag("left", on: [right, main], by: CGVector(dx: -1440, dy: 0)) { XCTAssertEqual($0.off, 0, accuracy: 1) }
    }

    func testStackedItGoesOverBothWays() throws {
        try drag("up", on: [main, above], by: CGVector(dx: 0, dy: 900)) { XCTAssertEqual($0.off, 0, accuracy: 1) }
        try drag("down", on: [above, main], by: CGVector(dx: 0, dy: -900)) { XCTAssertEqual($0.off, 0, accuracy: 1) }
    }

    func testOfDifferentHeightsItGoesOverWhereTheOtherOneIsAlongside() throws {
        try drag("right, alongside", on: [main, lower], by: CGVector(dx: 1440, dy: 0)) {
            XCTAssertEqual($0.off, 0, accuracy: 1)
        }
        // Above the other one's top there is nothing to go over to.
        try drag("right, above its top", on: [main, lower], from: NSPoint(x: 500, y: 640), by: CGVector(dx: 600, dy: 0)) {
            XCTAssertEqual($0.held.x, 1440 - 6 - self.size.width + Float.stretch(500 + 600 - 994), accuracy: 1)
            XCTAssertEqual($0.rest, NSPoint(x: 994, y: 640))
        }
    }

    func testTouchingAtACornerOnlyItGoesOverThereAndNowhereElse() throws {
        try drag("right, past the gap", on: [main, corner], by: CGVector(dx: 700, dy: 0)) {
            XCTAssertEqual($0.rest, NSPoint(x: 994, y: 326))
        }
        try drag("up, past the gap", on: [main, corner], by: CGVector(dx: 0, dy: 440)) {
            XCTAssertEqual($0.rest, NSPoint(x: 500, y: 647))
        }
        try drag("through the corner", on: [main, corner], from: NSPoint(x: 960, y: 620), by: CGVector(dx: 600, dy: 600)) {
            XCTAssertEqual($0.held, NSPoint(x: 1560, y: 1220))
        }
    }

    /// With one display every side holds it as it did: 6 points in, a little
    /// further the harder it is pulled. A second display changes nothing on
    /// the sides it isn't at.
    func testAnEdgeWithNothingPastItHoldsItAsBefore() throws {
        let over: CGFloat = 300
        let sides: [(String, CGVector, NSPoint)] = [
            ("left", CGVector(dx: -(500 - 6 + over), dy: 0), NSPoint(x: 6, y: 326)),
            ("top", CGVector(dx: 0, dy: 647 - 326 + over), NSPoint(x: 500, y: 647)),
            ("bottom", CGVector(dx: 0, dy: -(326 - 6 + over)), NSPoint(x: 500, y: 6)),
            ("right", CGVector(dx: 994 - 500 + over, dy: 0), NSPoint(x: 994, y: 326)),
        ]
        for displays in [[main], [main, right]] {
            for (side, way, kept) in sides where displays.count == 1 || side != "right" {
                try drag("\(side), \(displays.count) display(s)", on: displays, by: way) {
                    XCTAssertEqual($0.held.x, kept.x + Float.stretch(way.dx == 0 ? 0 : copysign(over, way.dx)), accuracy: 1, side)
                    XCTAssertEqual($0.held.y, kept.y + Float.stretch(way.dy == 0 ? 0 : copysign(over, way.dy)), accuracy: 1, side)
                    XCTAssertEqual($0.rest, kept, side)
                }
            }
        }
    }

    func testLetGoBetweenTwoItSettlesWhollyOnThePointersOne() throws {
        // Half over either way, the pointer (in the window's middle) a little
        // short of the edge, then a little past it.
        try drag("let go, pointer on the first", on: [main, right], by: CGVector(dx: 700, dy: 0)) {
            XCTAssertEqual($0.held, NSPoint(x: 1200, y: 326))
            XCTAssertEqual($0.rest, NSPoint(x: 1440 - 6 - self.size.width, y: 326))
        }
        try drag("let go, pointer on the second", on: [main, right], by: CGVector(dx: 740, dy: 0)) {
            XCTAssertEqual($0.held, NSPoint(x: 1240, y: 326))
            XCTAssertEqual($0.rest, NSPoint(x: 1440 + 6, y: 326))
        }
        // Over the other one's top as well: in from both.
        try drag("let go over a lower top", on: [main, lower], from: NSPoint(x: 500, y: 326), by: CGVector(dx: 740, dy: 100)) {
            XCTAssertEqual($0.rest, NSPoint(x: 1440 + 6, y: 600 - 6 - self.size.height))
        }
    }

    /// The system carries the window by the place in it the event names:
    /// where it was pressed, however far an edge had held it back since.
    func testTheSystemIsHandedThePlaceItWasPressedAt() throws {
        try withFloat(on: [main], at: NSPoint(x: 500, y: 326)) { panel, controls in
            let pressed = NSPoint(x: 100, y: 60)
            let hand = NSPoint(x: panel.frame.minX + pressed.x, y: panel.frame.minY + pressed.y)
            controls.press(at: pressed, pointer: hand)
            controls.drag(to: NSPoint(x: hand.x, y: hand.y + 700))
            let held = try XCTUnwrap(controls.held(in: panel))
            XCTAssertEqual(held.locationInWindow, pressed)
            XCTAssertTrue(held.window === panel)
        }
    }

    // MARK: - a drag

    private struct Dragged {
        /// The furthest the window was from where the pointer had it, and
        /// the furthest it went in one step of ten points.
        var off: CGFloat = 0, jump: CGFloat = 0
        /// Where it was before it was let go, and after, from the main
        /// display's bottom left.
        var held = NSPoint.zero, rest = NSPoint.zero
    }

    /// The window on the first of `displays`, pressed in its middle and
    /// dragged in steps of ten points, then let go. Under Reduce Motion it
    /// is at once where it settles.
    private func drag(
        _ name: String, on displays: [NSRect], from start: NSPoint = NSPoint(x: 500, y: 326), by way: CGVector,
        _ check: (Dragged) throws -> Void
    ) throws {
        try withFloat(on: displays, at: start) { panel, controls in
            func place() -> NSPoint { NSPoint(x: panel.frame.minX - main.minX, y: panel.frame.minY - main.minY) }
            let from = panel.frame.origin
            let hand = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
            let steps = Int((hypot(way.dx, way.dy) / 10).rounded(.up))
            var found = Dragged()
            controls.press(at: NSPoint(x: size.width / 2, y: size.height / 2), pointer: hand)
            for step in 1...steps {
                let part = CGFloat(step) / CGFloat(steps)
                let before = panel.frame.origin
                controls.drag(to: NSPoint(x: hand.x + way.dx * part, y: hand.y + way.dy * part))
                let now = panel.frame.origin
                found.off = max(found.off, hypot(now.x - from.x - way.dx * part, now.y - from.y - way.dy * part))
                found.jump = max(found.jump, hypot(now.x - before.x, now.y - before.y))
            }
            found.held = place()
            controls.release()
            found.rest = place()
            try check(found)
        }
    }

    /// The floating window up at `start` on the first of `displays`.
    private func withFloat(on displays: [NSRect], at start: NSPoint, _ body: (NSWindow, Float.Controls) throws -> Void) throws {
        _ = NSApplication.shared
        let was = (Float.benchAway, Float.benchScreens, Motion.testReduceMotion, Store.settings.object(forKey: "float.frame"))
        Store.settings.removeObject(forKey: "float.frame")
        Float.benchAway = NSPoint(x: displays[0].minX + start.x, y: displays[0].minY + start.y)
        Float.benchScreens = displays
        Motion.testReduceMotion = true
        let floater = Float()
        defer {
            floater.drop()
            (Float.benchAway, Float.benchScreens, Motion.testReduceMotion) = (was.0, was.1, was.2)
            Store.settings.set(was.3, forKey: "float.frame")
        }
        floater.lift(NSView(frame: NSRect(origin: .zero, size: size)))
        let panel = try XCTUnwrap(floater.benchWindow)
        let controls = try XCTUnwrap(panel.contentView?.subviews.compactMap { $0 as? Float.Controls }.first)
        XCTAssertEqual(panel.frame.size, size)
        XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(panel.frame) }, "off every screen")
        try body(panel, controls)
    }
}
