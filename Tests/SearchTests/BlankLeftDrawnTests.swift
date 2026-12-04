import AppKit
import SwiftUI
import XCTest
@testable import Search

/// ⌘T, then another tab clicked: the column no longer keeps a second "New
/// Tab" row above the "+ New Tab" one. Drawn off every screen, light and
/// dark; LUN_PICTURES=<folder> keeps the pictures.
@MainActor
final class BlankLeftDrawnTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private var browser: Browser!
    private var was = (floating: false, sidebar: false)

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        browser = Browser(record: WindowRecord())
        browser.welcoming = false
        let prefs = browser.prefs
        was = (prefs.floatingNewTab, prefs.defaultSidebar)
        prefs.floatingNewTab = false
        prefs.defaultSidebar = true
        for word in ["Dashboard", "Trappers"] {
            if browser.tabs.last?.isBlank == false { browser.newTab() }
            browser.tabs.last?.restore(url: URL(string: "https://\(word.lowercased()).example/")!, title: word)
        }
    }

    override func tearDown() async throws {
        (browser.prefs.floatingNewTab, browser.prefs.defaultSidebar) = was
        browser.closeAll()
        browser = nil
    }

    func testTheColumnAfterANewTabIsLeft() async throws {
        browser.newTab()
        XCTAssertEqual(browser.active?.isBlank, true)
        browser.select(try XCTUnwrap(browser.tabs.first { $0.title == "Dashboard" }))
        try await Task.sleep(for: .milliseconds(100))
        for dark in [false, true] {
            _ = try await picture(dark: dark, name: "blank-left")
        }
        XCTAssertFalse(browser.tabs.contains(where: \.isBlank), "no empty tab left behind")
    }

    private func picture(dark: Bool, name: String) async throws -> NSBitmapImageRep {
        let host = NSHostingView(rootView: SideBar(browser: browser, prefs: browser.prefs))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = NSRect(x: 0, y: 0, width: browser.layout.columnWidth, height: 360)
        for _ in 0..<6 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(60))
        }
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        if let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
           let png = rep.representation(using: .png, properties: [:]) {
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        }
        return rep
    }
}
