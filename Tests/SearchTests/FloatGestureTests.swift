import AppKit
import WebKit
import XCTest
@testable import Search

/// The floating video's window under two fingers: a swipe too short to be a
/// flick places it point for point, a flick sends it off at their speed and
/// can be caught, a pinch sizes it to where the fingers lift, and one that
/// begins over it is its own whichever window has the keys.
///
/// Everything here is arithmetic and a window off every screen handed made-up
/// events: what a trackpad sends, and how any of it feels, is by hand.
@MainActor
final class FloatGestureTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    /// A screen made up far off the real ones, and the window in its middle.
    private let screen = NSRect(x: -30000, y: -30000, width: 1440, height: 900)
    private var middle: NSPoint { NSPoint(x: screen.midX - 220, y: screen.midY - 123) }

    // MARK: - what a swipe comes to

    func testOnlyASwipePastANudgeIsAFlick() {
        XCTAssertFalse(Float.flies(CGVector(dx: 12, dy: -16), lifted: true), "20 points, lifted: placed")
        XCTAssertTrue(Float.flies(CGVector(dx: 13, dy: -16), lifted: true), "a little more, lifted: a flick")
        XCTAssertFalse(Float.flies(CGVector(dx: 72, dy: 96), lifted: false), "120 points, fingers down: not yet")
        XCTAssertTrue(Float.flies(CGVector(dx: 73, dy: 96), lifted: false), "past that it goes without waiting")
        XCTAssertFalse(Float.flies(.zero, lifted: true))
    }

    func testAShortSwipePlacesItPointForPointWithFlicksOn() throws {
        try withFloat(flicks: true) { _, panel, controls in
            let from = panel.frame
            swipe(controls, by: CGVector(dx: 12, dy: -7), steps: 4)
            XCTAssertEqual(panel.frame.minX, from.minX + 12, accuracy: 0.01)
            XCTAssertEqual(panel.frame.minY, from.minY - 7, accuracy: 0.01)
            XCTAssertEqual(panel.frame.size, from.size)
            // And again from there, the other way: each swipe starts where
            // the last one left it.
            swipe(controls, by: CGVector(dx: -3, dy: 2), steps: 1)
            XCTAssertEqual(panel.frame.minX, from.minX + 9, accuracy: 0.01)
            XCTAssertEqual(panel.frame.minY, from.minY - 5, accuracy: 0.01)
        }
    }

    func testALongSwipeIsUnderTheFingersUntilItFliesToItsCorner() throws {
        try withFloat(flicks: true) { _, panel, controls in
            let from = panel.frame
            let fingers = Fingers()
            fingers.part = .began
            controls.scrollWheel(with: fingers)
            fingers.part = .changed
            fingers.move(dx: 30, dy: 30)
            controls.scrollWheel(with: fingers)
            controls.scrollWheel(with: fingers)
            XCTAssertEqual(panel.frame.minX, from.minX + 60, accuracy: 0.01, "under the fingers until it is a flick")
            XCTAssertEqual(panel.frame.minY, from.minY + 60, accuracy: 0.01)
            // Past 120 points it goes: to the corner it would have gone to
            // from where it rested, not from where the fingers had it.
            controls.scrollWheel(with: fingers)
            let corner = Float.corner(for: from, in: screen, toward: CGVector(dx: 90, dy: 90))
            XCTAssertEqual(panel.frame.origin, corner)
            XCTAssertEqual(corner, NSPoint(x: screen.maxX - 12 - from.width, y: screen.maxY - 12 - from.height))
            // The rest of the swipe is the same flick.
            controls.scrollWheel(with: fingers)
            fingers.part = .ended
            fingers.move(dx: 0, dy: 0)
            controls.scrollWheel(with: fingers)
            XCTAssertEqual(panel.frame.origin, corner)
        }
    }

    func testASwipeLiftedPastANudgeStillFlies() throws {
        try withFloat(flicks: true) { _, panel, controls in
            let from = panel.frame
            swipe(controls, by: CGVector(dx: -60, dy: 0), steps: 6)
            XCTAssertEqual(panel.frame.origin, Float.corner(for: from, in: screen, toward: CGVector(dx: -60, dy: 0)),
                           "to the left, as from where it rested")
        }
    }

    /// At a side, a swipe at that side is the pull it was: the window gives
    /// from where it rested, a third of the way, and is not placed first.
    func testASwipeAtTheSideItIsAgainstIsStillAPull() throws {
        try withFloat(flicks: true) { _, panel, controls in
            panel.setFrameOrigin(NSPoint(x: screen.maxX - 12 - panel.frame.width, y: screen.midY))
            let from = panel.frame
            let fingers = Fingers()
            fingers.part = .began
            controls.scrollWheel(with: fingers)
            fingers.part = .changed
            fingers.move(dx: 4, dy: 0)
            controls.scrollWheel(with: fingers)
            XCTAssertEqual(panel.frame.minX, from.minX, accuracy: 0.01, "not moved out before the pull takes it")
            for _ in 0..<9 { controls.scrollWheel(with: fingers) }
            XCTAssertEqual(panel.frame.minX, from.minX + 40 * Float.Controls.give, accuracy: 0.01)
            fingers.part = .ended
            fingers.move(dx: 0, dy: 0)
            controls.scrollWheel(with: fingers)
            XCTAssertEqual(panel.frame.origin, from.origin, "let go short of docking: back where it rested")
        }
    }

    /// Pulled far enough at the side that letting go puts it in there, the
    /// hand is told, and told again if it comes back from there.
    func testThePullAtASideTapsWhereItWouldGoIn() throws {
        try withFloat(flicks: true) { _, panel, controls in
            var taps: [Touch] = []
            Touch.listener = { taps.append($0) }
            defer { Touch.listener = nil }
            panel.setFrameOrigin(NSPoint(x: screen.maxX - 12 - panel.frame.width, y: screen.midY))
            let fingers = Fingers()
            func go(_ dx: CGFloat, times: Int = 1) {
                fingers.move(dx: dx, dy: 0)
                for _ in 0..<times { controls.scrollWheel(with: fingers) }
            }
            fingers.part = .began
            go(0)
            fingers.part = .changed
            go(8, times: 11)
            XCTAssertEqual(taps, [], "88 points: not yet")
            go(8, times: 3)
            XCTAssertEqual(taps, [.latch], "once, at 90")
            go(-8, times: 4)
            XCTAssertEqual(taps, [.latch, .unlatch], "back from there")
            fingers.part = .ended
            go(0)
            XCTAssertNil(controls.docked, "let go short of it")
            XCTAssertEqual(taps, [.latch, .unlatch], "and springing back out says nothing")

            taps = []
            swipe(controls, by: CGVector(dx: 120, dy: 0), steps: 12)
            XCTAssertEqual(controls.docked, .right)
            XCTAssertEqual(taps, [.latch], "gone in: letting go is what it said")
            swipe(controls, by: CGVector(dx: -60, dy: 0), steps: 6)
            XCTAssertNil(controls.docked)
            XCTAssertEqual(taps, [.latch], "brought out again by a swipe that waits for nothing")
        }
    }

    func testWithFlicksOffASwipeMovesItAsItDid() throws {
        try withFloat(flicks: false) { _, panel, controls in
            let from = panel.frame
            swipe(controls, by: CGVector(dx: 150, dy: -90), steps: 10)
            XCTAssertEqual(panel.frame.minX, from.minX + 150, accuracy: 0.01)
            XCTAssertEqual(panel.frame.minY, from.minY - 90, accuracy: 0.01)
        }
    }

    // MARK: - on its way

    /// How far from its corner a window flung `far` across at `speed` is,
    /// `after` seconds in.
    private func left(_ far: CGFloat, at speed: CGFloat, after: CFTimeInterval) -> CGFloat {
        let flight = Float.Flight(to: NSPoint(x: far, y: 0), from: .zero, speed: CGVector(dx: speed, dy: 0), start: 0)
        return far - flight.at(after).place.x
    }

    func testItSetsOffAtTheSpeedItIsGivenEachWayForItself() {
        for bounces in [false, true] {
            let flight = Float.Flight(to: NSPoint(x: 900, y: 400), from: NSPoint(x: 100, y: 100),
                                      speed: CGVector(dx: 2400, dy: -300), start: 7, bounces: bounces)
            let (place, speed, there) = flight.at(7)
            XCTAssertEqual(place.x, 100, accuracy: 0.001)
            XCTAssertEqual(place.y, 100, accuracy: 0.001)
            XCTAssertEqual(speed.dx, 2400, accuracy: 0.001)
            XCTAssertEqual(speed.dy, -300, accuracy: 0.001)
            XCTAssertFalse(there)
            let soon = flight.at(7.001).place
            XCTAssertEqual(soon.x, 102.4, accuracy: 0.2)
            XCTAssertEqual(soon.y, 99.7, accuracy: 0.2)
            // Asked for a moment before it left, it hasn't yet.
            XCTAssertEqual(flight.at(6.99).place.x, 100, accuracy: 0.001)
        }
        // From rest it goes as it always did, 56 % of the way left after a
        // tenth of a second.
        XCTAssertEqual(left(800, at: 0, after: 0.1), 446.3, accuracy: 0.1)
    }

    func testAHarderFlickIsNearerSooner() {
        let away = [0, 1500, 4000, 9000].map { left(800, at: $0, after: 0.1) }
        XCTAssertEqual(away, away.sorted(by: >))
        XCTAssertLessThan(away[3], away[0] - 150)
    }

    /// Faster than its spring would have it, it stops in the corner.
    func testHoweverHardItIsFlungItNeverPassesItsCorner() {
        for speed in [2000, 12000, 40000] as [CGFloat] {
            let flight = Float.Flight(to: NSPoint(x: 800, y: -400), from: .zero, speed: CGVector(dx: speed, dy: -speed), start: 0)
            var last = NSPoint.zero
            for frame in 0...150 {
                let place = flight.at(Double(frame) / 120).place
                XCTAssertGreaterThanOrEqual(place.x, last.x, "\(speed): turned back")
                XCTAssertLessThanOrEqual(place.y, last.y, "\(speed): turned back")
                XCTAssertLessThanOrEqual(place.x, 800, "\(speed): past it")
                XCTAssertGreaterThanOrEqual(place.y, -400, "\(speed): past it")
                last = place
            }
            XCTAssertEqual(last, NSPoint(x: 800, y: -400))
        }
    }

    /// Over when it has settled, by itself and not by the time limit: no
    /// step at the end that anybody could see, across the widest screens.
    func testItIsOverWhenItHasSettled() {
        let flights: [(far: CGFloat, speed: CGFloat, bounces: Bool)] = [
            (30, 0, false), (800, 0, false), (800, 3000, false), (5000, 0, false), (5000, -8000, false), (-20, 400, false),
            (430, 0, true), (600, 0, true), (-31, 1050, true), (-28, 0, true),
        ]
        for (far, speed, bounces) in flights {
            let what = "\(far) points at \(speed)"
            let flight = Float.Flight(to: NSPoint(x: far, y: 0), from: .zero, speed: CGVector(dx: speed, dy: 0), start: 0, bounces: bounces)
            var frame = 0
            var before = NSPoint.zero
            while frame < 1000 {
                let (place, _, there) = flight.at(Double(frame) / 120)
                if there { break }
                before = place
                frame += 1
            }
            XCTAssertLessThan(CGFloat(frame) / 120, bounces ? Motion.flingBack.within : Motion.fling.within, what)
            XCTAssertEqual(flight.at(Double(frame) / 120).place, flight.to, what)
            XCTAssertEqual(before.x, far, accuracy: 1, what)
        }
    }

    func testOnlyOneLetBackOutGoesPastItsPlace() {
        func furthest(_ bounces: Bool) -> CGFloat {
            let flight = Float.Flight(to: .zero, from: NSPoint(x: 430, y: 0), speed: .zero, start: 0, bounces: bounces)
            return (0...120).map { flight.at(Double($0) / 120).place.x }.min() ?? 0
        }
        XCTAssertEqual(furthest(false), 0)
        XCTAssertEqual(furthest(true), -70, accuracy: 1, "a sixth of the way, as it always did")
    }

    func testTurnedRoundOnItsWayItKeepsItsPlaceAndItsSpeed() {
        let first = Float.Flight(to: NSPoint(x: 1000, y: 0), from: .zero, speed: CGVector(dx: 1200, dy: 0), start: 0)
        let then = first.at(0.08)
        let second = Float.Flight(to: .zero, from: then.place, speed: then.speed, start: 0.08)
        XCTAssertEqual(second.at(0.08).place.x, then.place.x, accuracy: 0.001)
        XCTAssertEqual(second.at(0.08).speed.dx, then.speed.dx, accuracy: 0.001)
        XCTAssertGreaterThan(then.speed.dx, 1000)
        XCTAssertGreaterThan(second.at(0.09).place.x, then.place.x, "on a little the way it was going, and then back")
        XCTAssertEqual(second.at(2).place, .zero)
    }

    func testAFlickLeavesTheFingersAtTheirSpeed() throws {
        try withFloat(flicks: true, moving: true) { _, panel, controls in
            let from = panel.frame
            // 20 across and 5 up every hundredth of a second, past 120
            // points at the sixth move, the fingers still down.
            swipe(controls, by: CGVector(dx: 160, dy: 40), steps: 8, every: 0.01)
            let flight = try XCTUnwrap(controls.flight)
            XCTAssertEqual(flight.speed.dx, 2000, accuracy: 1)
            XCTAssertEqual(flight.speed.dy, 500, accuracy: 1)
            XCTAssertEqual(flight.from.x, from.minX + 120, accuracy: 0.01, "from where the fingers had it")
            XCTAssertEqual(flight.from.y, from.minY + 30, accuracy: 0.01)
            XCTAssertEqual(flight.to, Float.corner(for: from, in: screen, toward: CGVector(dx: 160, dy: 40)))
            controls.glideStep(at: flight.start + 0.05)
            XCTAssertEqual(panel.frame.minX, flight.at(flight.start + 0.05).place.x, accuracy: 1)
            controls.glideStep(at: flight.start + 2)
            XCTAssertEqual(panel.frame.origin, flight.to)
            XCTAssertNil(controls.flight)
        }
    }

    /// Their speed as they lift, not what it was before they stopped.
    func testFingersThatStoppedBeforeLiftingFlingItFromRest() throws {
        try withFloat(flicks: true, moving: true) { _, _, controls in
            swipe(controls, by: CGVector(dx: -60, dy: 0), steps: 3, every: 0.01, rest: 0.3)
            XCTAssertEqual(try XCTUnwrap(controls.flight).speed, .zero)
        }
        try withFloat(flicks: true, moving: true) { _, _, controls in
            swipe(controls, by: CGVector(dx: -60, dy: 0), steps: 3, every: 0.01)
            XCTAssertEqual(try XCTUnwrap(controls.flight).speed.dx, -2000, accuracy: 1)
        }
    }

    /// Flung, and `body` with it a twentieth of a second on its way.
    private func inFlight(_ body: (Float.Flight, NSWindow, Float.Controls) throws -> Void) throws {
        try withFloat(flicks: true, moving: true) { _, panel, controls in
            swipe(controls, by: CGVector(dx: 150, dy: 0), steps: 5, every: 0.01)
            let flight = try XCTUnwrap(controls.flight)
            controls.glideStep(at: flight.start + 0.05)
            XCTAssertNotNil(controls.flight)
            XCTAssertGreaterThan(flight.to.x - panel.frame.minX, 100, "well short of its corner")
            try body(flight, panel, controls)
        }
    }

    func testFingersLaidOnItInFlightCatchItAndPlaceIt() throws {
        // Two fingers most often rest a moment before they move. Quick ones
        // don't.
        for rested in [true, false] {
            try inFlight { flight, panel, controls in
                let caught = panel.frame.origin
                let fingers = Fingers()
                if rested {
                    fingers.part = .mayBegin
                    controls.scrollWheel(with: fingers)
                    XCTAssertNil(controls.flight)
                    controls.glideStep(at: flight.start + 0.2)
                    XCTAssertEqual(panel.frame.origin, caught, "it stands still under them")
                }
                fingers.part = .began
                controls.scrollWheel(with: fingers)
                XCTAssertNil(controls.flight)
                XCTAssertEqual(panel.frame.origin, caught)
                fingers.part = .changed
                fingers.move(dx: -9, dy: 6)
                controls.scrollWheel(with: fingers)
                fingers.part = .ended
                fingers.move(dx: 0, dy: 0)
                controls.scrollWheel(with: fingers)
                XCTAssertNil(controls.flight, "placed, and left there")
                XCTAssertEqual(panel.frame.minX, caught.x - 9, accuracy: 0.01)
                XCTAssertEqual(panel.frame.minY, caught.y + 6, accuracy: 0.01)
            }
        }
    }

    func testFingersThatOnlyRestedOnItLetItGoOn() throws {
        try inFlight { flight, panel, controls in
            let fingers = Fingers()
            fingers.part = .mayBegin
            controls.scrollWheel(with: fingers)
            fingers.part = .cancelled
            controls.scrollWheel(with: fingers)
            let on = try XCTUnwrap(controls.flight, "left halfway")
            XCTAssertEqual(on.to, flight.to)
            XCTAssertEqual(on.speed, .zero, "it had stopped")
            controls.glideStep(at: on.start + 2)
            XCTAssertEqual(panel.frame.origin, flight.to)
            // Let be where it belongs, nothing sets it off again.
            fingers.part = .mayBegin
            controls.scrollWheel(with: fingers)
            fingers.part = .cancelled
            controls.scrollWheel(with: fingers)
            XCTAssertNil(controls.flight)
        }
    }

    func testCaughtItIsFlungOnFromWhereItWasCaught() throws {
        try inFlight { _, panel, controls in
            let caught = panel.frame
            swipe(controls, by: CGVector(dx: -20, dy: 100), steps: 5, every: 0.01)
            let back = try XCTUnwrap(controls.flight)
            XCTAssertEqual(back.speed.dx, -400, accuracy: 1)
            XCTAssertEqual(back.speed.dy, 2000, accuracy: 1)
            XCTAssertEqual(back.from.x, caught.minX - 20, accuracy: 0.01)
            XCTAssertEqual(back.to, Float.corner(for: caught, in: screen, toward: CGVector(dx: -20, dy: 100)))
        }
    }

    /// The scroll two fingers begin is called off as they turn out to
    /// pinch, which is not letting the window be.
    func testCaughtByAPinchItDoesNotSetOffUnderIt() throws {
        try inFlight { _, panel, controls in
            let width = panel.frame.width
            let fingers = Fingers()
            fingers.part = .mayBegin
            controls.scrollWheel(with: fingers)
            fingers.part = .cancelled
            controls.scrollWheel(with: fingers)
            fingers.part = .began
            fingers.pinch = 0.1
            controls.magnify(with: fingers)
            XCTAssertNil(controls.flight)
            XCTAssertGreaterThan(panel.frame.width, width)
        }
    }

    /// Let go of at a side it goes in, or springs back, at the window's own
    /// speed under the pull. On its way in it isn't caught, and brought back
    /// out it turns round without a stop.
    func testAtASideItKeepsItsSpeedInAndOut() throws {
        try withFloat(flicks: true, moving: true) { _, panel, controls in
            panel.setFrameOrigin(NSPoint(x: screen.maxX - 12 - panel.frame.width, y: screen.midY))
            let from = panel.frame.origin
            swipe(controls, by: CGVector(dx: 100, dy: 0), steps: 10, every: 0.01)
            XCTAssertEqual(controls.docked, .right)
            let into = try XCTUnwrap(controls.flight)
            XCTAssertEqual(into.speed.dx, 1000 * Float.Controls.give, accuracy: 1)
            XCTAssertFalse(into.bounces)
            controls.glideStep(at: into.start + 0.05)
            let then = into.at(into.start + 0.05)

            let fingers = Fingers()
            fingers.part = .mayBegin
            controls.scrollWheel(with: fingers)
            fingers.part = .cancelled
            controls.scrollWheel(with: fingers)
            XCTAssertEqual(controls.flight?.start, into.start, "still on its way in")

            swipe(controls, by: CGVector(dx: -30, dy: 0), steps: 3, every: 0.01)
            XCTAssertNil(controls.docked)
            let out = try XCTUnwrap(controls.flight)
            XCTAssertTrue(out.bounces)
            XCTAssertEqual(out.to, from)
            XCTAssertEqual(out.from.x, then.place.x, accuracy: 1)
            XCTAssertEqual(out.speed.dx, then.speed.dx, accuracy: 0.01, "on at the speed it had, and round")
        }
    }

    /// Pulled at its side again before it is quite back: its place is the
    /// one it was springing back to, not where the fingers caught it.
    func testCaughtAsItSpringsBackItsPlaceIsStillItsOwn() throws {
        try withFloat(flicks: true, moving: true) { _, panel, controls in
            panel.setFrameOrigin(NSPoint(x: screen.maxX - 12 - panel.frame.width, y: screen.midY))
            let from = panel.frame.origin
            swipe(controls, by: CGVector(dx: 60, dy: 0), steps: 6, every: 0.01)
            XCTAssertNil(controls.docked)
            let back = try XCTUnwrap(controls.flight)
            XCTAssertTrue(back.bounces)
            XCTAssertEqual(back.to, from)
            XCTAssertEqual(back.speed.dx, 1000 * Float.Controls.give, accuracy: 1)
            controls.glideStep(at: back.start + 0.03)
            XCTAssertGreaterThan(panel.frame.minX, from.x + 5)

            swipe(controls, by: CGVector(dx: 60, dy: 0), steps: 6, every: 0.01)
            let again = try XCTUnwrap(controls.flight)
            XCTAssertEqual(again.to, from)
            controls.glideStep(at: again.start + 0.03)
            swipe(controls, by: CGVector(dx: 100, dy: 0), steps: 10, every: 0.01)
            XCTAssertEqual(controls.docked, .right)
            XCTAssertEqual(controls.dockedFrom, from)
        }
    }

    func testUnderReduceMotionItIsSimplyThere() throws {
        try withFloat(flicks: true) { _, panel, controls in
            let from = panel.frame
            swipe(controls, by: CGVector(dx: 160, dy: 40), steps: 8, every: 0.01)
            XCTAssertNil(controls.flight)
            XCTAssertEqual(panel.frame.origin, Float.corner(for: from, in: screen, toward: CGVector(dx: 160, dy: 40)))
        }
    }

    // MARK: - sizing

    func testSizingKeepsTheShapeAndFitsTheScreenBothWays() {
        let was = NSRect(x: 100, y: 100, width: 440, height: 247)
        let room = NSSize(width: 1440, height: 900)
        let centre = NSPoint(x: was.midX, y: was.midY)

        let twice = Float.sized(was, to: 880, around: centre, least: 260, within: room)
        XCTAssertEqual(twice.size.width, 880)
        XCTAssertEqual(twice.height, 494, accuracy: 0.01)
        XCTAssertEqual(twice.midX, was.midX, accuracy: 0.01, "about the pointer")
        XCTAssertEqual(twice.midY, was.midY, accuracy: 0.01)

        // About a place a quarter in from the left, three quarters up: it
        // stays that far in.
        let hand = NSPoint(x: was.minX + 110, y: was.minY + 185.25)
        let grown = Float.sized(was, to: 660, around: hand, least: 260, within: room)
        XCTAssertEqual((hand.x - grown.minX) / grown.width, 0.25, accuracy: 0.0001)
        XCTAssertEqual((hand.y - grown.minY) / grown.height, 0.75, accuracy: 0.0001)

        XCTAssertEqual(Float.sized(was, to: 10, around: centre, least: 260, within: room).width, 260, "no narrower than its least")
        XCTAssertEqual(Float.sized(was, to: 5000, around: centre, least: 260, within: room).width, 1440 * 0.85, accuracy: 0.01)

        // A wide screen: by its width alone the window was 2924 by 1641, on
        // a screen 1440 high.
        let wide = Float.sized(was, to: 5000, around: centre, least: 260, within: NSSize(width: 3440, height: 1440))
        XCTAssertEqual(wide.height, 1440 * 0.85, accuracy: 0.01)
        XCTAssertEqual(wide.width / wide.height, was.width / was.height, accuracy: 0.0001)

        // By its corner: the top left stays where it is.
        let dragged = Float.sized(was, to: 600, least: 260, within: room)
        XCTAssertEqual(dragged.minX, was.minX)
        XCTAssertEqual(dragged.maxY, was.maxY, accuracy: 0.01)

        // The window's own shape, where it has one, and not its frame's,
        // which is a point out as often as not.
        let rounded = NSRect(x: 100, y: 100, width: 441, height: 247)
        let own = Float.sized(rounded, to: 880, around: centre, shape: NSSize(width: 440, height: 247), least: 260, within: room)
        XCTAssertEqual(own.height, 494, accuracy: 0.001)
        XCTAssertEqual(Float.sized(rounded, to: 880, around: centre, shape: .zero, least: 260, within: room).height,
                       880 * 247 / 441, accuracy: 0.001, "no shape of its own: the frame's")

        // In whole points, the top edge kept: left to itself a window is
        // taken out to the pixels around it, wider at every step.
        XCTAssertEqual(Float.whole(NSRect(x: 99.4, y: 100.3, width: 450.56, height: 252.93)),
                       NSRect(x: 99, y: 100, width: 451, height: 253))
        XCTAssertEqual(Float.whole(was), was)
    }

    // MARK: - a mouse at a corner

    func testEveryCornerIsACornerAndTheRestIsNot() {
        let bounds = NSRect(x: 0, y: 0, width: 440, height: 247)
        XCTAssertEqual(Float.corner(at: NSPoint(x: 6, y: 240), in: bounds), .topLeft)
        XCTAssertEqual(Float.corner(at: NSPoint(x: 434, y: 240), in: bounds), .topRight)
        XCTAssertEqual(Float.corner(at: NSPoint(x: 6, y: 6), in: bounds), .bottomLeft)
        XCTAssertEqual(Float.corner(at: NSPoint(x: 434, y: 6), in: bounds), .bottomRight)
        // Further in than the one corner reached before, where the window's
        // rounding no longer hides it.
        XCTAssertEqual(Float.corner(at: NSPoint(x: 440 - 30, y: 30), in: bounds), .bottomRight)
        XCTAssertGreaterThan(Float.cornerReach, 22)

        for body in [NSPoint(x: 220, y: 123), NSPoint(x: 220, y: 4), NSPoint(x: 4, y: 123), NSPoint(x: 40, y: 200),
                     NSPoint(x: 400, y: 40), NSPoint(x: -1, y: -1), NSPoint(x: 441, y: 248)] {
            XCTAssertNil(Float.corner(at: body, in: bounds), "\(body) is not a corner")
        }
    }

    func testACornerPulledAnyWayAsksForAWidth() {
        let was = NSRect(x: 100, y: 100, width: 440, height: 220)
        XCTAssertEqual(Float.pulled(was, by: .bottomRight, CGVector(dx: 60, dy: 0)), 500)
        XCTAssertEqual(Float.pulled(was, by: .bottomLeft, CGVector(dx: -60, dy: 0)), 500, "outwards is wider on the left too")
        XCTAssertEqual(Float.pulled(was, by: .topLeft, CGVector(dx: 60, dy: 0)), 380)
        XCTAssertEqual(Float.pulled(was, by: .topRight, CGVector(dx: -60, dy: 0)), 380)
        // Straight up or down: by the height, kept to the window's shape.
        XCTAssertEqual(Float.pulled(was, by: .topRight, CGVector(dx: 0, dy: 30)), 500)
        XCTAssertEqual(Float.pulled(was, by: .bottomRight, CGVector(dx: 0, dy: -30)), 500)
        XCTAssertEqual(Float.pulled(was, by: .bottomLeft, CGVector(dx: 0, dy: 30)), 380)
        // Both ways at once: whichever went further.
        XCTAssertEqual(Float.pulled(was, by: .bottomRight, CGVector(dx: 60, dy: -10)), 500)
        XCTAssertEqual(Float.pulled(was, by: .bottomRight, CGVector(dx: 10, dy: -30)), 500)
    }

    /// Each corner, pressed and dragged outwards and then back in past where
    /// it began: the corner across from it never moves, and the picture
    /// keeps its shape.
    func testEachCornerSizesTheWindowAboutTheOneAcrossFromIt() throws {
        for corner in Float.Corner.allCases {
            try withFloat(flicks: true) { _, panel, controls in
                let was = panel.frame
                let held = corner.across(of: was)
                let inside = NSPoint(x: corner.left ? 8 : was.width - 8, y: corner.top ? was.height - 8 : 8)
                let out = CGVector(dx: corner.left ? -120 : 120, dy: 0)
                let hand = NSPoint(x: 500, y: 500)

                controls.press(at: inside, pointer: hand)
                controls.drag(to: NSPoint(x: hand.x + out.dx, y: hand.y))
                XCTAssertEqual(panel.frame.width, was.width + 120, accuracy: 1, "\(corner) pulled outwards")
                XCTAssertEqual(corner.across(of: panel.frame).x, held.x, accuracy: 1, "\(corner): the corner across from it moved")
                XCTAssertEqual(corner.across(of: panel.frame).y, held.y, accuracy: 1, "\(corner): the corner across from it moved")
                XCTAssertEqual(panel.frame.width / panel.frame.height, was.width / was.height, accuracy: 0.01, "\(corner): squashed")

                // Still the same press: back in, from where it began.
                controls.drag(to: NSPoint(x: hand.x - out.dx / 2, y: hand.y))
                XCTAssertEqual(panel.frame.width, was.width - 60, accuracy: 1, "\(corner) pushed inwards")
                XCTAssertEqual(corner.across(of: panel.frame).x, held.x, accuracy: 1)
                XCTAssertEqual(corner.across(of: panel.frame).y, held.y, accuracy: 1)

                // Up or down alone sizes it too.
                controls.drag(to: NSPoint(x: hand.x, y: hand.y + (corner.top ? 50 : -50)))
                XCTAssertEqual(panel.frame.height, was.height + 50, accuracy: 1, "\(corner) pulled along its side")
                XCTAssertEqual(corner.across(of: panel.frame).y, held.y, accuracy: 1)

                // No narrower than its least, the far corner still held.
                controls.drag(to: NSPoint(x: hand.x - out.dx * 10, y: hand.y))
                XCTAssertEqual(panel.frame.width, panel.minSize.width, accuracy: 1)
                XCTAssertEqual(corner.across(of: panel.frame).x, held.x, accuracy: 1)
            }
        }
    }

    func testAPressOnItsBodyStillMovesIt() throws {
        try withFloat(flicks: true) { _, panel, controls in
            let was = panel.frame
            let hand = NSPoint(x: 500, y: 500)
            controls.press(at: NSPoint(x: was.width / 2, y: was.height / 3), pointer: hand)
            controls.drag(to: NSPoint(x: hand.x + 40, y: hand.y - 25))
            XCTAssertEqual(panel.frame, was.offsetBy(dx: 40, dy: -25))
        }
    }

    // MARK: - kept on screen (#872)

    // MARK: - the line along the foot (#1801)

    /// A video of 200 seconds, a quarter through, and what the line asks of
    /// its page: where to, and whether it is still held.
    private func withLine(length: Double = 200, _ body: (NSWindow, Float.Controls, Float.Controls.Line, () -> [(to: Double, held: Bool)]) throws -> Void) throws {
        try withFloat(flicks: false) { _, panel, controls in
            var asked: [(to: Double, held: Bool)] = []
            controls.onSeek = { to, held, heard in asked.append((to, held)); heard() }
            controls.follow(0.25, of: length, playing: true)
            controls.layoutSubtreeIfNeeded()
            let line = try XCTUnwrap(controls.subviews.compactMap { $0 as? Float.Controls.Line }.first)
            try body(panel, controls, line) { asked }
        }
    }

    func testAPressOnTheLineGoesThereAndMovesNothing() throws {
        try withLine { panel, controls, line, asked in
            let was = panel.frame, hand = NSPoint(x: 900, y: 500)
            controls.press(at: NSPoint(x: line.frame.minX + line.frame.width * 0.75, y: line.frame.midY), pointer: hand)
            // A click's shake is no drag.
            controls.drag(to: NSPoint(x: hand.x + 1, y: hand.y + 1))
            controls.release()
            XCTAssertEqual(asked().map(\.to), [150])
            XCTAssertEqual(asked().map(\.held), [false])
            XCTAssertEqual(line.through, 0.75)
            XCTAssertEqual(panel.frame, was)
        }
    }

    func testTheLineFollowsTheHandAndEndsWhereItIsLetGo() throws {
        try withLine { panel, controls, line, asked in
            let was = panel.frame, hand = NSPoint(x: 900, y: 500)
            controls.press(at: NSPoint(x: line.frame.midX, y: line.frame.minY + 1), pointer: hand)
            // Off the line and out of the window, it is still in hand.
            controls.drag(to: NSPoint(x: hand.x + line.frame.width / 4, y: hand.y + 300))
            // Where the page says it is meanwhile is behind.
            controls.follow(0.1, of: 200, playing: false)
            XCTAssertEqual(line.through, 0.75)
            XCTAssertTrue(controls.playing, "standing still for the hand is not paused")
            controls.drag(to: NSPoint(x: hand.x - 5000, y: hand.y))
            controls.release()
            XCTAssertEqual(asked().map(\.to), [100, 150, 0, 0])
            XCTAssertEqual(asked().map(\.held), [false, true, true, false])
            XCTAssertEqual(panel.frame, was)
            // Let go, the next press moves the window again.
            controls.press(at: NSPoint(x: was.width / 2, y: line.frame.maxY + 10), pointer: hand)
            controls.drag(to: NSPoint(x: hand.x + 40, y: hand.y + 20))
            controls.release()
            XCTAssertEqual(panel.frame.origin, NSPoint(x: was.minX + 40, y: was.minY + 20))
            XCTAssertEqual(asked().count, 4)
        }
    }

    /// A page slow to answer has one place asked of it at a time.
    func testASlowPageIsSentOnlyWhereTheLineHasGotTo() throws {
        try withLine { _, controls, line, _ in
            var asked: [Double] = [], heard: [() -> Void] = []
            controls.onSeek = { to, held, done in asked.append(to.rounded()); if held { heard.append(done) } }
            let hand = NSPoint(x: 900, y: 500), tenth = line.frame.width / 10
            controls.press(at: NSPoint(x: line.frame.minX, y: line.frame.midY), pointer: hand)
            for n in 1...5 { controls.drag(to: NSPoint(x: hand.x + tenth * CGFloat(n), y: hand.y)) }
            XCTAssertEqual(asked, [0, 20])
            heard.removeFirst()()
            XCTAssertEqual(asked, [0, 20, 100], "the steps between are not caught up with")
            controls.drag(to: NSPoint(x: hand.x + tenth * 6, y: hand.y))
            controls.release()
            XCTAssertEqual(asked, [0, 20, 100, 120], "let go, it waits for nobody")
            heard.removeFirst()()
            XCTAssertEqual(asked.count, 4)
        }
    }

    /// Closed with the line in hand, the video is let go of too.
    func testClosingLetsGoOfTheLine() throws {
        try withFloat(flicks: false) { floater, _, controls in
            var asked: [Bool] = []
            floater.onSeek = { _, held, heard in asked.append(held); heard() }
            controls.follow(0.5, of: 60, playing: true)
            controls.layoutSubtreeIfNeeded()
            controls.press(at: NSPoint(x: 200, y: 14), pointer: .zero)
            controls.drag(to: NSPoint(x: 30, y: 0))
            floater.drop()
            XCTAssertEqual(asked, [false, true, false])
        }
    }

    /// The corners, the last points of the edge and the rest of the window
    /// are what they were, at the smallest it goes too.
    func testTheLineKeepsClearOfWhatSizesTheWindow() {
        for size in [NSSize(width: 260, height: 146), NSSize(width: 440, height: 247), NSSize(width: 1200, height: 675)] {
            let bounds = NSRect(origin: .zero, size: size), strip = Float.lineStrip(in: bounds)
            XCTAssertGreaterThan(strip.minY, 3, "macOS sizes by the last 3 points")
            XCTAssertLessThan(strip.maxY, bounds.midY - 25, "under the buttons")
            for x in stride(from: strip.minX, to: strip.maxX, by: 1) {
                for y in [strip.minY, strip.midY, strip.maxY - 0.1] {
                    XCTAssertNil(Float.corner(at: NSPoint(x: x, y: y), in: bounds))
                }
            }
        }
    }

    func testWithNoEndSmallOrOnACallThereIsNoLine() throws {
        try withLine { panel, controls, line, asked in
            XCTAssertFalse(line.isHidden)
            let on = NSPoint(x: line.frame.midX, y: line.frame.midY), was = panel.frame
            controls.follow(0, of: 0, playing: true)
            XCTAssertTrue(line.isHidden, "a live stream")
            controls.press(at: on, pointer: .zero)
            controls.drag(to: NSPoint(x: 30, y: 0))
            controls.release()
            XCTAssertEqual(panel.frame.minX, was.minX + 30, "where it was is the window's to be moved by")
            XCTAssertEqual(asked().count, 0)
            controls.follow(0.5, of: 60, playing: true)
            XCTAssertFalse(line.isHidden)
            controls.devices = Tab.Capture(camera: .active, microphone: .active)
            controls.follow(0.5, of: 60, playing: true)
            XCTAssertTrue(line.isHidden, "a call")
            controls.devices = nil
            XCTAssertFalse(line.isHidden)
            controls.benchMinimize()
            controls.follow(0.5, of: 60, playing: true)
            XCTAssertTrue(line.isHidden, "tucked small")
        }
    }

    func testVoiceOverStepsAlongTheLine() throws {
        try withLine { _, _, line, asked in
            XCTAssertEqual(line.accessibilityRole(), .slider)
            XCTAssertEqual(line.accessibilityValue() as? Double, 0.25)
            XCTAssertEqual(line.accessibilityValueDescription(), "0:50 of 3:20")
            XCTAssertTrue(line.accessibilityPerformIncrement())
            XCTAssertEqual(line.accessibilityValueDescription(), "1:05 of 3:20")
            XCTAssertTrue(line.accessibilityPerformDecrement())
            XCTAssertEqual(asked().map { $0.to.rounded() }, [65, 50])
            XCTAssertEqual(asked().map(\.held), [false, false])
        }
    }

    func testDraggingStopsFlushAgainstTheScreensEdges() {
        let area = NSRect(x: 0, y: 0, width: 1440, height: 875)
        let size = NSSize(width: 440, height: 247)
        func at(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
            Float.kept(NSRect(origin: NSPoint(x: x, y: y), size: size), in: area)
        }
        // Inside, it goes where it is pulled.
        XCTAssertEqual(at(300, 200), NSPoint(x: 300, y: 200))
        // Past each side, it stops flush against it, and still slides along it.
        XCTAssertEqual(at(1200, 200), NSPoint(x: 1000, y: 200))
        XCTAssertEqual(at(-150, 300), NSPoint(x: 0, y: 300))
        XCTAssertEqual(at(300, 800), NSPoint(x: 300, y: 628))
        XCTAssertEqual(at(300, -90), NSPoint(x: 300, y: 0))
        // Into a corner, flush with both sides.
        XCTAssertEqual(at(2000, -400), NSPoint(x: 1000, y: 0))
        // Too big for the screen: its top left stays in view.
        let huge = Float.kept(NSRect(x: 50, y: 50, width: 1600, height: 1000), in: area)
        XCTAssertEqual(huge, NSPoint(x: 0, y: -125))
    }

    func testEachDisplayHasItsOwnEdgesAndTheDockIsNoWall() {
        // A display with its menu bar 30 tall and a Dock 77 tall along the
        // bottom, and a laptop to its right with a menu bar 32 tall.
        let main = Float.room(frame: NSRect(x: 0, y: 0, width: 1920, height: 1080),
                              visible: NSRect(x: 0, y: 77, width: 1920, height: 973))
        let laptop = Float.room(frame: NSRect(x: 1920, y: 0, width: 1512, height: 982),
                                visible: NSRect(x: 1920, y: 0, width: 1512, height: 950))
        XCTAssertEqual(main, NSRect(x: 6, y: 6, width: 1908, height: 1038))
        XCTAssertEqual(laptop, NSRect(x: 1926, y: 6, width: 1500, height: 938))

        let size = NSSize(width: 360, height: 202)
        // Down over the Dock, to the bottom of the screen, a margin in.
        XCTAssertEqual(Float.kept(NSRect(origin: NSPoint(x: 800, y: -40), size: size), in: main), NSPoint(x: 800, y: 6))
        // Under the menu bar.
        XCTAssertEqual(Float.kept(NSRect(origin: NSPoint(x: 800, y: 1000), size: size), in: main), NSPoint(x: 800, y: 842))
        // The same place, held by whichever display the pointer is on.
        let moved = NSRect(origin: NSPoint(x: 1700, y: -30), size: size)
        XCTAssertEqual(Float.kept(moved, in: main), NSPoint(x: 1554, y: 6))
        XCTAssertEqual(Float.kept(moved, in: laptop), NSPoint(x: 1926, y: 6))
    }

    func testPulledPastAnEdgeItGivesLessAndLess() {
        XCTAssertEqual(Float.stretch(0), 0)
        let small = Float.stretch(10), more = Float.stretch(100), far = Float.stretch(10_000)
        XCTAssertGreaterThan(small, 0)
        XCTAssertLessThan(small, 10)
        XCTAssertLessThan(more - small, 90)
        XCTAssertLessThanOrEqual(far, 28)
        XCTAssertEqual(Float.stretch(-100), -more)
    }

    /// Dragged far past the screen's right edge it gives a little past it,
    /// and let go it springs back to 6 points in.
    func testDraggedPastAnEdgeItGivesAndComesBack() throws {
        try withFloat(flicks: true) { _, panel, controls in
            let was = panel.frame
            let hand = NSPoint(x: screen.midX, y: screen.midY)
            let kept = screen.maxX - 6 - was.width
            controls.press(at: NSPoint(x: was.width / 2, y: was.height / 3), pointer: hand)
            controls.drag(to: NSPoint(x: hand.x + 2000, y: hand.y))
            XCTAssertGreaterThan(panel.frame.minX, kept)
            XCTAssertLessThanOrEqual(panel.frame.minX, kept + 28)
            XCTAssertEqual(panel.frame.minY, was.minY)
            controls.release()
            XCTAssertEqual(panel.frame.origin, NSPoint(x: kept, y: was.minY))
        }
    }


    /// pressed, not the corner under them; what is left of the corner around
    /// them still sizes.
    func testAButtonInACornerIsStillAButton() throws {
        try withFloat(flicks: true) { _, panel, controls in
            let ground = try XCTUnwrap(controls.superview)
            controls.layoutSubtreeIfNeeded()
            let onClose = NSPoint(x: 29, y: controls.bounds.height - 29)
            let pastIt = NSPoint(x: 6, y: controls.bounds.height - 6)
            XCTAssertNotNil(Float.corner(at: onClose, in: controls.bounds), "the button is within the corner's reach")

            controls.mouseEntered(with: try XCTUnwrap(NSEvent.enterExitEvent(
                with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)))
            XCTAssertTrue(controls.hitTest(controls.convert(onClose, to: ground)) is NSButton)
            XCTAssertTrue(controls.hitTest(controls.convert(pastIt, to: ground)) === controls)
            XCTAssertEqual(controls.pointer(at: onClose), .arrow)
            XCTAssertNotEqual(controls.pointer(at: pastIt), .arrow)
        }
    }

    func testThePointerShowsACornerAndOnlyACorner() throws {
        try withFloat(flicks: true) { _, panel, controls in
            let size = controls.bounds.size
            for corner in [NSPoint(x: 6, y: 6), NSPoint(x: size.width - 6, y: 6),
                           NSPoint(x: 6, y: size.height - 6), NSPoint(x: size.width - 6, y: size.height - 6)] {
                XCTAssertNotEqual(controls.pointer(at: corner), .arrow, "\(corner)")
            }
            XCTAssertEqual(controls.pointer(at: NSPoint(x: size.width / 2, y: size.height / 2)), .arrow)
            XCTAssertEqual(controls.pointer(at: NSPoint(x: size.width / 2, y: 4)), .arrow)

            // Docked, a sliver of it is on screen and a click brings it
            // back: nothing there sizes it.
            panel.setFrameOrigin(NSPoint(x: screen.maxX - 12 - panel.frame.width, y: screen.midY))
            swipe(controls, by: CGVector(dx: 100, dy: 0), steps: 10)
            XCTAssertNotNil(controls.docked)
            XCTAssertEqual(controls.pointer(at: NSPoint(x: 6, y: 6)), .arrow)
            let docked = panel.frame.size
            controls.press(at: NSPoint(x: 6, y: 6), pointer: NSPoint(x: 500, y: 500))
            controls.drag(to: NSPoint(x: 300, y: 500))
            XCTAssertEqual(panel.frame.size, docked)
        }
    }

    func testTheLastOfAPinchIsTakenAsTheFingersLift() throws {
        try withFloat(flicks: false) { _, panel, controls in
            let fingers = Fingers()
            fingers.part = .began
            fingers.pinch = 0.012
            controls.magnify(with: fingers)
            XCTAssertEqual(panel.frame.width, 440, "less than a step of a page laid out again each time: not yet")
            fingers.part = .changed
            fingers.pinch = 0.012
            controls.magnify(with: fingers)
            // A window is as wide as a whole number of points: 450.56 is 451.
            XCTAssertEqual(panel.frame.width, 451)
            fingers.pinch = 0.01
            controls.magnify(with: fingers)
            XCTAssertEqual(panel.frame.width, 451)
            fingers.part = .ended
            fingers.pinch = 0
            controls.magnify(with: fingers)
            XCTAssertEqual(panel.frame.width, 455, "what was left is taken as they lift, from 450.56 and not from 451")
            XCTAssertEqual(panel.frame.height, 255)

            // The smallest pinch there is does something.
            let before = panel.frame.width
            fingers.part = .began
            fingers.pinch = -0.004
            controls.magnify(with: fingers)
            fingers.part = .ended
            fingers.pinch = 0
            controls.magnify(with: fingers)
            XCTAssertEqual(panel.frame.width, 453)
            XCTAssertEqual(before, 455)
        }
    }

    /// Fine steps add up to where the fingers are: taken from the window's
    /// width, in whole points, each was a whole point or nothing.
    func testManyFineStepsEndWhereTheFingersDo() throws {
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1200, height: 700))
        try withFloat(flicks: false, page: web, picture: NSRect(x: 0, y: 12.5, width: 1200, height: 675)) { _, panel, controls in
            let fingers = Fingers()
            fingers.part = .began
            fingers.pinch = 0.003
            controls.magnify(with: fingers)
            fingers.part = .changed
            for _ in 0..<99 { controls.magnify(with: fingers) }
            XCTAssertEqual(panel.frame.width, (440 * pow(1.003, 100)).rounded())
            XCTAssertEqual(panel.frame.height, (440 * pow(1.003, 100) * 247 / 440).rounded(), "and its shape is the one it had")
            // Out as far as it goes, and held there: back in from that at once.
            fingers.pinch = 5
            controls.magnify(with: fingers)
            XCTAssertEqual(panel.frame.width, 1224)
            fingers.pinch = -0.1
            controls.magnify(with: fingers)
            XCTAssertEqual(panel.frame.width, 1102)
            XCTAssertEqual(web.frame.size, NSSize(width: 1200, height: 700))
        }
    }

    func testAPageThatKeepsItsSizeIsPinchedInFineSteps() throws {
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1200, height: 700))
        try withFloat(flicks: false, page: web, picture: NSRect(x: 0, y: 12.5, width: 1200, height: 675)) { _, panel, controls in
            let fingers = Fingers()
            fingers.part = .began
            fingers.pinch = 0.005
            controls.magnify(with: fingers)
            XCTAssertEqual(panel.frame.width, 442, "nothing is laid out again: the window follows the fingers")
            XCTAssertEqual(web.frame.size, NSSize(width: 1200, height: 700))
        }
    }

    /// Nor is one that can't keep its size laid out again by a pinch: it
    /// is shown scaled too (Float.laid).
    func testAPageLaidOutInTheWindowsShapeIsPinchedInFineStepsToo() throws {
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1200, height: 700))
        try withFloat(flicks: false, page: web) { _, panel, controls in
            let fingers = Fingers()
            fingers.part = .began
            fingers.pinch = 0.005
            controls.magnify(with: fingers)
            XCTAssertEqual(panel.frame.width, 442)
            XCTAssertEqual(web.frame.size, NSSize(width: 1200, height: 674))
        }
    }

    func testADockedWindowTakesNoPinch() throws {
        try withFloat(flicks: true) { _, panel, controls in
            panel.setFrameOrigin(NSPoint(x: screen.maxX - 12 - panel.frame.width, y: screen.midY))
            swipe(controls, by: CGVector(dx: 100, dy: 0), steps: 10)
            XCTAssertNotNil(controls.docked)
            let docked = panel.frame
            XCTAssertEqual(docked.minX, screen.maxX - Float.Controls.sliver, accuracy: 0.01)
            let fingers = Fingers()
            fingers.part = .began
            fingers.pinch = 0.3
            controls.magnify(with: fingers)
            XCTAssertEqual(panel.frame, docked)
        }
    }

    // MARK: - a pinch finds the window

    /// macOS sends a pinch to the window with the keys, the browser's,
    /// whatever is under the fingers.
    func testAPinchBegunOverTheFloatingWindowIsItsOwn() throws {
        let key = NSWindow(contentRect: NSRect(x: -30400, y: -30400, width: 900, height: 640),
                           styleMask: [.titled], backing: .buffered, defer: false)
        key.isReleasedWhenClosed = false
        defer { key.close() }
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 440, height: 247))
        web.allowsMagnification = true
        var gone: Float?
        try withFloat(flicks: false, page: web) { floater, panel, _ in
            gone = floater
            XCTAssertFalse(web.allowsMagnification, "the page in it is not what a pinch zooms")
            @MainActor func pinch(_ amount: CGFloat, _ part: NSEvent.Phase, at spot: NSPoint) -> Bool {
                let fingers = Fingers()
                fingers.kind = .magnify
                fingers.part = part
                fingers.pinch = amount
                fingers.host = key
                fingers.spot = key.convertPoint(fromScreen: spot)
                return Float.steer(fingers)
            }
            let size = panel.frame.size
            let over = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
            XCTAssertTrue(pinch(0, .began, at: over))
            XCTAssertTrue(pinch(0.25, .changed, at: over))
            XCTAssertEqual(panel.frame.size, NSSize(width: 550, height: 309))
            // Its own while the fingers are down, wherever the pointer is by then.
            XCTAssertTrue(pinch(-0.2, .changed, at: NSPoint(x: panel.frame.maxX + 300, y: over.y)))
            XCTAssertEqual(panel.frame.size, size)
            XCTAssertTrue(pinch(0, .ended, at: over))
            XCTAssertEqual(web.magnification, 1)

            // Begun anywhere else, it is the page's, as it always was.
            let sized = panel.frame
            let beside = NSPoint(x: panel.frame.maxX + 300, y: panel.frame.midY)
            XCTAssertFalse(pinch(0, .began, at: beside))
            XCTAssertFalse(pinch(0.3, .changed, at: beside))
            XCTAssertFalse(pinch(0, .ended, at: beside))
            XCTAssertEqual(panel.frame, sized)

            // Closed under the fingers: the rest of that pinch is nobody's,
            // and the page behind never gets a pinch it didn't see begin.
            let inside = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
            XCTAssertTrue(pinch(0, .began, at: inside))
            floater.drop()
            XCTAssertTrue(web.allowsMagnification)
            XCTAssertTrue(pinch(0.3, .changed, at: inside))
            XCTAssertTrue(pinch(0, .ended, at: inside))
            XCTAssertFalse(pinch(0, .began, at: inside), "a window that is gone takes none")
        }
        XCTAssertEqual(gone?.showing, false)
    }

    // MARK: -

    /// What two fingers send: a scroll or a pinch, with its phase.
    private final class Fingers: NSEvent {
        var kind: NSEvent.EventType = .scrollWheel
        var part: NSEvent.Phase = []
        var pinch: CGFloat = 0
        /// When, in seconds. Nought says nothing, as a made-up event does.
        var when: TimeInterval = 0
        var host: NSWindow?
        var spot: NSPoint = .zero
        private var dx: CGFloat = 0
        private var dy: CGFloat = 0

        /// Fingers going `dx` across and `dy` up the screen.
        func move(dx: CGFloat, dy: CGFloat) {
            self.dx = dx
            self.dy = -dy
        }

        override var type: NSEvent.EventType { kind }
        override var phase: NSEvent.Phase { part }
        override var momentumPhase: NSEvent.Phase { [] }
        override var timestamp: TimeInterval { when }
        override var isDirectionInvertedFromDevice: Bool { true }
        override var scrollingDeltaX: CGFloat { dx }
        override var scrollingDeltaY: CGFloat { dy }
        override var magnification: CGFloat { pinch }
        override var window: NSWindow? { host }
        override var locationInWindow: NSPoint { spot }
    }

    /// Fingers down, `by` across and up the screen in `steps` moves, up. One
    /// move `every` so many seconds, for a speed, and `rest` before they lift.
    private func swipe(_ controls: Float.Controls, by: CGVector, steps: Int, every: TimeInterval = 0, rest: TimeInterval = 0.01) {
        let fingers = Fingers()
        if every > 0 { fingers.when = 100 }
        fingers.part = .began
        controls.scrollWheel(with: fingers)
        fingers.part = .changed
        fingers.move(dx: by.dx / CGFloat(steps), dy: by.dy / CGFloat(steps))
        for _ in 0..<steps {
            fingers.when += every
            controls.scrollWheel(with: fingers)
        }
        if every > 0 { fingers.when += rest }
        fingers.part = .ended
        fingers.move(dx: 0, dy: 0)
        controls.scrollWheel(with: fingers)
    }

    /// The floating window up in the middle of the made-up screen, where
    /// nothing glides: under Reduce Motion it is simply where it goes. Or
    /// `moving`, stepped by hand: its own clock waits for the test to end.
    private func withFloat(
        flicks: Bool, moving: Bool = false, page: NSView? = nil, picture: NSRect? = nil,
        _ body: (Float, NSWindow, Float.Controls) throws -> Void
    ) throws {
        _ = NSApplication.shared
        let was = (Float.benchAway, Float.benchScreens, Float.flicks, Motion.testReduceMotion,
                   Store.settings.object(forKey: "float.frame"))
        Store.settings.removeObject(forKey: "float.frame")
        Float.benchAway = middle
        Float.benchScreens = [screen]
        Float.flicks = flicks
        Motion.testReduceMotion = !moving
        let floater = Float()
        defer {
            floater.drop()
            (Float.benchAway, Float.benchScreens, Float.flicks, Motion.testReduceMotion) = (was.0, was.1, was.2, was.3)
            Store.settings.set(was.4, forKey: "float.frame")
        }
        floater.lift(page ?? NSView(frame: NSRect(x: 0, y: 0, width: 440, height: 247)), picture: picture)
        let panel = try XCTUnwrap(floater.benchWindow)
        let controls = try XCTUnwrap(panel.contentView?.subviews.compactMap { $0 as? Float.Controls }.first)
        // Landed, so that its clock stops with the test.
        defer { controls.glideStep(at: .infinity) }
        XCTAssertEqual(panel.frame, NSRect(origin: middle, size: NSSize(width: 440, height: 247)))
        XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(panel.frame) }, "off every screen")
        try body(floater, panel, controls)
    }
}
