import AppKit
import SwiftUI
import XCTest
@testable import Search

/// Show All Tabs (#513): the switcher's grid with every open tab, up with
/// no key held, until a card is taken or it is put away. The grid drawn in
/// a borderless window far off every screen; LUN_PICTURES keeps the
/// pictures.
@MainActor
final class ShowAllTabsTests: XCTestCase {
    private var windows: [NSWindow] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        windows.removeAll()
        try await Task.sleep(for: .milliseconds(200))
        try await super.tearDown()
    }

    func testEveryTabIsACardInTheRowsOrderOnTheTabYouAreOn() {
        let switcher = TabSwitcher()
        let ids = (0..<14).map { _ in UUID() }
        switcher.showAll(row: ids, current: ids[6])
        XCTAssertTrue(switcher.visible, "up at once")
        XCTAssertTrue(switcher.overview)
        XCTAssertEqual(switcher.candidates, ids, "all fourteen, not ⌃Tab's ten")
        XCTAssertEqual(switcher.selectedID, ids[6])
        // Down walks every row, not only the first two.
        switcher.move(.down)
        XCTAssertEqual(switcher.selectedID, ids[11])
        switcher.move(.down)
        XCTAssertEqual(switcher.selectedID, ids[11], "the last row: nowhere further")
        switcher.move(.up)
        switcher.move(.up)
        XCTAssertEqual(switcher.selectedID, ids[1])
        XCTAssertEqual(switcher.finish(), ids[1])
        XCTAssertFalse(switcher.visible)
        XCTAssertFalse(switcher.overview)
    }

    func testOneTabIsStillShown() {
        let switcher = TabSwitcher()
        let id = UUID()
        switcher.showAll(row: [id], current: id)
        XCTAssertTrue(switcher.visible)
        switcher.cancel()
        XCTAssertFalse(switcher.overview)
    }

    /// Through a window's keys: the arrows walk, Return takes the card, and
    /// the key again or Escape puts it away. A pin put down has no card.
    func testTheKeysWalkItAndTakeTheTab() async throws {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        browser.welcoming = false
        var made: [Search.Tab] = []
        for number in 1...12 {
            if number > 1 { browser.newTab() }
            let tab = try XCTUnwrap(browser.tabs.last)
            tab.restore(url: try XCTUnwrap(URL(string: "about:blank#\(number)")), title: "Tab \(number)")
            made.append(tab)
        }
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 900, height: 600),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ContentView(browser: browser))
        window.orderFrontRegardless()
        defer {
            ContentView.forget(browser)
            window.contentView = nil
            window.close()
            browser.closeAll()
        }
        for _ in 0..<150 where ContentView.keyHooks[ObjectIdentifier(browser)] == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        let take = try XCTUnwrap(ContentView.keyHooks[ObjectIdentifier(browser)])
        browser.select(made[0])
        let switcher = browser.tabSwitcher
        browser.showAllTabs()
        XCTAssertTrue(switcher.overview)
        XCTAssertTrue(Set(switcher.candidates).isSuperset(of: made.map(\.id)), "every tab, past ten")
        XCTAssertEqual(switcher.selectedID, made[0].id)

        func event(_ code: UInt16, _ characters: String, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
        }
        func key(_ code: UInt16, _ characters: String, flags: NSEvent.ModifierFlags = []) throws {
            XCTAssertNil(take(try event(code, characters, flags: flags)), "the key is the grid's")
        }

        let index = try XCTUnwrap(switcher.candidates.firstIndex(of: made[0].id))
        try key(124, "\u{F703}")
        XCTAssertEqual(switcher.selectedID, switcher.candidates[index + 1])
        let picked = try XCTUnwrap(switcher.selectedID)
        try key(36, "\r")
        XCTAssertFalse(switcher.visible, "Return takes the card")
        XCTAssertEqual(browser.activeID, picked)

        browser.showAllTabs()
        try key(53, "\u{1B}")
        XCTAssertFalse(switcher.visible, "Escape puts it away")
        XCTAssertEqual(browser.activeID, picked)
        // ⇧⌘\ is read through the keyboard layout in use, and only one
        // that has \ on that key types it.
        let own = try event(42, "\\", flags: [.command, .shift])
        if KeyCombo(event: own) == ShortcutStore.shared.key(for: "tabs.all") {
            browser.showAllTabs()
            XCTAssertNil(take(own))
            XCTAssertFalse(switcher.visible, "and so does its own key again")
        }
        browser.showAllTabs()
        browser.showAllTabs()
        XCTAssertFalse(switcher.visible, "as does the menu item")

        browser.pin(made[3])
        made[3].rest()
        browser.showAllTabs()
        XCTAssertFalse(switcher.candidates.contains(made[3].id), "a pin put down is no open tab")
        switcher.cancel()
        browser.unpin(made[3])
    }

    // MARK: - drawn

    /// Fourteen tabs, several reading alike, as the issue has them: ⌃Tab's
    /// grid (before: its ten latest) and Show All Tabs (all of them).
    func testTheGridIsDrawnWithEveryTab() async throws {
        _ = NSApplication.shared
        let titles = ["Pull request #412 · lun", "Pull request #418 · lun", "Pull request #421 · lun",
                      "Issue #461 · lun", "Issue #475 · lun", "Issue #513 · lun", "Seven fjords worth the ferry",
                      "Trip budget, West Norway", "Ferry times, Bergen", "Ferry times, Stavanger",
                      "Brown cheese waffles", "Weather · Ålesund", "Weather · Bergen", "Inbox"]
        let hosts = ["github.com", "github.com", "github.com", "github.com", "github.com", "github.com", "visitnorway.com",
                     "docs.google.com", "fjordline.com", "fjordline.com", "nrk.no", "yr.no", "yr.no", "mail.example"]
        for (mode, dark) in [("before", false), ("before", true), ("after", false), ("after", true)] {
            let tabs = zip(titles, hosts).map { title, host in
                let tab = Search.Tab()
                tab.restore(url: URL(string: "https://\(host)/\(title.filter(\.isLetter).lowercased())")!, title: title)
                return tab
            }
            let ids = tabs.map(\.id)
            let switcher = TabSwitcher()
            if mode == "before" {
                switcher.step(row: ids, current: ids[0], backwards: false)
                switcher.step(row: ids, current: ids[0], backwards: false)
            } else {
                switcher.showAll(row: ids, current: ids[0])
            }
            XCTAssertTrue(switcher.visible)
            let overlay = TabSwitcherOverlay(switcher: switcher, tab: { id in tabs.first { $0.id == id } }, current: nil,
                                             pick: { _ in })
            let size = NSSize(width: 960, height: 640)
            let host = NSHostingView(rootView: overlay.frame(width: size.width, height: size.height).background(Palette.ground))
            let window = NSWindow(contentRect: NSRect(origin: CGPoint(x: -20_000, y: -20_000), size: size),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = host
            windows.append(window)
            try await Task.sleep(for: .milliseconds(450))
            host.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            if let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
               let png = rep.representation(using: .png, properties: [:]) {
                try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("all-tabs-\(mode)-\(dark ? "dark" : "light").png"))
            }
            XCTAssertEqual(Set(switcher.cardFrames.keys).count, mode == "before" ? 10 : 14)
            window.contentView = nil
        }
    }
}

