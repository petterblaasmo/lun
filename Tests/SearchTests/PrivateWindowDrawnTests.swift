import AppKit
import SwiftUI
import XCTest
@testable import Search

/// ⇧⌘N's private window drawn (#352): private tabs alone, on the private
/// wash, its mark where the space's dot would be. In a borderless window
/// far off every screen. LUN_PICTURES keeps the pictures.
@MainActor
final class PrivateWindowDrawnTests: XCTestCase {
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

    private func draw(_ browser: Browser, name: String, dark: Bool) async throws {
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 1000, height: 560),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = NSHostingView(rootView: ContentView(browser: browser))
        browser.window = window
        window.orderFrontRegardless()
        windows.append(window)
        try await Task.sleep(for: .milliseconds(700))
        let host = try XCTUnwrap(window.contentView)
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
              let png = rep.representation(using: .png, properties: [:]) else { return }
        try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
    }

    private func dressed(_ browser: Browser) {
        browsers.append(browser)
        browser.prefs.defaultSidebar = true
        browser.prefs.addressLine = false
        browser.prefs.sideHides = false
        browser.folded = false
        browser.welcoming = false
        browser.newsShowing = false
    }

    func testAPrivateWindowWearsItsOwnGround() async throws {
        _ = NSApplication.shared
        for dark in [false, true] {
            let browser = Browser(record: WindowRecord(), privately: true)
            dressed(browser)
            browser.tabs.last?.restore(url: URL(string: "about:blank#one")!, title: "Gift ideas")
            browser.newTab()
            browser.tabs.last?.restore(url: URL(string: "about:blank#two")!, title: "Flights to Tromsø")
            XCTAssertTrue(browser.tabs.allSatisfy(\.shy))
            try await draw(browser, name: "private-after", dark: dark)
        }
    }

    /// #728: the home space's pin folders stay out of a private window, as
    /// its pins do. They were drawn there, empty.
    func testAPrivateWindowDrawsNoPinFolders() async throws {
        _ = NSApplication.shared
        let space = Browser(record: WindowRecord()).spaceID
        let before = PinFolders.folders(space)
        defer { PinFolders.set(space, before, from: nil) }
        PinFolders.set(space, [PinFolder(id: UUID(), name: "Work"), PinFolder(id: UUID(), name: "Reading")], from: nil)
        for dark in [false, true] {
            let browser = Browser(record: WindowRecord(), privately: true)
            dressed(browser)
            browser.prefs.listsPins = true
            browser.prefs.pinFolders = true
            browser.tabs.last?.restore(url: URL(string: "about:blank#one")!, title: "Gift ideas")
            XCTAssertFalse(browser.showsPinFolderRows)
            try await draw(browser, name: "private-folders", dark: dark)
        }
    }
}
