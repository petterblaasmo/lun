import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The column caught along a swipe from one space to the next, beside the
/// page as a card, in a borderless window far off every screen: each space's
/// pinned squares in colour, the one in front lifted and rimmed. With the
/// page as a card the column has no edge of its own: its rows' margin is the
/// gutter before the card, and nothing sliding by may cross it.
/// LUN_PICTURES keeps the pictures.
@MainActor
final class SwipeColumnDrawnTests: XCTestCase {
    private var browsers: [Browser] = []
    private var windows: [NSWindow] = []
    private var restore: (() -> Void)?

    private static let width: CGFloat = Metrics.side
    private static let page: CGFloat = 120
    private static let height: CGFloat = 300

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

    private func icon(_ hue: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: 32, height: 32), flipped: false) { rect in
            NSColor(hue: hue, saturation: 0.7, brightness: 0.85, alpha: 1).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7).fill()
            return true
        }
    }

    private func picture(_ host: NSView, name: String?) async throws -> NSBitmapImageRep {
        try await Task.sleep(for: .milliseconds(500))
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        if let name, let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
           let png = rep.representation(using: .png, properties: [:]) {
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
        return rep
    }

    /// Pixels in `rect` (points, from the top left) away from the colour at
    /// `ground`.
    private func stray(_ rep: NSBitmapImageRep, in rect: CGRect, ground: CGPoint) -> Int {
        let scale = CGFloat(rep.pixelsWide) / rep.size.width
        guard let base = rep.colorAt(x: Int(ground.x * scale), y: Int(ground.y * scale))?.usingColorSpace(.sRGB) else { return -1 }
        var found = 0
        for y in Int(rect.minY * scale)..<Int(rect.maxY * scale) {
            for x in Int(rect.minX * scale)..<Int(rect.maxX * scale) {
                guard let p = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let off = abs(p.redComponent - base.redComponent) + abs(p.greenComponent - base.greenComponent)
                    + abs(p.blueComponent - base.blueComponent)
                if off > 0.03 { found += 1 }
            }
        }
        return found
    }

    func testTheRowsKeepToTheColumnAlongASwipe() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let was = (prefs.defaultSidebar, prefs.sideIcons, prefs.usesSpaces, prefs.addressLine, prefs.sideWidth,
                   prefs.pinColours, prefs.favorites, prefs.glass, prefs.listsPins, prefs.cards)
        restore = {
            (prefs.defaultSidebar, prefs.sideIcons, prefs.usesSpaces, prefs.addressLine, prefs.sideWidth,
             prefs.pinColours, prefs.favorites, prefs.glass, prefs.listsPins, prefs.cards) = was
        }
        prefs.defaultSidebar = true
        prefs.sideIcons = false
        prefs.usesSpaces = true
        prefs.addressLine = false
        prefs.sideWidth = Self.width
        prefs.pinColours = true
        prefs.favorites = false
        prefs.glass = false
        prefs.listsPins = false
        prefs.cards = true

        let browser = Browser(record: WindowRecord())
        browser.leaveFiles()
        browsers.append(browser)
        while browser.spaces.count < 2 { browser.addSpace(named: "Work", icon: "briefcase", colour: 1) }
        // Each space's first square in front: the one coming in crosses the
        // gutter before the card first, the one going the gutter by the
        // window's edge.
        for space in browser.spaces.reversed() {
            if browser.spaceID != space.id { browser.switchSpace(to: space.id) }
            for (at, hue) in [0.02, 0.33, 0.6, 0.8].enumerated() {
                if at > 0 || browser.tabs.last?.isBlank == false { browser.newTab() }
                let tab = try XCTUnwrap(browser.tabs.last)
                tab.restore(url: URL(string: "https://site\(at).example/")!, title: "Site \(at)")
                tab.icon = icon(hue)
                browser.pin(tab)
            }
            if let first = browser.tabs.first(where: { $0.pin != nil }) { browser.select(first) }
        }
        XCTAssertEqual(browser.spaceID, browser.spaces.first?.id)
        defer { browser.spaceSwipe = 0 }

        let gutter = Metrics.sideInset
        for dark in [false, true] {
            for progress in [0.1, 0.3, 0.5, 0.7, 0.9] {
                browser.spaceSwipe = -CGFloat(progress) * Self.width
                // As ContentView lays them: the card from the column's edge
                // on, with the gap on its far side.
                let root = HStack(spacing: 0) {
                    SideBar(browser: browser, prefs: prefs, onFrame: true).frame(width: Self.width, height: Self.height)
                    RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                        .fill(Palette.ground)
                        .padding([.vertical, .trailing], Metrics.cardGap)
                        .frame(width: Self.page, height: Self.height)
                }
                .background(Palette.frame)
                let host = NSHostingView(rootView: root)
                let size = NSSize(width: Self.width + Self.page, height: Self.height)
                let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: size),
                                      styleMask: .borderless, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                window.contentView = host
                window.orderFrontRegardless()
                XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "never on a screen")
                windows.append(window)
                let what = "swipe-\(Int(progress * 100))-\(dark ? "dark" : "light")"
                let rep = try await picture(host, name: progress == 0.3 ? what : nil)
                // Under the top row, down to above the foot: the gutters by
                // the window's edge and before the card, the column's own
                // ground, clear of the rows.
                let band = (top: Shared.prefs.defaultLayout.strip, bottom: Self.height - 60)
                let ground = CGPoint(x: Self.width - 2, y: band.bottom)
                for x in [1, Self.width - gutter + 1] {
                    let strip = CGRect(x: x, y: band.top, width: gutter - 2, height: band.bottom - band.top)
                    XCTAssertEqual(stray(rep, in: strip, ground: ground), 0, "\(what): drawn in the gutter at x \(x)")
                }
            }
        }
    }
}
