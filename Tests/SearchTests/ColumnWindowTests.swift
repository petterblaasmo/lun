import XCTest
@testable import Search

/// What of the column's run is drawn as it scrolls (SideBar.drawingWindow).
/// From upstream Search's own.
@MainActor
final class ColumnWindowTests: XCTestCase {
    func testTurningRoundWithinARoomKeepsTheSameRows() {
        var window = SideBar.drawingWindow(at: 8, previous: nil)
        for top in 9...14 { window = SideBar.drawingWindow(at: top, previous: window) }
        XCTAssertEqual(window, 7..<22)
        for top in (8...14).reversed() {
            XCTAssertEqual(SideBar.drawingWindow(at: top, previous: window), window)
        }
    }

    func testGoingOnPastARoomLetsTheFarEdgeGo() {
        XCTAssertEqual(SideBar.drawingWindow(at: 15, previous: 7..<22), 8..<23)
        XCTAssertEqual(SideBar.drawingWindow(at: 7, previous: 7..<22), 6..<21)
        XCTAssertEqual(SideBar.drawingWindow(at: -1, previous: -1..<8), -2..<8)
    }

    func testAJumpDrawsWhereItLandsAlone() {
        XCTAssertEqual(SideBar.drawingWindow(at: 90, previous: -1..<14), 89..<98)
        XCTAssertEqual(SideBar.drawingWindow(at: 0, previous: 79..<94), -1..<8)
        XCTAssertEqual(SideBar.drawingWindow(at: 12, previous: nil), 11..<20)
    }

    func testTheRoomAndAStepEitherSideAreAlwaysDrawn() {
        var previous: Range<Int>?
        for top in Array(-2...120) + Array((0...120).reversed()) + [30, 31, 30, 70, 3, 2] {
            let window = SideBar.drawingWindow(at: top, previous: previous)
            XCTAssertTrue(window.contains(top - 1))
            XCTAssertTrue(window.contains(top + 7))
            XCTAssertLessThanOrEqual(window.count, 15)
            previous = window
        }
    }

    func testTheTabInFrontIsDrawnWithItsNeighboursWhereverTheScrollIs() {
        let bands = SideBar.drawnBands(10..<19, active: (top: 3000, bottom: 3030), room: 600)
        XCTAssertEqual(bands.map(\.0), [1000, 2400])
        XCTAssertEqual(bands.map(\.1), [1900, 3630])
        // A space just come in: round its tab in front alone, or from its
        // top with that one a pin.
        XCTAssertEqual(SideBar.drawnBands(nil, active: (top: 3000, bottom: 3030), room: 600).map(\.0), [2400])
        XCTAssertEqual(SideBar.drawnBands(nil, active: nil, room: 600).map(\.1), [800])
    }
}
