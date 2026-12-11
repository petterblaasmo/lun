import AppKit
import XCTest
@testable import Search

/// A space's colour washes the chrome behind the tabs; a space without one
/// leaves it exactly as it was.
@MainActor
final class SpaceWashTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testNoColourNoWash() {
        XCTAssertNil(Spaces.wash(nil, dark: false))
        XCTAssertNil(Spaces.wash(0, dark: false))
        XCTAssertNil(Spaces.wash(0, dark: true))
        // From a newer Search with more colours, or a broken list.
        XCTAssertNil(Spaces.wash(Spaces.colours.count, dark: false))
        XCTAssertNil(Spaces.wash(-1, dark: true))
    }

    func testEveryColourWashesFaintlyAndDarkTakesMore() {
        for colour in 1..<Spaces.colours.count {
            let light = Spaces.wash(colour, dark: false)
            let dark = Spaces.wash(colour, dark: true)
            XCTAssertEqual(light, Spaces.washLight, Spaces.colourNames[colour])
            XCTAssertEqual(dark, Spaces.washDark, Spaces.colourNames[colour])
        }
        XCTAssertGreaterThan(Spaces.washDark, Spaces.washLight)
        // A wash, not a fill: a tab's grey and a title's ink keep their contrast.
        XCTAssertLessThanOrEqual(Spaces.washDark, 0.15)
        XCTAssertGreaterThan(Spaces.washLight, 0)
    }

    /// A blank tab and a page of Lun's own in a dark window (PageGround):
    /// a ground deeper than the column's, a twentieth of the space's colour
    /// over it at Subtle, and all along the dial under half of what the
    /// column wears, with the ink at AAA and the quiet grey at AA on it. A
    /// light window's is the ground's white, as it was.
    func testThePageWearsAHintOfTheWashOnADeepGround() {
        func white(_ colour: NSColor, dark: Bool) -> Double {
            var value = 0.0
            NSAppearance(named: dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
                value = Double(colour.usingColorSpace(.sRGB)!.redComponent)
            }
            return value
        }
        let deep = white(Palette.NS.deep, dark: true)
        XCTAssertLessThan(deep, white(Palette.NS.frame, dark: true) - 0.02, "deeper than the column beside it")
        XCTAssertEqual(white(Palette.NS.deep, dark: false), white(Palette.NS.ground, dark: false), "white in a light window")
        XCTAssertEqual(Spaces.washDark * Spaces.pageShare, 0.05, accuracy: 0.005)
        XCTAssertLessThan(Spaces.pageShare, 0.5)
        // Held from Rich up: a tenth of the colour in the dark, under that
        // in the light, however far the dial is turned.
        XCTAssertEqual(Spaces.pageMost, .rich)
        XCTAssertEqual(Spaces.pageMost.opacity(dark: true) * Spaces.pageShare, 0.10, accuracy: 0.005)
        XCTAssertLessThan(Spaces.pageMost.opacity(dark: false) * Spaces.pageShare, 0.10)

        func lin(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        func luminance(_ c: (Double, Double, Double)) -> Double { 0.2126 * lin(c.0) + 0.7152 * lin(c.1) + 0.0722 * lin(c.2) }
        func ratio(_ a: Double, _ b: Double) -> Double { (max(a, b) + 0.05) / (min(a, b) + 0.05) }
        var picked = SpaceGradient.swatches.map { OKLab(hex: $0.hex)!.held }
        picked += ["#000000", "#FFFFFF", "#FF0000", "#00FF00", "#0000FF", "#FFFF00"].map { OKLab(hex: $0)!.held }
        // As the page draws it (SpaceWash.onPage): the dial no further
        // than pageMost. Both windows: the light one's page wears it too.
        for dark in [true, false] {
            let ground = white(Palette.NS.deep, dark: dark)
            let inked = white(Palette.NS.ink, dark: dark), quiet = white(Palette.NS.muted, dark: dark)
            let ink = luminance((inked, inked, inked)), muted = luminance((quiet, quiet, quiet))
            for level in stride(from: 0.0, through: 1, by: 0.05) {
                let strength = SpaceStrength(min(level, Spaces.pageMost.level))
                let alpha = strength.opacity(dark: dark) * Spaces.pageShare
                XCTAssertLessThanOrEqual(alpha, 0.105, "a hint at \(level)")
                for colour in picked.map({ strength.tone($0, dark: dark).srgb }) {
                    let page = luminance((ground * (1 - alpha) + colour.0 * alpha, ground * (1 - alpha) + colour.1 * alpha,
                                          ground * (1 - alpha) + colour.2 * alpha))
                    let what = "\(dark ? "dark" : "light"), \(strength) with \(colour)"
                    XCTAssertGreaterThan(ratio(page, ink), 7, "ink, AAA: \(what)")
                    XCTAssertGreaterThan(ratio(page, muted), 4.5, "the quiet grey, AA: \(what)")
                }
            }
        }
    }

    /// The wash is the space on screen's, follows a switch, and is none with
    /// spaces off or while a new space is being made.
    func testWashFollowsTheSpaceShown() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        let oldUsesSpaces = browser.prefs.usesSpaces
        let oldSpaces = browser.spaces
        defer {
            browser.closeAll()
            browser.prefs.usesSpaces = oldUsesSpaces
            browser.spaces = oldSpaces
        }
        browser.prefs.usesSpaces = true
        let first = browser.spaceID
        let second = UUID()
        browser.spaces = [Space(id: first, name: "First", colour: 0),
                          Space(id: second, name: "Second", colour: 2)]
        browser.closeAll()
        browser.showRow([], active: nil, blank: true)

        XCTAssertNil(browser.washColour, "no colour, no wash")
        browser.switchSpace(to: second)
        XCTAssertEqual(browser.washColour, 2)

        browser.setSpaceColour(second, to: 4)
        XCTAssertEqual(browser.washColour, 4)
        browser.setSpaceColour(second, to: 0)
        XCTAssertNil(browser.washColour, "back to none, back to today's look")
        browser.setSpaceColour(second, to: 4)

        browser.makingSpace = true
        XCTAssertNil(browser.washColour, "the card for a new space has no colour yet")
        browser.makingSpace = false

        browser.prefs.usesSpaces = false
        XCTAssertNil(browser.washColour, "spaces off: the one space's, which has none")
        browser.prefs.usesSpaces = true

        browser.switchSpace(to: first)
        XCTAssertNil(browser.washColour)
    }
}
