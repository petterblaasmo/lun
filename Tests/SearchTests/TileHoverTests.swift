import AppKit
import SwiftUI
import XCTest
@testable import Search

/// #583: a pinned square under the pointer stands off the ones at rest.
/// The plain hover grey is fainter than the tile grey a pin rests on, so a
/// pin under the pointer faded. The square's hover is now a step darker in
/// a light window and lighter in a dark one, on the white and beside the
/// page's card alike. Drawn
/// offscreen in an NSHostingView that is never put in a window.
@MainActor
final class TileHoverTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    /// The grey a fill lands on over the window's plain ground.
    private func drawn(_ fill: Color, dark: Bool) throws -> CGFloat {
        let side: CGFloat = 8
        let host = NSHostingView(rootView: Rectangle().fill(fill).frame(width: side, height: side).background(Palette.ground))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = NSRect(x: 0, y: 0, width: side, height: side)
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let c = rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)?.usingColorSpace(.sRGB) ?? .clear
        return (c.redComponent + c.greenComponent + c.blueComponent) / 3
    }

    func testASquareUnderThePointerStandsOffTheOnesAtRest() throws {
        for (name, greys) in [("white", Greys.white), ("frame", Greys.frame)] {
            for dark in [false, true] {
                let rest = try drawn(greys.tile, dark: dark)
                let hover = try drawn(greys.tileHover, dark: dark)
                // Further from the ground than the square at rest, and by
                // enough to see: the plain hover was 0.015 the other way.
                let step = dark ? hover - rest : rest - hover
                XCTAssertGreaterThan(step, 0.02, "\(name), \(dark ? "dark" : "light"): \(rest) at rest, \(hover) under the pointer")
            }
        }
    }
}
