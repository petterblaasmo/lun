import XCTest
@testable import Search

/// ⌘S's slide taking the page along (PageRide): where its drawing goes, and
/// which size it is asked for next.
final class PageRideTests: XCTestCase {
    private let narrow = CGSize(width: 1000, height: 800)
    private let wide = CGSize(width: 1250, height: 800)

    func testAFrameLateItStaysAgainstTheEdgeThatDoesNotMove() {
        let ride = PageRide(goal: wide, left: 0.8, leading: true)
        XCTAssertEqual(ride.shift(drawn: 1030, width: 1050, behind: 0), PageRide.bare)
        XCTAssertEqual(ride.shift(drawn: 1070, width: 1050, behind: 0), -20)
    }

    func testWiderThanItsDrawingItLeavesNoGapByTheColumn() {
        XCTAssertEqual(PageRide(goal: wide, left: 0.8, leading: true).shift(drawn: 1000, width: 1080, behind: 0), PageRide.bare)
    }

    func testFarBehindItGoesWithTheColumn() {
        XCTAssertEqual(PageRide(goal: narrow, left: 0.5, leading: true).shift(drawn: 1200, width: 1000, behind: 1), -24)
        XCTAssertEqual(PageRide(goal: wide, left: 0, leading: true).shift(drawn: 1000, width: 1250, behind: 1), 0)
    }

    func testAColumnOnTheRightLeavesTheLeadingEdgeAlone() {
        XCTAssertEqual(PageRide(goal: wide, left: 0.5, leading: false).shift(drawn: 1000, width: 1200, behind: 0), 0)
    }

    func testNoNewSizeUntilTheLastIsDrawn() {
        let ride = PageRide(goal: narrow, left: 0.5, leading: true)
        let stage = CGSize(width: 1125, height: 800)
        XCTAssertEqual(ride.size(asked: wide, drawn: false, slow: false, stage: stage), wide)
        XCTAssertEqual(ride.size(asked: wide, drawn: true, slow: false, stage: stage), stage)
    }

    func testGrowingItIsAskedALittleAheadAndNeverPastTheEnd() {
        let stage = CGSize(width: 1100, height: 800)
        XCTAssertEqual(PageRide(goal: wide, left: 0.6, leading: true, pace: 10)
            .size(asked: narrow, drawn: true, slow: false, stage: stage).width, 1130)
        XCTAssertEqual(PageRide(goal: wide, left: 0.6, leading: true, pace: 6.15)
            .size(asked: narrow, drawn: true, slow: false, stage: stage).width, 1119)
        XCTAssertEqual(PageRide(goal: wide, left: 0.6, leading: true, pace: 100)
            .size(asked: narrow, drawn: true, slow: false, stage: stage), wide)
        // Nor back from what it was asked a moment ago.
        XCTAssertEqual(PageRide(goal: wide, left: 0.6, leading: true, pace: 5)
            .size(asked: CGSize(width: 1140, height: 800), drawn: true, slow: false, stage: stage).width, 1140)
        // A page that took longer is asked further ahead: 30 ms and a frame
        // more is 57.5 points on, rounded up.
        XCTAssertEqual(PageRide(goal: wide, left: 0.6, leading: true, pace: 10)
            .size(asked: narrow, drawn: true, slow: false, stage: stage, took: 0.03).width, 1158)
    }

    func testASlowPageIsLaidOutOnce() {
        let stage = CGSize(width: 1125, height: 800)
        // Growing, at its last size at once.
        XCTAssertEqual(PageRide(goal: wide, left: 0.9, leading: true).size(asked: narrow, drawn: true, slow: true, stage: stage), wide)
        // Narrowing, only as the column lands.
        XCTAssertEqual(PageRide(goal: narrow, left: 0.5, leading: true).size(asked: wide, drawn: true, slow: true, stage: stage), wide)
        XCTAssertEqual(PageRide(goal: narrow, left: 0.03, leading: true).size(asked: wide, drawn: true, slow: true, stage: stage), narrow)
    }
}
