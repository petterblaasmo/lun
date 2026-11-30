import AppKit
import SwiftUI
import XCTest
@testable import Search

/// Clear History's choice of how far back, drawn: the alert the History
/// menu and Settings ask with, and History's own clearing card, in a
/// borderless window far off every screen. LUN_PICTURES keeps the pictures.
@available(macOS 15.4, *)
@MainActor
final class HistoryRangeDrawnTests: XCTestCase {
    private var windows: [NSWindow] = []
    private var browsers: [Browser] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.closeAll() }
        windows.removeAll()
        browsers.removeAll()
        try await Task.sleep(for: .milliseconds(200))
        try await super.tearDown()
    }

    private func keep(_ rep: NSBitmapImageRep, _ name: String, dark: Bool) throws {
        guard let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
              let png = rep.representation(using: .png, properties: [:]) else { return }
        try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
    }

    /// The alert's own ground under what it drew: its window paints that,
    /// not its views, so alone the dark alert is white words on nothing.
    private func grounded(_ rep: NSBitmapImageRep, appearance: NSAppearance?) throws -> NSBitmapImageRep {
        let out = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: rep.pixelsWide, pixelsHigh: rep.pixelsHigh,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        out.size = rep.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: out)
        (appearance ?? NSAppearance.currentDrawing()).performAsCurrentDrawingAppearance {
            NSColor.windowBackgroundColor.setFill()
            NSRect(origin: .zero, size: rep.size).fill()
        }
        rep.draw(in: NSRect(origin: .zero, size: rep.size), from: .zero, operation: .sourceOver,
                 fraction: 1, respectFlipped: false, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
        return out
    }

    func testTheAlertOffersTheFourRangesUnderItsWords() throws {
        _ = NSApplication.shared
        for dark in [false, true] {
            let (alert, popup) = HistoryClearing.made()
            XCTAssertEqual(popup.itemTitles, HistoryRange.allCases.map(\.title))
            XCTAssertEqual(alert.buttons.map(\.title), ["Clear", "Cancel"])
            alert.window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            alert.layout()
            let view = try XCTUnwrap(alert.window.contentView)
            view.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: rep)
            XCTAssertGreaterThan(rep.size.height, 100)
            try keep(grounded(rep, appearance: alert.window.appearance), "clear-history-alert", dark: dark)
        }
    }

    func testHistorysClearingCardHasTheRangeBesideClear() async throws {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.recalling = true
        browser.recallMode = .clearing
        for dark in [false, true] {
            let host = NSHostingView(rootView: HistoryPanel(browser: browser).environment(\.asTab, true)
                .frame(width: 900, height: 440).background(Palette.ground))
            let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 900, height: 440),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = host
            window.orderFrontRegardless()
            windows.append(window)
            try await Task.sleep(for: .milliseconds(500))
            host.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try keep(rep, "history-clearing", dark: dark)
        }
    }
}
