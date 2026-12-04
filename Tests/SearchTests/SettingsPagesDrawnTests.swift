import AppKit
import SwiftUI
import XCTest
@testable import Search

/// Every page of Settings that holds settings, drawn whole in a tall
/// window, light and dark: what each page asks of someone, all of it at
/// once. In a borderless window far off every screen. LUN_PICTURES keeps
/// the pictures, one per page and look.
@MainActor
final class SettingsPagesDrawnTests: XCTestCase {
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

    /// Tall enough for the longest page, so nothing is below the fold.
    private static let height: CGFloat = 2000

    private func draw(_ page: SettingsPanel.Page, dark: Bool, spaces: Bool = true) async throws -> NSBitmapImageRep {
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.prefs.usesSpaces = spaces
        browser.prefs.glass = false
        browser.prefs.defaultSidebar = true
        browser.prefs.sideHides = false
        browser.folded = false
        browser.welcoming = false
        browser.newsShowing = false
        let aurora = try XCTUnwrap(SpaceGradient.presets.firstIndex { $0.name == "Aurora" })
        browser.chooseLook(browser.space.id, dark ? .colour(1) : .preset(aurora))
        browser.tabs.last?.restore(url: URL(string: "about:blank#fjords")!, title: "Seven fjords worth the ferry")
        browser.show(InternalPage(.settings, page.rawValue))

        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 1180, height: Self.height),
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
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(page.rawValue)\(spaces ? "" : "-no-spaces")-\(dark ? "dark" : "light").png"))
        }
        return rep
    }

    func testEveryPageLightAndDark() async throws {
        _ = NSApplication.shared
        let prefs = Shared.prefs
        let was = (prefs.usesSpaces, prefs.glass, prefs.defaultSidebar, prefs.sideHides)
        defer { (prefs.usesSpaces, prefs.glass, prefs.defaultSidebar, prefs.sideHides) = was }
        for page in [SettingsPanel.Page.general, .appearance, .tabs, .browsing, .privacy, .about] {
            for dark in [false, true] {
                let rep = try await draw(page, dark: dark)
                XCTAssertGreaterThan(rep.size.width, 0, page.rawValue)
            }
        }
    }

    /// Appearance with Spaces off: the colour card is there, for the
    /// window's one space.
    func testAppearanceWithSpacesOff() async throws {
        _ = NSApplication.shared
        let prefs = Shared.prefs
        let was = (prefs.usesSpaces, prefs.glass, prefs.defaultSidebar, prefs.sideHides)
        defer { (prefs.usesSpaces, prefs.glass, prefs.defaultSidebar, prefs.sideHides) = was }
        let rep = try await draw(.appearance, dark: false, spaces: false)
        XCTAssertGreaterThan(rep.size.width, 0)
        XCTAssertFalse(prefs.usesSpaces)
        XCTAssertTrue(SettingsIndex.applies(try XCTUnwrap(SettingsIndex.item(SettingsPanel.spaceColour)), prefs.defaultLayout))
    }
}
