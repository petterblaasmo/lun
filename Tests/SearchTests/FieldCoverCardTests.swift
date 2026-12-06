import SwiftUI
import XCTest
@testable import Search

/// The cover under ⌘T's field over a page is cut to the page's card: square,
/// it painted the window's ground over the card's round corners (#1048).
final class FieldCoverCardTests: XCTestCase {
    private let pane = CGRect(x: 0, y: 0, width: 400, height: 300)

    func testRoundAtAllFourCorners() {
        let path = Metrics.cardOutline(Metrics.cardRadius).path(in: pane)
        for corner in [CGPoint(x: 1, y: 1), CGPoint(x: 399, y: 1), CGPoint(x: 1, y: 299), CGPoint(x: 399, y: 299)] {
            XCTAssertFalse(path.contains(corner), "\(corner) is outside the card")
        }
        XCTAssertTrue(path.contains(CGPoint(x: 200, y: 150)))
        XCTAssertTrue(path.contains(CGPoint(x: 200, y: 1)), "the edges between the corners are covered")
    }

    func testSquareTopUnderTheRowAbove() {
        let path = Metrics.cardOutline(Metrics.cardRadius, squareTop: true).path(in: pane)
        XCTAssertTrue(path.contains(CGPoint(x: 1, y: 1)))
        XCTAssertTrue(path.contains(CGPoint(x: 399, y: 1)))
        XCTAssertFalse(path.contains(CGPoint(x: 1, y: 299)))
        XCTAssertFalse(path.contains(CGPoint(x: 399, y: 299)))
    }

    func testNoCardIsTheWholePane() {
        let path = Metrics.cardOutline(0).path(in: pane)
        XCTAssertTrue(path.contains(CGPoint(x: 0.5, y: 0.5)))
        XCTAssertTrue(path.contains(CGPoint(x: 399.5, y: 299.5)))
    }
}
