import AppKit
import SwiftUI
import XCTest
@testable import Search

/// A pinned row carried onto the top of a folder's heading and let go, in
/// light and dark, drawn into pictures for looking at by eye (#539): only
/// when PIN_FOLDER_SHOTS names a folder. The column is hosted in a
/// borderless window far off every screen, never activated.
@MainActor
final class PinFolderOrderLooksTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testCarriedAboveAFolderLooks() async throws {
        guard let folder = ProcessInfo.processInfo.environment["PIN_FOLDER_SHOTS"] else { return }
        _ = NSApplication.shared
        let policy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.prohibited)
        defer { NSApp.setActivationPolicy(policy) }
        let prefs = Shared.prefs
        let previous = (prefs.defaultSidebar, prefs.usesTabGroups, prefs.splitView, prefs.listsPins, prefs.pinFolders, prefs.sharesPins)
        defer { (prefs.defaultSidebar, prefs.usesTabGroups, prefs.splitView, prefs.listsPins, prefs.pinFolders, prefs.sharesPins) = previous }
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let browser = Browser(record: WindowRecord())
            browser.prefs.defaultSidebar = true
            browser.prefs.addressLine = false
            browser.prefs.usesTabGroups = false
            browser.prefs.splitView = false
            browser.prefs.listsPins = true
            browser.prefs.pinFolders = true
            browser.prefs.sharesPins = false
            var made: [Search.Tab] = []
            for word in ["one", "two", "three", "four"] {
                if browser.tabs.last?.isBlank == false { browser.newTab() }
                browser.tabs.last?.restore(url: URL(string: "https://\(word).example/")!, title: word)
                if let last = browser.tabs.last { made.append(last) }
            }
            for tab in made { browser.pin(tab, listed: true) }
            browser.newTab()
            let work = try XCTUnwrap(browser.newPinFolder(named: "Work", holding: made[1], rename: false))

            let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: browser.prefs.sideWidth, height: 400),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: appearance)
            window.contentView = NSHostingView(rootView: SideBar(browser: browser, prefs: browser.prefs))
            window.orderFrontRegardless()
            XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "never on a screen")
            SideBar.drawnPinFrames = [:]
            try await Task.sleep(for: .milliseconds(300))
            let origin = try XCTUnwrap(SideBar.drawnPinTop)
            func at(_ y: CGFloat) -> NSPoint { NSPoint(x: 80, y: window.frame.height - (origin + y)) }
            let fourAt = try XCTUnwrap(SideBar.drawnPinFrames[made[3].id]).midY
            let workTop = try XCTUnwrap(SideBar.drawnPinFrames[work]).minY + 3

            try await send(.leftMouseDown, at: at(fourAt), in: window)
            var y = fourAt
            while y > workTop {
                y = max(workTop, y - 6)
                try await send(.leftMouseDragged, at: at(y), in: window)
            }
            try await Task.sleep(for: .milliseconds(350))
            try shoot(window, to: "\(folder)/held-\(name).png")
            try await send(.leftMouseUp, at: at(workTop), in: window)
            try await Task.sleep(for: .milliseconds(400))
            try shoot(window, to: "\(folder)/after-\(name).png")

            window.contentView = nil
            window.close()
            PinFolders.set(browser.spaceID, [], from: nil)
            for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
            browser.closeAll()
            // Nothing of this window's row comes back in the next one.
            Session.write(now: true, space: browser.spaceID, Session.Shape(tabs: [], active: 0))
        }
    }

    private func shoot(_ window: NSWindow, to path: String) throws {
        let view = try XCTUnwrap(window.contentView)
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    private func send(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow) async throws {
        let event = try XCTUnwrap(NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
            pressure: type == .leftMouseUp ? 0 : 1))
        window.sendEvent(event)
        try await Task.sleep(for: .milliseconds(30))
    }
}
