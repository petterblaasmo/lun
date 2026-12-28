import XCTest
@testable import Search

/// #574: while the column's edge is held, the page is laid out once, as
/// wide as the narrowest column leaves it, and then only slides with the
/// edge. It was laid out again every 40 points as the edge went narrower,
/// and each time it caught up a frame late, so its far side jumped.
@MainActor
final class HeldRoomTests: XCTestCase {
    func testTakenTheEdgeLaysThePageOutAsTheNarrowestColumnLeavesIt() {
        for width in [Metrics.sideMin + 1, Metrics.side, 340, Metrics.sideMax] {
            XCTAssertEqual(ContentView.heldRoom(laid: CGSize(width: width, height: 52)),
                           CGSize(width: Metrics.sideMin, height: 52), "taken at \(width)")
        }
    }

    func testThenItIsNeverLaidOutAgainWhileHeld() {
        let laid = CGSize(width: Metrics.sideMin, height: 52)
        XCTAssertNil(ContentView.heldRoom(laid: laid))
    }

    /// Where the edge gives past its narrowest, the page is laid out for
    /// that too, at the start, and not again as it gets there.
    func testWhatTheEdgeGivesIsCountedFromTheStart() {
        let least = Metrics.sideMin - SideBar.giveReach
        for width in [Metrics.sideMin, Metrics.side, Metrics.sideMax] {
            XCTAssertEqual(ContentView.heldRoom(laid: CGSize(width: width, height: 52), least: least),
                           CGSize(width: least, height: 52), "taken at \(width)")
        }
        XCTAssertNil(ContentView.heldRoom(laid: CGSize(width: least, height: 52), least: least))
    }
}
