import XCTest
@testable import Search

/// Never two taps within 40 ms (Touch.Pace), by a clock of the test's own:
/// what is given, what waits and what is dropped. What any of it feels like
/// is by hand.
final class TouchPaceTests: XCTestCase {
    /// Taps asked for at these milliseconds, and the ones given, each with
    /// when: a wait ends on time, as the app's timer ends it.
    private func given(_ asked: [(at: Double, touch: Touch)]) -> [String] {
        var pace = Touch.Pace()
        var due: Double?
        var out: [String] = []
        func finish(before time: Double) {
            guard let at = due, at <= time else { return }
            due = nil
            if let touch = pace.due(at: at / 1000) { out.append("\(touch) \(Int(at.rounded()))") }
        }
        for (at, touch) in asked {
            finish(before: at)
            guard let wait = pace.wait(for: touch, at: at / 1000) else {
                if pace.waiting == nil { due = nil }
                continue
            }
            if wait == 0 { out.append("\(touch) \(Int(at))") } else { due = at + wait * 1000 }
        }
        finish(before: .infinity)
        return out
    }

    func testEachIsGivenAtOnceWhenTheyAreFarEnoughApart() {
        XCTAssertEqual(given([(0, .notch), (41, .notch), (100, .latch), (150, .unlatch), (200, .notch)]),
                       ["notch 0", "notch 41", "latch 100", "unlatch 150", "notch 200"])
    }

    func testOfPlacesPassedInARunOnlySomeAreSaid() {
        // A fast hand, a place every 15 ms.
        XCTAssertEqual(given((0..<10).map { (Double($0) * 15, .notch) }), ["notch 0", "notch 45", "notch 90", "notch 135"])
    }

    func testALatchWaitsForTheNotchBeforeItRatherThanBeingLost() {
        XCTAssertEqual(given([(0, .notch), (10, .latch)]), ["notch 0", "latch 40"])
        XCTAssertEqual(given([(0, .notch), (10, .latch), (20, .notch), (30, .latch)]), ["notch 0", "latch 40"],
                       "nothing passed meanwhile takes its place, and it comes once")
        XCTAssertEqual(given([(0, .notch), (10, .latch), (60, .notch), (90, .notch)]), ["notch 0", "latch 40", "notch 90"],
                       "the 40 ms count from when it was given")
    }

    func testALatchTakenBackAtOnceIsStillTakenBack() {
        XCTAssertEqual(given([(0, .latch), (15, .unlatch)]), ["latch 0", "unlatch 40"])
        XCTAssertEqual(given([(0, .latch), (15, .unlatch), (30, .latch)]), ["latch 0"], "and back again: it stands")
    }

    func testOneTakenBackWhileItWaitsIsNotSaid() {
        XCTAssertEqual(given([(0, .notch), (10, .latch), (20, .unlatch)]), ["notch 0"])
        XCTAssertEqual(given([(0, .notch), (10, .latch), (20, .unlatch), (30, .latch)]), ["notch 0", "latch 40"])
    }

    /// Whatever is asked for, and however fast.
    func testNeverTwoWithinFortyMilliseconds() {
        var seed: UInt64 = 7
        func next(_ below: UInt64) -> UInt64 {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return (seed >> 33) % below
        }
        for _ in 0..<200 {
            var at = 0.0
            let asked: [(at: Double, touch: Touch)] = (0..<30).map { _ in
                at += Double(next(30)) + 1
                return (at, [.notch, .latch, .unlatch][Int(next(3))])
            }
            let times = given(asked).compactMap { $0.split(separator: " ").last.flatMap { Double($0) } }
            for (one, two) in zip(times, times.dropFirst()) { XCTAssertGreaterThanOrEqual(two - one, 40, "\(asked)") }
        }
    }
}
