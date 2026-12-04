import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The tab in front under its pane of Liquid Glass (LiquidTab.swift), in
/// the column: the pane is as large as the row, never a small grey disc in
/// the middle of it, which is what it shrank to when the row's ground held
/// nothing to give it a size. Drawn in a window far off every screen, light
/// and dark; LUN_PICTURES=<folder> keeps the pictures.
@MainActor
final class LiveGlassDrawnTests: XCTestCase {
    private var windows: [NSWindow] = []
    private var browsers: [Browser] = []
    private var was = (liquid: false, sidebar: false, glass: false, reading: false)

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        let prefs = Shared.prefs
        was = (prefs.liquidTabs, prefs.defaultSidebar, prefs.glass, prefs.showsReading)
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.closeAll() }
        windows.removeAll()
        browsers.removeAll()
        let prefs = Shared.prefs
        (prefs.liquidTabs, prefs.defaultSidebar, prefs.glass, prefs.showsReading) = was
        try await Task.sleep(for: .milliseconds(200))
        try await super.tearDown()
    }

    func testThePaneIsAsLargeAsTheRow() async throws {
        guard LiquidTab.available else { throw XCTSkip("Liquid Glass is from macOS 26") }
        _ = NSApplication.shared
        for dark in [false, true] {
            let browser = Browser(record: WindowRecord())
            browsers.append(browser)
            browser.welcoming = false
            browser.newsShowing = false
            let prefs = browser.prefs
            prefs.liquidTabs = true
            prefs.defaultSidebar = true
            prefs.glass = false
            // Retired at off: the reading fill gave the ground its size.
            prefs.showsReading = false
            for word in ["Dashboard", "Trappers", "Fjords"] {
                if browser.tabs.last?.isBlank == false { browser.newTab() }
                browser.tabs.last?.restore(url: URL(string: "about:blank#\(word)")!, title: word)
            }
            browser.select(try XCTUnwrap(browser.tabs.first { $0.title == "Trappers" }))
            _ = try await draw(browser, name: "live-glass-first", dark: dark)
            browser.select(try XCTUnwrap(browser.tabs.first { $0.title == "Dashboard" }))
            let rep = try await draw(browser, name: "live-glass", dark: dark)
            let row = try XCTUnwrap(SideBar.liveRows[browser.activeID ?? UUID()], "the live row's ground was laid out")
            XCTAssertGreaterThan(row.width, 150, "dark \(dark): the ground is as wide as the row (\(row))")
            XCTAssertGreaterThan(row.height, 20, "dark \(dark): and as tall (\(row))")
            XCTAssertGreaterThan(rep.size.width, 0)
        }
    }

    private func draw(_ browser: Browser, name: String, dark: Bool) async throws -> NSBitmapImageRep {
        let window = windows.first { ($0.contentView as? NSHostingView<ContentView>)?.rootView.browser === browser }
            ?? NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 760, height: 420),
                        styleMask: .borderless, backing: .buffered, defer: false)
        if !windows.contains(window) {
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = NSHostingView(rootView: ContentView(browser: browser))
            browser.window = window
            window.orderFrontRegardless()
            windows.append(window)
        }
        try await Task.sleep(for: .milliseconds(1200))
        let host = try XCTUnwrap(window.contentView)
        host.layoutSubtreeIfNeeded()
        let column = NSRect(x: 0, y: 0, width: min(host.bounds.width, browser.layout.columnWidth + 16), height: host.bounds.height)
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: column))
        host.cacheDisplay(in: column, to: rep)
        if let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
           let png = rep.representation(using: .png, properties: [:]) {
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        }
        return rep
    }
}
