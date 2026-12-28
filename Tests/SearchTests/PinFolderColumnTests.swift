import AppKit
import SwiftUI
import XCTest
@testable import Search

/// Folders in pinned rows in a real window's model: made, filled, nested,
/// folded, deleted, the row's order kept as drawn, and the column drawn off
/// screen reading the same lines back. The column is hosted in a window
/// that is never ordered in, as the bench's `column` draws it.
@MainActor
final class PinFolderColumnTests: XCTestCase {
    private var browsers: [Browser] = []
    private var windows: [NSWindow] = []
    private var restorePreferences: (() -> Void)?
    private var activationPolicy: NSApplication.ActivationPolicy?
    /// The four tabs makeBrowser made, in order: a session left by the
    /// test before may have brought others back first.
    private var made: [Search.Tab] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override class func tearDown() {
        if let world = Store.world, world.hasPrefix("pin-folders-") {
            try? FileManager.default.removeItem(at: Store.folder)
            UserDefaults.standard.removePersistentDomain(forName: "com.lunbrowser.lun.test.\(world)")
        }
        super.tearDown()
    }

    override func tearDown() async throws {
        // Closed, not only emptied: ordered in far off the screens, a window
        // left open counts as shown, and later tests that check nothing was
        // shown (PopupGestureRelayTests, SidePanelPrivacyTests,
        // WebsitePopupTests) failed on it.
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers {
            PinFolders.set(browser.spaceID, [], from: nil)
            for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
            browser.closeAll()
            Session.write(now: true, space: browser.spaceID, Session.Shape(tabs: [], active: 0))
        }
        made.removeAll()
        FolderPeek.hide()
        restorePreferences?()
        if let activationPolicy { NSApp.setActivationPolicy(activationPolicy) }
        windows.removeAll()
        browsers.removeAll()
        try await Task.sleep(for: .milliseconds(200))
        try await super.tearDown()
    }

    func testFoldersKeepTheRowInTheOrderDrawn() throws {
        let browser = makeBrowser()
        let (one, two, three, four) = try pinned(browser)

        let work = try XCTUnwrap(browser.newPinFolder(named: "Work", holding: two, rename: false))
        XCTAssertTrue(browser.showsPinFolderRows)
        XCTAssertEqual(described(browser), ["folder 0 Work", "pin 1 two", "pin 0 one", "pin 0 three", "pin 0 four"])
        XCTAssertEqual(browser.listedPins.map(\.title), ["two", "one", "three", "four"], "saved order = drawn order")

        let docs = try XCTUnwrap(browser.newPinFolder(named: "Docs", in: work, rename: false))
        browser.movePin(four, into: docs)
        XCTAssertEqual(described(browser), ["folder 0 Work", "folder 1 Docs", "pin 2 four", "pin 1 two", "pin 0 one", "pin 0 three"])
        XCTAssertEqual(browser.listedPins.map(\.title), ["four", "two", "one", "three"])
        // pins.json has it too, in the same order, each with its folder.
        let saved = Pins.defs(browser.spaceID).filter { $0.listed == true }
        XCTAssertEqual(saved.map(\.title), ["four", "two", "one", "three"])
        XCTAssertEqual(saved.map(\.folder), [docs, work, nil, nil])

        // Let go beside a pin: in its folder, before it.
        browser.movePin(three, to: PinTree.Place(folder: work, anchor: two.id, after: false))
        XCTAssertEqual(described(browser), ["folder 0 Work", "folder 1 Docs", "pin 2 four", "pin 1 three", "pin 1 two", "pin 0 one"])

        browser.setPinFolderFolded(work, true)
        XCTAssertEqual(described(browser), ["folder 0 Work", "pin 0 one"])
        browser.setPinFolderFolded(work, false)

        // As deep as asked: a fifth level, a pin in it, and Docs can't go inside its own.
        let third = try XCTUnwrap(browser.newPinFolder(named: "Third", in: docs, rename: false))
        let fourth = try XCTUnwrap(browser.newPinFolder(named: "Fourth", in: third, rename: false))
        let fifth = try XCTUnwrap(browser.newPinFolder(named: "Fifth", in: fourth, rename: false))
        browser.movePin(one, into: fifth)
        XCTAssertEqual(described(browser).prefix(7), ["folder 0 Work", "folder 1 Docs", "folder 2 Third", "folder 3 Fourth",
                                                     "folder 4 Fifth", "pin 5 one", "pin 2 four"])
        browser.movePinFolder(docs, into: fifth)
        XCTAssertEqual(browser.pinFolders.first { $0.id == docs }?.parent, work, "never into a folder inside it")
        browser.movePinFolder(fifth, into: nil)
        browser.movePin(one, into: nil)
        browser.deletePinFolder(fifth)
        browser.deletePinFolder(fourth)

        // Delete: what it held goes up.
        browser.deletePinFolder(docs)
        XCTAssertEqual(four.pinFolder, work)
        XCTAssertEqual(browser.pinFolders.first { $0.id == third }?.parent, work)

        // A square is in no folder.
        browser.setListed(two, false)
        XCTAssertNil(two.pinFolder)
        _ = one
    }

