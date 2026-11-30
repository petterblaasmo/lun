import AppKit
import SwiftUI
import XCTest
@testable import Search

/// Pinned squares in colour (issue 380, PinColour.swift): the rim made from
/// an icon's edges, the grey one for a letter or a symbol, the sleeping
/// squares left bright, and the column's squares drawn off screen with the
/// switch off and on. LUN_PICTURES=/some/dir keeps the pictures.
@MainActor
final class PinColourTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private var browser: Browser?
    private var windows: [NSWindow] = []
    private var restore: (() -> Void)?

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        windows.removeAll()
        restore?()
        restore = nil
        if let browser {
            for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
            browser.closeAll()
        }
        browser = nil
        try await super.tearDown()
    }

    // MARK: - the icons, drawn here

    /// A 64-point icon drawn by `paint`, with nothing round it unless drawn.
    private static func icon(_ paint: @escaping (NSRect) -> Void) -> NSImage {
        NSImage(size: NSSize(width: 64, height: 64), flipped: false) { rect in
            paint(rect)
            return true
        }
    }

    private static func tile(_ rect: NSRect, _ colour: NSColor, inset: CGFloat = 0) {
        colour.setFill()
        NSBezierPath(roundedRect: rect.insetBy(dx: inset, dy: inset), xRadius: 14, yRadius: 14).fill()
    }

    /// A red tile with a white play mark on it, edge to edge.
    static let video = icon { rect in
        tile(rect, NSColor(srgbRed: 0.93, green: 0.11, blue: 0.14, alpha: 1), inset: 4)
        let mark = NSBezierPath()
        mark.move(to: NSPoint(x: 26, y: 20))
        mark.line(to: NSPoint(x: 44, y: 32))
        mark.line(to: NSPoint(x: 26, y: 44))
        mark.close()
        NSColor.white.setFill()
        mark.fill()
    }

    /// A four-pointed sparkle in a run of blue, violet and orange, on
    /// nothing: its points touch the edges, its corners are clear.
    static let sparkle = icon { rect in
        let path = NSBezierPath()
        let c = NSPoint(x: rect.midX, y: rect.midY)
        let points = [NSPoint(x: c.x, y: 60), NSPoint(x: 60, y: c.y), NSPoint(x: c.x, y: 4), NSPoint(x: 4, y: c.y)]
        path.move(to: points[0])
        var last = points[0]
        for next in points.dropFirst() + [points[0]] {
            // Pulled a little out from the middle, so the arms are full.
            let pull = NSPoint(x: c.x + ((last.x + next.x) / 2 - c.x) * 0.3,
                               y: c.y + ((last.y + next.y) / 2 - c.y) * 0.3)
            path.curve(to: next, controlPoint1: pull, controlPoint2: pull)
            last = next
        }
        path.close()
        let run = NSGradient(colors: [NSColor(srgbRed: 0.26, green: 0.52, blue: 0.96, alpha: 1),
                                      NSColor(srgbRed: 0.61, green: 0.36, blue: 0.90, alpha: 1),
                                      NSColor(srgbRed: 0.98, green: 0.55, blue: 0.20, alpha: 1)])
        run?.draw(in: path, angle: -45)
    }

    /// A green disc with a white wave through it.
    static let disc = icon { rect in
        NSColor(srgbRed: 0.11, green: 0.73, blue: 0.33, alpha: 1).setFill()
        NSBezierPath(ovalIn: rect.insetBy(dx: 6, dy: 6)).fill()
        let wave = NSBezierPath()
        wave.move(to: NSPoint(x: 18, y: 30))
        wave.curve(to: NSPoint(x: 46, y: 34), controlPoint1: NSPoint(x: 28, y: 44), controlPoint2: NSPoint(x: 36, y: 20))
        wave.lineWidth = 6
        wave.lineCapStyle = .round
        NSColor.white.setStroke()
        wave.stroke()
    }

    /// A white tile with a dark ring and letter on it: an icon that is its
    /// own white square.
    static let paper = icon { rect in
        tile(rect, .white)
        let ring = NSBezierPath(ovalIn: rect.insetBy(dx: 16, dy: 16))
        ring.lineWidth = 5
        NSColor(white: 0.12, alpha: 1).setStroke()
        ring.stroke()
    }

    /// A black tile with a white cross.
    static let ink = icon { rect in
        tile(rect, NSColor(white: 0.05, alpha: 1))
        let cross = NSBezierPath()
        cross.move(to: NSPoint(x: 22, y: 22)); cross.line(to: NSPoint(x: 42, y: 42))
        cross.move(to: NSPoint(x: 42, y: 22)); cross.line(to: NSPoint(x: 22, y: 42))
        cross.lineWidth = 5
        NSColor.white.setStroke()
        cross.stroke()
    }

    // MARK: - the rim

    private func rgb(_ colour: OKLab) -> (r: Double, g: Double, b: Double) {
        let (r, g, b) = colour.srgb
        return (r, g, b)
    }

    /// The cells along each side of the grid.
    private func rim(_ colours: [OKLab]) -> [OKLab] {
        let n: Int = PinColour.grid
        var cells: [OKLab] = []
        for i in 0..<n {
            let top: Int = i
            let bottom: Int = (n - 1) * n + i
            let left: Int = i * n
            let right: Int = i * n + n - 1
            cells += [colours[top], colours[bottom], colours[left], colours[right]]
        }
        return cells
    }

    func testARedIconGivesARedRim() throws {
        let red = Self.icon { rect in Self.tile(rect, NSColor(srgbRed: 0.9, green: 0.1, blue: 0.1, alpha: 1), inset: 10) }
        let measure = try XCTUnwrap(PinColour.measure(red))
        for dark in [false, true] {
            for cell in rim(measure.colours) {
                let c = rgb(PinColour.held(cell, dark: dark))
                XCTAssertGreaterThan(c.r, 0.7, "dark \(dark): \(c)")
                XCTAssertLessThan(c.g, 0.35, "dark \(dark): \(c)")
                XCTAssertLessThan(c.b, 0.35, "dark \(dark): \(c)")
            }
        }
        XCTAssertNotNil(PinColour.rim(for: red))
    }

    /// An icon's clear margins are left off: its own edge is the square's,
    /// so a red left and a blue right run down the square's two sides.
    func testTransparentMarginsAreTrimmed() throws {
        let halves = Self.icon { _ in
            NSColor(srgbRed: 0.9, green: 0.1, blue: 0.1, alpha: 1).setFill()
            NSRect(x: 16, y: 16, width: 16, height: 32).fill()
            NSColor(srgbRed: 0.1, green: 0.2, blue: 0.9, alpha: 1).setFill()
            NSRect(x: 32, y: 16, width: 16, height: 32).fill()
        }
        let measure = try XCTUnwrap(PinColour.measure(halves))
        XCTAssertEqual(measure.box.minX, 0.25, accuracy: 0.02)
        XCTAssertEqual(measure.box.minY, 0.25, accuracy: 0.02)
        XCTAssertEqual(measure.box.width, 0.5, accuracy: 0.02)
        XCTAssertEqual(measure.box.height, 0.5, accuracy: 0.02)
        let n = PinColour.grid
        for y in 0..<n {
            let left = rgb(measure.colours[y * n]), right = rgb(measure.colours[y * n + n - 1])
            XCTAssertGreaterThan(left.r, left.b + 0.4, "row \(y): the left side is the icon's red, \(left)")
            XCTAssertGreaterThan(right.b, right.r + 0.4, "row \(y): the right side is the icon's blue, \(right)")
        }
    }

    /// The sparkle's clear corners take the colours of its nearest points.
    func testAClearCornerTakesTheNearestColours() throws {
        let measure = try XCTUnwrap(PinColour.measure(Self.sparkle))
        let n = PinColour.grid
        for corner in [0, n - 1, (n - 1) * n, n * n - 1] {
            XCTAssertGreaterThan(measure.colours[corner].chroma, 0.08, "corner \(corner) is coloured, not grey")
        }
    }

    func testALetterOrASymbolGetsTheGreyEdge() throws {
        XCTAssertNil(PinColour.rim(for: nil), "a pin with no icon")
        let symbol = try XCTUnwrap(NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil))
        symbol.isTemplate = true
        XCTAssertNil(PinColour.rim(for: symbol), "a template symbol")
        XCTAssertNil(PinColour.rim(for: Self.icon { _ in }), "an icon with nothing in it")
    }

    /// A white tile's rim is the grey edge in a light window, a black
    /// tile's in a dark one: neither vanishes into the solid square.
    func testAPaleOrBlackRimIsHeldToTheGrey() throws {
        let white = try XCTUnwrap(PinColour.measure(Self.paper))
        for cell in rim(white.colours) {
            XCTAssertEqual(PinColour.held(cell, dark: false).L, PinColour.faint(dark: false), accuracy: 0.01)
        }
        let black = try XCTUnwrap(PinColour.measure(Self.ink))
        for cell in rim(black.colours) {
            XCTAssertEqual(PinColour.held(cell, dark: true).L, PinColour.faint(dark: true), accuracy: 0.01)
        }
        XCTAssertLessThan(PinColour.faint(dark: false), 0.95, "the grey reads on white")
        XCTAssertGreaterThan(PinColour.faint(dark: true), 0.3, "and on the dark card")
    }

    func testMeasuredOncePerIcon() {
        let icon = Self.icon { rect in Self.tile(rect, .systemGreen) }
        let before = PinColour.measured
        _ = PinColour.rim(for: icon)
        _ = PinColour.rim(for: icon)
        _ = PinColour.rim(for: icon)
        XCTAssertEqual(PinColour.measured, before + 1)
    }

    // MARK: - the switch

    func testSleepingSquaresDimOnlyWithTheSwitchOff() {
        XCTAssertTrue(PinColour.dims(asleep: true, inColour: false))
        XCTAssertFalse(PinColour.dims(asleep: true, inColour: true))
        XCTAssertFalse(PinColour.dims(asleep: false, inColour: false))
        XCTAssertFalse(PinColour.dims(asleep: false, inColour: true))
    }

    func testOffByDefaultAndInSettings() throws {
        let store = Store.settings
        let saved = store.object(forKey: "pins.colour")
        defer { if let saved { store.set(saved, forKey: "pins.colour") } else { store.removeObject(forKey: "pins.colour") } }
        store.removeObject(forKey: "pins.colour")
        XCTAssertFalse(Preferences().pinColours)
        store.set(true, forKey: "pins.colour")
        XCTAssertTrue(Preferences().pinColours)
        let row = try XCTUnwrap(SettingsIndex.items.first { $0.id == "pins.colour" })
        XCTAssertEqual(row.group, "pins")
        XCTAssertEqual(row.keys, ["pins.colour"])
        XCTAssertFalse(RetiredSettings.rows.contains("pins.colour"))
    }

    // MARK: - the column, drawn

    private struct Column: View {
        let browser: Browser
        @ObservedObject var prefs: Preferences
        var body: some View {
            SideBar(browser: browser, prefs: prefs, onDrag: { _ in })
                // As the window sets it for what is in it (App).
                .environment(\.washStrength, browser.washStrength)
        }
    }

    /// The column's squares with the switch off and on, light and dark, on
    /// a space with no colour and on one with Vivid blue: a row for each
    /// square as the live one. The sleeping squares fade only with it off,
    /// and with it on the live square wears its rim.
    func testTheColumnsSquares() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        prefs.sideHides = false
        prefs.sidePosition = .left
        prefs.glass = false
        prefs.sidebar = true
        prefs.sideWidth = Metrics.side
        prefs.usesSpaces = true
        prefs.listsPins = false
        let browser = Browser(record: WindowRecord())
        self.browser = browser
        browser.welcoming = false
        browser.folded = false
        let space = browser.spaceID
        let was = (browser.space.colour, browser.space.washStrength)
        restore = { [weak browser] in
            browser?.setSpaceColour(space, to: was.0)
            browser?.setSpaceStrength(space, to: was.1)
        }

        let symbol = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        symbol?.isTemplate = true
        let icons: [(String, NSImage?)] = [("V", Self.video), ("S", Self.sparkle), ("G", Self.disc),
                                           ("C", Self.paper), ("X", Self.ink), ("O", symbol), ("M", nil)]
        // Cells of each sheet: rows a live square, columns off and on on a
        // plain space, then off and on on a coloured one.
        var cells: [Bool: [[NSBitmapImageRep]]] = [false: [], true: []]
        for live in icons.indices {
            let pins = icons.enumerated().map { index, made -> Search.Tab in
                let tab = Search.Tab(configuration: Web.configuration(space: browser.spaceID))
                let url = URL(string: "about:blank#pin\(index)")!
                // All but the live one asleep, as the column has them.
                if index == live { tab.setAddressOptimistically(url) } else { tab.restore(url: url, title: made.0) }
                tab.pin = made.0
                tab.pinID = UUID()
                browser.prepare(tab)
                browser.insert(tab, at: index)
                tab.icon = made.1
                return tab
            }
            browser.activeID = pins[live].id
            for dark in [false, true] {
                var row: [NSBitmapImageRep] = []
                for colour in [0, 1] {
                    browser.setSpaceColour(space, to: colour)
                    browser.setSpaceStrength(space, to: colour == 0 ? .subtle : .vivid)
                    for on in [false, true] {
                        prefs.pinColours = on
                        row.append(try await picture(Column(browser: browser, prefs: prefs), dark: dark))
                    }
                }
                cells[dark]?.append(row)
                XCTAssertGreaterThan(differs(row[0], row[1]), 20, "live \(icons[live].0), dark \(dark): the switch changes the squares")
            }
            for tab in pins { browser.unpin(tab); browser.close(tab) }
        }
        prefs.pinColours = false
        for dark in [false, true] {
            try sheet(cells[dark] ?? [], name: "pin-colour-\(dark ? "dark" : "light")")
        }
    }

    /// The pins' block under the column's buttons and address: two rows
    /// of squares, as wide as the column.
    private static let block = CGRect(x: 0, y: 82, width: Metrics.side, height: 90)

    private func picture<V: View>(_ view: V, dark: Bool) async throws -> NSBitmapImageRep {
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: Metrics.side, height: 360),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        windows.append(window)
        defer {
            window.contentView = nil
            window.close()
            windows.removeAll { $0 === window }
        }
        try await Task.sleep(for: .milliseconds(450))
        host.layoutSubtreeIfNeeded()
        let rect = Self.block
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: rect))
        host.cacheDisplay(in: rect, to: rep)
        return rep
    }

    /// The cells laid out as a sheet, with a gap between them, and kept
    /// where LUN_PICTURES names a folder.
    private func sheet(_ rows: [[NSBitmapImageRep]], name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"], let first = rows.first?.first else { return }
        let scale = CGFloat(first.pixelsWide) / first.size.width
        let gap: CGFloat = 8
        let columns = CGFloat(rows.first?.count ?? 0), count = CGFloat(rows.count)
        let size = NSSize(width: columns * Self.block.width + (columns - 1) * gap, height: count * Self.block.height + (count - 1) * gap)
        let out = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        out.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: out)
        NSColor(white: 0.5, alpha: 1).setFill()
        NSRect(origin: .zero, size: size).fill()
        for (y, row) in rows.enumerated() {
            for (x, cell) in row.enumerated() {
                let origin = NSPoint(x: CGFloat(x) * (Self.block.width + gap),
                                     y: size.height - CGFloat(y + 1) * Self.block.height - CGFloat(y) * gap)
                cell.draw(in: NSRect(origin: origin, size: Self.block.size))
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        let png = try XCTUnwrap(out.representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }

    private func differs(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep) -> Int {
        guard a.pixelsWide == b.pixelsWide, a.pixelsHigh == b.pixelsHigh else { return Int.max }
        var count = 0
        for y in 0..<a.pixelsHigh {
            for x in 0..<a.pixelsWide {
                guard let p = a.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                      let q = b.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if abs(p.redComponent - q.redComponent) + abs(p.greenComponent - q.greenComponent)
                    + abs(p.blueComponent - q.blueComponent) > 0.06 { count += 1 }
            }
        }
        return count
    }
}
