import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The column drawn with a tree of pin folders five deep, each level
/// holding a pinned row, in a borderless window never ordered in: every
/// level is drawn, at the column's usual width and its narrowest (how far
/// each is set in is PinFoldersTests' to hold). LUN_PICTURES keeps the
/// pictures.
@MainActor
final class DeepFoldersDrawnTests: XCTestCase {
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

    /// The tree as Arc would hand it over: Work › Clients › Lun › Design ›
    /// Icons, a page in each, and one page at the top.
    private static let levels = ["Work", "Clients", "Lun", "Design", "Icons"]
    private static let pages = ["Roadmap", "Contracts", "Release notes", "Type scale", "App icon drafts"]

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
        return browser
    }

    /// Arc's tree filed as pin folders, a pinned row for each page in its
    /// folder, and an open tab in front.
    private func fillDeepTree(_ browser: Browser) throws {
        // The test world's space is shared: start from no folders and no
        // rows, whatever a test before left.
        PinFolders.set(browser.spaceID, [], from: nil)
        for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
        var node: ArcSidebar.Node?
        for (name, page) in zip(Self.levels, Self.pages).reversed() {
            let item = ArcSidebar.Node.item(.init(title: page, url: try XCTUnwrap(URL(string: "https://\(page.filter(\.isLetter).lowercased()).example/"))))
            node = .folder(.init(title: name, items: [item] + (node.map { [$0] } ?? [])))
        }
        let top = ArcSidebar.Node.item(.init(title: "Inbox", url: try XCTUnwrap(URL(string: "https://inbox.example/"))))
        let filed = PinTree.fromArc([try XCTUnwrap(node), top], into: browser.pinFolders)
        PinFolders.set(browser.spaceID, filed.folders, from: nil)
        for page in filed.pages {
            if browser.tabs.last?.isBlank == false { browser.newTab() }
            let tab = try XCTUnwrap(browser.tabs.last)
            tab.restore(url: page.item.url, title: page.item.title)
            browser.pin(tab, listed: true)
            browser.movePin(tab, into: page.folder)
        }
        browser.newTab()
    }

    private func draw(_ browser: Browser, width: CGFloat, height: CGFloat, dark: Bool, name: String) async throws {
        // The column lays its rows out to the width Settings gives it.
        browser.prefs.sideWidth = width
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

    func testAFolderTreeFiveDeepIsDrawnWholeAndReadable() async throws {
        let browser = makeBrowser()
        try fillDeepTree(browser)
        for (width, label) in [(Metrics.side, "deep-folders"), (Metrics.sideMin, "deep-folders-narrow")] {
            for dark in [false, true] {
                try await draw(browser, width: width, height: 540, dark: dark, name: label)
                let drawn = SideBar.drawnPinLines.map { "\($0[0]) \($0[1]) \($0[2])" }
                XCTAssertEqual(drawn, ["folder 0 Work", "folder 1 Clients", "folder 2 Lun", "folder 3 Design", "folder 4 Icons",
                                       "pin 5 App icon drafts", "pin 4 Type scale", "pin 3 Release notes", "pin 2 Contracts",
                                       "pin 1 Roadmap", "pin 0 Inbox"])
            }
        }
    }

    /// The same column with a tab group inside another under the folders:
    /// Research holding two tabs and Papers, Papers holding two of its own,
    /// set in under Research's tabs.
    func testATabGroupInsideAnotherIsDrawnSetInUnderIt() async throws {
        let browser = makeBrowser()
        try fillDeepTree(browser)
        let titles = ["Reading list", "Field notes", "Attention is all you need", "Scaling laws", "Weather"]
        var made: [Search.Tab] = []
        for title in titles {
            if browser.tabs.last?.isBlank == false { browser.newTab() }
            let tab = try XCTUnwrap(browser.tabs.last)
            tab.restore(url: try XCTUnwrap(URL(string: "https://\(title.filter(\.isLetter).lowercased()).example/")), title: title)
            made.append(tab)
        }
        let research = browser.addTabGroup(containing: made[0])
        browser.move(made[1], toGroup: research)
        browser.renameTabGroup(research, to: "Research")
        let papers = browser.addTabGroup(containing: made[2])
        browser.move(made[3], toGroup: papers)
        browser.renameTabGroup(papers, to: "Papers")
        browser.setTabGroupColour(papers, to: 4)
        browser.nestTabGroup(papers, into: research)
        browser.editingGroupID = nil
        browser.select(made[4])
        for dark in [false, true] {
            try await draw(browser, width: Metrics.side, height: 900, dark: dark, name: "nested-groups")
        }
        XCTAssertEqual(browser.shownTabGroups.map(\.name), ["Research", "Papers"])
        browser.toggleTabGroup(research)
        for dark in [false, true] {
            try await draw(browser, width: Metrics.side, height: 900, dark: dark, name: "nested-groups-folded")
        }
        XCTAssertEqual(browser.shownTabGroups.map(\.name), ["Research"])
    }
}
