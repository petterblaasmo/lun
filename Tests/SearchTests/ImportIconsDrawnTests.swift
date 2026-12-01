import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The Welcome's bring-over page and Bring Things Over, drawn light and
/// dark with made-up profiles for Arc, Dia, Chrome and Safari in the test
/// world's own Import folder (Chromium.base), so the browsers are found as
/// they would be: their icons are the apps' own where those are on this
/// Mac. Zen's data is here and its app isn't, so it wears its letter.
/// LUN_PICTURES keeps the pictures.
@MainActor
final class ImportIconsDrawnTests: XCTestCase {
    private var windows: [NSWindow] = []
    private var browsers: [Browser] = []
    private var made: [URL] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        try await super.setUp()
        let base = Chromium.base
        for folder in ["Arc/User Data", "Dia/User Data", "Google/Chrome"] {
            let profile = base.appendingPathComponent(folder).appendingPathComponent("Default", isDirectory: true)
            try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
            let roots: [String: Any] = ["roots": ["bookmark_bar": ["children": [["type": "url", "name": "Fjords", "url": "https://fjords.example/"]]],
                                                  "other": ["children": [] as [Any]], "synced": ["children": [] as [Any]]]]
            try JSONSerialization.data(withJSONObject: roots).write(to: profile.appendingPathComponent("Bookmarks"))
            made.append(base.appendingPathComponent(folder.components(separatedBy: "/")[0]))
        }
        let safari = base.appendingPathComponent("Safari", isDirectory: true)
        try FileManager.default.createDirectory(at: safari, withIntermediateDirectories: true)
        let marks: [String: Any] = ["WebBookmarkType": "WebBookmarkTypeList", "Children": [] as [Any]]
        try PropertyListSerialization.data(fromPropertyList: marks, format: .binary, options: 0)
            .write(to: safari.appendingPathComponent("Bookmarks.plist"))
        made.append(safari)
        let zen = base.appendingPathComponent("zen/Profiles/abc.Default", isDirectory: true)
        try FileManager.default.createDirectory(at: zen, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: zen.appendingPathComponent("places.sqlite").path, contents: Data())
        made.append(base.appendingPathComponent("zen"))
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.closeAll() }
        windows.removeAll()
        browsers.removeAll()
        for folder in made { try? FileManager.default.removeItem(at: folder) }
        made.removeAll()
        try await Task.sleep(for: .milliseconds(200))
        try await super.tearDown()
    }

    func testTheBrowsersAreFoundUnderTheirIcons() {
        let found = ImportSource.installed().map(\.name)
        XCTAssertEqual(Set(found), ["Arc", "Dia", "Chrome", "Safari", "Zen"])
        for source in ImportSource.installed() where source.name != "Zen" {
            let onThisMac = source.bundleIDs.contains { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
            guard onThisMac else { continue }
            guard case .app = source.icon else { return XCTFail("\(source.name) is on this Mac and has no icon") }
        }
    }

    func testTheWelcomesBringOverPage() async throws {
        let browser = makeBrowser()
        try await draw("welcome-bring", size: NSSize(width: 760, height: 680)) {
            WelcomePanel(browser: browser, prefs: browser.prefs, startPage: 1)
        }
    }

    func testBringThingsOver() async throws {
        let browser = makeBrowser()
        try await draw("import-page", size: NSSize(width: 900, height: 820)) {
            ImportPanel(browser: browser)
        }
    }

    private func makeBrowser() -> Browser {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        return browser
    }

    private func draw(_ name: String, size: NSSize, _ view: () -> some View) async throws {
        for dark in [false, true] {
            let host = NSHostingView(rootView: view().frame(width: size.width, height: size.height).background(Palette.ground))
            host.frame = NSRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: size),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = host
            window.orderFrontRegardless()
            windows.append(window)
            try await Task.sleep(for: .milliseconds(1200))
            host.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            XCTAssertGreaterThan(rep.size.width, 0)
            guard let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
                  let png = rep.representation(using: .png, properties: [:]) else { continue }
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        }
    }
}
