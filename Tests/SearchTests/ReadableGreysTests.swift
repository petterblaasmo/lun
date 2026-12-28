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

    // MARK: the red

    /// Delete…, Remove, Continue Anyway and the words of a refusal, on each
    /// ground they are drawn on, a pill's at rest and under the pointer.
    func testTheRedReadsWhereverItIsWritten() {
        let red = NSColor(Palette.danger)
        for dark in [false, true] {
            let raised: [Ground] = [("a panel", paint(Palette.NS.raised, dark: dark))]
            let popover: [Ground] = [("a popover", paint(Palette.NS.ground, dark: dark))]
            let page = hinted(Palette.NS.deep, "a page", dark: dark)
            // The field's card wears the space's hint in a dark window alone (FieldTint).
            let field = dark ? hinted(Palette.NS.raised, "a new tab's field", dark: dark) : raised
            let card = page.map { on($0, Palette.NS.fill, "a card on ", dark: dark) }
            // Find with nothing found, the link chooser's space that is
            // gone, an address a new tab's site can't have, the launcher's
            // key refused.
            for ground in [raised, field, card].joined() { assertReads(red, on: ground, dark: dark) }
            // Every question's button; a bookmark's, a new tab's site's, a
            // password's and a profile's own; a download's, on a pill that
            // brings the page's ground with it (Quick.solid).
            for ground in [raised, popover, field, page, card].joined() {
                assertReads(red, on: on(ground, Palette.NS.fill, "a pill on ", dark: dark), dark: dark)
                assertReads(red, on: on(ground, Palette.NS.fillHover, "a pill under the pointer on ", dark: dark), dark: dark)
            }
        }
    }

    /// The ring round a field that refused what was typed is a line, not
    /// words: 3:1 on the field it is round.
    func testTheRefusalsRingIsSeenOnItsField() {
        let ring = NSColor(Palette.dangerRing)
        for dark in [false, true] {
            // Find's and the launcher's, and in a dark window the address
            // field's, which wears the space's hint.
            assertReads(ring, on: ("a panel", paint(Palette.NS.raised, dark: dark)), dark: dark, least: 3)
            guard dark else { continue }
            for ground in hinted(Palette.NS.raised, "the address field", dark: dark) {
                assertReads(ring, on: ground, dark: dark, least: 3)
            }
        }
    }

    // MARK: Reading Mode

    /// A caption and the line that says which site it is, on the reading
    /// page's own ground: light, dark as the window is, and dark as chosen
    /// in the corner, each as the sheet says it.
    func testTheReadersQuietGreyReadsInEveryLook() throws {
        let looks = Reader.sheet.components(separatedBy: ":root").filter { $0.contains("--r-ground:") }
        XCTAssertEqual(looks.count, 5, "light, dark by the window and by choice, paper and print")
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

    /// GROUND with COLOUR let through on it.
    private func on(_ ground: Ground, _ colour: NSColor, _ said: String, dark: Bool) -> Ground {
        (said + ground.name, ground.paint.under(paint(colour, dark: dark)))
    }

    /// BASE bare, and under the hint of a space's colour a page of Lun's own
    /// wears (SpaceWash, hint): a share of the wash, no further up the dial
    /// than Spaces.pageMost.
    private func hinted(_ base: NSColor, _ name: String, dark: Bool) -> [Ground] {
        let bare = paint(base, dark: dark)
        var out: [Ground] = [(name, bare)]
        for strength in Self.dial where strength.level <= Spaces.pageMost.level {
            for wash in washes(strength, dark: dark) {
                var hint = wash.paint
                hint.a *= Spaces.pageShare
                out.append(("\(name), \(wash.name) at \(strength.name)", bare.under(hint)))
            }
        }
        return out
    }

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
