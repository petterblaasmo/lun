import SwiftUI
import XCTest
@testable import Search

final class LiquidTabSpillTests: XCTestCase {
    /// The glass reaches past the room only across the way the rows scroll:
    /// a tab as wide as the column kept its rim whole at both ends (#1055),
    /// and a tab scrolled away still takes its glass with it.
    func testGlassSpillsOnlyAcrossTheScroll() {
        XCTAssertEqual(LiquidTab.reach(.horizontal), .horizontal, "the column scrolls up and down")
        XCTAssertEqual(LiquidTab.reach(.vertical), .vertical, "the top row scrolls sideways")
        XCTAssertEqual(LiquidTab.reach([.horizontal, .vertical]), .all)
        XCTAssertEqual(LiquidTab.reach([]), [])
        XCTAssertGreaterThan(LiquidTab.spill, 1, "past the rim")
        XCTAssertLessThan(LiquidTab.spill, Metrics.sideInset, "inside the column's margin")
    }
}
