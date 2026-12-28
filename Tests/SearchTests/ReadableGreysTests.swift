import AppKit
import SwiftUI
import XCTest
@testable import Search

/// What the chrome writes can be read on what it really lies on: 4.5:1, the
/// floor for text, worked out from the colours as each appearance resolves
/// them rather than from numbers kept beside them.
@MainActor
final class ReadableGreysTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    // MARK: the quiet title

    /// A tab's title that isn't live, on the column's ground beside the
    /// page's card and on the white, under every colour and gradient Lun
    /// has for a space, all along the dial. A put-away tab's is the same
    /// grey (SleepLooksAwakeDrawnTests draws it); at 0.45 of it, it was
    /// about 2:1 in either window.
    func testTheQuietTitleReadsOnEverySpaceColour() {
        for dark in [false, true] {
            for (place, base, greys) in [("beside the card", Palette.NS.frame, Greys.frame), ("on the white", Palette.NS.ground, Greys.white)] {
                let title = NSColor(greys.muted), plain = paint(base, dark: dark)
                assertReads(title, on: ("\(place), no colour", plain), dark: dark)
                for strength in Self.dial {
                    for wash in washes(strength, dark: dark) {
                        let ground = plain.under(wash.paint)
                        assertReads(title, on: ("\(place), \(wash.name) at \(strength.name)", ground), dark: dark)
                    }
                }
            }
        }
    }

    // MARK: Reading Mode

    /// A caption and the line that says which site it is, on the reading
    /// page's own ground: light, dark as the window is, and dark as chosen
    /// in the corner, each as the sheet says it.
    func testTheReadersQuietGreyReadsInEveryLook() throws {
        let looks = Reader.sheet.components(separatedBy: ":root").filter { $0.contains("--r-ground:") }
        XCTAssertEqual(looks.count, 3)
        for look in looks {
            let ground = try colour("--r-ground", in: look), quiet = try colour("--r-quiet", in: look), aside = try colour("--r-aside", in: look)
            XCTAssertGreaterThanOrEqual(quiet.contrast(ground), 4.5, look)
            XCTAssertGreaterThan(aside.contrast(ground), quiet.contrast(ground), "a quote is nearer the text than a caption: \(look)")
        }
    }

    /// The grey NAME is set to in a stretch of the sheet, "#fff" or "#1c1c1c".
    private func colour(_ name: String, in look: String) throws -> Paint {
        let after = try XCTUnwrap(look.range(of: name + ":#"), name).upperBound
        var hex = String(look[after...].prefix { $0.isHexDigit })
        if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
        XCTAssertEqual(hex.count, 6, name)
        let value = try XCTUnwrap(UInt32(hex, radix: 16), name)
        return Paint(r: Double(value >> 16 & 0xFF) / 255, g: Double(value >> 8 & 0xFF) / 255, b: Double(value & 0xFF) / 255)
    }

    // MARK: - what it is worked out with

    private struct Paint {
        var r: Double, g: Double, b: Double, a = 1.0

        func under(_ top: Paint) -> Paint {
            Paint(r: r * (1 - top.a) + top.r * top.a, g: g * (1 - top.a) + top.g * top.a, b: b * (1 - top.a) + top.b * top.a)
        }

        private var luminance: Double {
            func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
        }

        func contrast(_ other: Paint) -> Double {
            let mine = luminance, theirs = other.luminance
            return (max(mine, theirs) + 0.05) / (min(mine, theirs) + 0.05)
        }
    }

    private typealias Ground = (name: String, paint: Paint)

    /// COLOUR as the appearance resolves it.
    private func paint(_ colour: NSColor, dark: Bool) -> Paint {
        var out = Paint(r: 0, g: 0, b: 0, a: 0)
        NSAppearance(named: dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
            guard let c = colour.usingColorSpace(.sRGB) else { return XCTFail("\(colour) has no sRGB") }
            out = Paint(r: c.redComponent, g: c.greenComponent, b: c.blueComponent, a: c.alphaComponent)
        }
        return out
    }

    private func assertReads(_ ink: NSColor, on ground: Ground, dark: Bool, least: Double = 4.5, line: UInt = #line) {
        let drawn = ground.paint.under(paint(ink, dark: dark))
        XCTAssertGreaterThanOrEqual(drawn.contrast(ground.paint), least, "\(ground.name), \(dark ? "dark" : "light")", line: line)
    }

    /// The dial from Subtle to its top, the steps among them.
    private static let dial = stride(from: 0.0, through: 1, by: 0.125).map { SpaceStrength($0) }

    /// What every colour Lun has for a space washes the ground with at
    /// STRENGTH: the plain ones, and each gradient along its run.
    private func washes(_ strength: SpaceStrength, dark: Bool) -> [Ground] {
        let opacity = strength.opacity(dark: dark)
        func wash(_ name: String, _ colour: OKLab) -> Ground {
            let (r, g, b) = colour.srgb
            return (name, Paint(r: r, g: g, b: b, a: opacity))
        }
        var out: [Ground] = []
        for index in Spaces.colours.indices.dropFirst() {
            let c = paint(NSColor(Spaces.colours[index]), dark: dark)
            out.append(wash(Spaces.colourNames[index], strength.tone(OKLab(r: c.r, g: c.g, b: c.b), dark: dark)))
        }
        for (name, preset) in SpaceGradient.presets {
            let toned = preset.drawn.map { strength.tone($0, dark: dark) }
            out += (0...10).map { wash(name, OKLab.along(toned, at: Double($0) / 10)) }
        }
        return out
    }
}
