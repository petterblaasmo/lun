import XCTest
@testable import Search

/// Carried off after a swipe, a space's rows go on the way the fingers went,
/// in both directions: off to another profile's space (SpaceSwipe.leave) as
/// within one (bring). Frame by frame, where they are drawn moves only that
/// way and stops a page off on that side (#340). Handed to one SwiftUI
/// animation instead, they went from where they were drawn to where they
/// would be at its end, and where SwipeShift parks a page, both lie far off
/// to the right.
@MainActor
final class SwipeLeaveTests: XCTestCase {
    private let width: CGFloat = 248

    func testTheRowsLeaveTheWayTheFingersWent() {
        for step in [1, -1] {
            let end = SpaceSwipe.away(step: step, width: width)
            XCTAssertEqual(end, step > 0 ? -width : width, "a page to the left for the next, to the right for the one before")
            for start in starts(toward: end) {
                assertCarriedOn(by: 0, from: start.offset, to: end, speed: start.speed,
                                "step \(step), \(start.name): this space's rows")
            }
        }
    }

    func testTheNextSpacesRowsComeInTheSameWay() {
        for step in [1, -1] {
            let end = SpaceSwipe.away(step: step, width: width)
            // Drawn a page along in the map, on the side the fingers bring it from.
            let beside = CGFloat(step) * width
            for start in starts(toward: end) {
                assertCarriedOn(by: beside, from: start.offset, to: end, speed: start.speed,
                                "step \(step), \(start.name): the coming space's rows")
            }
        }
    }

    /// Why they aren't handed to one animation: from rest (a notch of the
    /// wheel) a page of the map is drawn parked, to the right, so one
    /// animation toward the profile before would move them right to left.
    func testFromRestTheRowsAreParkedToTheRight() {
        let parked = SwipeShift.place(offset: 0, by: 0, park: width)
        XCTAssertGreaterThan(parked, SpaceSwipe.away(step: -1, width: width))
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
            let (x, v) = SwipeGlide.spring(from: start - end, speed: speed, at: t)
            offsets.append(end + CGFloat(x))
            if SwipeGlide.settled(x: x, v: v, at: t) { break }
            t += 1.0 / 120
        }
        offsets.append(end)
        return offsets
    }

    /// Wherever a page `by` along in the map is in sight, it moves only
    /// toward `end`, never past it, and stops there in sight.
    private func assertCarriedOn(by: CGFloat, from start: CGFloat, to end: CGFloat, speed: CGFloat?, _ what: String,
                                 file: StaticString = #filePath, line: UInt = #line) {
        let offsets = glide(from: start, to: end, speed: speed)
        let seen = offsets.filter { !SwipeShift.parks(offset: $0, by: by, park: width) }
            .map { SwipeShift.place(offset: $0, by: by, park: width) }
        let way: CGFloat = end < start ? -1 : 1
        XCTAssertEqual(seen.last, end + by, "\(what): stop in sight, a page on", file: file, line: line)
        XCTAssertGreaterThan(seen.count, 2, "\(what): seen on the way", file: file, line: line)
        for (from, to) in zip(seen, seen.dropFirst()) {
            XCTAssertGreaterThanOrEqual((to - from) * way, 0, "\(what): \(from) → \(to) goes back", file: file, line: line)
        }
        for place in seen {
            XCTAssertLessThanOrEqual(abs(place - (start + by)), abs(end - start), "\(what): \(place) beyond", file: file, line: line)
        }
    }
}
