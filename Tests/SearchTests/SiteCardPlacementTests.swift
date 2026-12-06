import AppKit
import XCTest
@testable import Search

/// Where the site card goes (#773): from the Site Settings button at the
/// right end of the address row across the top, its right edge lined up
/// with the button's; anywhere else, as it was, its left edge 12 points
/// before the spot's.
@MainActor
final class SiteCardPlacementTests: XCTestCase {
    private let card = NSSize(width: 300, height: 400)
    private let button = NSRect(x: 900, y: 900, width: 28, height: 28)

    func testAcrossTheTopItLinesUpWithTheButtonsEnd() {
        let (origin, above) = SiteCardPanel.placement(card, under: button, on: nil, trailing: true)
        XCTAssertEqual(origin.x + card.width, button.maxX)
        XCTAssertEqual(origin.y, button.minY - 12 - card.height)
        XCTAssertFalse(above)
    }

    func testElsewhereItStaysAtTheStart() {
        let (origin, above) = SiteCardPanel.placement(card, under: button, on: nil)
        XCTAssertEqual(origin.x, button.minX - 12)
        XCTAssertEqual(origin.y, button.minY - 12 - card.height)
        XCTAssertFalse(above)
    }

    func testItStaysOnTheScreen() {
        guard let screen = NSScreen.screens.first else { return }
        let edge = NSRect(x: screen.visibleFrame.minX + 20, y: screen.visibleFrame.midY, width: 28, height: 28)
        let (origin, _) = SiteCardPanel.placement(card, under: edge, on: screen, trailing: true)
        XCTAssertGreaterThanOrEqual(origin.x, screen.visibleFrame.minX + 8)
    }
}
