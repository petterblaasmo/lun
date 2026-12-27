import AppKit
import SwiftUI
import XCTest
@testable import Search

/// What a peek dims, and what the stage paints behind the pages: the cards
/// only. The window's ground round them stays as it is on every side.
@MainActor
final class PeekDimmingTests: XCTestCase {
    /// How dark the dimming is at each of `points`, from the top left.
    private func dark(_ view: PeekDimming, at points: [CGPoint]) throws -> [Bool] {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: view.frame(width: 400, height: 300).ignoresSafeArea())
        host.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        host.layoutSubtreeIfNeeded()
        let picture = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: picture)
        let scale = CGFloat(picture.pixelsWide) / 400
        return try points.map { point in
            let colour = try XCTUnwrap(picture.colorAt(x: Int(point.x * scale), y: Int(point.y * scale)))
            return colour.alphaComponent > 0.05
        }
    }

    func testTheGroundPastThePageAndUnderItIsNotDimmed() throws {
        let points = [CGPoint(x: 200, y: 150), CGPoint(x: 2, y: 150), CGPoint(x: 389, y: 150),
                      CGPoint(x: 396, y: 150), CGPoint(x: 200, y: 296), CGPoint(x: 1, y: 1)]
        let right = PeekDimming(corner: 12, squareTop: false, gap: 8, panel: 0, farLeft: false)
        XCTAssertEqual(try dark(right, at: points), [true, true, true, false, false, false])
        let left = PeekDimming(corner: 12, squareTop: true, gap: 8, panel: 0, farLeft: true)
        XCTAssertEqual(try dark(left, at: points), [true, false, true, true, false, false])
        let edgeToEdge = PeekDimming(corner: 0, squareTop: false, gap: 0, panel: 0, farLeft: false)
        XCTAssertEqual(try dark(edgeToEdge, at: points), [true, true, true, true, true, true])
    }

    func testTheSidePanelIsACardOfItsOwn() throws {
        // The page to 284, the gap, the panel from 292 to 392, the gap.
        let points = [CGPoint(x: 280, y: 150), CGPoint(x: 288, y: 150), CGPoint(x: 300, y: 150), CGPoint(x: 396, y: 150)]
        let view = PeekDimming(corner: 12, squareTop: false, gap: 8, panel: 100, farLeft: false)
        XCTAssertEqual(try dark(view, at: points), [true, false, true, false])
    }

    /// AppKit asks the stage to draw itself whenever it likes: with cards,
    /// that painted a ground in the four corners outside them.
    func testTheStagePaintsNothingRoundCards() {
        let stage = PaneStage()
        stage.corner = 12
        stage.updateLayer()
        XCTAssertEqual(stage.layer?.backgroundColor?.alpha, 0)
        stage.corner = 0
        stage.updateLayer()
        XCTAssertEqual(stage.layer?.backgroundColor?.alpha, 1)
    }
}
