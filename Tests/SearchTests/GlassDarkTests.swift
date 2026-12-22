import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The glass's dark layer (#1716, upstream #2720): black over the blur and
/// under the space's colour, chosen in the space's Colour…, none unless
/// asked for and only in a dark window. Drawn offscreen in an NSHostingView that is never put in a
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

    /// How bright the window's glass is, its host in a window or alone, laid
    /// on white so what the blur leaves clear reads as a bright desktop.
    private func brightness(_ host: NSView) throws -> CGFloat {
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let c = try XCTUnwrap(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)?.usingColorSpace(.sRGB))
        return c.redComponent + c.greenComponent + c.blueComponent
    }

    private func glass(_ browser: Browser) -> NSHostingView<AnyView> {
        let host = NSHostingView(rootView: AnyView(ZStack { Color.white; GlassGround(browser) }.frame(width: 60, height: 60)))
        host.frame = NSRect(x: 0, y: 0, width: 60, height: 60)
        return host
    }

    func testTheAmountIsForDarkWindows() {
        XCTAssertEqual(GlassGround.darkLayer(0.6, dark: true), 0.6)
        XCTAssertEqual(GlassGround.darkLayer(0.6, dark: false), 0)
        XCTAssertEqual(GlassGround.darkLayer(0, dark: true), 0)
        // The space's own word first, the app's for Auto.
        for scheme in [ColorScheme.light, .dark] {
            XCTAssertTrue(SpaceAppearance.dark.isDark(or: scheme))
            XCTAssertFalse(SpaceAppearance.light.isDark(or: scheme))
            XCTAssertEqual(SpaceAppearance.auto.isDark(or: scheme), scheme == .dark)
        }
    }

    /// The glass itself: darker with more in a dark window, and in a light
    /// one the same whatever is stored, whose titles are black. A private
    /// window alike.
    func testDrawnInADarkWindowAndNotInALightOne() throws {
        let hidden = Browser(record: WindowRecord(), privately: true)
        defer { hidden.closeAll() }
        for browser in [browser!, hidden] {
            let what = browser.isPrivate ? "private" : "ordinary"
            func drawn(_ amount: Double, dark: Bool) throws -> CGFloat {
                browser.prefs.glassDark = amount
                let host = glass(browser)
                host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                return try brightness(host)
            }
            XCTAssertEqual(try drawn(0.6, dark: false), try drawn(0, dark: false), accuracy: 0.01, "\(what), light: nothing")
            let none = try drawn(0, dark: true), some = try drawn(0.3, dark: true), more = try drawn(0.6, dark: true)
            XCTAssertLessThan(some, none - 0.05, "\(what), dark")
            XCTAssertLessThan(more, some - 0.05, "\(what), dark")
        }
    }

    /// An open window going from light to dark and back, by its space's own
    /// look: the layer comes and goes with it, and the amount is kept.
    func testItFollowsTheWindowAsItSwitches() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 60, height: 60), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let host = glass(browser)
        window.contentView = host
        browser.window = window
        defer { browser.window = nil; window.contentView = nil }
        let id = browser.space.id
        defer { browser.setSpaceAppearance(id, to: .auto) }
        func drawn(_ look: SpaceAppearance, _ amount: Double) throws -> CGFloat {
            browser.prefs.glassDark = amount
            browser.setSpaceAppearance(id, to: look)
            XCTAssertEqual(window.appearance?.name, look.appearance?.name)
            return try brightness(host)
        }
        let light = try drawn(.light, 0), dark = try drawn(.dark, 0)
        XCTAssertEqual(try drawn(.light, 0.6), light, accuracy: 0.01)
        let layered = try drawn(.dark, 0.6)
        XCTAssertLessThan(layered, dark - 0.05, "dark now: the layer is there")
        XCTAssertEqual(try drawn(.light, 0.6), light, accuracy: 0.01, "light again: gone")
        XCTAssertEqual(browser.prefs.glassDark, 0.6, "and kept")
        XCTAssertEqual(try drawn(.dark, 0.6), layered, accuracy: 0.01, "back as it was")
    }

    /// The field in the picker is the window's preview: in a dark window
    /// darker the more there is, the colour over the black still seen; in a
    /// light one the same whatever is stored.
    func testThePreviewIsAsTheWindow() throws {
        browser.chooseLook(browser.space.id, .colour(1))
        browser.setSpaceStrength(browser.space.id, to: .vivid)
        func sum(_ c: NSColor) -> CGFloat { c.redComponent + c.greenComponent + c.blueComponent }
        var last = CGFloat.infinity
        for amount in [0, 0.3, 0.6, 1] {
            browser.prefs.glassDark = amount
            let now = sum(try ground(dark: true))
            XCTAssertLessThan(now, last, "\(amount)")
            last = now
        }
        // At one the black hides all but the colour laid over it.
        let c = try ground(dark: true)
        let channels = [c.redComponent, c.greenComponent, c.blueComponent]
        XCTAssertGreaterThan(channels.max()! - channels.min()!, 0.02, "a colour, not black")

        let full = sum(try ground(dark: false))
        browser.prefs.glassDark = 0
        XCTAssertEqual(sum(try ground(dark: false)), full, accuracy: 0.01, "light: nothing")
    }

    /// The slider is with the glass's other two, goes with the glass, and
    /// says under it in a light window that it is for dark ones.
    func testThePickerHasItWithGlassOnAlone() throws {
        let id = browser.space.id
        browser.chooseLook(id, .preset(1))
        browser.prefs.glassDark = 0.3
        func height(glass: Bool, dark: Bool, name: String = "") throws -> CGFloat {
            browser.prefs.glass = glass
            return try picture(SpaceLookPicker(browser: browser, id: id).background(Palette.raised), dark: dark, name: name).size.height
        }
        // Three of the glass's rows for the one grain row there is without.
        let rows = 2 * (TrackSlides.knob + 4 + 12)
        let solid = try height(glass: false, dark: true)
        let dark = try height(glass: true, dark: true, name: "picker-glass-dark")
        XCTAssertEqual(dark - solid, rows, accuracy: 1)
        let light = try height(glass: true, dark: false, name: "picker-glass-dark")
        XCTAssertGreaterThan(light, dark + 12, "the line that says why")
        XCTAssertLessThan(light, dark + 24)
        // A dark space on a light Mac has it, and no line.
        browser.setSpaceAppearance(id, to: .dark)
        defer { browser.setSpaceAppearance(id, to: .auto) }
        XCTAssertEqual(try height(glass: true, dark: false), dark, accuracy: 1)
    }

    func testFoundInSettingsUnderGlassWithNoRowOfItsOwn() {
        for words in ["dark layer", "dim", "readable"] {
            XCTAssertTrue(SettingsIndex.find(words).contains { $0.id == "window.glass" }, words)
        }
        XCTAssertNil(SettingsIndex.item("window.glass.dark"))
    }
}
