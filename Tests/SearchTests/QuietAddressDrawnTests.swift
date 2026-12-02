import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The address field in the column, as Arc's: at rest only the address and
/// the pinned extensions are drawn; under the pointer the site controls and
/// the puzzle come, in room kept for them, so the address doesn't move; a
/// boosted site keeps its controls at rest, with a dot in the space's
/// colour. Drawn in a borderless window far off every screen, light and
/// dark, the row above the page too. LUN_PICTURES keeps the pictures.
@MainActor
final class QuietAddressDrawnTests: XCTestCase {
    private var windows: [NSWindow] = []
    private var browsers: [Browser] = []
    private let quiet = "a-site-with-a-rather-long-name.example"
    private let boosted = "boosted-field.example"

    private static let field: CGFloat = Metrics.side - 2 * Metrics.sideInset
    private static let height: CGFloat = 32
    /// The field's place in the picture.
    private static let inset: CGFloat = 8

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.closeAll() }
        windows.removeAll()
        browsers.removeAll()
        AddressLine.benchHovering = false
        if #available(macOS 15.4, *) { Extensions.shared.drawnPins = nil }
        SiteStyles.shared.remove(on: boosted)
        Shared.curtain.restoreAll(on: boosted)
        try await Task.sleep(for: .milliseconds(200))
        try await super.tearDown()
    }

    /// A symbol on a colour, standing in for an extension's icon.
    private func icon(_ symbol: String, _ hue: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: 32, height: 32), flipped: false) { rect in
            NSColor(hue: hue, saturation: 0.62, brightness: 0.86, alpha: 1).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7).fill()
            if let mark = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 17, weight: .semibold)) {
                let tinted = NSImage(size: mark.size, flipped: false) { inner in
                    mark.draw(in: inner)
                    NSColor.white.set()
                    inner.fill(using: .sourceAtop)
                    return true
                }
                tinted.draw(in: NSRect(x: (32 - mark.size.width) / 2, y: (32 - mark.size.height) / 2,
                                       width: mark.size.width, height: mark.size.height))
            }
            return true
        }
    }

    /// A browser in a blue space, on `site`.
    private func browser(on site: String) throws -> Browser {
        let browser = Browser(record: WindowRecord())
        browser.leaveFiles()
        browsers.append(browser)
        browser.welcoming = false
        // Blue, for the dot to wear.
        if let here = browser.spaces.firstIndex(where: { $0.id == browser.spaceID }) { browser.spaces[here].colour = 1 }
        let tab = try XCTUnwrap(browser.tabs.last)
        tab.restore(url: try XCTUnwrap(URL(string: "https://\(site)/")), title: "Site")
        browser.select(tab)
        return browser
    }

    private func draw<V: View>(_ view: V, size: CGSize, name: String, dark: Bool) async throws -> NSBitmapImageRep {
        let root = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = root
        window.orderFrontRegardless()
        XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "never on a screen")
        windows.append(window)
        try await Task.sleep(for: .milliseconds(500))
        root.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in: root.bounds))
        root.cacheDisplay(in: root.bounds, to: rep)
        if let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
           let png = rep.representation(using: .png, properties: [:]) {
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        }
        return rep
    }

    /// The column's field as SideBar lays it out, the pinned extension and
    /// the puzzle inside it.
    private func field(_ browser: Browser) -> some View {
        AddressLine(browser: browser, height: Self.height, inColumn: true,
                    trailing: AnyView(ExtensionsAtAddress(browser: browser, width: Self.field, beside: true, puzzle: true)))
            .frame(width: Self.field)
            .padding(Self.inset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Palette.frame)
    }

    /// How far the most different pixel in `rect` (points) is from the one
    /// at `ground`.
    private func ink(_ rep: NSBitmapImageRep, in rect: CGRect, against ground: CGPoint) -> CGFloat {
        let scale = CGFloat(rep.pixelsWide) / rep.size.width
        guard let base = rep.colorAt(x: Int(ground.x * scale), y: Int(ground.y * scale))?.usingColorSpace(.deviceRGB) else { return 0 }
        var most: CGFloat = 0
        for y in Int(rect.minY * scale)..<Int(rect.maxY * scale) {
            for x in Int(rect.minX * scale)..<Int(rect.maxX * scale) {
                guard let p = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                most = max(most, abs(p.redComponent - base.redComponent) + abs(p.greenComponent - base.greenComponent)
                           + abs(p.blueComponent - base.blueComponent))
            }
        }
        return most
    }

    /// The most coloured pixel in `rect`: how far apart its channels are.
    private func colour(_ rep: NSBitmapImageRep, in rect: CGRect) -> CGFloat {
        let scale = CGFloat(rep.pixelsWide) / rep.size.width
        var most: CGFloat = 0
        for y in Int(rect.minY * scale)..<Int(rect.maxY * scale) {
            for x in Int(rect.minX * scale)..<Int(rect.maxX * scale) {
                guard let p = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                let channels = [p.redComponent, p.greenComponent, p.blueComponent]
                most = max(most, (channels.max() ?? 0) - (channels.min() ?? 0))
            }
        }
        return most
    }

    /// The rightmost column of the address's text, in points.
    private func textEnd(_ rep: NSBitmapImageRep, against ground: CGPoint) -> CGFloat {
        let scale = CGFloat(rep.pixelsWide) / rep.size.width
        guard let base = rep.colorAt(x: Int(ground.x * scale), y: Int(ground.y * scale))?.usingColorSpace(.deviceRGB) else { return 0 }
        let top = Int((Self.inset + 8) * scale), bottom = Int((Self.inset + Self.height - 8) * scale)
        // Up to the first button's room.
        let end = Int((Self.inset + Self.field - 4 - 3 * 28) * scale)
        for x in stride(from: end, through: Int(Self.inset * scale), by: -1) {
            for y in top..<bottom {
                guard let p = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                let d = abs(p.redComponent - base.redComponent) + abs(p.greenComponent - base.greenComponent)
                    + abs(p.blueComponent - base.blueComponent)
                if d > 0.3 { return CGFloat(x) / scale }
            }
        }
        return 0
    }

    func testAtRestOnlyThePinnedOnesUnderThePointerTheRestBoostedTheDot() async throws {
        guard #available(macOS 15.4, *) else { throw XCTSkip("extensions need macOS 15.4") }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        Extensions.shared.drawnPins = [
            Extensions.Button(id: "drawn.keys", name: "Keys", label: "Keys", icon: icon("key.fill", 0.58),
                              badge: "", enabled: true, pinned: true),
        ]
        SiteStyles.shared.remove(on: quiet)
        Shared.curtain.restoreAll(on: quiet)
        SiteStyles.shared.set(Boost(name: "Calm", colour: Tint(hue: 210, saturation: 0.4, brightness: 0.6, contrast: 0.4, turn: 0),
                                    dark: false, font: .georgia, size: 100, textCase: Boost.TextCase.none, css: ""), on: boosted)
        XCTAssertTrue(BoostDoor.strong(boosted, curtain: Shared.curtain, styles: .shared))
        XCTAssertFalse(BoostDoor.strong(quiet, curtain: Shared.curtain, styles: .shared))
        let plain = try browser(on: quiet)
        let lifted = try browser(on: boosted)

        // From the field's far end: its 4 of padding, then the pinned one,
        // the puzzle and the site controls, 26 each and 2 apart.
        let right = Self.inset + Self.field - 4
        let pin = CGRect(x: right - 26 + 4, y: Self.inset + 7, width: 18, height: 18)
        let puzzle = pin.offsetBy(dx: -28, dy: 0)
        let site = puzzle.offsetBy(dx: -28, dy: 0)
        // The dot, in the site controls' top right corner.
        let dot = CGRect(x: right - 70, y: Self.inset + 5, width: 8, height: 8)
        // The two points between the puzzle and the pinned one: the field.
        let ground = CGPoint(x: right - 27, y: Self.inset + Self.height / 2)
        let size = CGSize(width: Self.field + 2 * Self.inset, height: Self.height + 2 * Self.inset)

        for dark in [false, true] {
            let look = dark ? "dark" : "light"
            AddressLine.benchHovering = false
            let rest = try await draw(field(plain), size: size, name: "quiet-field-rest", dark: dark)
            XCTAssertGreaterThan(ink(rest, in: pin, against: ground), 0.3, "\(look): the pinned one at rest")
            XCTAssertLessThan(ink(rest, in: puzzle, against: ground), 0.08, "\(look): no puzzle at rest")
            XCTAssertLessThan(ink(rest, in: site, against: ground), 0.08, "\(look): no site controls at rest")

            AddressLine.benchHovering = true
            let hover = try await draw(field(plain), size: size, name: "quiet-field-hover", dark: dark)
            XCTAssertGreaterThan(ink(hover, in: pin, against: ground), 0.3, "\(look): the pinned one under the pointer")
            XCTAssertGreaterThan(ink(hover, in: puzzle, against: ground), 0.3, "\(look): the puzzle under the pointer")
            XCTAssertGreaterThan(ink(hover, in: site, against: ground), 0.3, "\(look): the site controls under the pointer")
            XCTAssertEqual(textEnd(hover, against: ground), textEnd(rest, against: ground), accuracy: 1,
                           "\(look): the address cut off where it was at rest")

            AddressLine.benchHovering = false
            let lit = try await draw(field(lifted), size: size, name: "quiet-field-boosted", dark: dark)
            XCTAssertGreaterThan(ink(lit, in: site, against: ground), 0.3, "\(look): a boosted site's controls at rest")
            XCTAssertLessThan(ink(lit, in: puzzle, against: ground), 0.08, "\(look): still no puzzle at rest")
            XCTAssertGreaterThan(colour(lit, in: dot), 0.2, "\(look): the dot in the space's colour")
            XCTAssertLessThan(colour(rest, in: dot), 0.1, "\(look): no dot on a site with no Boost")
        }
    }

    /// The row above the page, the same rule: pictures only.
    func testTheRowAboveThePage() async throws {
        guard #available(macOS 15.4, *) else { throw XCTSkip("extensions need macOS 15.4") }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        Extensions.shared.drawnPins = [
            Extensions.Button(id: "drawn.keys", name: "Keys", label: "Keys", icon: icon("key.fill", 0.58),
                              badge: "", enabled: true, pinned: true),
        ]
        SiteStyles.shared.set(Boost(name: "Calm", colour: Tint(hue: 210, saturation: 0.4, brightness: 0.6, contrast: 0.4, turn: 0),
                                    dark: false, font: .georgia, size: 100, textCase: Boost.TextCase.none, css: ""), on: boosted)
        let plain = try browser(on: quiet)
        let lifted = try browser(on: boosted)
        let size = CGSize(width: 640, height: Toolbar.height)
        for dark in [false, true] {
            for (browser, hovering, name) in [(plain, false, "quiet-row-rest"), (plain, true, "quiet-row-hover"), (lifted, false, "quiet-row-boosted")] {
                AddressLine.benchHovering = hovering
                let rep = try await draw(Toolbar(browser: browser, prefs: browser.prefs), size: size, name: name, dark: dark)
                XCTAssertGreaterThan(rep.pixelsWide, 0)
            }
        }
    }
}
