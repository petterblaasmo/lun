import XCTest
@testable import Search

/// Carried off after a swipe, a space's rows go on the way the fingers went,
/// in both directions: within a profile (bring) as off to another profile's
/// space (SpaceSwipe.leave), where the window coming in carries its rows on
/// from where they were drawn beside the last ones, and draws those beside
/// its own (#494). Frame by frame, where they are drawn moves only that way
/// and stops a page off on that side (#340). Handed to one SwiftUI animation
/// instead, they went from where they were drawn to where they would be at
/// its end, and where SwipeShift parks a page, both lie far off to the right.
@MainActor
final class SwipeLeaveTests: XCTestCase {
    private let width: CGFloat = 248

    /// Where the rows stop as a step of `step` carries them off: a page
    /// the way the fingers went, left for the next, right for the one before.
    private func away(_ step: Int) -> CGFloat { CGFloat(-step) * width }

    func testTheRowsLeaveTheWayTheFingersWent() {
        for step in [1, -1] {
            for start in starts(toward: away(step)) {
                // Within the profile: this space's rows, carried a page off.
                assertCarriedOn(by: 0, from: start.offset, to: away(step), speed: start.speed,
                                "step \(step), \(start.name): this space's rows")
                // To another: the window coming in carries them, drawn a
                // page back from its own rows, on the other side.
                let from = SpaceSwipe.arrival(step: step, width: width, at: start.offset)
                assertCarriedOn(by: away(step), from: from, to: 0, speed: start.speed,
                                "step \(step), \(start.name): the profile left's rows")
            }
        }
    }

    func testTheNextSpacesRowsComeInTheSameWay() {
        for step in [1, -1] {
            // Drawn a page along in the map, on the side the fingers bring it from.
            let beside = CGFloat(step) * width
            for start in starts(toward: away(step)) {
                assertCarriedOn(by: beside, from: start.offset, to: away(step), speed: start.speed,
                                "step \(step), \(start.name): the coming space's rows")
                let from = SpaceSwipe.arrival(step: step, width: width, at: start.offset)
                assertCarriedOn(by: 0, from: from, to: 0, speed: start.speed,
                                "step \(step), \(start.name): the coming profile's rows")
            }
        }
    }

    /// The window that comes in as the fingers let go draws both where they
    /// were the frame before: its own rows where they were beside the last
    /// window's, and those where they were. Nothing jumps or goes empty.
    func testAnotherProfilesWindowTakesUpWhereTheFingersLeftOff() {
        for step in [1, -1] {
            let beside = CGFloat(step) * width
            for start in starts(toward: away(step)) where start.offset != 0 {
                let from = SpaceSwipe.arrival(step: step, width: width, at: start.offset)
                XCTAssertEqual(SwipeShift.place(offset: from, by: 0, park: width),
                               SwipeShift.place(offset: start.offset, by: beside, park: width), accuracy: 0.001,
                               "step \(step), \(start.name): its rows where they were drawn beside")
                XCTAssertEqual(SwipeShift.place(offset: from, by: away(step), park: width),
                               SwipeShift.place(offset: start.offset, by: 0, park: width), accuracy: 0.001,
                               "step \(step), \(start.name): the last rows where they were")
            }
            // From rest (a notch of the wheel): both in sight, a page apart.
            let from = SpaceSwipe.arrival(step: step, width: width, at: 0)
            XCTAssertEqual(SwipeShift.place(offset: from, by: 0, park: width), beside)
            XCTAssertEqual(SwipeShift.place(offset: from, by: away(step), park: width), 0)
        }
    }

    /// Why they aren't handed to one animation: from rest (a notch of the
    /// wheel) a page of the map is drawn parked, to the right, so one
    /// animation toward the profile before would move them right to left.
    func testFromRestTheRowsAreParkedToTheRight() {
        let parked = SwipeShift.place(offset: 0, by: 0, park: width)
        XCTAssertGreaterThan(parked, away(-1))
        XCTAssertEqual(SwipeShift.place(offset: -width, by: 0, park: width), -width,
                       "a page off, where they stop: drawn there, not parked")
        XCTAssertEqual(SwipeShift.place(offset: width, by: 0, park: width), width)
    }

    // MARK: - helpers

    private struct Start {
        let name: String
        let offset: CGFloat
        let speed: CGFloat?
    }

    /// Let go a third of the way, at the fingers' speed or with none, a
    /// flick faster than the spring, and a notch of the wheel from rest.
    private func starts(toward end: CGFloat) -> [Start] {
        [Start(name: "let go moving", offset: end / 3, speed: end * 2),
         Start(name: "let go still", offset: end / 3, speed: nil),
         Start(name: "flicked", offset: end / 3, speed: end * 40),
         Start(name: "from rest", offset: 0, speed: nil)]
    }

    /// The offsets a glide from `start` to `end` sets, a frame at a time as
    /// SwipeGlide steps, ending in its place.
    private func glide(from start: CGFloat, to end: CGFloat, speed: CGFloat?) -> [CGFloat] {
        var offsets: [CGFloat] = []
        var t = 0.0
        while true {
            let (x, v) = SwipeGlide.travel(from: start - end, speed: speed, at: t)
            offsets.append(end + CGFloat(x))
            if SwipeGlide.settled(x: x, v: v, at: t) { break }
            t += 1.0 / 120
        }
        offsets.append(end)
        return offsets
    }

    /// Wherever a page `by` along in the map is in sight, it moves only
    /// toward `end`, never past it, and stops there in sight. Ending at 0,
    /// the map is put away and the column's own rows stand where it was
    /// going: only the way there is the map's.
    private func assertCarriedOn(by: CGFloat, from start: CGFloat, to end: CGFloat, speed: CGFloat?, _ what: String,
                                 file: StaticString = #filePath, line: UInt = #line) {
        let offsets = glide(from: start, to: end, speed: speed)
        let seen = offsets.filter { !SwipeShift.parks(offset: $0, by: by, park: width) }
            .map { SwipeShift.place(offset: $0, by: by, park: width) }
        let way: CGFloat = end < start ? -1 : 1
        if end != 0 {
            XCTAssertEqual(seen.last, end + by, "\(what): stop in sight, a page on", file: file, line: line)
        } else {
            XCTAssertEqual(offsets.last, 0, "\(what): in place", file: file, line: line)
        }
        XCTAssertGreaterThan(seen.count, 2, "\(what): seen on the way", file: file, line: line)
        for (from, to) in zip(seen, seen.dropFirst()) {
            XCTAssertGreaterThanOrEqual((to - from) * way, 0, "\(what): \(from) → \(to) goes back", file: file, line: line)
        }
        for place in seen {
            XCTAssertLessThanOrEqual(abs(place - (start + by)), abs(end - start), "\(what): \(place) beyond", file: file, line: line)
        }
    }
}
