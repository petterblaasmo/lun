import AppKit
import SwiftUI
import XCTest
@testable import Search

/// Help › Lun for iPhone…'s card drawn off screen, light and dark, on the
/// scrim it opens over: in a borderless window far off every screen.
/// LUN_PICTURES keeps the pictures.
@MainActor
final class IPhoneAskDrawnTests: XCTestCase {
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

    /// The field and its button are there whatever the switch and the
    /// network say: the card was once its fine print and "Not now" alone.
    func testTheCardDraws() async throws {
        try await draw("iphone-card", field: true) { IPhoneAskCard(close: {}) }
        try await draw("iphone-card-typed", field: true) { IPhoneAskCard(close: {}, email: "you@icloud.com") }
        try await draw("iphone-card-failed", field: true) { IPhoneAskCard(close: {}, start: .failed(.unreachable), email: "you@icloud.com") }
        try await draw("iphone-card-joined", field: false) { IPhoneAskCard(close: {}, start: .done) }
    }

    private func fields(in view: NSView) -> Int {
        (view is NSTextField && (view as? NSTextField)?.isEditable == true ? 1 : 0) + view.subviews.reduce(0) { $0 + fields(in: $1) }
    }

    private func draw(_ name: String, field: Bool, _ view: () -> some View) async throws {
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
            XCTAssertEqual(fields(in: host), field ? 1 : 0, "\(name): the email field")
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            guard let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
                  let png = rep.representation(using: .png, properties: [:]) else { continue }
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        }
    }
}