    func testTheColumnDrawsTheFolders() async throws {
        let browser = makeBrowser()
        let (_, two, _, _) = try pinned(browser)
        let work = try XCTUnwrap(browser.newPinFolder(named: "Work", holding: two, rename: false))
        _ = browser.newPinFolder(named: "Inner", in: work, rename: false)
        SideBar.drawnPinLines = []
        let width = Double(browser.layout.columnWidth)
        let host = NSHostingView(rootView: SideBar(browser: browser, prefs: browser.prefs).frame(width: width, height: 600))
        host.frame = NSRect(x: 0, y: 0, width: width, height: 600)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        windows.append(window)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        host.layoutSubtreeIfNeeded()
        let drawn = SideBar.drawnPinLines.map { "\($0[0]) \($0[1]) \($0[2])" }
        XCTAssertEqual(drawn, ["folder 0 Work", "folder 1 Inner", "pin 1 two", "pin 0 one", "pin 0 three", "pin 0 four"])
        XCTAssertFalse(window.isVisible, "never ordered in")
    }

    /// A folder's row is a tab row's height, normal and roomier, its
    /// title the size of a tab's.
    func testAFolderRowIsAsTallAsATabRow() async throws {
        let browser = makeBrowser()
        let (_, two, three, _) = try pinned(browser)
        let work = try XCTUnwrap(browser.newPinFolder(named: "Work", holding: two, rename: false))
        browser.movePin(three, into: work)
        for on in [false, true] {
            // As the Mac's text size makes them roomier.
            MacTextSize.testSize = on ? .xLarge : nil
            browser.prefs.takeTextSize()
            SideBar.drawnPinFrames = [:]
            let width = Double(browser.layout.columnWidth)
            let host = NSHostingView(rootView: SideBar(browser: browser, prefs: browser.prefs).frame(width: width, height: 360))
            host.appearance = NSAppearance(named: .aqua)
            host.frame = NSRect(x: 0, y: 0, width: width, height: 360)
            let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            windows.append(window)
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(300))
            host.layoutSubtreeIfNeeded()
            let folder = try XCTUnwrap(SideBar.drawnPinFrames[work])
            let pin = try XCTUnwrap(SideBar.drawnPinFrames[two.id])
            XCTAssertEqual(folder.height, browser.layout.sideRow, "roomier \(on)")
            XCTAssertEqual(folder.height, pin.height, "roomier \(on)")
            if let out = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"],
               let picture = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: picture)
                try picture.representation(using: .png, properties: [:])?
                    .write(to: URL(fileURLWithPath: out).appendingPathComponent("pin-folder-rows-\(on ? "roomier" : "normal").png"))
            }
            XCTAssertFalse(window.isVisible, "never ordered in")
        }
    }

    /// A folder's heading dragged in the column itself: out of the folder
    /// holding it to the top, before another folder, then into one. Mouse
    /// events straight to a borderless window far off every screen, never
    /// activated.
    func testAFolderIsMovedByDraggingItsHeading() async throws {
        let browser = makeBrowser()
        let (one, two, _, _) = try pinned(browser)
        let work = try XCTUnwrap(browser.newPinFolder(named: "Work", holding: two, rename: false))
        let docs = try XCTUnwrap(browser.newPinFolder(named: "Docs", in: work, rename: false))
        _ = try XCTUnwrap(browser.newPinFolder(named: "Home", holding: one, rename: false))
        XCTAssertEqual(described(browser), ["folder 0 Work", "folder 1 Docs", "pin 1 two", "folder 0 Home", "pin 1 one",
                                            "pin 0 three", "pin 0 four"])
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: browser.prefs.sideWidth, height: 600),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SideBar(browser: browser, prefs: browser.prefs))
        // Ordered in far off every screen, as PinDragTests does: a window
        // never ordered in gets no drag. The app may not activate.
        window.orderFrontRegardless()
        XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "never on a screen")
        windows.append(window)
        SideBar.drawnPinFrames = [:]
        try await Task.sleep(for: .milliseconds(300))
        // Where the rows' own space is in the window: the column's 10-point
        // inset, and the lines' tops as they were drawn.
        func line(_ id: UUID) throws -> CGRect { try XCTUnwrap(SideBar.drawnPinFrames[id]) }
        let row = browser.layout.sideRow + 2
        let origin = try XCTUnwrap(SideBar.drawnPinTop)
        func at(_ y: CGFloat) -> NSPoint { NSPoint(x: 80, y: window.frame.height - (origin + y)) }

        // Docs, out of Work, over the pin "three" at the top: to the top.
        let docsAt = try line(docs).midY
        let threeAt = try line(three(browser)).midY
        try await drag(from: at(docsAt), through: [at(docsAt + row / 2), at(threeAt)], in: window)
        XCTAssertEqual(browser.pinFolders.first { $0.id == docs }?.parent ?? nil, nil, "out of Work")
        XCTAssertEqual(described(browser).filter { $0.hasPrefix("folder") }, ["folder 0 Work", "folder 0 Home", "folder 0 Docs"])

        // Docs again, to the top of Work's heading: before Work.
        try await Task.sleep(for: .milliseconds(300))
        let docsNow = try line(docs).midY
        let workTop = try line(work).minY + 3
        try await drag(from: at(docsNow), through: [at(docsNow - row / 2), at(workTop)], in: window)
        XCTAssertEqual(described(browser).filter { $0.hasPrefix("folder") }, ["folder 0 Docs", "folder 0 Work", "folder 0 Home"])

        // Home into Work, over the middle of its heading: nested.
        try await Task.sleep(for: .milliseconds(300))
        let homeAt = try line(browser.pinFolders.first { $0.name == "Home" }!.id).midY
        let workMid = try line(work).midY + 4
        try await drag(from: at(homeAt), through: [at(homeAt - row / 2), at(workMid)], in: window)
        XCTAssertEqual(browser.pinFolders.first { $0.name == "Home" }?.parent, work, "nested")
        XCTAssertFalse(window.isKeyWindow)
    }

    /// #539: pins and folders in any order, kept as a pin leaves and
    /// written down; and a pin carried by hand onto the top of a folder's
    /// heading goes before it.
    func testPinsAndFoldersInAnyOrder() async throws {
        let browser = makeBrowser()
        let (one, two, three, four) = try pinned(browser)
        let work = try XCTUnwrap(browser.newPinFolder(named: "Work", holding: two, rename: false))
        XCTAssertEqual(described(browser), ["folder 0 Work", "pin 1 two", "pin 0 one", "pin 0 three", "pin 0 four"])
        browser.movePin(three, to: PinTree.Place(folder: nil, anchor: work))
        XCTAssertEqual(described(browser), ["pin 0 three", "folder 0 Work", "pin 1 two", "pin 0 one", "pin 0 four"])
        browser.movePinFolder(work, to: PinTree.FolderPlace(parent: nil, anchor: one.id, after: true))
        XCTAssertEqual(described(browser), ["pin 0 three", "pin 0 one", "folder 0 Work", "pin 1 two", "pin 0 four"])
        XCTAssertEqual(browser.listedPins.map(\.title), ["three", "one", "two", "four"], "saved order = drawn order")
        XCTAssertEqual(PinFolders.folders(browser.spaceID).first?.pinsAbove, [try XCTUnwrap(three.pinID), try XCTUnwrap(one.pinID)],
                       "by the pins' own ids: a tab's is new at every launch")
        // The next launch, and another window: new tabs for the same pins.
        XCTAssertEqual(relaunched(browser), ["pin 0 three", "pin 0 one", "folder 0 Work", "pin 1 two", "pin 0 four"])
        // A pin put among them there goes where it was let go.
        browser.movePin(four, to: PinTree.Place(folder: nil, anchor: one.id))
        XCTAssertEqual(described(browser), ["pin 0 three", "pin 0 four", "pin 0 one", "folder 0 Work", "pin 1 two"])
        XCTAssertEqual(relaunched(browser), described(browser))
        browser.movePin(four, to: PinTree.Place(folder: nil))
        XCTAssertEqual(described(browser), ["pin 0 three", "pin 0 one", "folder 0 Work", "pin 1 two", "pin 0 four"])
        // A pin above it unpinned: it stays under the one left.
        browser.unpin(three)
        XCTAssertEqual(described(browser), ["pin 0 one", "folder 0 Work", "pin 1 two", "pin 0 four"])

        // By hand: "four" onto the top of Work's heading.
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: browser.prefs.sideWidth, height: 600),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SideBar(browser: browser, prefs: browser.prefs))
        window.orderFrontRegardless()
        XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "never on a screen")
        windows.append(window)
        SideBar.drawnPinFrames = [:]
        try await Task.sleep(for: .milliseconds(300))
        let origin = try XCTUnwrap(SideBar.drawnPinTop)
        func at(_ y: CGFloat) -> NSPoint { NSPoint(x: 80, y: window.frame.height - (origin + y)) }
        let fourAt = try XCTUnwrap(SideBar.drawnPinFrames[four.id]).midY
        let workTop = try XCTUnwrap(SideBar.drawnPinFrames[work]).minY + 3
        try await drag(from: at(fourAt), through: [at(fourAt - 10), at(workTop)], in: window)
        XCTAssertEqual(described(browser), ["pin 0 one", "pin 0 four", "folder 0 Work", "pin 1 two"])
    }

    /// A pinned row carried among the folders' lines: a ghost opens where
    /// it would go and the lines make way while it is held, and when it is
    /// let go it lands there and no other line moves. With a mark only,
    /// nothing moved until it was let go, then every line under it at once.
    func testAPinnedRowCarriedAmongFoldersOpensItsPlace() async throws {
        let browser = makeBrowser()
        let (one, two, three, four) = try pinned(browser)
        let work = try XCTUnwrap(browser.newPinFolder(named: "Work", holding: three, rename: false))
        browser.movePin(four, to: PinTree.Place(folder: nil))
        XCTAssertEqual(described(browser), ["folder 0 Work", "pin 1 three", "pin 0 one", "pin 0 two", "pin 0 four"])
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: browser.prefs.sideWidth, height: 600),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SideBar(browser: browser, prefs: browser.prefs))
        window.orderFrontRegardless()
        XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "never on a screen")
        windows.append(window)
        SideBar.drawnPinFrames = [:]
        try await Task.sleep(for: .milliseconds(300))
        let origin = try XCTUnwrap(SideBar.drawnPinTop)
        func at(_ y: CGFloat) -> NSPoint { NSPoint(x: 80, y: window.frame.height - (origin + y)) }
        func tops() -> [UUID: CGFloat] { SideBar.drawnPinFrames.mapValues(\.minY) }
        let before = tops()
        // "one", down over the lower half of "two": after it.
        let start = try XCTUnwrap(before[one.id]) + 8
        let target = try XCTUnwrap(before[two.id]) + browser.layout.sideRow * 0.75
        try await send(.leftMouseDown, at: at(start), in: window)
        var y = start
        while y < target {
            y = min(target, y + 3)
            try await send(.leftMouseDragged, at: at(y), in: window)
        }
        try await Task.sleep(for: .milliseconds(400))
        let held = tops()
        XCTAssertEqual(held[two.id], before[one.id], "the line passed has made way")
        XCTAssertEqual(held[work], before[work], "the lines under the ghost stay")
        XCTAssertEqual(held[three.id], before[three.id])
        XCTAssertEqual(SideBar.drawnPinFrames[one.id]?.height, 0, "held, it keeps no room of its own")
        try await send(.leftMouseUp, at: at(y), in: window)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(described(browser), ["folder 0 Work", "pin 1 three", "pin 0 two", "pin 0 one", "pin 0 four"])
        let after = tops()
        XCTAssertEqual(after[one.id] ?? 0, before[two.id] ?? 0, accuracy: 0.5, "where the ghost was")
        for id in [two.id, work, three.id, four.id] {
            XCTAssertEqual(after[id], held[id], "no other line moves when it is let go")
        }

        // "four" up into Work, over the middle of its heading: in at the
        // end of it, where its ghost opens, under "three", the lines
        // between making way.
        try await Task.sleep(for: .milliseconds(200))
        let now = tops()
        let from = try XCTUnwrap(now[four.id]) + 8
        let heading = try XCTUnwrap(now[work]) + browser.layout.sideRow / 2
        try await send(.leftMouseDown, at: at(from), in: window)
        y = from
        while y > heading {
            y = max(heading, y - 3)
            try await send(.leftMouseDragged, at: at(y), in: window)
        }
        try await Task.sleep(for: .milliseconds(400))
        let into = tops()
        XCTAssertEqual(into[three.id], now[three.id], "the folder's lines stay")
        XCTAssertEqual(into[two.id] ?? 0, (now[two.id] ?? 0) + browser.layout.sideRow + 2, accuracy: 0.5, "the lines under its ghost make way")
        try await send(.leftMouseUp, at: at(y), in: window)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(described(browser), ["folder 0 Work", "pin 1 three", "pin 1 four", "pin 0 two", "pin 0 one"])
        let end = tops()
        for id in [work, three.id, two.id, one.id] {
            XCTAssertEqual(end[id] ?? 0, into[id] ?? 0, accuracy: 0.5, "no other line moves when it is let go")
        }
    }

    /// A folder carried by its heading: what it holds folds away under it,
    /// a ghost as tall as it all opens where it would go and the lines
    /// make way, and when it is let go nothing else moves. With a mark
    /// only, every line under it moved at once when it was let go.
    func testAFolderCarriedByItsHeadingOpensItsPlace() async throws {
        let browser = makeBrowser()
        let (one, two, three, four) = try pinned(browser)
        let work = try XCTUnwrap(browser.newPinFolder(named: "Work", holding: two, rename: false))
        XCTAssertEqual(described(browser), ["folder 0 Work", "pin 1 two", "pin 0 one", "pin 0 three", "pin 0 four"])
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: browser.prefs.sideWidth, height: 600),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SideBar(browser: browser, prefs: browser.prefs))
        window.orderFrontRegardless()
        XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "never on a screen")
        windows.append(window)
        SideBar.drawnPinFrames = [:]
        try await Task.sleep(for: .milliseconds(300))
        let origin = try XCTUnwrap(SideBar.drawnPinTop)
        func at(_ y: CGFloat) -> NSPoint { NSPoint(x: 80, y: window.frame.height - (origin + y)) }
        func tops() -> [UUID: CGFloat] { SideBar.drawnPinFrames.mapValues(\.minY) }
        let before = tops()
        // Down over the lower half of "three": after it.
        var y = try XCTUnwrap(before[work]) + 8
        let target = try XCTUnwrap(before[three.id]) + browser.layout.sideRow * 0.75
        try await send(.leftMouseDown, at: at(y), in: window)
        while y < target {
            y = min(target, y + 3)
            try await send(.leftMouseDragged, at: at(y), in: window)
        }
        try await Task.sleep(for: .milliseconds(400))
        let held = tops()
        XCTAssertEqual(held[one.id], before[work], "the lines passed have made way")
        XCTAssertEqual(held[three.id], before[two.id], "what it holds folded away under it")
        XCTAssertEqual(held[four.id], before[four.id], "the line under the ghost stays")
        try await send(.leftMouseUp, at: at(y), in: window)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(described(browser), ["pin 0 one", "pin 0 three", "folder 0 Work", "pin 1 two", "pin 0 four"])
        let after = tops()
        XCTAssertEqual(after[work] ?? 0, before[one.id] ?? 0, accuracy: 0.5, "where the ghost was")
        XCTAssertEqual(after[two.id] ?? 0, before[three.id] ?? 0, accuracy: 0.5)
        for tab in [one, three, four] {
            XCTAssertEqual(after[tab.id] ?? 0, held[tab.id] ?? 0, accuracy: 0.5, "no other line moves when it is let go")
        }
    }

    /// With the switch off, the rows flat: a pinned row carried along
    /// them opens its place as a loose row does, the rows are not moved
    /// (nor the window laid out) until it is let go, and none moves then.
    /// Moved at every row it passed, the rows under the hand jumped.
    func testAFlatPinnedRowOpensItsPlace() async throws {
        let browser = makeBrowser()
        browser.prefs.pinFolders = false
        let (one, two, three, four) = try pinned(browser)
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: browser.prefs.sideWidth, height: 600),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SideBar(browser: browser, prefs: browser.prefs))
        window.orderFrontRegardless()
        XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "never on a screen")
        windows.append(window)
        SideBar.drawnPinFrames = [:]
        try await Task.sleep(for: .milliseconds(300))
        let origin = try XCTUnwrap(SideBar.drawnPinTop)
        func at(_ y: CGFloat) -> NSPoint { NSPoint(x: 80, y: window.frame.height - (origin + y)) }
        func tops() -> [UUID: CGFloat] { SideBar.drawnPinFrames.mapValues(\.minY) }
        let before = tops()
        var y = try XCTUnwrap(before[one.id]) + 8
        let target = try XCTUnwrap(before[three.id]) + 14
        try await send(.leftMouseDown, at: at(y), in: window)
        while y < target {
            y = min(target, y + 3)
            try await send(.leftMouseDragged, at: at(y), in: window)
        }
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(browser.listedPins.map(\.title), ["one", "two", "three", "four"], "nothing moved while it is carried")
        let held = tops()
        XCTAssertEqual(held[two.id], before[one.id], "the rows passed have made way")
        XCTAssertEqual(held[three.id], before[two.id])
        XCTAssertEqual(held[four.id], before[four.id], "the row under the ghost stays")
        XCTAssertEqual(SideBar.drawnPinFrames[one.id]?.height, 0, "held, it keeps no room of its own")
        try await send(.leftMouseUp, at: at(y), in: window)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(browser.listedPins.map(\.title), ["two", "three", "one", "four"])
        let after = tops()
        XCTAssertEqual(after[one.id] ?? 0, before[three.id] ?? 0, accuracy: 0.5, "where the ghost was")
        for tab in [two, three, four] {
            XCTAssertEqual(after[tab.id] ?? 0, held[tab.id] ?? 0, accuracy: 0.5, "no other row moves when it is let go")
        }
    }

    private func three(_ browser: Browser) -> UUID {
        browser.listedPins.first { $0.title == "three" }!.id
    }

    private func drag(from start: NSPoint, through points: [NSPoint], in window: NSWindow) async throws {
        try await send(.leftMouseDown, at: start, in: window)
        var last = start
        for target in points {
            let steps = max(1, Int((hypot(target.x - last.x, target.y - last.y) / 12).rounded(.up)))
            for step in 1...steps {
                let f = CGFloat(step) / CGFloat(steps)
                try await send(.leftMouseDragged, at: NSPoint(x: last.x + (target.x - last.x) * f,
                                                            y: last.y + (target.y - last.y) * f), in: window)
            }
            last = target
        }
        try await Task.sleep(for: .milliseconds(120))
        try await send(.leftMouseUp, at: last, in: window)
        try await Task.sleep(for: .milliseconds(250))
    }

    private func send(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow) async throws {
        let event = try XCTUnwrap(NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
            pressure: type == .leftMouseUp ? 0 : 1))
        window.sendEvent(event)
        try await Task.sleep(for: .milliseconds(30))
    }

    func testWithTheSwitchOffTheRowsAreFlat() throws {
        let browser = makeBrowser()
        let (_, two, _, _) = try pinned(browser)
        let work = browser.newPinFolder(named: "Work", holding: two, rename: false)
        XCTAssertNotNil(work)
        browser.prefs.pinFolders = false
        XCTAssertFalse(browser.showsPinFolderRows)
        // Kept for the switch, as tab groups are.
        XCTAssertEqual(two.pinFolder, work)
        XCTAssertEqual(Pins.defs(browser.spaceID).first { $0.id == two.pinID }?.folder, work)
    }

    /// List a folded folder's pages (FolderPeek.swift): off unless turned on;
    /// on, a folded folder's own pages, the one looked at last first, and a
    /// click on one opens it with the folder left folded. Times are made up:
    /// no clock decides the order.
    func testAFoldedFoldersPeek() throws {
        let store = Store.settings
        let saved = store.object(forKey: "pins.folderPeek")
        defer { if let saved { store.set(saved, forKey: "pins.folderPeek") } else { store.removeObject(forKey: "pins.folderPeek") } }
        store.removeObject(forKey: "pins.folderPeek")
        XCTAssertFalse(Preferences().pinFolderPeek, "off unless turned on")
        let row = try XCTUnwrap(SettingsIndex.items.first { $0.id == "pins.folderPeek" })
        XCTAssertTrue(row.findOnly, "found, not one more row in Settings")

        let browser = makeBrowser()
        let (one, two, three, four) = try pinned(browser)
        let work = try XCTUnwrap(browser.newPinFolder(named: "Work", holding: one, rename: false))
        browser.movePin(two, into: work)
        browser.movePin(three, into: work)
        let inner = try XCTUnwrap(browser.newPinFolder(named: "Inner", in: work, rename: false))
        browser.movePin(four, into: inner)
        // Opened behind, never looked at: after the others, however new.
        let five = browser.open(URL(string: "https://five.example/")!, foreground: false)
        browser.pin(five, listed: true)
        browser.movePin(five, into: work)
        XCTAssertFalse(five.looked)
        browser.setPinFolderFolded(work, true)
        let t = Date(timeIntervalSinceReferenceDate: 0)
        three.touch(at: t)
        one.touch(at: t.addingTimeInterval(60))
        two.touch(at: t.addingTimeInterval(120))
        four.touch(at: t.addingTimeInterval(600))

        browser.prefs.pinFolderPeek = false
        XCTAssertTrue(browser.folderPeek(work).isEmpty, "off: nothing")
        XCTAssertEqual(FolderPeek.refusal(work, in: browser), "off")
        browser.prefs.pinFolderPeek = true
        XCTAssertEqual(browser.folderPeek(work).map(\.id), [two.id, one.id, three.id, five.id], "Work's own, not Inner's")
        XCTAssertEqual(FolderPeek.refusal(work, in: browser), "window not in front")

        // Opened from it: in front, Work still folded, the page under its heading.
        FolderPeek.open(three, in: browser)
        XCTAssertTrue(browser.active === three)
        XCTAssertEqual(browser.pinFolders.first { $0.id == work }?.collapsed, true)
        // Under its heading, as the page in front; the pins at rest stay
        // folded away (five, opened behind, holds its page and is drawn too).
        let drawn = described(browser)
        XCTAssertEqual(drawn.first, "folder 0 Work")
        XCTAssertTrue(drawn.contains("pin 1 three"), "\(drawn)")
        XCTAssertFalse(drawn.contains("pin 1 one") || drawn.contains("pin 1 two"), "\(drawn)")
        XCTAssertEqual(browser.folderPeek(work).map(\.id), [three.id, two.id, one.id, five.id], "the page on screen first")

        browser.setPinFolderFolded(work, false)
        XCTAssertTrue(browser.folderPeek(work).isEmpty, "open: nothing to peek into")
        XCTAssertEqual(FolderPeek.refusal(work, in: browser), "not a folded folder")
        XCTAssertFalse(FolderPeek.isShown)
    }

    /// A pin never looked at stays so across a quit: the session says it
    /// (Session.Entry.unseen), only for it, and a session without the key,
    /// older or another version's, reads as before.
    func testAPinNeverLookedAtStaysSoInTheSession() throws {
        let entry = Session.Entry(url: "https://one.example/", title: "one", pin: "O", name: nil, home: nil, unseen: true)
        let data = try JSONEncoder().encode(entry)
        XCTAssertEqual(try JSONDecoder().decode(Session.Entry.self, from: data).unseen, true)
        let plain = try JSONEncoder().encode(Session.Entry(url: "https://two.example/", title: "two", pin: nil, name: nil, home: nil))
        XCTAssertFalse(String(decoding: plain, as: UTF8.self).contains("unseen"), "not written for any other tab")
        let old = #"{"url":"https://three.example/","title":"three","pin":"T","touched":0}"#
        XCTAssertNil(try JSONDecoder().decode(Session.Entry.self, from: Data(old.utf8)).unseen)

        let tab = Search.Tab()
        tab.touch(at: Date(timeIntervalSinceReferenceDate: 0), looked: false)
        XCTAssertFalse(tab.looked, "a time kept for a pin never looked at is no look")
        tab.touch(at: Date(timeIntervalSinceReferenceDate: 60))
        XCTAssertTrue(tab.looked)
    }

    // MARK: - helpers

    private func described(_ browser: Browser) -> [String] {
        browser.pinRowLines().map(says)
    }

    private func says(_ line: PinRowLine) -> String {
        switch line {
        case .folder(let folder, let depth): "folder \(depth) \(folder.name)"
        case .pin(let tab, let depth): "pin \(depth) \(tab.title)"
        case .item(let item, _, let depth): "item \(depth) \(item.title)"
        }
    }

    /// Four tabs pinned as rows, in order, and a tab in front after them.
    private func pinned(_ browser: Browser) throws -> (Search.Tab, Search.Tab, Search.Tab, Search.Tab) {
        let tabs = made
        XCTAssertEqual(tabs.count, 4)
        for tab in tabs { browser.pin(tab, listed: true) }
        browser.newTab()
        XCTAssertEqual(browser.listedPins.map(\.title), ["one", "two", "three", "four"])
        return (tabs[0], tabs[1], tabs[2], tabs[3])
    }

    /// The rows as the files alone give them, in tabs made for it: what the
    /// next launch draws.
    private func relaunched(_ browser: Browser) -> [String] {
        let row = browser.reconcilePins([], space: browser.spaceID)
        defer { for tab in row { tab.close() } }
        return Browser.pinRowLines(row.filter(\.listed), folders: PinFolders.folders(browser.spaceID), showing: nil).map(says)
    }

    private func makeBrowser() -> Browser {
        _ = NSApplication.shared
        activationPolicy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let previous = (prefs.defaultSidebar, prefs.usesTabGroups, prefs.splitView, prefs.listsPins, prefs.pinFolders,
                        prefs.usesSpaces, prefs.sharesPins, prefs.pinFolderPeek)
        restorePreferences = {
            (prefs.defaultSidebar, prefs.usesTabGroups, prefs.splitView, prefs.listsPins, prefs.pinFolders,
             prefs.usesSpaces, prefs.sharesPins, prefs.pinFolderPeek) = previous
        }
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.prefs.defaultSidebar = true
        // The address bar above the rows would move every row this presses.
        browser.prefs.addressLine = false
        browser.prefs.usesTabGroups = false
        browser.prefs.splitView = false
        browser.prefs.listsPins = true
        browser.prefs.pinFolders = true
        browser.prefs.sharesPins = false
        for word in ["one", "two", "three", "four"] {
            if browser.tabs.last?.isBlank == false { browser.newTab() }
            browser.tabs.last?.restore(url: URL(string: "https://\(word).example/")!, title: word)
            if let last = browser.tabs.last { made.append(last) }
        }
        return browser
    }

    /// Delete Folder and Pins (#839): the folder, the folders in it and every
    /// pin inside them go; a folder beside it and a pin outside stay, and one
    /// ⇧⌘T brings all three pages back as tabs.
    func testDeleteFolderAndPinsRemovesSubtreeAndAllowsSingleReopen() throws {
        let browser = makeBrowser()
        let (one, two, three, four) = try pinned(browser)
        let work = try XCTUnwrap(browser.newPinFolder(named: "Work", holding: two, rename: false))
        let docs = try XCTUnwrap(browser.newPinFolder(named: "Docs", in: work, rename: false))
        browser.movePin(three, into: work)
        browser.movePin(four, into: docs)
        let empty = try XCTUnwrap(browser.newPinFolder(named: "Empty", rename: false))

        XCTAssertTrue(browser.hasPins(inFolder: work))
        XCTAssertTrue(browser.hasPins(inFolder: docs))
        XCTAssertFalse(browser.hasPins(inFolder: empty))

        browser.select(one)
        browser.deletePinFolder(work, deletingPins: true)
        XCTAssertFalse(browser.pinFolders.contains { $0.id == work || $0.id == docs })
        XCTAssertTrue(browser.pinFolders.contains { $0.id == empty })
        XCTAssertEqual(browser.listedPins.map(\.id), [one.id], "only the pin outside the folder is left")
        XCTAssertFalse(browser.tabs.contains { [two.id, three.id, four.id].contains($0.id) })
        XCTAssertEqual(Pins.defs(browser.spaceID).map(\.title), ["one"])

        browser.reopen()
        let hosts = Set(browser.tabs.compactMap { $0.address?.host() })
        XCTAssertTrue(hosts.isSuperset(of: ["two.example", "three.example", "four.example"]))
    }

    /// Plain Delete Folder still keeps the pins, in the folder above.
    func testDeleteFolderKeepsItsPins() throws {
        let browser = makeBrowser()
        let (_, two, three, _) = try pinned(browser)
        let work = try XCTUnwrap(browser.newPinFolder(named: "Work", holding: two, rename: false))
        browser.movePin(three, into: work)
        browser.deletePinFolder(work)
        XCTAssertFalse(browser.pinFolders.contains { $0.id == work })
        XCTAssertEqual(browser.listedPins.count, 4)
        XCTAssertNil(two.pinFolder)
        XCTAssertNil(three.pinFolder)
    }
}
