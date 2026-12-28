import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The Mac's Increase Contrast past the tabs' titles (Contrast, in
/// Design.swift): off, every colour is to the digit what it was before
/// there was a second strength; on, quiet words, lines and edges are where
/// they should be on every ground they are drawn on, plain and under a
/// space's colour. Then the setting itself turned on for this process, as
/// System Settings would, with a window up that must draw itself again.
@MainActor
final class IncreaseContrastTests: XCTestCase {
    private var windows: [NSWindow] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        Contrast.testMore = nil
        for window in windows { window.contentView = nil; window.close() }
        windows.removeAll()
        try await super.tearDown()
    }

    // MARK: - colours as they come out

    private struct Drawn {
        var red, green, blue, alpha: Double

        static func grey(_ white: Double, _ alpha: Double) -> Drawn { Drawn(red: white, green: white, blue: white, alpha: alpha) }

        func over(_ ground: Drawn) -> Drawn {
            func mix(_ top: Double, _ under: Double) -> Double { under * (1 - alpha) + top * alpha }
            return Drawn(red: mix(red, ground.red), green: mix(green, ground.green), blue: mix(blue, ground.blue), alpha: 1)
        }

        var page: PageColour { PageColour(red: red, green: green, blue: blue) }
        /// Itself, laid on `ground`, against it.
        func contrast(on ground: Drawn) -> Double { over(ground).page.contrast(ground.page) }
    }

    private func drawn(_ colour: NSColor, _ name: NSAppearance.Name) throws -> Drawn {
        var found: NSColor?
        try XCTUnwrap(NSAppearance(named: name)).performAsCurrentDrawingAppearance { found = colour.usingColorSpace(.sRGB) }
        let c = try XCTUnwrap(found)
        return Drawn(red: c.redComponent, green: c.greenComponent, blue: c.blueComponent, alpha: c.alphaComponent)
    }

    private func drawn(_ colour: NSColor, dark: Bool) throws -> Drawn { try drawn(colour, dark ? .darkAqua : .aqua) }
    private func drawn(_ colour: Color, dark: Bool) throws -> Drawn { try drawn(NSColor(colour), dark: dark) }

    /// The same, with Increase Contrast on or off.
    private func with(_ more: Bool, _ body: () throws -> Void) rethrows {
        Contrast.testMore = more
        try body()
    }

    /// The two sets of greys on the plain ground each is for.
    private let columns: [(name: String, ground: NSColor, greys: Greys)] = [
        ("white", Palette.NS.ground, .white), ("frame", Palette.NS.frame, .frame),
    ]

    /// `ground` under every colour a space can be given by name, at a
    /// strength: the five plain ones, the swatches and along each gradient
    /// (SpaceGradientTests washes it the same way).
    private func washed(_ ground: Drawn, _ strength: SpaceStrength, dark: Bool) throws -> [Drawn] {
        var labs = try Spaces.colours.dropFirst().map { colour -> OKLab in
            let c = try XCTUnwrap(NSColor(colour).usingColorSpace(.sRGB))
            return OKLab(r: c.redComponent, g: c.greenComponent, b: c.blueComponent)
        }
        labs += SpaceGradient.swatches.compactMap { OKLab(hex: $0.hex)?.held }
        var colours = labs.map { strength.tone($0, dark: dark).srgb }
        for (_, preset) in SpaceGradient.presets {
            let toned = preset.drawn.map { strength.tone($0, dark: dark) }
            colours += (0...10).map { OKLab.along(toned, at: Double($0) / 10).srgb }
        }
        XCTAssertGreaterThan(colours.count, 100)
        return colours.map { Drawn(red: $0.0, green: $0.1, blue: $0.2, alpha: strength.opacity(dark: dark)).over(ground) }
    }

    // MARK: - off

    /// What each was in the light and the dark, as grey and alpha, written
    /// down from the palette before this was in it.
    private let before: [(String, NSColor, light: (Double, Double), dark: (Double, Double))] = [
        ("ground", Palette.NS.ground, (1, 1), (0.11, 1)),
        ("deep", Palette.NS.deep, (1, 1), (0.047, 1)),
        ("frame", Palette.NS.frame, (0.955, 1), (0.075, 1)),
        ("raised", Palette.NS.raised, (1, 1), (0.13, 1)),
        ("ink", Palette.NS.ink, (0.09, 1), (0.93, 1)),
        ("muted", Palette.NS.muted, (0.353, 1), (0.64, 1)),
        ("faint", Palette.NS.faint, (0.83, 1), (0.32, 1)),
        ("hairline", Palette.NS.hairline, (0.91, 1), (0.20, 1)),
        ("wash", Palette.NS.wash, (0.937, 1), (0.175, 1)),
        ("hover", Palette.NS.hover, (0.965, 1), (0.15, 1)),
        ("fill", Palette.NS.fill, (0.09, 0.07), (0.93, 0.08)),
        ("fillHover", Palette.NS.fillHover, (0.09, 0.11), (0.93, 0.13)),
        ("rule", Palette.NS.rule, (0.09, 0.10), (0.93, 0.10)),
        ("chip", Palette.NS.chip, (0.09, 0.035), (0.93, 0.04)),
        ("chipFaint", Palette.NS.chipFaint, (0.09, 0.02), (0.93, 0.025)),
        ("knob", Palette.NS.knob, (1, 1), (1, 0.16)),
        ("fieldDim", Palette.NS.fieldDim, (0, 0.10), (0, 0)),
        ("resting", Palette.NS.resting, (0.80, 1), (0.30, 1)),
        ("soft", NSColor(Palette.soft), (0.09, 0.75), (0.93, 0.75)),
        ("ring", NSColor(Palette.ring), (0.09, 0.35), (0.93, 0.35)),
        ("drop", NSColor(Palette.drop), (0.09, 0.16), (0.93, 0.16)),
        ("track", NSColor(Palette.track), (0.353, 0.55), (0.64, 0.55)),
        ("touched", NSColor(Palette.touched), (0.09, 0.07), (0.93, 0.07)),
        ("picked", NSColor(Palette.picked), (0.09, 0.10), (0.93, 0.10)),
        ("waiting", NSColor(Palette.waiting), (0.09, 0.4), (0.93, 0.4)),
        ("bracket", NSColor(Palette.bracket), (0.09, 0.18), (0.93, 0.18)),
        ("done", NSColor(Palette.done), (0.09, 0.6), (0.93, 0.6)),
        ("undone", NSColor(Palette.undone), (0.91, 1), (0.20, 1)),
        ("number", NSColor(Palette.number), (0.09, 0.65), (0.93, 0.65)),
        ("placeFill", NSColor(Palette.placeFill), (0.09, 0.06), (0.93, 0.06)),
        ("place", NSColor(Palette.place), (0.09, 0.3), (0.93, 0.3)),
        ("placeRest", NSColor(Palette.placeRest), (0.09, 0.12), (0.93, 0.12)),
        ("placeName", NSColor(Palette.placeName), (0.09, 0.78), (0.93, 0.78)),
        ("placeNameRest", NSColor(Palette.placeNameRest), (0.09, 0.48), (0.93, 0.48)),
        ("selection", Palette.NS.selection, (0.09, 0.12), (0.93, 0.12)),
        ("selectionInTab", Palette.NS.selectionInTab, (0.09, 0.11), (0.93, 0.11)),
        ("edgeLift", NSColor(Palette.edgeLift), (0, 0.05), (1, 0.08)),
        ("edgeFloat", NSColor(Palette.edgeFloat), (0, 0.08), (1, 0.10)),
        ("edgeMore", NSColor(Palette.edgeMore), (0, 0), (1, 0)),
        ("cardEdge", NSColor(Palette.cardEdge), (0, 0.06776), (1, 0.06776)),
        ("paneEdge", Palette.NS.paneEdge, (0, 0.08), (1, 0.08)),

        ("white.wash", NSColor(Greys.white.wash), (0, 0.07), (1, 0.08)),
        ("white.hover", NSColor(Greys.white.hover), (0, 0.04), (1, 0.05)),
        ("white.tile", NSColor(Greys.white.tile), (0, 0.055), (1, 0.06)),
        ("white.tileHover", NSColor(Greys.white.tileHover), (0, 0.085), (1, 0.095)),
        ("white.pinLive", NSColor(Greys.white.pinLive), (0, 0.11), (1, 0.14)),
        ("white.washOnTile", NSColor(Greys.white.washOnTile), (0, 0.0294), (1, 0.0342)),
        ("white.hoverOnTile", NSColor(Greys.white.hoverOnTile), (0, 0.02), (1, 0.025)),
        ("white.raised", NSColor(Greys.white.raised), (0, 0.07), (1, 0.08)),
        ("white.muted", NSColor(Greys.white.muted), (0, 0.647), (1, 0.5955)),
        ("white.faint", NSColor(Greys.white.faint), (0, 0.17), (1, 0.236)),
        ("white.hairlineOnTile", NSColor(Greys.white.hairlineOnTile), (0, 0.037), (1, 0.044)),
        ("white.hairlineOnRaised", NSColor(Greys.white.hairlineOnRaised), (0, 0.0215), (1, 0.023)),

        ("frame.wash", NSColor(Greys.frame.wash), (0, 0.07), (1, 0.08)),
        ("frame.hover", NSColor(Greys.frame.hover), (0, 0.04), (1, 0.05)),
        ("frame.tile", NSColor(Greys.frame.tile), (0, 0.065), (1, 0.08)),
        ("frame.tileHover", NSColor(Greys.frame.tileHover), (0, 0.095), (1, 0.115)),
        ("frame.pinLive", NSColor(Greys.frame.pinLive), (0, 0.11), (1, 0.14)),
        ("frame.washOnTile", NSColor(Greys.frame.washOnTile), (0, 0.0324), (1, 0.0452)),
        ("frame.hoverOnTile", NSColor(Greys.frame.hoverOnTile), (0, 0.02), (1, 0.025)),
        ("frame.raised", NSColor(Greys.frame.raised), (1, 1), (1, 0.14)),
        ("frame.muted", NSColor(Greys.frame.muted), (0, 0.631), (1, 0.611)),
        ("frame.faint", NSColor(Greys.frame.faint), (0, 0.1309), (1, 0.2649)),
        ("frame.hairlineOnTile", NSColor(Greys.frame.hairlineOnTile), (1, 0.16), (1, 0.06)),
        ("frame.hairlineOnRaised", NSColor(Greys.frame.hairlineOnRaised), (0, 0.09), (0, 0.022)),
    ]

    /// In all four of AppKit's appearances: the two of more contrast are
    /// the plain two by another name while the setting is off.
    func testOffNoColourMoved() throws {
        try with(false) {
            for (name, colour, light, dark) in before {
                for (appearance, wanted) in [(NSAppearance.Name.aqua, light), (.accessibilityHighContrastAqua, light),
                                             (.darkAqua, dark), (.accessibilityHighContrastDarkAqua, dark)] {
                    let found = try drawn(colour, appearance)
                    let label = "\(name), \(appearance.rawValue)"
                    for (part, value) in [("red", found.red), ("green", found.green), ("blue", found.blue)] {
                        XCTAssertEqual(value, wanted.0, accuracy: 0.0005, "\(label), \(part)")
                    }
                    XCTAssertEqual(found.alpha, wanted.1, accuracy: 0.0005, "\(label), alpha")
                }
            }
            for (name, colour, light, dark) in colouredBefore {
                for (isDark, wanted) in [(false, light), (true, dark)] {
                    let found = try drawn(colour, dark: isDark)
                    for (value, was) in zip([found.red, found.green, found.blue], wanted) {
                        XCTAssertEqual(value, was / 255, accuracy: 0.0005, "\(name), dark \(isDark)")
                    }
                }
            }
        }
    }

    /// The words that have a colour, in 255ths of red, green and blue.
    private let colouredBefore: [(String, NSColor, light: [Double], dark: [Double])] = [
        ("safe", Palette.NS.safe, [20.4, 127.5, 61.2], [73.95, 221.85, 127.5]),
        ("unsafe", Palette.NS.unsafe, [181.05, 84.15, 10.2], [249.9, 191.25, 35.7]),
        ("eyebrow", Palette.NS.eyebrow, [168, 82, 27], [240, 164, 110]),
    ]

    // MARK: - on, in the plain look

    /// The grounds Settings, a panel and a page of Lun's own have, with
    /// what lies on them under a word.
    func testQuietWordsAreSevenToOne() throws {
        try with(true) {
            for dark in [false, true] {
                let muted = try drawn(Palette.muted, dark: dark)
                let grounds = [("ground", Palette.NS.ground), ("deep", Palette.NS.deep), ("frame", Palette.NS.frame), ("raised", Palette.NS.raised)]
                for (name, colour) in grounds {
                    let ground = try drawn(colour, dark: dark)
                    XCTAssertGreaterThanOrEqual(muted.contrast(on: ground), 7, "\(name), dark \(dark)")
                    for (what, fill) in [("a card", Palette.NS.fill), ("a button", Palette.NS.fillHover), ("a chip", Palette.NS.chip)] {
                        XCTAssertGreaterThanOrEqual(muted.contrast(on: try drawn(fill, dark: dark).over(ground)), 7, "\(what) on \(name), dark \(dark)")
                    }
                }
                for (name, colour) in [("wash", Palette.NS.wash), ("hover", Palette.NS.hover)] {
                    XCTAssertGreaterThanOrEqual(muted.contrast(on: try drawn(colour, dark: dark)), 7, "\(name), dark \(dark)")
                }
                for (name, colour, greys) in columns {
                    let ground = try drawn(colour, dark: dark), quiet = try drawn(greys.muted, dark: dark)
                    XCTAssertGreaterThanOrEqual(quiet.contrast(on: ground), 7, "a row, \(name), dark \(dark)")
                    for (what, on) in [("hover", greys.hover), ("wash", greys.wash), ("tile", greys.tile), ("tileHover", greys.tileHover),
                                       ("pinLive", greys.pinLive), ("raised", greys.raised)] {
                        XCTAssertGreaterThanOrEqual(quiet.contrast(on: try drawn(on, dark: dark).over(ground)), 7, "\(what), \(name), dark \(dark)")
                    }
                }
            }
        }
    }

    /// The words that carry a colour of their own, on a panel and on a card
    /// of rows in one.
    func testColouredWordsAreSevenToOne() throws {
        try with(true) {
            for dark in [false, true] {
                for (name, colour) in [("safe", Palette.NS.safe), ("unsafe", Palette.NS.unsafe), ("eyebrow", Palette.NS.eyebrow)] {
                    let word = try drawn(colour, dark: dark), fill = try drawn(Palette.NS.fill, dark: dark)
                    for ground in [try drawn(Palette.NS.ground, dark: dark), try drawn(Palette.NS.raised, dark: dark)] {
                        XCTAssertGreaterThanOrEqual(word.contrast(on: ground), 7, "\(name), dark \(dark)")
                        XCTAssertGreaterThanOrEqual(word.contrast(on: fill.over(ground)), 7, "\(name) on a card, dark \(dark)")
                    }
                }
            }
        }
    }

    func testLinesAndEdgesAreThreeToOne() throws {
        try with(true) {
            for dark in [false, true] {
                let fill = try drawn(Palette.NS.fill, dark: dark)
                // A bar's track, midway between the ground and what is done
                // of it, lies on a page or a panel and never on a card.
                for ground in [Palette.NS.ground, Palette.NS.raised] {
                    XCTAssertGreaterThanOrEqual(try drawn(Palette.undone, dark: dark).contrast(on: try drawn(ground, dark: dark)), 3)
                }
                for (under, colour) in [("ground", Palette.NS.ground), ("frame", Palette.NS.frame), ("raised", Palette.NS.raised), ("deep", Palette.NS.deep)] {
                    let bare = try drawn(colour, dark: dark)
                    for (what, ground) in [(under, bare), ("a card on \(under)", fill.over(bare))] {
                        // A switch off is `faint`, under the pointer `track`.
                        for (name, line) in [("rule", Palette.rule), ("hairline", Palette.hairline), ("faint", Palette.faint), ("track", Palette.track),
                                             ("ring", Palette.ring), ("drop", Palette.drop), ("bracket", Palette.bracket), ("waiting", Palette.waiting),
                                             ("place", Palette.place), ("placeRest", Palette.placeRest),
                                             ("edgeLift", Palette.edgeLift), ("edgeFloat", Palette.edgeFloat), ("edgeMore", Palette.edgeMore),
                                             ("cardEdge", Palette.cardEdge)] {
                            XCTAssertGreaterThanOrEqual(try drawn(line, dark: dark).contrast(on: ground), 3, "\(name) on \(what), dark \(dark)")
                        }
                    }
                }
                // What a switch and a bar are told by: the knob on its
                // track, and how far the bar has come.
                XCTAssertGreaterThanOrEqual(try drawn(Palette.ground, dark: dark).contrast(on: try drawn(Palette.faint, dark: dark)), 3)
                XCTAssertGreaterThanOrEqual(try drawn(Palette.done, dark: dark).contrast(on: try drawn(Palette.undone, dark: dark)), 3)
                XCTAssertGreaterThanOrEqual(try drawn(Palette.soft, dark: dark).contrast(on: try drawn(Palette.undone, dark: dark)), 3)

                for (name, colour, greys) in columns {
                    let ground = try drawn(colour, dark: dark), ring = try drawn(Palette.ring, dark: dark)
                    XCTAssertGreaterThanOrEqual(try drawn(greys.faint, dark: dark).contrast(on: ground), 3, "faint, \(name), dark \(dark)")
                    XCTAssertGreaterThanOrEqual(ring.contrast(on: ground), 3, "ring, \(name), dark \(dark)")
                    for (what, on, line) in [("tile", greys.tile, greys.hairlineOnTile), ("raised", greys.raised, greys.hairlineOnRaised),
                                             ("wash", greys.wash, greys.hairlineOnTile), ("pinLive", greys.pinLive, greys.hairlineOnTile)] {
                        let tile = try drawn(on, dark: dark).over(ground)
                        XCTAssertGreaterThanOrEqual(ring.contrast(on: tile), 3, "ring on \(what), \(name), dark \(dark)")
                        XCTAssertGreaterThanOrEqual(try drawn(line, dark: dark).contrast(on: tile), 3, "hairline on \(what), \(name), dark \(dark)")
                    }
                }
            }
        }
    }

    /// What a thing lies on steps further from its ground than it did, and
    /// stays a grey a window of Lun's could have: under 2:1, where a line
    /// begins to be one, and the grounds and the ink not touched at all.
    func testFillsAreAClearStepStrongerAndStillGreys() throws {
        for dark in [false, true] {
            func steps() throws -> [(String, Double)] {
                let ground = try drawn(Palette.NS.ground, dark: dark)
                var found = try [("wash", Palette.wash), ("hover", Palette.hover), ("fill", Palette.fill), ("fillHover", Palette.fillHover),
                                 ("chip", Palette.chip), ("chipFaint", Palette.chipFaint), ("touched", Palette.touched), ("picked", Palette.picked),
                                 ("placeFill", Palette.placeFill), ("selection", Color(nsColor: Palette.NS.selection))]
                    .map { ($0.0, try drawn($0.1, dark: dark).contrast(on: ground)) }
                for (name, colour, greys) in columns {
                    let ground = try drawn(colour, dark: dark), tile = try drawn(greys.tile, dark: dark).over(ground)
                    found += try [("wash", greys.wash), ("hover", greys.hover), ("tile", greys.tile), ("tileHover", greys.tileHover), ("pinLive", greys.pinLive)]
                        .map { ("\(name).\($0.0)", try drawn($0.1, dark: dark).contrast(on: ground)) }
                    found += try [("washOnTile", greys.washOnTile), ("hoverOnTile", greys.hoverOnTile)]
                        .map { ("\(name).\($0.0)", try drawn($0.1, dark: dark).contrast(on: tile)) }
                }
                return found
            }
            var off: [(String, Double)] = [], on: [(String, Double)] = []
            try with(false) { off = try steps() }
            try with(true) { on = try steps() }
            for (was, now) in zip(off, on) {
                XCTAssertGreaterThan(now.1 - 1, (was.1 - 1) * 1.3, "\(now.0), dark \(dark): \(was.1) to \(now.1)")
                XCTAssertLessThan(now.1, 2, "\(now.0), dark \(dark): still a grey")
            }
            for colour in [Palette.NS.ground, Palette.NS.deep, Palette.NS.frame, Palette.NS.raised, Palette.NS.ink] {
                var was: Drawn?, now: Drawn?
                try with(false) { was = try drawn(colour, dark: dark) }
                try with(true) { now = try drawn(colour, dark: dark) }
                XCTAssertEqual(was?.red, now?.red, "the grounds and the ink stay")
            }
        }
    }

    // MARK: - on, under a space's colour

    /// A colour moves the ground towards the middle, so the numbers come
    /// down with it (off, a quiet title on the live tab is 4:1 at a dark
    /// Vivid). At Subtle, which most spaces are, quiet words are still 7:1
    /// or all but; at the dial's stronger places nothing falls under what
    /// AA asks for, and everything is a good way over what it was.
    func testUnderASpacesColour() throws {
        for (strength, least) in [(SpaceStrength.subtle, 6.3), (.rich, 5.5), (.vivid, 5.0)] {
            for dark in [false, true] {
                for (name, colour, greys) in columns {
                    let grounds = try washed(try drawn(colour, dark: dark), strength, dark: dark)
                    let on: [(String, Color?)] = [("bare", nil), ("hover", greys.hover), ("wash", greys.wash), ("tile", greys.tile),
                                                  ("tileHover", greys.tileHover), ("pinLive", greys.pinLive), ("raised", greys.raised)]
                    for (what, fill) in on {
                        func worst(_ line: Color) throws -> Double {
                            let under = try fill.map { try drawn($0, dark: dark) }, top = try drawn(line, dark: dark)
                            return grounds.map { ground in top.contrast(on: under?.over(ground) ?? ground) }.min() ?? 0
                        }
                        let label = "\(what), \(name), \(strength.name), dark \(dark)"
                        var was = 0.0, now = 0.0, ink = 0.0, ring = 0.0
                        try with(false) { was = try worst(greys.muted) }
                        try with(true) { now = try worst(greys.muted); ink = try worst(Palette.ink); ring = try worst(Palette.ring) }
                        XCTAssertGreaterThanOrEqual(now, least, "quiet words: \(label)")
                        XCTAssertGreaterThan(now, was * 1.25, "quiet words, over what they were: \(label)")
                        XCTAssertGreaterThan(ink, now, "the ink is still the stronger: \(label)")
                        XCTAssertGreaterThanOrEqual(ring, 3, "the ring round a chosen tab: \(label)")
                    }
                    try with(true) {
                        for (what, line) in [("rule", Palette.rule), ("hairline", Palette.hairline), ("cardEdge", Palette.cardEdge),
                                             ("faint", greys.faint), ("bracket", Palette.bracket), ("drop", Palette.drop)] {
                            let top = try drawn(line, dark: dark)
                            XCTAssertGreaterThanOrEqual(grounds.map { top.contrast(on: $0) }.min() ?? 0, 3, "\(what), \(name), \(strength.name), dark \(dark)")
                        }
                    }
                }
            }
        }
    }

    // MARK: - what is worked out rather than drawn

    /// The row above the page in the page's own colour: 7:1, or on a
    /// mid-tone, where nothing is, black or white itself.
    func testARowInThePagesColour() {
        let whole = PageColour(red: 0, green: 0, blue: 0)
        for red in stride(from: 0.0, through: 1, by: 0.2) {
            for green in stride(from: 0.0, through: 1, by: 0.2) {
                for blue in stride(from: 0.0, through: 1, by: 0.2) {
                    let page = PageColour(red: red, green: green, blue: blue)
                    let was = RowInk(on: page), row = RowInk(on: page, more: true)
                    for shade in [row.ink, row.muted] {
                        for ground in [page, page.under(row.hover), page.under(row.wash)] {
                            let least = shade.alpha >= 1 ? RowInk.least : 7
                            XCTAssertGreaterThanOrEqual(RowInk.contrast(shade, on: ground), least - 0.001, "\(shade) on \(page)")
                        }
                    }
                    XCTAssertGreaterThanOrEqual(row.muted.alpha, was.muted.alpha)
                    XCTAssertEqual(row.ink.black, was.ink.black, "black or white, as without it")
                    XCTAssertGreaterThan(row.hover.alpha, was.hover.alpha)
                }
            }
        }
        XCTAssertEqual(Greys.on(whole).muted, RowInk(on: whole).muted.color, "off unless whoever draws it says so")
    }

    /// A pinned square's rim is a picture made once per icon, held to the
    /// grey edge: made again when that grey is another.
    func testAPinnedSquaresRimIsMadeAgain() {
        let icon = NSImage(size: NSSize(width: 64, height: 64), flipped: false) { rect in
            NSColor.white.setFill()
            NSBezierPath(rect: rect).fill()
            return true
        }
        var off: Double = 0, on: Double = 0
        with(false) { off = PinColour.faint(dark: false); XCTAssertNotNil(PinColour.rim(for: icon)) }
        let made = PinColour.measured
        with(true) {
            on = PinColour.faint(dark: false)
            XCTAssertNotNil(PinColour.rim(for: icon))
            XCTAssertEqual(PinColour.measured, made + 1, "not the paler one kept from before")
            _ = PinColour.rim(for: icon)
            XCTAssertEqual(PinColour.measured, made + 1)
        }
        XCTAssertLessThan(on, off - 0.2)
        with(false) { XCTAssertEqual(PinColour.faint(dark: false), off) }
    }

    // MARK: - turned while a window is up

    /// The setting turned on and off for this process, the way it comes from
    /// System Settings (Contrast.pretend): a window already drawn draws
    /// itself again, its appearance set by name as Lun sets it or not, and
    /// goes back to the pixel. A gradient and a picture kept by its view are
    /// what stayed behind when only a flag of ours was turned.
    func testAWindowDrawsItselfAgain() throws {
        defer { _ = Contrast.pretend(nil) }
        try XCTSkipUnless(Contrast.pretend(true) && Contrast.pretend(false), "this macOS has no way to turn it for one process")

        struct Scene: View {
            var body: some View {
                HStack(spacing: 0) {
                    Palette.hairline.frame(width: 10)
                    Rectangle().fill(LinearGradient(colors: [Palette.rule, Palette.rule], startPoint: .top, endPoint: .bottom)).frame(width: 10)
                    Canvas { context, size in
                        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Greys.white.muted))
                    }.frame(width: 10)
                    Rectangle().fill(Greys.frame.faint).drawingGroup().frame(width: 10)
                }
                .frame(width: 40, height: 10)
                .background(Palette.ground)
            }
        }
        func settle() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2)) }
        for name in [NSAppearance.Name.aqua, .darkAqua, nil] {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 40, height: 10), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = name.flatMap { NSAppearance(named: $0) }
            let host = NSHostingView(rootView: Scene())
            host.frame = NSRect(x: 0, y: 0, width: 40, height: 10)
            window.contentView = host
            windows.append(window)
            func picture() throws -> [[Int]] {
                settle()
                host.layoutSubtreeIfNeeded()
                let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                let scale = rep.pixelsWide / 40
                return (0..<4).map { strip in
                    var pixel = [Int](repeating: 0, count: 5)
                    rep.getPixel(&pixel, atX: (strip * 10 + 5) * scale, y: 5 * scale)
                    return Array(pixel[0..<3])
                }
            }
            let label = name?.rawValue ?? "the Mac's own"
            XCTAssertTrue(Contrast.pretend(false))
            let off = try picture()
            XCTAssertTrue(Contrast.pretend(true), label)
            XCTAssertTrue(Contrast.more, label)
            let on = try picture()
            for (strip, (was, now)) in zip(off, on).enumerated() {
                XCTAssertGreaterThan(abs(was[0] - now[0]), 20, "strip \(strip) stayed as it was, \(label)")
            }
            XCTAssertTrue(Contrast.pretend(false), label)
            XCTAssertEqual(try picture(), off, "off again, and to the pixel, \(label)")
        }
    }
}
