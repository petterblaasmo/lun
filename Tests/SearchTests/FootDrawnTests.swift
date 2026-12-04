import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The column drawn with its foot as Arc's, in a borderless window far off
/// every screen: two spaces, the one in front coloured, a pinned extension
/// with a drawn icon, the address shown and hidden, in light and dark.
/// LUN_PICTURES keeps the pictures.
@MainActor
final class FootDrawnTests: XCTestCase {
    private var browsers: [Browser] = []
    private var windows: [NSWindow] = []
    private var restore: (() -> Void)?

    private static let width: CGFloat = Metrics.side
    private static let height: CGFloat = 520

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.closeAll() }
        if #available(macOS 15.4, *) { Extensions.shared.drawnPins = nil }
        restore?()
        windows.removeAll()
        browsers.removeAll()
        try await Task.sleep(for: .milliseconds(200))
        try await super.tearDown()
    }

    /// A symbol on a colour, standing in for a site's or an extension's icon.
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

    private func picture(_ host: NSView, name: String) async throws -> NSBitmapImageRep {
        try await Task.sleep(for: .milliseconds(600))
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        if let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
           let png = rep.representation(using: .png, properties: [:]) {
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
        return rep
    }

    /// How far the most different pixel in `rect` (points, from the top
    /// left) is from the one at `ground`.
    private func ink(_ rep: NSBitmapImageRep, in rect: CGRect, against ground: CGPoint) -> CGFloat {
        let scale = CGFloat(rep.pixelsWide) / rep.size.width
        guard let base = rep.colorAt(x: Int(ground.x * scale), y: Int(ground.y * scale))?.usingColorSpace(.deviceRGB) else { return 0 }
        var most: CGFloat = 0
        for y in Int(rect.minY * scale)..<Int(rect.maxY * scale) {
            for x in Int(rect.minX * scale)..<Int(rect.maxX * scale) {
                guard let p = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                let red = abs(p.redComponent - base.redComponent)
                let green = abs(p.greenComponent - base.greenComponent)
                let blue = abs(p.blueComponent - base.blueComponent)
                most = max(most, red + green + blue)
            }
        }
        return most
    }

    func testTheFootsEndsAndTheExtensionsUpTop() async throws {
        guard #available(macOS 15.4, *) else { throw XCTSkip("extensions need macOS 15.4") }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let was = (prefs.defaultSidebar, prefs.sideIcons, prefs.usesSpaces, prefs.spaceButtons, prefs.addressLine,
                   prefs.addressPlace, prefs.doorsUp, prefs.alwaysShowsDownloads, prefs.sideWidth)
        let hidden = (prefs.hidesExtensionsDoor, prefs.hidesBookmarksDoor, prefs.favorites, prefs.usesTabGroups, prefs.foldButton)
        restore = {
            (prefs.defaultSidebar, prefs.sideIcons, prefs.usesSpaces, prefs.spaceButtons, prefs.addressLine,
             prefs.addressPlace, prefs.doorsUp, prefs.alwaysShowsDownloads, prefs.sideWidth) = was
            (prefs.hidesExtensionsDoor, prefs.hidesBookmarksDoor, prefs.favorites, prefs.usesTabGroups, prefs.foldButton) = hidden
        }
        prefs.defaultSidebar = true
        prefs.sideIcons = false
        prefs.usesSpaces = true
        prefs.spaceButtons = true
        prefs.addressPlace = .side
        prefs.doorsUp = false
        prefs.alwaysShowsDownloads = true
        prefs.sideWidth = FootDrawnTests.width
        prefs.hidesExtensionsDoor = false
        prefs.hidesBookmarksDoor = false
        prefs.favorites = false
        prefs.usesTabGroups = false
        // Off unless asked for; on, the row right of reload has room for the puzzle alone.
        prefs.foldButton = false

        Extensions.shared.drawnPins = [
            Extensions.Button(id: "drawn.notes", name: "Notes", label: "Notes", icon: icon("pencil", 0.08),
                              badge: "", enabled: true, pinned: true),
        ]

        let browser = Browser(record: WindowRecord())
        browser.leaveFiles()
        browsers.append(browser)
        while browser.spaces.count < 2 { browser.addSpace(named: "Work", icon: "briefcase", colour: 1) }
        if let work = browser.spaces.last, browser.spaceID != work.id { browser.switchSpace(to: work.id) }
        let sites: [(String, String, String, CGFloat)] = [
            ("news", "Morning briefing", "newspaper.fill", 0.02), ("docs", "Project plan", "doc.text.fill", 0.6),
            ("mail", "Inbox", "envelope.fill", 0.58),
        ]
        for (word, title, symbol, hue) in sites {
            if browser.tabs.last?.isBlank == false { browser.newTab() }
            let tab = try XCTUnwrap(browser.tabs.last)
            tab.restore(url: URL(string: "https://\(word).example/")!, title: title)
            tab.icon = icon(symbol, hue)
        }
        if let first = browser.tabs.first { browser.select(first) }

        for dark in [false, true] {
            for address in [true, false] {
                prefs.addressLine = address
                let host = NSHostingView(rootView: SideBar(browser: browser, prefs: prefs)
                    .frame(width: FootDrawnTests.width, height: FootDrawnTests.height))
                let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: FootDrawnTests.width, height: FootDrawnTests.height),
                                      styleMask: .borderless, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                window.contentView = host
                window.orderFrontRegardless()
                XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "never on a screen")
                windows.append(window)
                let name = "foot-address-\(address ? "shown" : "hidden")-\(dark ? "dark" : "light")"
                let rep = try await picture(host, name: name)

                // The foot's doors, 26 tall, 10 over the column's bottom.
                let band = FootDrawnTests.height - 10 - 26
                let ground = CGPoint(x: 70, y: band + 13)
                let lead = ink(rep, in: CGRect(x: 10, y: band + 4, width: 22, height: 18), against: ground)
                let end = ink(rep, in: CGRect(x: FootDrawnTests.width - 32, y: band + 4, width: 22, height: 18), against: ground)
                XCTAssertGreaterThan(lead, 0.3, "\(name): Bookmarks at the leading end")
                XCTAssertGreaterThan(end, 0.3, "\(name): Downloads at the trailing end")
            }
        }
    }
}
