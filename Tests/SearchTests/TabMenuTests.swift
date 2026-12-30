import AppKit
import SwiftUI
import XCTest
@testable import Search

/// A tab's right-click menu: short, in groups, with a submenu only where it
/// holds more than one thing, and about the tab clicked, not the one in
/// front. The menu is built, never shown (NSHostingMenu).
@MainActor
final class TabMenuTests: XCTestCase {
    private var browser: Browser!
    private var restorePreferences: (() -> Void)?
    /// Kept while a test reads their items.
    private var menus: [NSMenu] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        // As Lun arrives.
        let prefs = Shared.prefs
        let saved = (prefs.usesSpaces, prefs.usesTabGroups, prefs.splitView, prefs.favorites,
                     prefs.listsPins, prefs.sitesInPanel, prefs.defaultSidebar)
        restorePreferences = {
            (prefs.usesSpaces, prefs.usesTabGroups, prefs.splitView, prefs.favorites,
             prefs.listsPins, prefs.sitesInPanel, prefs.defaultSidebar) = saved
        }
        (prefs.usesSpaces, prefs.usesTabGroups, prefs.splitView, prefs.favorites) = (false, true, true, false)
        (prefs.listsPins, prefs.sitesInPanel, prefs.defaultSidebar) = (true, true, true)
        // Which browsers this Mac has is no matter of the menu's.
        InstalledBrowsers.shared.staged = [("Firefox", "org.mozilla.firefox"), ("Safari", "com.apple.Safari")].map {
            .init(id: $0.1, name: $0.0, path: URL(fileURLWithPath: "/Applications/\($0.0).app"))
        }
        browser = Browser(record: WindowRecord())
        browser.closeAll()
    }

    override func tearDown() async throws {
        menus.removeAll()
        for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
        browser.closeAll()
        browser = nil
        restorePreferences?()
        InstalledBrowsers.shared.staged = nil
        try await super.tearDown()
    }

    // MARK: - what is on it

    func testAnOrdinaryTabsLines() throws {
        guard #available(macOS 14.4, *) else { throw XCTSkip("NSHostingMenu needs macOS 14.4") }
        let tabs = row("a", "b", "c")
        let menu = menu(tabs[1])
        XCTAssertEqual(titles(menu), [
            "Reload", "Duplicate", "Rename", "Pin", "Add to Bookmarks", "Move to", "Open in Split View",
            "Copy", "Share…", "Open in Another Browser", "Site Settings…", "Mute Tab", "Put to Sleep", "Close Tab", "Close More",
        ])
        XCTAssertEqual(try titles(sub("Move to", menu)), ["New Group", "New Window", "Small Window", "Side Panel"])
        XCTAssertEqual(try titles(sub("Copy", menu)), ["Address", "Clean Link", "Markdown Link", "Page as Markdown"])
        XCTAssertEqual(try titles(sub("Close More", menu)), ["Other Tabs", "Tabs Below", "Reopen Closed Tab"])
    }

    /// Whatever the tab is, a submenu holds two things or more, and no
    /// divider stands at an end or beside another.
    func testNoSubmenuOfOneAndNoStrayDivider() throws {
        guard #available(macOS 14.4, *) else { throw XCTSkip("NSHostingMenu needs macOS 14.4") }
        let tabs = row("a", "b", "c", "d", "e")
        browser.addTabGroup(containing: [tabs[1]])
        browser.pin(tabs[2], listed: true)
        browser.showRow(browser.tabs, active: tabs[3].id, splits: [TabSplit(left: tabs[3].id, right: tabs[4].id)])
        for tab in tabs { check(menu(tab), tab.title) }

        // One place left to go: its line stands by itself, named in full.
        browser.prefs.sitesInPanel = false
        browser.prefs.usesTabGroups = false
        check(menu(tabs[2]), "a pin with nowhere to go")
        XCTAssertFalse(titles(menu(tabs[2])).contains("Move to"))
        browser.prefs.sitesInPanel = true
        XCTAssertTrue(titles(menu(tabs[2])).contains("Open in Side Panel"))
    }

    /// One other browser is a line that says which, not a submenu of one.
    func testOneOtherBrowserIsALineOfItsOwn() throws {
        guard #available(macOS 14.4, *) else { throw XCTSkip("NSHostingMenu needs macOS 14.4") }
        InstalledBrowsers.shared.staged?.removeFirst()
        let menu = menu(row("a", "b")[1])
        XCTAssertTrue(titles(menu).contains("Open in Safari"), "\(titles(menu))")
        check(menu, "one other browser")
    }

    /// The way back to a pin's page, and making this page the pin's, only
    /// once it has wandered.
    func testAPinsWayHomeOnlyOnceItHasWandered() throws {
        guard #available(macOS 14.4, *) else { throw XCTSkip("NSHostingMenu needs macOS 14.4") }
        let tab = row("a", "b")[1]
        browser.pin(tab, listed: true)
        XCTAssertTrue(tab.listed)
        let home = titles(menu(tab))
        XCTAssertTrue(home.contains("Unpin"), "\(home)")
        XCTAssertFalse(home.contains("Back to Pinned Page"), "\(home)")
        XCTAssertFalse(home.contains("Replace Pinned Page with Current URL"), "\(home)")
        tab.restore(url: url("elsewhere"), title: "elsewhere")
        let away = titles(menu(tab))
        XCTAssertTrue(away.contains("Back to Pinned Page"), "\(away)")
        XCTAssertTrue(away.contains("Replace Pinned Page with Current URL"), "\(away)")
    }

    /// Letting a grouped tab's page go and keeping its row is one line, the
    /// same as on any other tab.
    func testAGroupedTabHasOneLineForSleep() throws {
        guard #available(macOS 14.4, *) else { throw XCTSkip("NSHostingMenu needs macOS 14.4") }
        let tabs = row("a", "b", "c")
        browser.addTabGroup(containing: [tabs[0], tabs[1]])
        for tab in tabs { _ = tab.wake() }
        for tab in tabs {
            let lines = titles(menu(tab))
            XCTAssertEqual(lines.filter { $0 == "Put to Sleep" }.count, 1, "\(lines)")
            XCTAssertEqual(lines.filter { $0 == "Close Tab" }.count, 1, "\(lines)")
            XCTAssertFalse(lines.contains("Put Away"), "\(lines)")
        }
    }

    func testPickedTabsHaveTheSameShape() throws {
        guard #available(macOS 14.4, *) else { throw XCTSkip("NSHostingMenu needs macOS 14.4") }
        let tabs = row("a", "b", "c")
        browser.extendTabSelection(to: tabs[1], modifiers: .command)
        XCTAssertEqual(browser.pickedTabs.count, 2)
        let menu = menu(tabs[1])
        XCTAssertEqual(titles(menu), [
            "Reload 2 Tabs", "Pin 2 Tabs", "Move to New Group", "Open 2 Tabs in Split View", "Copy Addresses",
            "Copy Pages as Markdown", "Mute 2 Tabs", "Put 2 Tabs to Sleep", "Close 2 Tabs", "Close Other Tabs",
        ])
        check(menu, "two picked")
    }

    // MARK: - about the tab clicked

    func testReloadAndBookmarkAreTheClickedTabs() throws {
        guard #available(macOS 14.4, *) else { throw XCTSkip("NSHostingMenu needs macOS 14.4") }
        let tabs = row("a", "b")
        let (a, b) = (url("a"), url("b"))
        defer {
            for url in [a, b] {
                if let kept = browser.bookmarks.bookmark(for: url) { browser.bookmarks.remove(kept.id) }
            }
            browser.bookmarksOpen = false
        }
        XCTAssertFalse(browser.bookmarks.contains(b))
        try choose("Add to Bookmarks", on: tabs[1])
        XCTAssertTrue(browser.bookmarks.contains(b), "the clicked tab's page")
        XCTAssertFalse(browser.bookmarks.contains(a), "not the one in front")
        XCTAssertTrue(titles(menu(tabs[1])).contains("Edit Bookmark…"))
        XCTAssertTrue(titles(menu(tabs[0])).contains("Add to Bookmarks"))

        XCTAssertTrue(tabs[1].asleep)
        try choose("Reload", on: tabs[1])
        XCTAssertFalse(tabs[1].asleep, "waking it is its reload")
        XCTAssertEqual(browser.activeID, tabs[0].id, "and it stays behind")
    }

    // MARK: - keys

    /// A key beside a line is true: it does that to this tab. So the tab in
    /// front has them, and any other only Reopen's, which is about no tab.
    func testOnlyTheTabInFrontHasKeysBesideItsLines() throws {
        guard #available(macOS 14.4, *) else { throw XCTSkip("NSHostingMenu needs macOS 14.4") }
        let tabs = row("a", "b", "c")
        let front = keys(menu(tabs[0]))
        for (line, id) in [("Reload", "view.reload"), ("Duplicate", "tabs.duplicate"), ("Add to Bookmarks", "bookmarks.add"),
                           ("Open in Split View", "tabs.split"), ("Copy › Address", "tabs.copyAddress"),
                           ("Copy › Clean Link", "edit.copyCleanLink"), ("Close Tab", "file.closeTab"),
                           ("Close More › Reopen Closed Tab", "file.reopen")] {
            XCTAssertEqual(front[line], ShortcutStore.shared.key(for: id)?.display, line)
        }
        XCTAssertNotNil(front["Reload"], "\(front)")
        XCTAssertEqual(Array(keys(menu(tabs[1])).keys), ["Close More › Reopen Closed Tab"])

        // Two others picked: ⌘W and ⌘R are theirs, not the front tab's.
        browser.extendTabSelection(to: tabs[1], modifiers: .command)
        browser.extendTabSelection(to: tabs[2], modifiers: .command)
        browser.extendTabSelection(to: tabs[0], modifiers: .command)
        XCTAssertEqual(Set(browser.pickedTabs.map(\.title)), ["b", "c"])
        XCTAssertNil(keys(menu(tabs[0]))["Reload"])
        XCTAssertEqual(keys(menu(tabs[1]))["Reload 2 Tabs"], ShortcutStore.shared.key(for: "view.reload")?.display)
    }

    /// ⌘W closes a tab in a group as it does any other: the key is Close
    /// Tab's alone, not Put to Sleep's, which lets the page go and keeps the row.
    func testAGroupedTabsCloseKeyIsCloseTabs() throws {
        guard #available(macOS 14.4, *) else { throw XCTSkip("NSHostingMenu needs macOS 14.4") }
        let tabs = row("a", "b")
        browser.addTabGroup(containing: [tabs[0]])
        _ = tabs[0].wake()
        let close = try XCTUnwrap(ShortcutStore.shared.key(for: "file.closeTab")?.display)
        XCTAssertEqual(keys(menu(tabs[0])).filter { $0.value == close }.map(\.key), ["Close Tab"])
    }

    // MARK: - set up

    private func url(_ name: String) -> URL { URL(string: "https://\(name).example/")! }

    /// These tabs alone in the row, the first in front.
    private func row(_ names: String...) -> [Search.Tab] {
        let tabs = names.map { name in
            let tab = Search.Tab(configuration: Web.configuration(space: browser.spaceID))
            tab.restore(url: url(name), title: name)
            return tab
        }
        browser.showRow(tabs, active: tabs[0].id)
        return tabs
    }

    @available(macOS 14.4, *)
    private func menu(_ tab: Search.Tab) -> NSMenu {
        let menu = NSHostingMenu(rootView: TabMenu(browser: browser, tab: tab, close: {}))
        menu.update()
        menus.append(menu)
        return menu
    }

    private func titles(_ menu: NSMenu) -> [String] {
        menu.items.filter { !$0.isSeparatorItem }.map(\.title)
    }

    /// The key beside each line that has one, by the line's name.
    private func keys(_ menu: NSMenu, in path: String = "") -> [String: String] {
        var found: [String: String] = [:]
        for item in menu.items {
            if let key = KeyCombo(activation: item.keyEquivalent, flags: item.keyEquivalentModifierMask) {
                found[path + item.title] = key.display
            }
            if let sub = item.submenu { found.merge(keys(sub, in: path + item.title + " › ")) { one, _ in one } }
        }
        return found
    }

    private func sub(_ title: String, _ menu: NSMenu) throws -> NSMenu {
        try XCTUnwrap(menu.items.first { $0.title == title }?.submenu, "\(title) in \(titles(menu))")
    }

    @available(macOS 14.4, *)
    private func choose(_ title: String, on tab: Search.Tab) throws {
        let menu = menu(tab)
        let index = try XCTUnwrap(menu.items.firstIndex { $0.title == title }, "\(titles(menu))")
        XCTAssertTrue(menu.items[index].isEnabled, title)
        menu.performActionForItem(at: index)
    }

    private func check(_ menu: NSMenu, _ name: String) {
        let items = menu.items
        XCTAssertGreaterThan(items.filter { !$0.isSeparatorItem }.count, 1, "\(name): a submenu of one")
        XCTAssertEqual(items.first?.isSeparatorItem, false, "\(name): a divider first")
        XCTAssertEqual(items.last?.isSeparatorItem, false, "\(name): a divider last")
        for (one, next) in zip(items, items.dropFirst()) {
            XCTAssertFalse(one.isSeparatorItem && next.isSeparatorItem, "\(name): two dividers together")
        }
        for item in items { if let sub = item.submenu { check(sub, "\(name) › \(item.title)") } }
    }
}
