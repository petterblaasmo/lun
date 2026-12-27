import AppKit
import SwiftUI
import XCTest
@testable import Search

/// A Settings tab gone away from and back to opens where it was read
/// (#488): only the tab on screen is drawn, so the panel is made again on
/// the way back, as here. Drawn in a borderless window far off every
/// screen, light and dark. LUN_PICTURES keeps the pictures.
@MainActor
final class SettingsKeepsScrollTests: XCTestCase {
    private var browsers: [Browser] = []
    private var windows: [NSWindow] = []
    private let width: CGFloat = 960
    /// Low enough for General, seven rows, to have somewhere to scroll.
    private let height: CGFloat = 460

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

    private func browser() -> Browser {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        return browser
    }

    /// The panel as a tab draws it, in a window of its own, left up.
    private func show(_ browser: Browser, tab: UUID, dark: Bool) async throws -> NSHostingView<AnyView> {
        let host = NSHostingView(rootView: AnyView(
            SettingsPanel(browser: browser, prefs: browser.prefs, asked: "general", tabID: tab)
                .environment(\.asTab, true)
                .environment(\.locale, Locale(languageCode: .english, languageRegion: Locale.current.region))
                .frame(width: width, height: height)
                .background(Palette.ground)))
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: width, height: height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.orderFrontRegardless()
        windows.append(window)
        try await Task.sleep(for: .milliseconds(700))
        host.layoutSubtreeIfNeeded()
        XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "never on a screen")
        return host
    }

    private func picture(_ host: NSView, _ name: String, dark: Bool) throws -> NSBitmapImageRep {
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        if let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
           let png = rep.representation(using: .png, properties: [:]) {
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        }
        return rep
    }

    /// The section's scroll view: the tallest one, the rail being short.
    private func scroller(in view: NSView) -> NSScrollView? {
        var all: [NSScrollView] = []
        func walk(_ view: NSView) {
            if let scroll = view as? NSScrollView { all.append(scroll) }
            view.subviews.forEach(walk)
        }
        walk(view)
        return all.max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }
    }

    /// Pixels that differ between two pictures of the same size, every
    /// other one looked at.
    private func differ(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep) -> Int {
        var count = 0
        for y in stride(from: 0, to: min(a.pixelsHigh, b.pixelsHigh), by: 2) {
            for x in stride(from: 0, to: min(a.pixelsWide, b.pixelsWide), by: 2) {
                guard let p = a.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                      let q = b.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if abs(p.redComponent - q.redComponent) + abs(p.greenComponent - q.greenComponent) > 0.06 { count += 1 }
            }
        }
        return count
    }

    func testAComeBackSettingsTabOpensWhereItWasRead() async throws {
        guard #available(macOS 15, *) else { throw XCTSkip("macOS 15 says where a scroll view is") }
        for dark in [false, true] {
            let browser = browser()
            let tab = UUID()
            let first = try await show(browser, tab: tab, dark: dark)
            let top = try picture(first, "settings-scroll-top", dark: dark)
            let scroll = try XCTUnwrap(scroller(in: first))
            // Halfway down: past the end, the rows would be drawn where
            // no scroll could leave them.
            let most = (scroll.documentView?.frame.height ?? 0) - scroll.contentView.bounds.height
            XCTAssertGreaterThan(most, 80, "General is taller than the window")
            let y = (most / 2).rounded()
            scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(scroll.contentView)
            try await Task.sleep(for: .milliseconds(400))
            let read = try picture(first, "settings-scroll-read", dark: dark)
            let kept = try XCTUnwrap(browser.settingsScrolls[tab]?[SettingsPanel.Page.general.rawValue], "the place is kept")
            XCTAssertEqual(kept, y, accuracy: 2)

            // Another tab: the panel goes. Back to this one: made again.
            first.window?.contentView = nil
            let again = try await show(browser, tab: tab, dark: dark)
            let back = try picture(again, "settings-scroll-back", dark: dark)
            XCTAssertGreaterThan(differ(top, read), 1_000, "\(dark ? "dark" : "light"): scrolling moved the rows")
            XCTAssertLessThan(differ(read, back), differ(top, read) / 10, "\(dark ? "dark" : "light"): it opens where it was read")

            // A section picked from the rail opens at its top, as before.
            browser.settingsScrolls[tab]?[SettingsPanel.Page.general.rawValue] = nil
            again.window?.contentView = nil
            let fresh = try await show(browser, tab: tab, dark: dark)
            XCTAssertLessThan(differ(top, try picture(fresh, "settings-scroll-fresh", dark: dark)), differ(top, read) / 10)
        }
    }
}
