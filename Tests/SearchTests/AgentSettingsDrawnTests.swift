import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The coding agents' rows in Settings, drawn with the switch on: on the
/// page they are on, and found by Find a setting. In a borderless window
/// far off every screen, never activated. LUN_PICTURES keeps the pictures.
@MainActor
final class AgentSettingsDrawnTests: XCTestCase {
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

    private func draw(_ name: String, dark: Bool, found: String? = nil) async throws -> NSBitmapImageRep {
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.prefs.glass = false
        browser.welcoming = false
        browser.newsShowing = false
        let page = SettingsIndex.item("agents")?.page ?? .general
        let host = NSHostingView(rootView: SettingsPanel(browser: browser, prefs: browser.prefs, found: found)
            .environment(\.asTab, true)
            .frame(width: 900, height: 2200)
            .background(Palette.ground))
        browser.settingsPage = page
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 900, height: 2200),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        browser.window = window
        window.orderFrontRegardless()
        windows.append(window)
        try await Task.sleep(for: .milliseconds(900))
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        if let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
           let png = rep.representation(using: .png, properties: [:]) {
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        }
        return rep
    }

    func testTheAgentRowsOnTheirPageAndFound() async throws {
        _ = NSApplication.shared
        let prefs = Shared.prefs
        let was = (prefs.agents, prefs.glass)
        defer { (prefs.agents, prefs.glass) = was }
        prefs.agents = true
        // The helper where an installed Lun keeps it, so the lines are
        // drawn as they are there. Only named: nothing is read or run.
        AgentSetup.helperForTest = URL(fileURLWithPath: "/Applications/Lun.app/Contents/Helpers/lun")
        defer { AgentSetup.helperForTest = nil }
        for dark in [false, true] {
            let page = try await draw("agent-settings", dark: dark)
            XCTAssertGreaterThan(page.size.width, 0)
            let found = try await draw("agent-settings-found", dark: dark, found: "claude")
            XCTAssertGreaterThan(found.size.width, 0)
        }
        // A copy without its helper says so, for whoever has one.
        AgentSetup.helperForTest = nil
        for dark in [false, true] {
            _ = try await draw("agent-settings-no-helper", dark: dark)
        }
    }
}
