import AppKit
import SwiftUI
import XCTest
@testable import Search

/// Settings in its tab, drawn in a whole window as it stands: Appearance
/// on a space wearing a gradient in a light window and one wearing a
/// colour in a dark one, then Tabs & Spaces for the rows' icons. In a
/// borderless window far off every screen. LUN_PICTURES keeps the
/// pictures.
@MainActor
final class SettingsLookDrawnTests: XCTestCase {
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

    private func draw(_ browser: Browser, name: String, dark: Bool) async throws -> NSBitmapImageRep {
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 1180, height: 820),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = NSHostingView(rootView: ContentView(browser: browser))
        browser.window = window
        window.orderFrontRegardless()
        windows.append(window)
        try await Task.sleep(for: .milliseconds(900))
        let host = try XCTUnwrap(window.contentView)
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        if let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
           let png = rep.representation(using: .png, properties: [:]) {
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        }
        return rep
    }

    /// A window of one space with spaces on, the tabs down the side, no
    /// glass, wearing `look`, with Settings open at `page`.
    private func window(wearing look: SpaceLookChoice, at page: SettingsPanel.Page) -> Browser {
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.prefs.usesSpaces = true
        browser.prefs.glass = false
        browser.prefs.sidebar = true
        browser.prefs.addressLine = false
        browser.prefs.sideHides = false
        browser.folded = false
        browser.welcoming = false
        browser.newsShowing = false
        browser.chooseLook(browser.space.id, look)
        // Every page opens on its first rows, as for someone new to it.
        Store.settings.removeObject(forKey: SettingsPanel.moreKey)
        browser.tabs.last?.restore(url: URL(string: "about:blank#fjords")!, title: "Seven fjords worth the ferry")
        browser.show(InternalPage(.settings, page.rawValue))
        return browser
    }

    func testAppearanceOnAGradientAndOnAColour() async throws {
        _ = NSApplication.shared
        let was = (Shared.prefs.usesSpaces, Shared.prefs.glass, Shared.prefs.sidebar, Shared.prefs.addressLine, Shared.prefs.sideHides)
        defer {
            (Shared.prefs.usesSpaces, Shared.prefs.glass, Shared.prefs.sidebar, Shared.prefs.addressLine, Shared.prefs.sideHides) = was
        }
        let aurora = try XCTUnwrap(SpaceGradient.presets.firstIndex { $0.name == "Aurora" })
        let light = window(wearing: .preset(aurora), at: .appearance)
        XCTAssertEqual(light.settingsPage, .appearance)
        let one = try await draw(light, name: "settings-appearance", dark: false)
        XCTAssertGreaterThan(one.size.width, 0)

        let dark = window(wearing: .colour(1), at: .appearance)
        let two = try await draw(dark, name: "settings-appearance", dark: true)
        XCTAssertGreaterThan(two.size.width, 0)
    }

    func testTabsAndSpacesShowsEachRowsIcon() async throws {
        _ = NSApplication.shared
        let was = (Shared.prefs.usesSpaces, Shared.prefs.glass, Shared.prefs.sidebar, Shared.prefs.addressLine, Shared.prefs.sideHides)
        defer {
            (Shared.prefs.usesSpaces, Shared.prefs.glass, Shared.prefs.sidebar, Shared.prefs.addressLine, Shared.prefs.sideHides) = was
        }
        let aurora = try XCTUnwrap(SpaceGradient.presets.firstIndex { $0.name == "Aurora" })
        let light = window(wearing: .preset(aurora), at: .tabs)
        XCTAssertEqual(light.settingsPage, .tabs)
        _ = try await draw(light, name: "settings-tabs", dark: false)
        let dark = window(wearing: .colour(1), at: .tabs)
        _ = try await draw(dark, name: "settings-tabs", dark: true)
    }

    /// Where a row's words start, past its icon, is where what goes under
    /// them starts too, in every row alike.
    func testWordsStartPastTheIcon() {
        XCTAssertEqual(SettingsPanel.textInset, 16 + SettingsPanel.iconColumn + SettingsPanel.iconGap)
        XCTAssertEqual(SettingsIndex.item(SettingsPanel.spaceColour)?.page, .appearance)
    }
}
