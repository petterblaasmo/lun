import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The spaces' icons at the column's foot while the space changes: the wash
/// of the one on screen is always on its button, never in the gap between two
/// as the rows go from one space to the next. Drawn offscreen in a
/// borderless window far off every screen; LUN_PICTURES keeps a picture of
/// the row along a switch, in light and dark.
@MainActor
final class SpaceDotsDrawnTests: XCTestCase {
    private var browsers: [Browser] = []
    private var windows: [NSWindow] = []
    private var restore: (() -> Void)?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.closeAll() }
        restore?()
        windows.removeAll()
        browsers.removeAll()
        try await Task.sleep(for: .milliseconds(200))
        try await super.tearDown()
    }

    /// The icons' shares of the wash, together one wash's worth at every
    /// step of a swipe: between two spaces, from the first one with nothing
    /// before it, and toward the card past the last.
    func testTheWashIsSharedByTheIconsOfTheTwoSpaces() {
        let a = UUID(), b = UUID(), c = UUID()
        func shares(_ ends: SwipeEnds?, _ toward: CGFloat, chosen: UUID, _ library: LibrarySlide.Place = .away, coming: Bool = false) -> [CGFloat] {
            [a, b, c].map {
                SpaceMark.share(of: $0, ends: ends, toward: toward, chosen: $0 == chosen, library: library, coming: coming)
            }
        }
        for step in 0...20 {
            let toward = CGFloat(step) / 20
            XCTAssertEqual(shares(SwipeEnds(near: a, far: b, nearAt: 0, farAt: 1), toward, chosen: a), [1 - toward, toward, 0], "a to b")
            XCTAssertEqual(shares(SwipeEnds(near: b, far: c, nearAt: 1, farAt: 2), toward, chosen: c), [0, 1 - toward, toward], "b to c")
            XCTAssertEqual(shares(SwipeEnds(near: a, far: a, nearAt: -1, farAt: 0), toward, chosen: a), [1, 0, 0], "nothing before a")
            XCTAssertEqual(shares(SwipeEnds(near: c, far: nil, nearAt: 2, farAt: 3), toward, chosen: c), [0, 0, 1], "c to the card")
            // From the middle space too, by the door at the foot.
            let out = SwipeEnds(near: b, far: b, nearAt: 1, farAt: 1)
            XCTAssertEqual(shares(out, toward, chosen: b, .moving, coming: true), [0, toward, 0], "b and the Library")
        }
        XCTAssertEqual(shares(nil, 0.4, chosen: c), [0, 0, 1], "nothing moving")
        XCTAssertEqual(shares(nil, 0, chosen: c, .open, coming: true), [0, 0, 0], "the Library in front: none lit")
        XCTAssertEqual(shares(nil, 0, chosen: c, .moving, coming: true), [0, 0, 0], "on its way in, the rows not told")
        XCTAssertEqual(shares(nil, 0, chosen: c, .moving), [0, 0, 1], "and on its way out")
    }

    /// A coloured space's icon at rest has its own hue, and reads at 3:1 or
    /// better on the white and beside the card, bare or washed by any other
    /// space at Vivid, in the light and the dark. No colour stays none.
    func testAnIconAtRestKeepsItsHueAndReads() throws {
        XCTAssertNil(Space(id: UUID(), name: "Plain", colour: 0).resting)

        typealias RGB = (Double, Double, Double)
        func luminance(_ c: RGB) -> Double {
            func lin(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * lin(c.0) + 0.7152 * lin(c.1) + 0.0722 * lin(c.2)
        }
        func over(_ ground: RGB, _ c: RGB, _ alpha: Double) -> RGB {
            (ground.0 * (1 - alpha) + c.0 * alpha, ground.1 * (1 - alpha) + c.1 * alpha, ground.2 * (1 - alpha) + c.2 * alpha)
        }
        func ratio(_ a: RGB, _ b: RGB) -> Double {
            let (x, y) = (luminance(a), luminance(b))
            return (max(x, y) + 0.05) / (min(x, y) + 0.05)
        }
        func parts(_ colour: Color) throws -> (RGB, Double) {
            let c = try XCTUnwrap(NSColor(colour).usingColorSpace(.sRGB))
            return ((c.redComponent, c.greenComponent, c.blueComponent), c.alphaComponent)
        }
        let plain = try Spaces.colours.dropFirst().map { colour -> OKLab in
            let (c, _) = try parts(colour)
            return OKLab(r: c.0, g: c.1, b: c.2)
        }
        for lab in plain + SpaceGradient.swatches.compactMap({ OKLab(hex: $0.hex) }) {
            for dark in [false, true] {
                let (ink, alpha) = try parts(Spaces.resting(lab, dark: dark))
                let drawn = OKLab(r: ink.0, g: ink.1, b: ink.2)
                if lab.chroma > 0.03 {
                    let turn = (drawn.a * lab.a + drawn.b * lab.b) / (drawn.chroma * lab.chroma)
                    XCTAssertGreaterThan(turn, 0.99, "\(lab.hex) keeps its hue")
                }
                for grey in dark ? [0.075, 0.11] : [0.955, 1.0] {
                    let bare: RGB = (grey, grey, grey)
                    let washed = plain.map { other in
                        over(bare, SpaceStrength.vivid.tone(other, dark: dark).srgb, SpaceStrength.vivid.opacity(dark: dark))
                    }
                    for ground in [bare] + washed {
                        XCTAssertGreaterThanOrEqual(ratio(over(ground, ink, alpha), ground), 3, "\(lab.hex) on \(ground)")
                    }
                }
            }
        }
    }

    private func draw(_ view: some View, dark: Bool, size: NSSize) async throws -> NSBitmapImageRep {
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: size),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.orderFrontRegardless()
        XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "never on a screen")
        windows.append(window)
        try await Task.sleep(for: .milliseconds(400))
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep
    }

    /// Pixels in `rect` (points, from the top left) away from the one at `ground`.
    private func ink(_ rep: NSBitmapImageRep, in rect: CGRect, ground: CGPoint) -> Int {
        let scale = CGFloat(rep.pixelsWide) / rep.size.width
        guard let base = rep.colorAt(x: Int(ground.x * scale), y: Int(ground.y * scale))?.usingColorSpace(.sRGB) else { return -1 }
        var found = 0
        for y in Int(rect.minY * scale)..<Int(rect.maxY * scale) {
            for x in Int(rect.minX * scale)..<Int(rect.maxX * scale) {
                guard let p = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let off = abs(p.redComponent - base.redComponent) + abs(p.greenComponent - base.greenComponent)
                    + abs(p.blueComponent - base.blueComponent)
                if off > 0.05 { found += 1 }
            }
        }
        return found
    }

    /// The row of three spaces' icons drawn along a swipe from the first to
    /// the second: nothing in the gap between their buttons at any step.
    func testNothingBetweenTwoIconsAlongASwitch() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let was = (prefs.defaultSidebar, prefs.usesSpaces, prefs.spaceButtons, prefs.sideWidth)
        restore = { (prefs.defaultSidebar, prefs.usesSpaces, prefs.spaceButtons, prefs.sideWidth) = was }
        prefs.defaultSidebar = true
        prefs.usesSpaces = true
        prefs.spaceButtons = true
        prefs.sideWidth = Metrics.side

        let browser = Browser(record: WindowRecord())
        browser.leaveFiles()
        browsers.append(browser)
        while browser.spaces.count < 3 { browser.addSpace(named: "Space \(browser.spaces.count + 1)", colour: browser.spaces.count) }
        if let first = browser.spaces.first, browser.spaceID != first.id { browser.switchSpace(to: first.id) }
        defer { browser.spaceSwipe = 0 }

        for (space, icon) in zip(browser.spaces, ["house", "briefcase", "chevron.left.forwardslash.chevron.right"]) {
            browser.setSpaceIcon(space.id, to: icon)
        }

        // Buttons 26 wide, 2 apart: the gap between the first two at 27.
        let size = NSSize(width: 82, height: 26)
        let steps: [CGFloat] = [0, 0.25, 0.5, 0.75, 1]
        for dark in [false, true] {
            var shots: [(CGFloat, NSImage)] = []
            for progress in steps {
                browser.spaceSwipe = -progress * browser.layout.columnWidth
                let row = SpaceButtons(browser: browser).fixedSize().background(Palette.ground)
                let rep = try await draw(row, dark: dark, size: size)
                let gap = ink(rep, in: CGRect(x: 26, y: 3, width: 2, height: 20), ground: CGPoint(x: 27, y: 1))
                XCTAssertEqual(gap, 0, "\(dark ? "dark" : "light") at \(progress): drawn between the first two icons")
                let image = NSImage(size: rep.size)
                image.addRepresentation(rep)
                shots.append((progress, image))
            }
            // The row at each step, side by side with how far along it is.
            if let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"] {
                let strip = VStack(alignment: .leading, spacing: 6) {
                    ForEach(shots, id: \.0) { progress, image in
                        HStack(spacing: 12) {
                            Text("\(Int(progress * 100))%")
                                .font(.system(size: 11, weight: .medium).monospacedDigit())
                                .foregroundStyle(Palette.muted)
                                .frame(width: 34, alignment: .trailing)
                            Image(nsImage: image).interpolation(.none).resizable()
                                .frame(width: size.width * 2, height: size.height * 2)
                        }
                    }
                }
                .padding(12)
                .background(Palette.ground)
                let whole = NSSize(width: 34 + 12 + size.width * 2 + 24, height: CGFloat(steps.count) * (size.height * 2 + 6) + 18)
                let rep = try await draw(strip, dark: dark, size: whole)
                if let png = rep.representation(using: .png, properties: [:]) {
                    try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("dots-\(dark ? "dark" : "light").png"))
                }
            }
        }
    }
}
