import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The card after an update drawn off screen, light and dark, on the
/// scrim it opens over: in a borderless window far off every screen.
/// LUN_PICTURES keeps the pictures.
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

    func testTheCardDraws() async throws {
        let release = try XCTUnwrap(WhatsNew.releases.first)
        try await draw(named ?? "whats-new") {
            WhatsNewCard(release: release, prefs: Shared.prefs, close: {}, notes: {})
        }
    }

    /// Every change: the panel "Every change" and Settings › About open.
    func testTheNotesDraw() async throws {
        try await draw(named.map { "\($0)-notes" } ?? "notes") { ReleaseNotesPanel {} }
    }

    private var named: String? { ProcessInfo.processInfo.environment["LUN_PICTURES_NAME"] }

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
            try await Task.sleep(for: .milliseconds(600))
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
