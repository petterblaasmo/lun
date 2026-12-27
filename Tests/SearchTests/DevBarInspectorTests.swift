import AppKit
import SwiftUI
import WebKit
import XCTest
@testable import Search

/// The hammer in the developer mode bar opens what ⌥⌘I does, and says so: a
/// developer tools package's tools while one takes the key, Web Inspector
/// otherwise. It opened Web Inspector whatever was installed (issue 1742).
/// Headless: a window off screen, never shown. The package is a listing
/// with no code behind it, so asked to open it says its files are missing.
@MainActor
final class DevBarInspectorTests: XCTestCase {
    private static let id = "hammer-test"
    private var packages: DevToolsPackages { .shared }

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
    }

    override func tearDown() async throws {
        packages.remove(Self.id)
        // No test before or after this one has a package installed.
        try? FileManager.default.removeItem(at: DevToolsPackages.folder)
        try await super.tearDown()
    }

    func testTheHammerOpensThePackageThatTakesTheKey() async throws {
        try installListing(menu: [["id": "devtools", "title": "Developer Tools"]])
        XCTAssertEqual(packages.takenKeys["devtools"], "view.inspector")
        let (browser, tab, window) = try await bar()
        defer { window.close(); browser.closeAll() }

        try await pressHammer(in: window)
        XCTAssertEqual(packages.states[Self.id], .failed("The package's files are missing."), "the package was asked")
        XCTAssertFalse(Self.inspecting(tab.web), "WebKit's inspector was not")
    }

    func testTheHammerIsNamedForWhatItOpens() throws {
        XCTAssertNil(packages.primary)
        XCTAssertEqual(packages.inspectorTitle, "Web Inspector", "nothing installed")
        try installListing(menu: [["id": "lighthouse", "title": "Lighthouse"]])
        XCTAssertEqual(packages.inspectorTitle, "Web Inspector", "a package that leaves the key to Web Inspector")
        try installListing(menu: [["id": "devtools", "title": "Developer Tools"]])
        XCTAssertEqual(packages.inspectorTitle, "Developer Tools")
        packages.remove(Self.id)
        XCTAssertEqual(packages.inspectorTitle, "Web Inspector", "removed again")
    }

    // MARK: - helpers

    /// A package's folder as an install leaves it, but for the code.
    private func installListing(menu: [[String: String]]) throws {
        // Taken out first, which also has the folder read again.
        packages.remove(Self.id)
        let folder = DevToolsPackages.folder.appendingPathComponent("\(Self.id)/1", isDirectory: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Test.bundle"), withIntermediateDirectories: true)
        let listing: [String: Any] = [
            "id": Self.id, "name": "Test Tools", "summary": "For a test", "version": 1, "url": "https://example.com/test.zip",
            "sha256": String(repeating: "0", count: 64), "binary": String(repeating: "0", count: 64), "size": 1, "api": 1,
            "menu": menu,
        ]
        try JSONSerialization.data(withJSONObject: listing).write(to: folder.appendingPathComponent("package.json"))
    }

    private static let size = NSSize(width: 900, height: DevStatusLine.height)

    /// The bar under a page, in a window of its own.
    private func bar() async throws -> (Browser, Search.Tab, NSWindow) {
        let browser = Browser(record: WindowRecord())
        browser.welcoming = false
        let tab = browser.tabs[0]
        tab.restore(url: URL(string: "about:blank#page")!, title: "Page")
        browser.select(tab)
        _ = tab.web
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: Self.size),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: DevStatusLine(browser: browser, tab: tab, viewport: .zero)
            .frame(width: Self.size.width, height: Self.size.height))
        window.orderFrontRegardless()
        XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "never on a screen")
        try await Task.sleep(for: .milliseconds(300))
        return (browser, tab, window)
    }

    /// The first of the three buttons at the bar's end, 22 points each and 2
    /// apart, 6 points from its edge.
    private func pressHammer(in window: NSWindow) async throws {
        let at = NSPoint(x: Self.size.width - 6 - 24 * 2 - 11, y: Self.size.height / 2)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            NSApp.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: type == .leftMouseUp ? 0 : 1)))
            try await Task.sleep(for: .milliseconds(30))
        }
        try await Task.sleep(for: .milliseconds(300))
    }

    private static func inspecting(_ web: WKWebView) -> Bool { DeveloperInspectorLink(web)?.visible ?? false }
}
