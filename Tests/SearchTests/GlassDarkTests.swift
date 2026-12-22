import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The glass's dark layer (#1716, upstream #2720): black over the blur and
/// under the space's colour, chosen in the space's Colour…, none unless
/// asked for. Drawn offscreen in an NSHostingView that is never put in a
/// window; LUN_PICTURES=<folder> keeps the picker's pictures.
@MainActor
final class GlassDarkTests: XCTestCase {
    private var browser: Browser!

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        browser = Browser(record: WindowRecord())
        browser.prefs.usesSpaces = true
        browser.prefs.defaultSidebar = true
        browser.prefs.glass = true
        browser.prefs.glassStyle = .frosted
        browser.prefs.glassGrain = 0
        browser.prefs.glassClear = 0
        browser.prefs.glassDark = 0
    }

    override func tearDown() async throws {
        // The settings are put back by TestWorld (KeptSettings).
        browser.closeAll()
        browser = nil
        try await super.tearDown()
    }

    private func picture(_ view: some View, dark: Bool, name: String = "") throws -> NSBitmapImageRep {
        let host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        if !name.isEmpty, let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
           let png = rep.representation(using: .png, properties: [:]) {
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        }
        return rep
    }

    /// The pad's ground in the picker, clear of its dots, points and rim.
    private func ground(dark: Bool) throws -> NSColor {
        let field = SpaceColourField(browser: browser, id: browser.space.id, selected: .constant(0))
        let rep = try picture(field, dark: dark)
        let scale = CGFloat(rep.pixelsWide) / rep.size.width
        return try XCTUnwrap(rep.colorAt(x: Int(30 * scale), y: Int(6 * scale))?.usingColorSpace(.sRGB))
    }

    func testNoneUntilAskedForAndKept() {
        let key = "window.glass.dark"
        let was = Store.settings.object(forKey: key)
        defer { Store.settings.set(was, forKey: key) }
        Store.settings.removeObject(forKey: key)
        XCTAssertEqual(Preferences().glassDark, 0)
        browser.prefs.glassDark = 0.5
        XCTAssertEqual(Preferences().glassDark, 0.5)
        // A stored amount past either end is held to it.
        Store.settings.set(7.0, forKey: key)
        XCTAssertEqual(Preferences().glassDark, 1)
        Store.settings.set(-1.0, forKey: key)
        XCTAssertEqual(Preferences().glassDark, 0)
    }

    /// The field in the picker is the window's preview: darker the more
    /// there is, and the colour, which lies over the black, still seen.
    func testThePreviewDarkensAndKeepsTheColour() throws {
        browser.chooseLook(browser.space.id, .colour(1))
        browser.setSpaceStrength(browser.space.id, to: .vivid)
        for dark in [false, true] {
            var last = CGFloat.infinity
            for amount in [0, 0.3, 0.6, 1] {
                browser.prefs.glassDark = amount
                let c = try ground(dark: dark)
                let sum = c.redComponent + c.greenComponent + c.blueComponent
                XCTAssertLessThan(sum, last, "dark \(dark), \(amount)")
                last = sum
            }
            // At one the black hides all but the colour laid over it.
            let c = try ground(dark: dark)
            let channels = [c.redComponent, c.greenComponent, c.blueComponent]
            XCTAssertGreaterThan(channels.max()! - channels.min()!, 0.02, "dark \(dark): a colour, not black")
        }
    }

    /// The slider is with the glass's other two, and goes with the glass.
    func testThePickerHasItWithGlassOnAlone() throws {
        let id = browser.space.id
        browser.chooseLook(id, .preset(1))
        browser.prefs.glassDark = 0.3
        for dark in [false, true] {
            browser.prefs.glass = true
            let glass = try picture(SpaceLookPicker(browser: browser, id: id).background(Palette.raised), dark: dark, name: "picker-glass-dark")
            browser.prefs.glass = false
            let solid = try picture(SpaceLookPicker(browser: browser, id: id).background(Palette.raised), dark: dark)
            // Three of the glass's rows for the one grain row there is without.
            XCTAssertEqual(glass.size.height - solid.size.height, 2 * (TrackSlides.knob + 4 + 12), accuracy: 1)
        }
    }

    func testFoundInSettingsUnderGlassWithNoRowOfItsOwn() {
        for words in ["dark layer", "dim", "readable"] {
            XCTAssertTrue(SettingsIndex.find(words).contains { $0.id == "window.glass" }, words)
        }
        XCTAssertNil(SettingsIndex.item("window.glass.dark"))
    }
}
