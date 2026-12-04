import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The spaces' dots at the column's foot while the space changes: the ring
/// round the one on screen is always round a dot, never in the gap between
/// two as the rows go from one space to the next. Drawn offscreen in a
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

    /// Every ring on a whole button of the row, and all of them together
    /// one ring's worth, at every step of a swipe: between two spaces, from
    /// the first one with nothing before it, toward the card past the last,
    /// with another profile's spaces first on the row.
    func testTheRingIsAlwaysRoundADot() {
        let a = UUID(), b = UUID(), c = UUID()
        let cases: [(SwipeEnds, Int, Int)] = [
            (SwipeEnds(near: a, far: b, nearAt: 0, farAt: 1), 3, 0),
            (SwipeEnds(near: b, far: c, nearAt: 1, farAt: 2), 3, 0),
            (SwipeEnds(near: a, far: a, nearAt: -1, farAt: 0), 3, 0),
            (SwipeEnds(near: c, far: nil, nearAt: 2, farAt: 3), 3, 0),
            (SwipeEnds(near: a, far: b, nearAt: 0, farAt: 1), 2, 2),
        ]
        for (ends, own, first) in cases {
            for step in 0...20 {
                let toward = CGFloat(step) / 20
                let rings = SpaceMark.rings(ends: ends, toward: toward, own: own, first: first, at: first)
                for ring in rings {
                    XCTAssertTrue((first..<(first + own)).contains(ring.at), "\(ends) at \(toward): ring off the row at \(ring.at)")
                }
                XCTAssertEqual(rings.map(\.opacity).reduce(0, +), 1, accuracy: 0.0001, "\(ends) at \(toward)")
            }
        }
        XCTAssertEqual(SpaceMark.rings(ends: nil, toward: 0.4, own: 3, first: 0, at: 2).map(\.at), [2])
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

    /// The row of three spaces' dots drawn along a swipe from the first to
    /// the second: nothing in the gap between their buttons at any step.
    func testNothingBetweenTwoDotsAlongASwitch() async throws {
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

        // Buttons 26 wide, 2 apart: the first two dots at 13 and 41, the
        // gap between their buttons at 27.
        let size = NSSize(width: 82, height: 26)
        let steps: [CGFloat] = [0, 0.25, 0.5, 0.75, 1]
        for dark in [false, true] {
            var shots: [(CGFloat, NSImage)] = []
            for progress in steps {
                browser.spaceSwipe = -progress * browser.layout.columnWidth
                let row = SpaceButtons(browser: browser).fixedSize().background(Palette.ground)
                let rep = try await draw(row, dark: dark, size: size)
                let gap = ink(rep, in: CGRect(x: 23, y: 3, width: 8, height: 20), ground: CGPoint(x: 27, y: 1))
                XCTAssertEqual(gap, 0, "\(dark ? "dark" : "light") at \(progress): drawn between the first two dots")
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
