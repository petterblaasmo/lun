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

    /// A switch, seen through the glass itself: the pane for the tab picked
    /// is at its row from the start, never at one between, and the last
    /// tab's is taken away. One pane is left, on the row.
    func testTheGlassDoesNotCrossTheRowsBetween() async throws {
        guard #available(macOS 26, *) else { throw XCTSkip("Liquid Glass is from macOS 26") }
        _ = NSApplication.shared
        let reduce = Motion.testReduceMotion
        Motion.testReduceMotion = false
        defer { Motion.testReduceMotion = reduce }
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.welcoming = false
        browser.newsShowing = false
        browser.prefs.liquidTabs = true
        browser.prefs.defaultSidebar = true
        browser.prefs.glass = false
        for word in ["One", "Two", "Three", "Four", "Five", "Six"] {
            if browser.tabs.last?.isBlank == false { browser.newTab() }
            browser.tabs.last?.restore(url: URL(string: "about:blank#\(word)")!, title: word)
        }
        func row() throws -> CGRect { try XCTUnwrap(SideBar.liveRows[browser.activeID ?? UUID()]) }
        browser.select(try XCTUnwrap(browser.tabs.first { $0.title == "One" }))
        _ = try await draw(browser, name: "switch-before", dark: true)
        let host = try XCTUnwrap(browser.window?.contentView)
        func panes() -> [CGRect] {
            func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
            return all(host).filter { $0 is NSGlassEffectView && $0.frame.height < 60 }.map { $0.convert($0.bounds, to: host) }
        }
        let from = try row()
        XCTAssertEqual(panes().count, 1)
        browser.select(try XCTUnwrap(browser.tabs.first { $0.title == "Six" }))
        var seen: [CGRect] = []
        var most = 0
        for _ in 0..<60 {
            try await Task.sleep(for: .milliseconds(8))
            let now = panes()
            most = max(most, now.count)
            seen += now
        }
        let to = try row()
        XCTAssertGreaterThan(abs(to.midY - from.midY), 100, "rows apart")
        XCTAssertEqual(most, 2, "the last tab's pane fades as the new one comes")
        for pane in seen {
            let near = min(abs(pane.midY - from.midY), abs(pane.midY - to.midY))
            XCTAssertLessThanOrEqual(near, Motion.lensIn.short + 1, "\(pane) is between \(from) and \(to)")
        }
        let left = panes()
        XCTAssertEqual(left.count, 1)
        XCTAssertEqual(try XCTUnwrap(left.first).midY, to.midY, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(left.first).width, to.width, accuracy: 1)
        print("lens seen:", Set(seen.map { Int($0.midY.rounded()) }).sorted(), "rows:", from.midY, to.midY)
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
