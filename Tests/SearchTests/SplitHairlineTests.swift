import AppKit
import SwiftUI
import XCTest
@testable import Search

/// A split's outline and the lines between its pages (#1539): the grey
/// they were on the plain column, and let through, so that on glass they
/// follow what is behind the window instead of standing as a solid line.
@MainActor
final class SplitHairlineTests: XCTestCase {
    /// How grey `line` comes out on `card` over `ground`.
    private func drawn(_ line: Color, on card: Color, over ground: Color, dark: Bool) throws -> CGFloat {
        let side: CGFloat = 8
        let host = NSHostingView(rootView: Rectangle().fill(line).background(card).background(ground).frame(width: side, height: side))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = NSRect(x: 0, y: 0, width: side, height: side)
        host.layoutSubtreeIfNeeded()
        // In sRGB, and its bytes as they are: the view's own bitmap mixes a
        // see-through grey at gamma 1.8, lighter than any screen shows it.
        let plain = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(side), pixelsHigh: Int(side),
                                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let rep = try XCTUnwrap(plain.retagging(with: .sRGB))
        host.cacheDisplay(in: host.bounds, to: rep)
        var pixel = [Int](repeating: 0, count: 4)
        rep.getPixel(&pixel, atX: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)
        XCTAssertEqual(pixel[3], 255, "drawn all through")
        return CGFloat(pixel[0] + pixel[1] + pixel[2]) / 3 / 255
    }

    private let grounds: [(String, Greys, Color)] = [("white", .white, Palette.ground), ("frame", .frame, Palette.frame)]

    func testOnThePlainColumnTheLinesAreTheGreyTheyWere() throws {
        for (name, greys, ground) in grounds {
            for dark in [false, true] {
                let was = try drawn(Palette.hairline, on: .clear, over: ground, dark: dark)
                let label = "\(name), \(dark ? "dark" : "light")"
                XCTAssertEqual(try drawn(greys.hairlineOnTile, on: greys.tile, over: ground, dark: dark), was, accuracy: 2 / 255, label)
                XCTAssertEqual(try drawn(greys.hairlineOnRaised, on: greys.raised, over: ground, dark: dark), was,
                               accuracy: 2 / 255, "\(label), the split you're on")
            }
        }
    }

    /// Glass over something dark in a light window, and over something
    /// light in a dark one.
    func testOnGlassTheyStayALineNotASolidOne() throws {
        for (name, greys, _) in grounds {
            for dark in [false, true] {
                let behind = Color(.sRGB, white: dark ? 0.75 : 0.35)
                let tile = try drawn(.clear, on: greys.tile, over: behind, dark: dark)
                let line = try drawn(greys.hairlineOnTile, on: greys.tile, over: behind, dark: dark)
                XCTAssertLessThan(abs(line - tile), 0.12, "\(name), \(dark ? "dark" : "light"): \(line) on \(tile)")
            }
        }
    }
}
