import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The card after an update drawn off screen, light and dark, on the
/// scrim it opens over: in a borderless window far off every screen.
/// LUN_PICTURES keeps the pictures, one pair per version and one in a
/// space wearing Aurora.
@MainActor
final class WhatsNewDrawnTests: XCTestCase {
    private var windows: [NSWindow] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        windows.removeAll()
        try await Task.sleep(for: .milliseconds(200))
        try await super.tearDown()
    }

    /// Every version's card, as ‹ steps to it.
    func testEveryVersionsCardDraws() async throws {
        for release in WhatsNew.releases {
            try await draw("whats-new-\(release.version)") {
                WhatsNewCard(release: release, prefs: Shared.prefs, close: {})
            }
        }
    }

    /// In a window whose space wears a colour: the ground is the column's,
    /// the small word, the pills and the arrows the space's.
    func testTheCardDrawsInTheSpacesColour() async throws {
        _ = NSApplication.shared
        let aurora = try XCTUnwrap(SpaceGradient.presets.first { $0.name == "Aurora" }?.gradient)
        let browser = Browser(record: WindowRecord())
        let was = (browser.prefs.usesSpaces, browser.spaces)
        defer {
            browser.closeAll()
            browser.prefs.usesSpaces = was.0
            browser.spaces = was.1
        }
        browser.prefs.usesSpaces = true
        var space = Space(id: browser.spaceID, name: "Aurora", colour: 2)
        space.gradient = aurora
        space.strength = .rich
        browser.spaces = [space]
        XCTAssertEqual(browser.wash, .gradient(aurora))
        try await draw("whats-new-aurora") {
            WhatsNewCard(release: WhatsNew.releases[0], prefs: browser.prefs, look: browser.wash, browser: browser, close: {})
        }
    }

    private func draw(_ name: String, _ view: () -> some View) async throws {
        _ = NSApplication.shared
        for dark in [false, true] {
            let card = view()
                .padding(48)
                .background(Palette.frame)
            let host = NSHostingView(rootView: card)
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: host.frame.size),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = host
            window.orderFrontRegardless()
            windows.append(window)
            // Long enough for the card's parts to have arrived (Arriving).
            try await Task.sleep(for: .milliseconds(1000))
            host.layoutSubtreeIfNeeded()
            XCTAssertGreaterThan(host.bounds.height, 200)
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            guard let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
                  let png = rep.representation(using: .png, properties: [:]) else { continue }
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        }
    }
}
