import AppKit
import SwiftUI
import XCTest
@testable import Search

/// A tab's cross answers the pointer on it, not only the pointer on the tab.
/// Drawn offscreen in an NSHostingView that is never put in a window.
@MainActor
final class TabCrossTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    /// The greatest change in grey between the cross at rest and with the
    /// pointer on it, over `ground`.
    private func step(_ face: @escaping (Bool) -> CrossFace, ground: Color, dark: Bool) throws -> CGFloat {
        let side = 30
        func draw(_ over: Bool) throws -> NSBitmapImageRep {
            let frame = NSRect(x: 0, y: 0, width: side, height: side)
            let host = NSHostingView(rootView: face(over).frame(width: 30, height: 30).background(ground))
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            host.frame = frame
            host.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: frame))
            host.cacheDisplay(in: frame, to: rep)
            return rep
        }
        let rest = try draw(false), over = try draw(true)
        // On the disc above the glyph, where only the disc's grey shows.
        let y = rest.pixelsHigh / 2 - rest.pixelsHigh * 11 / 60, x = rest.pixelsWide / 2
        let a = try XCTUnwrap(rest.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
        let b = try XCTUnwrap(over.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
        return abs(a.redComponent - b.redComponent)
    }

    func testTheDiscDeepensUnderThePointer() throws {
        let faces: [(String, (Bool) -> CrossFace)] = [
            ("across the top", { CrossFace(symbol: "xmark", over: $0) }),
            ("the column", { CrossFace(symbol: "xmark", glyph: 9.5, tint: Palette.ink, ground: .clear, side: 18, over: $0) }),
        ]
        for (name, face) in faces {
            for dark in [false, true] {
                for (under, ground) in [("live", Palette.wash), ("hover", Palette.hover)] {
                    XCTAssertGreaterThan(try step(face, ground: ground, dark: dark), 0.06,
                                         "\(name), \(under), \(dark ? "dark" : "light")")
                }
            }
        }
    }
}
