import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The column drawn mid-swipe from the first profile's last space toward the
/// next profile's first, with profiles in one window, in a borderless
/// window never ordered in: the next profile's rows come in beside these
/// (#494), where the column stood empty. LUN_PICTURES keeps the pictures.
@MainActor
final class OneWindowSwipeDrawnTests: XCTestCase {
    private var browsers: [Browser] = []
    private var windows: [NSWindow] = []
    private var activationPolicy: NSApplication.ActivationPolicy?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers.reversed() where Browsers.all.contains(where: { $0 === browser }) { Browsers.discard(browser) }
        if let activationPolicy { NSApp.setActivationPolicy(activationPolicy) }
        windows.removeAll()
        browsers.removeAll()
        try await Task.sleep(for: .milliseconds(200))
        try await super.tearDown()
    }

    private func fill(_ browser: Browser, _ titles: [String]) throws {
        for title in titles {
            if browser.tabs.last?.isBlank == false { browser.newTab() }
            let tab = try XCTUnwrap(browser.tabs.last)
            tab.restore(url: try XCTUnwrap(URL(string: "https://\(title.filter(\.isLetter).lowercased()).example/")), title: title)
        }
    }

    func testTheNextProfilesRowsComeInBeside() async throws {
        _ = NSApplication.shared
        activationPolicy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.prohibited)
        let profile = Profiles.shared.add(named: "Work")
        addTeardownBlock { Profiles.shared.delete(profile.id) }
        let prefs = Shared.prefs
        let previous = (prefs.profilesInOneWindow, prefs.usesSpaces, prefs.defaultSidebar, prefs.sideWidth)
        addTeardownBlock { (prefs.profilesInOneWindow, prefs.usesSpaces, prefs.defaultSidebar, prefs.sideWidth) = previous }
        prefs.profilesInOneWindow = true
        prefs.usesSpaces = true
        prefs.defaultSidebar = true
        prefs.sideWidth = Metrics.side

        let first = Browser(record: WindowRecord(space: Space.firstID))
        first.tucked = true
        Browsers.open(first, frame: NSRect(x: -20_000, y: -20_000, width: 1000, height: 600))
        browsers.append(first)
        first.tucked = false
        first.switchSpace(to: try XCTUnwrap(first.spaces.last).id)
        try fill(first, ["Inbox", "Calendar", "Recipes", "Weather"])
        let next = Browsers.sibling(of: first, in: profile.id, at: profile.home)
        browsers.append(next)
        try fill(next, ["Roadmap", "Design review", "Release notes", "Standup"])

        // A third of the way across, the fingers still on the trackpad.
        let width = Metrics.side
        first.spaceSwipe = -width / 3
        defer { first.spaceSwipe = 0 }
        for dark in [false, true] {
            let host = NSHostingView(rootView: SideBar(browser: first, prefs: first.prefs).frame(width: width, height: 420))
            host.frame = NSRect(x: 0, y: 0, width: width, height: 420)
            let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.backgroundColor = dark ? NSColor(white: 0.14, alpha: 1) : NSColor(white: 0.93, alpha: 1)
            window.contentView = host
            windows.append(window)
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(500))
            host.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            if let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
               let png = rep.representation(using: .png, properties: [:]) {
                try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("profile-swipe-\(dark ? "dark" : "light").png"))
            }
            XCTAssertFalse(window.isVisible, "never ordered in")
        }
    }
}
