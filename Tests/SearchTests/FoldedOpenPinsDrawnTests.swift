import AppKit
import SwiftUI
import XCTest
@testable import Search

/// #461: the column drawn with a folded pin folder holding four pins, two
/// of them open, in a borderless window never ordered in. The open two stay
/// under the folder; the two at rest fold away. LUN_PICTURES keeps the
/// pictures.
@MainActor
final class FoldedOpenPinsDrawnTests: XCTestCase {
    private var browsers: [Browser] = []
    private var windows: [NSWindow] = []
    private var restorePreferences: (() -> Void)?
    private var activationPolicy: NSApplication.ActivationPolicy?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers {
            PinFolders.set(browser.spaceID, [], from: nil)
            for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
            browser.closeAll()
            Session.write(now: true, space: browser.spaceID, Session.Shape(tabs: [], active: 0))
        }
        restorePreferences?()
        if let activationPolicy { NSApp.setActivationPolicy(activationPolicy) }
        windows.removeAll()
        browsers.removeAll()
        try await Task.sleep(for: .milliseconds(200))
        try await super.tearDown()
    }

    private func makeBrowser() -> Browser {
        _ = NSApplication.shared
        activationPolicy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let previous = (prefs.defaultSidebar, prefs.usesTabGroups, prefs.splitView, prefs.listsPins, prefs.pinFolders, prefs.sharesPins,
                        prefs.sideWidth)
        restorePreferences = {
            (prefs.defaultSidebar, prefs.usesTabGroups, prefs.splitView, prefs.listsPins, prefs.pinFolders, prefs.sharesPins,
             prefs.sideWidth) = previous
        }
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.prefs.defaultSidebar = true
        browser.prefs.addressLine = false
        browser.prefs.usesTabGroups = true
        browser.prefs.splitView = false
        browser.prefs.listsPins = true
        browser.prefs.pinFolders = true
        browser.prefs.sharesPins = false
        browser.prefs.sideWidth = Metrics.side
        return browser
    }

    private func draw(_ browser: Browser, dark: Bool, name: String) async throws {
        let width = Metrics.side, height: CGFloat = 360
        SideBar.drawnPinFrames = [:]
        SideBar.drawnPinLines = []
        let host = NSHostingView(rootView: SideBar(browser: browser, prefs: browser.prefs).frame(width: width, height: height))
        host.frame = NSRect(x: 0, y: 0, width: width, height: height)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        windows.append(window)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(500))
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        if let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
           let png = rep.representation(using: .png, properties: [:]) {
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        }
        XCTAssertFalse(window.isVisible, "never ordered in")
    }

    func testAFoldedFolderKeepsItsOpenPinsUnderIt() async throws {
        let browser = makeBrowser()
        PinFolders.set(browser.spaceID, [], from: nil)
        for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
        let work = try XCTUnwrap(browser.newPinFolder(named: "Work", rename: false))
        var pins: [Search.Tab] = []
        for page in ["Roadmap", "Inbox", "Design review", "Budget"] {
            if browser.tabs.last?.isBlank == false { browser.newTab() }
            let tab = try XCTUnwrap(browser.tabs.last)
            tab.restore(url: try XCTUnwrap(URL(string: "https://\(page.filter(\.isLetter).lowercased()).example/")), title: page)
            browser.pin(tab, listed: true)
            browser.movePin(tab, into: work)
            pins.append(tab)
        }
        // Inbox and Budget opened, then a tab outside the folder in front.
        browser.select(pins[1])
        browser.select(pins[3])
        browser.newTab()
        XCTAssertFalse(pins[1].asleep)
        XCTAssertFalse(pins[3].asleep)
        XCTAssertTrue(pins[0].asleep)
        browser.setPinFolderFolded(work, true)
        for dark in [false, true] {
            try await draw(browser, dark: dark, name: "folded-open-pins")
            let drawn = SideBar.drawnPinLines.map { "\($0[0]) \($0[1]) \($0[2])" }
            XCTAssertEqual(drawn, ["folder 0 Work", "pin 1 Inbox", "pin 1 Budget"])
        }
    }
}
