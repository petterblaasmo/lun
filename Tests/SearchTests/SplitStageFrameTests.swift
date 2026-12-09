import XCTest
@testable import Search

/// Where SplitStage draws a page's layers (its blank wall, the field) while
/// the stage is a turn behind: the stage tells the new page's frame on the
/// next run-loop turn, and for that one frame a space landing on a blank tab
/// with a Home theme showed the stage's flat grey (#1301, upstream #2267).
final class SplitStageFrameTests: XCTestCase {
    private let area = CGRect(x: 0, y: 0, width: 900, height: 600)

    func testOnePageNotYetToldTakesTheOnlyFrameKnown() {
        let old = UUID(), new = UUID()
        XCTAssertEqual(SplitStage.frame(for: new, in: [old: area], shown: 1), area,
                       "The page that just landed keeps the one page's place until the stage says")
    }

    func testAPageToldHasItsOwnFrame() {
        let id = UUID(), other = UUID()
        let own = CGRect(x: 0, y: 0, width: 400, height: 600)
        XCTAssertEqual(SplitStage.frame(for: id, in: [id: own], shown: 1), own)
        XCTAssertEqual(SplitStage.frame(for: id, in: [id: own, other: area], shown: 2), own)
    }

    func testAPairNotYetToldWaitsForTheStage() {
        let left = UUID(), right = UUID(), old = UUID()
        XCTAssertNil(SplitStage.frame(for: left, in: [old: area], shown: 2),
                     "Half of a pair never takes a whole page's frame")
        XCTAssertNil(SplitStage.frame(for: right, in: [left: area], shown: 2))
    }

    func testOnePageWithTwoFramesKnownWaitsForTheStage() {
        let left = UUID(), right = UUID(), new = UUID()
        let half = CGRect(x: 0, y: 0, width: 450, height: 600)
        XCTAssertNil(SplitStage.frame(for: new, in: [left: half, right: half.offsetBy(dx: 450, dy: 0)], shown: 1),
                     "Out of a pair, which half the page would take isn't known")
    }

    func testNothingKnownIsNothingDrawn() {
        XCTAssertNil(SplitStage.frame(for: UUID(), in: [:], shown: 1))
    }
}
