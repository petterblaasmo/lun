import AppKit
import WebKit
import XCTest
@testable import Search

/// The loading line: where it goes next (LoadingCourse), when there is
/// something to read (PageArrival), and that nothing runs where nobody sees
/// it. Times are made up and handed in, so nothing here waits. What WebKit
/// says of real pages, and what is really shown, is Tests/loading_line_moves.py.
@MainActor
final class LoadingLineTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() {
        super.setUp()
        Motion.instant = false
        Motion.testReduceMotion = false
    }

    override func tearDown() {
        Motion.instant = false
        Motion.testReduceMotion = nil
        super.tearDown()
    }

    // MARK: the course

    func testAtOnceThenToWebKitsNumberThenSlowlyOn() {
        var course = LoadingCourse()
        course.start()
        XCTAssertEqual(course.place(at: 100), 0.08)
        XCTAssertTrue(course.step(0.3, now: 100))
        XCTAssertEqual(course.place(at: 100), 0.08, accuracy: 0.0001)
        XCTAssertEqual(course.place(at: 100.2), 0.3, accuracy: 0.0001)
        // On between steps, never still, to halfway between it and 94 %.
        var last = 0.3
        for time in stride(from: 100.5, through: 108, by: 0.5) {
            let here = course.place(at: time)
            XCTAssertGreaterThan(here, last)
            last = here
        }
        XCTAssertEqual(course.end, 0.62, accuracy: 0.0001)
        XCTAssertEqual(course.place(at: 200), 0.62, accuracy: 0.0001)
        XCTAssertFalse(course.moving(at: 108.3))
    }

    func testAStepStartsFromWhereTheLineIsSeen() {
        var course = LoadingCourse()
        course.start()
        _ = course.step(0.1, now: 0)
        let seen = course.place(at: 2)
        XCTAssertGreaterThan(seen, 0.2)
        XCTAssertLessThan(seen, course.end)
        XCTAssertTrue(course.step(0.6, now: 2))
        XCTAssertEqual(course.from, seen)
        XCTAssertEqual(course.place(at: 2.2), 0.6, accuracy: 0.0001)
    }

    func testANumberTheLineHasPassedLeavesItGoing() {
        var course = LoadingCourse()
        course.start()
        _ = course.step(0.1, now: 0)
        let was = course
        XCTAssertGreaterThan(course.place(at: 4), 0.35)
        XCTAssertFalse(course.step(0.35, now: 4))
        XCTAssertEqual(course.legs, was.legs)
        XCTAssertEqual(course.from, was.from)
        // Come to rest, it goes on from where it stands.
        let rested = course.place(at: 20)
        XCTAssertTrue(course.step(0.4, now: 20))
        XCTAssertEqual(course.place(at: 20), rested)
        XCTAssertGreaterThan(course.place(at: 21), rested)
    }

    func testNeverBackwardsWithinALoadAndNeverPastWhatWebKitSays() {
        var course = LoadingCourse()
        course.start()
        var last = 0.0
        // Steps close together, far apart, the same again and backwards.
        let steps: [(TimeInterval, Double)] = [(0, 0.1), (0.05, 0.12), (0.1, 0.3), (0.1, 0.3), (0.9, 0.31), (3, 0.2),
                                               (3.1, 0.5), (3.15, 0.55), (12, 0.56), (12.01, 0.9), (12.3, 0.97), (12.4, 1.2)]
        for (index, step) in steps.enumerated() {
            _ = course.step(step.1, now: step.0)
            let next = index + 1 < steps.count ? steps[index + 1].0 : step.0 + 10
            for part in 0...20 {
                let here = course.place(at: step.0 + (next - step.0) * Double(part) / 20)
                XCTAssertGreaterThanOrEqual(here, last - 1e-9, "after step \(index)")
                XCTAssertLessThanOrEqual(here, max(0.94, min(1, step.1)) + 1e-9, "after step \(index)")
                last = here
            }
        }
        XCTAssertEqual(last, 1)
    }

    func testANewLoadStartsOver() {
        var course = LoadingCourse()
        course.start()
        _ = course.step(0.9, now: 0)
        XCTAssertEqual(course.place(at: 1), 0.9, accuracy: 0.03)
        // WebKit goes on from the last page's number: not this one's.
        course.start(stale: 0.9)
        _ = course.step(0.9, now: 1)
        XCTAssertEqual(course.place(at: 1), 0.08)
        XCTAssertLessThan(course.place(at: 1.3), 0.12)
        _ = course.step(0.95, now: 1.3)
        XCTAssertEqual(course.place(at: 1.5), 0.95, accuracy: 0.0001)
    }

    func testATabComeBackToGoesOnFromWhereItWasLeft() {
        var course = LoadingCourse()
        course.start(at: 0.4)
        _ = course.step(0.1, now: 0)
        XCTAssertEqual(course.place(at: 0), 0.4)
        XCTAssertGreaterThan(course.place(at: 1), 0.4)
    }

    func testTheEndIsAFifthOfASecondAway() {
        var course = LoadingCourse()
        course.start()
        _ = course.step(0.3, now: 0)
        let seen = course.place(at: 3)
        course.finish(now: 3)
        XCTAssertEqual(course.place(at: 3), seen)
        XCTAssertEqual(course.place(at: 3.2), 1)
        XCTAssertFalse(course.moving(at: 3.3))
    }

    func testReducedThereAreTheStepsAlone() {
        Motion.testReduceMotion = true
        var course = LoadingCourse()
        course.start()
        XCTAssertTrue(course.step(0.3, now: 0))
        XCTAssertEqual(course.place(at: 0), 0.3)
        XCTAssertEqual(course.place(at: 60), 0.3)
        XCTAssertTrue(course.legs.isEmpty)
        _ = course.step(0.2, now: 1)
        XCTAssertEqual(course.place(at: 1), 0.3)
        course.finish(now: 2)
        XCTAssertEqual(course.place(at: 2), 1)
        XCTAssertNil(Motion.through("opacity", from: 0, course.legs))
    }

    /// The move handed to Core Animation is the course, on the curve the
    /// course is worked out from.
    func testTheMoveIsTheCourse() throws {
        var course = LoadingCourse()
        course.start()
        _ = course.step(0.3, now: 0)
        let move = try XCTUnwrap(Motion.through("transform.scale.x", from: course.from, course.legs))
        let values = try XCTUnwrap(move.values as? [Double])
        XCTAssertEqual(values.count, 3)
        for (value, wanted) in zip(values, [0.08, 0.3, 0.62]) { XCTAssertEqual(value, wanted, accuracy: 0.0001) }
        XCTAssertEqual(move.duration, 8.2, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(move.keyTimes)[1].doubleValue, 0.2 / 8.2, accuracy: 0.0001)
        var points = [Swift.Float](repeating: 0, count: 4)
        for curve in try XCTUnwrap(move.timingFunctions) {
            curve.getControlPoint(at: 1, values: &points)
            curve.getControlPoint(at: 2, values: &points[2])
            XCTAssertEqual(points, [0, 0, 0.58, 1])
        }
        XCTAssertEqual(Motion.eased(0), 0, accuracy: 0.0001)
        // cubic-bezier(0, 0, .58, 1), half way through.
        XCTAssertEqual(Motion.eased(0.5), 0.6847, accuracy: 0.001)
        XCTAssertEqual(Motion.eased(1), 1, accuracy: 0.0001)
    }

    // MARK: something to read

    private func arrival(_ steps: (inout PageArrival) -> Void) -> PageArrival {
        var page = PageArrival()
        page.loading(true)
        page.started()
        page.came()
        steps(&page)
        return page
    }

    func testReadableOnceDrawnAndItsDocumentIsIn() {
        XCTAssertFalse(arrival { $0.drew(PageView.firstFrame) }.readable, "an app's empty page, a header alone")
        XCTAssertFalse(arrival { $0.documentCame() }.readable, "white, its style sheet still coming")
        XCTAssertTrue(arrival { $0.drew(PageView.firstFrame); $0.documentCame() }.readable)
        XCTAssertTrue(arrival { $0.documentCame(); $0.drew(PageView.firstFrame) }.readable)
    }

    func testReadableWithTextUpThoughAScriptAtItsFootIsWaitedFor() {
        XCTAssertTrue(arrival { $0.drew(PageView.firstFrame); $0.drew(1 << 7) }.readable)
        XCTAssertTrue(arrival { $0.drew(PageView.firstFrame | 1 << 2) }.readable)
        XCTAssertFalse(arrival { $0.drew(1 << 7) }.readable)
    }

    func testWhatThePageBeingLeftDrawsIsNotTheNextPages() {
        var page = PageArrival()
        page.loading(true)
        page.started()
        page.drew(PageView.firstFrame | PageView.filled)
        page.documentCame()
        XCTAssertFalse(page.readable)
        page.came()
        XCTAssertFalse(page.readable)
        page.drew(PageView.firstFrame | PageView.filled)
        XCTAssertTrue(page.readable)
    }

    func testEachLoadStartsOver() {
        var page = arrival { $0.drew(PageView.firstFrame); $0.documentCame() }
        XCTAssertEqual(page.load, 1, "asked for and started: one load")
        XCTAssertFalse(page.waits)
        // A link pressed while the last picture is still coming.
        page.started()
        XCTAssertEqual(page.load, 2)
        XCTAssertFalse(page.readable)
        XCTAssertTrue(page.waits)
        // Over with nothing drawn: a download, an error, a stop.
        page.loading(false)
        XCTAssertFalse(page.waits)
        XCTAssertFalse(page.readable)
        page.loading(true)
        page.started()
        XCTAssertEqual(page.load, 3)
    }

    // MARK: the line itself

    /// A page that says what it is told to.
    private final class Page: WKWebView {
        var told = (loading: false, progress: 0.0)
        override var isLoading: Bool { told.loading }
        override var estimatedProgress: Double { told.progress }
        func say(_ loading: Bool, _ progress: Double) {
            willChangeValue(for: \.isLoading)
            willChangeValue(for: \.estimatedProgress)
            told = (loading, progress)
            didChangeValue(for: \.estimatedProgress)
            didChangeValue(for: \.isLoading)
        }
    }

    private final class Seen: NSWindow {
        var seen = true
        override var occlusionState: NSWindow.OcclusionState { seen ? .visible : [] }
    }

    func testNothingRunsOutOfSight() throws {
        let window = Seen(contentRect: NSRect(x: -9000, y: -9000, width: 400, height: 100), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = LoadingLine.LineView(frame: NSRect(x: 0, y: 0, width: 400, height: 2))
        window.contentView?.addSubview(view)
        let line = try XCTUnwrap(view.layer?.sublayers?.first)
        let page = Page(frame: .zero)
        view.watch(page)
        XCTAssertNil(line.animationKeys())

        page.say(true, 0.1)
        XCTAssertTrue(view.shown)
        XCTAssertEqual(line.animationKeys(), ["run"])

        window.seen = false
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        XCTAssertTrue(view.shown)
        XCTAssertNil(line.animationKeys())
        page.say(true, 0.5)
        XCTAssertNil(line.animationKeys())
        XCTAssertEqual(try XCTUnwrap(line.value(forKeyPath: "transform.scale.x") as? Double), 0.5, accuracy: 0.0001)

        window.seen = true
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        XCTAssertEqual(line.animationKeys(), ["run"], "seen again, it goes on")

        // Another tab in front.
        view.watch(nil)
        XCTAssertFalse(view.shown)
        XCTAssertNil(line.animationKeys())
        view.watch(page)
        XCTAssertEqual(line.animationKeys(), ["run"])

        page.say(false, 1)
        XCTAssertFalse(view.shown)
        XCTAssertEqual(view.fraction, 1)
        XCTAssertEqual(line.opacity, 0, "nothing left to do once its fade is over")
        XCTAssertEqual(Set(line.animationKeys() ?? []), ["run", "fade"])
        view.watch(nil)
        XCTAssertNil(line.animationKeys())
    }
}
