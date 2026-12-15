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
        // However far ahead it was asked for, while it keeps up.
        XCTAssertEqual(PageRide(goal: wide, left: 0.3, leading: true).shift(drawn: 1240, width: 1150, behind: 0.5), -90)
        // Not a slow one, laid out at its last size at once: it goes along.
        XCTAssertEqual(PageRide(goal: wide, left: 0.5, leading: true).shift(drawn: 1250, width: 1100, behind: 1), -24)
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

    func testGrowingItIsAskedAheadAndNeverPastTheEnd() {
        let stage = CGSize(width: 1100, height: 800)
        func width(asked: CGFloat = 1000, left: CGFloat = 0.6, pace: CGFloat = 0, took: Double = 0) -> CGFloat {
            PageRide(goal: wide, left: left, leading: true, pace: pace)
                .size(asked: CGSize(width: asked, height: 800), drawn: true, slow: false, stage: stage, took: took).width
        }
        // Where the card will be 35 ms on: 150 points to go, 41.8% of them gone by then.
        XCTAssertEqual(width(), 1163)
        // Whole points, and quicker than the spring, as the card goes.
        XCTAssertEqual(width(pace: 20.3), 1207)
        XCTAssertEqual(width(pace: 100), wide.width)
        // Nor back from what it was asked a moment ago.
        XCTAssertEqual(width(asked: 1190), 1190)
        // A page that took longer is asked further ahead.
        XCTAssertGreaterThan(width(took: 0.03), width())
        for left in [1, 0.9, 0.5, 0.1, 0.01, 0.0001] as [CGFloat] {
            XCTAssertLessThanOrEqual(width(left: left, took: 0.04), wide.width)
        }
    }

    func testWhatIsLeftOfTheSlide() {
        // As it starts it has no speed, and still some way to go soon.
        XCTAssertEqual(PageRide.gone(of: 1, in: 0.035), 0.208, accuracy: 0.002)
        XCTAssertEqual(PageRide.gone(of: 0.6, in: 0), 0, accuracy: 0.001)
        XCTAssertEqual(PageRide.gone(of: 0, in: 0.035), 0)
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
