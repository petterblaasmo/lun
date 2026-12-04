import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The column's ground washed at places along the strength's dial, with the
/// greys and ink a column of tabs lies under, and the Colour… picker with
/// its dial and colour well: drawn offscreen in an NSHostingView that is
/// never put in a window. LUN_PICTURES keeps the pictures.
@MainActor
final class SpaceDialDrawnTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private static let places: [(String, SpaceStrength)] = [
        ("Subtle", .subtle), ("Rich", .rich), ("Vivid", .vivid), ("90%", SpaceStrength(0.9)), ("Top", .most),
    ]

    private func picture(_ view: some View, dark: Bool, name: String) throws -> NSBitmapImageRep {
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

    private func colour(_ rep: NSBitmapImageRep, _ x: CGFloat, _ y: CGFloat) -> NSColor {
        let scale = CGFloat(rep.pixelsWide) / rep.size.width
        return rep.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.sRGB) ?? .clear
    }

    /// A stretch of the column: its ground under the space's look, a live
    /// tab, one under the pointer, quiet ones and New tab, in the greys
    /// the column draws them in (Greys), and what the place is called.
    private struct Column: View {
        let look: SpaceLook?
        let name: String
        @Environment(\.greys) private var greys

        var body: some View {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    row("Lun", fill: greys.wash, ink: Palette.ink)
                    row("Pointed at", fill: greys.hover, ink: greys.muted)
                    row("A quiet tab", fill: .clear, ink: greys.muted)
                    row("Another tab", fill: .clear, ink: greys.muted)
                    row("+  New tab", fill: .clear, ink: greys.faint)
                }
                .padding(8)
                .frame(width: Self.width, height: 168, alignment: .top)
                .background(ZStack { Palette.ground; SpaceWash(look: look) })
                Text(name)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Palette.muted)
                    .frame(width: Self.width, height: 24)
                    .background(Palette.ground)
            }
        }

        static let width: CGFloat = 132

        private func row(_ title: String, fill: Color, ink: Color) -> some View {
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(ink)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(fill))
        }
    }

    private func strip(_ look: SpaceLook) -> some View {
        HStack(spacing: 1) {
            ForEach(Self.places, id: \.0) { name, strength in
                Column(look: look, name: name).environment(\.washStrength, strength)
            }
        }
        .background(Palette.hairline)
    }

    /// Stronger at each place along the dial, for a colour, a colour of
    /// one's own and a gradient, as SpaceStrength's marks say it can be: in
    /// a light window the ground goes further from the bare column at
    /// every place; in a dark one up to Vivid, and past it, where the quiet
    /// title is already at its floor, it keeps its distance and never
    /// loses colour.
    func testTheColumnAlongTheDial() throws {
        let own = try XCTUnwrap(OKLab(hex: "#1A7F5A")).held
        let looks: [(String, SpaceLook)] = [("dial-blue", .colour(1)), ("dial-own", .own(own)),
                                            ("dial-gradient", .gradient(SpaceGradient.presets[3].gradient))]
        for dark in [false, true] {
            for (name, look) in looks {
                let rep = try picture(strip(look), dark: dark, name: name)
                let bare = try picture(Column(look: nil, name: ""), dark: dark, name: "")
                func lab(_ c: NSColor) -> OKLab { OKLab(r: c.redComponent, g: c.greenComponent, b: c.blueComponent) }
                // Clear of the rows: the ground at the column's foot.
                let ground = lab(colour(bare, Column.width / 2, 160))
                var last = (away: 0.0, chroma: 0.0)
                for at in Self.places.indices {
                    let x = CGFloat(at) * (Column.width + 1) + Column.width / 2
                    let washed = lab(colour(rep, x, 160))
                    let dL = washed.L - ground.L, da = washed.a - ground.a, db = washed.b - ground.b
                    let away = (dL * dL + da * da + db * db).squareRoot()
                    let what = "\(name), \(dark ? "dark" : "light"), \(Self.places[at].0)"
                    if !dark || Self.places[at].1.level <= SpaceStrength.vivid.level {
                        XCTAssertGreaterThan(away, last.away, what)
                    } else {
                        XCTAssertGreaterThan(away, last.away * 0.97, what)
                        XCTAssertGreaterThan(washed.chroma, last.chroma * 0.98, what)
                    }
                    last = (away, washed.chroma)
                }
            }
        }
    }

    /// The picker, its dial set past Vivid and a colour of the space's own
    /// in the well, in the light and the dark.
    func testThePicker() throws {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        let previous = (browser.prefs.usesSpaces, browser.prefs.glass, browser.prefs.defaultSidebar)
        defer { (browser.prefs.usesSpaces, browser.prefs.glass, browser.prefs.defaultSidebar) = previous }
        browser.prefs.usesSpaces = true
        browser.prefs.glass = false
        browser.prefs.defaultSidebar = true
        let id = browser.space.id
        let was = (browser.space.colour, browser.space.washStrength)
        defer { browser.restoreLook(id, colour: was.0, gradient: nil, strength: was.1) }
        browser.setSpaceOwnColour(id, to: "#1A7F5A")
        browser.setSpaceStrength(id, to: SpaceStrength(0.9))
        for dark in [false, true] {
            let rep = try picture(SpaceLookPicker(browser: browser, id: id).background(Palette.raised), dark: dark, name: "picker")
            XCTAssertGreaterThan(rep.size.height, 200)
        }
    }
}