extension ShowAllTabsTests {
    /// More rows than the window holds: they scroll, and the grid opens on
    /// the tab you are on, far down the row, in sight.
    func testManyTabsScrollToTheOneYouAreOn() async throws {
        _ = NSApplication.shared
        let tabs = (1...30).map { number in
            let tab = Search.Tab()
            tab.restore(url: URL(string: "https://example.com/\(number)")!, title: "Page \(number)")
            return tab
        }
        let ids = tabs.map(\.id)
        let switcher = TabSwitcher()
        switcher.showAll(row: ids, current: ids[27])
        let overlay = TabSwitcherOverlay(switcher: switcher, tab: { id in tabs.first { $0.id == id } }, current: nil,
                                         pick: { _ in })
        let size = NSSize(width: 960, height: 640)
        let host = NSHostingView(rootView: overlay.frame(width: size.width, height: size.height).background(Palette.ground))
        let window = NSWindow(contentRect: NSRect(origin: CGPoint(x: -20_000, y: -20_000), size: size),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        try await Task.sleep(for: .milliseconds(600))
        host.layoutSubtreeIfNeeded()
        defer { window.contentView = nil; window.close() }
        XCTAssertLessThanOrEqual(switcher.panelFrame.height, size.height, "the panel stays inside the window")
        let picked = try XCTUnwrap(switcher.cardFrames[ids[27]])
        XCTAssertTrue(CGRect(origin: .zero, size: size).contains(picked), "the card you are on is in sight: \(picked)")
        let first = try XCTUnwrap(switcher.cardFrames[ids[0]])
        XCTAssertLessThan(first.minY, 0, "the first rows scrolled past: \(first)")
    }
}
