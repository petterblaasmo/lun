import XCTest
@testable import Search

final class LensMotionTests: XCTestCase {
    private func glide(_ distance: Double, hz: Double, for seconds: Double) -> [Double] {
        var at = 0.0, speed = 0.0
        return (0..<Int(seconds * hz)).map { _ in
            (at, speed) = LensMotion.travel(from: at, to: distance, speed: speed, after: 1 / hz)
            return at
        }
    }

    /// However far it goes, the glass only ever comes nearer its tab, and is
    /// there within a third of a second.
    func testGlassStopsAtItsTabWithoutGoingPast() {
        for distance in [36.0, 400, 900] {
            let path = glide(distance, hz: 120, for: 0.6)
            XCTAssertLessThanOrEqual(path.max()!, distance + 0.001)
            XCTAssertEqual(path, path.sorted(), "never back the way it came")
            XCTAssertGreaterThan(path[Int(0.33 * 120)], distance * 0.99)
        }
    }

    /// The same glide on a 60 Hz screen as on a 120 Hz one.
    func testGlideIsTheSameAtAnyPace() {
        XCTAssertEqual(glide(400, hz: 60, for: 0.1).last!, glide(400, hz: 120, for: 0.1).last!, accuracy: 0.001)
    }
}
