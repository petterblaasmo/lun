import AppKit
import XCTest
@testable import Search

/// ⇧⌘N's private window (#352): private tabs alone, none of the spaces or
/// pins, nothing of it written down, and gone for good once it closes —
/// never back through ⇧⌘T or the next launch's windows.
@MainActor
final class PrivateWindowTests: XCTestCase {
    private var made: [Browser] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
    }

    override func tearDown() async throws {
        for browser in made {
            let window = browser.window
            if Browsers.all.contains(where: { $0 === browser }) { Browsers.discard(browser) }
            browser.closeAll()
            browser.window = nil
            window?.contentView = nil
            window?.close()
        }
        made.removeAll()
        try await super.tearDown()
    }

    /// A browser with a window of its own far off every screen, known to
    /// Browsers as a window made by Browsers.open is.
    private func window(privately: Bool) -> Browser {
        let browser = Browser(record: WindowRecord(), privately: privately)
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 800, height: 500),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        browser.window = window
        Browsers.register(browser)
        made.append(browser)
        return browser
    }

    private let page = URL(string: "https://example.com/private")!

    // MARK: - what it is

    func testItHoldsOnePrivateTabAndNoneOfTheSpacesOrPins() {
        let normal = window(privately: false)
        let shy = window(privately: true)

        XCTAssertTrue(shy.isPrivate)
        XCTAssertEqual(shy.tabs.count, 1)
        XCTAssertTrue(shy.tabs.allSatisfy(\.shy), "only private tabs")
        XCTAssertTrue(shy.tabs.allSatisfy { $0.pin == nil }, "no pins")
        XCTAssertFalse(shy.showsSpaces, "no space's dot, buttons, swipe or ⌃1–⌃9")
        XCTAssertTrue(shy.everySpace.isEmpty)
        XCTAssertFalse(normal.isPrivate)
        XCTAssertEqual(shy.wash, .gradient(Palette.privateWash), "its own ground, spaces or none")
        XCTAssertEqual(shy.washStrength, Palette.privateStrength)
        XCTAssertTrue(shy.windowName.hasSuffix("— Private"))
    }

    func testItsNewTabsAndPagesArePrivate() {
        let shy = window(privately: true)
        shy.tabs.first?.restore(url: URL(string: "https://example.com/first")!, title: "First")

        shy.newTab()
        let opened = shy.open(page, foreground: false)

        XCTAssertTrue(shy.tabs.allSatisfy(\.shy), "⌘T and a page opened in it are private")
        XCTAssertTrue(opened.shy)
        XCTAssertFalse(shy.tabs.contains { shy.kept($0) }, "no tab of it goes into a session, History or the downloads list")
    }

    /// A private tab's link asked of a window that keeps things (a pop-up
    /// handing it back, a script) lands in the private window, never in
    /// that window's column.
    func testAPrivateTabsLinkFromAnotherWindowGoesToThePrivateWindow() throws {
        let normal = window(privately: false)
        let shy = window(privately: true)
        let source = try XCTUnwrap(shy.active)
        let before = normal.tabs.map(\.id)

        let opened = normal.open(page, foreground: false, from: source)

        XCTAssertEqual(normal.tabs.map(\.id), before, "nothing private in the window that keeps things")
        XCTAssertTrue(shy.tabs.contains { $0 === opened })
        XCTAssertTrue(opened.shy)
    }

    /// With Same tabs in every window on, the other windows' tabs stay out
    /// of it, and its own out of them.
    func testSameTabsInEveryWindowLeavesItOut() {
        let normal = window(privately: false)
        let shy = window(privately: true)
        let saved = normal.prefs.mirrorsTabs
        defer { normal.prefs.mirrorsTabs = saved }
        normal.prefs.mirrorsTabs = true

        XCTAssertTrue(normal.mirrors)
        XCTAssertFalse(shy.mirrors)
    }

    func testTabsMoveOnlyBetweenPrivateWindows() throws {
        let normal = window(privately: false)
        let shy = window(privately: true)
        shy.newTab()
        let tab = try XCTUnwrap(shy.active)

        shy.moveToWindow(tab, normal)

        XCTAssertTrue(shy.tabs.contains { $0 === tab }, "a private tab stays out of a window that keeps things")
        XCTAssertFalse(shy.movesTo.contains { $0 === normal })
        XCTAssertFalse(normal.movesTo.contains { $0 === shy })
    }

    /// #728: pins stayed out of a private window, but its home space's pin
    /// folders were drawn there, empty.
    func testItShowsNoneOfTheSpacesPinFolders() {
        let normal = window(privately: false)
        let shy = window(privately: true)
        let before = PinFolders.folders(normal.spaceID)
        defer { PinFolders.set(normal.spaceID, before, from: nil) }
        PinFolders.set(normal.spaceID, [PinFolder(id: UUID(), name: "Work")], from: nil)

        XCTAssertEqual(shy.spaceID, normal.spaceID, "the private window sits in the same home space")
        XCTAssertEqual(normal.pinFolders.map(\.name), ["Work"])
        XCTAssertTrue(shy.pinFolders.isEmpty)
        XCTAssertFalse(shy.showsPinFolderRows)
        XCTAssertNil(shy.newPinFolder(rename: false), "no folder is made from a private window")
        XCTAssertEqual(PinFolders.folders(normal.spaceID).map(\.name), ["Work"],
                       "nor are the home space's folders written over")
    }

    // MARK: - nothing written

    func testNothingOfItIsWrittenDown() throws {
        let normal = window(privately: false)
        let shy = window(privately: true)
        shy.open(page, foreground: true)
        let row = Session.read(space: shy.spaceID).tabs.map(\.url)

        shy.writeSession(now: true)
        shy.flushSession()
        Browsers.save(now: true)
        Disk.drain()

        XCTAssertEqual(Session.read(space: shy.spaceID).tabs.map(\.url), row, "its tabs are in no space's session")
        XCTAssertFalse(row.contains(page.absoluteString))
        XCTAssertFalse(Browsers.saved.contains { $0 === shy })
        XCTAssertTrue(Browsers.saved.contains { $0 === normal })
        XCTAssertFalse(Browsers.read().contains { $0.id == shy.record.id }, "no line in windows.json: no window comes back at launch")
        XCTAssertFalse(Browsers.primary === shy, "never the window whose tabs the session files hold")
    }

    func testLinksFromOtherAppsAndTheMenusPagesGoToAWindowThatKeepsThings() {
        let normal = window(privately: false)
        let shy = window(privately: true)
        Front.shared.set(shy)
        defer { Front.shared.set(normal) }

        XCTAssertTrue(Browsers.frontBrowser === normal || !Browsers.frontBrowser.isPrivate)
        XCTAssertFalse(Browsers.ensureWindow().isPrivate)
    }

    // MARK: - closed

    func testClosingItEndsThePrivateSession() throws {
        _ = window(privately: false)
        let shy = window(privately: true)
        shy.open(page, foreground: true)
        let tabs = shy.tabs
        let closedBefore = Browsers.lastClosedAt
        let window = try XCTUnwrap(shy.window)

        Browsers.closing(window)

        XCTAssertFalse(Browsers.all.contains { $0 === shy }, "gone, not kept shut")
        XCTAssertTrue(shy.tabs.isEmpty, "its tabs, and the stores only they held, go with it")
        XCTAssertFalse(shy.shut)
        XCTAssertEqual(Browsers.lastClosedAt, closedBefore, "nothing for ⇧⌘T to bring back")
        XCTAssertFalse(tabs.isEmpty)
    }

    /// The last window open, a private one closed: retired all the same,
    /// never kept to come back with its pages.
    func testClosingItAsTheLastWindowStillEndsIt() throws {
        let shy = window(privately: true)
        let others = Browsers.all.filter { $0 !== shy && $0.isOpen && !$0.isPopup && !$0.isPrivate }
        for other in others { other.shut = true }
        defer { for other in others { other.shut = false } }
        let window = try XCTUnwrap(shy.window)

        Browsers.closing(window)

        XCTAssertFalse(Browsers.all.contains { $0 === shy })
        XCTAssertTrue(shy.tabs.isEmpty)
    }

    /// The last window that keeps things, closed beside a private one: kept
    /// shut with its tabs, as the last window always is, not retired.
    func testAPrivateWindowOpenDoesNotRetireTheLastOtherWindow() throws {
        let normal = window(privately: false)
        let others = Browsers.all.filter { $0 !== normal && $0.isOpen && !$0.isPopup && !$0.isPrivate }
        for other in others { other.shut = true }
        defer { for other in others { other.shut = false } }
        _ = window(privately: true)
        let window = try XCTUnwrap(normal.window)

        Browsers.closing(window)

        XCTAssertTrue(Browsers.all.contains { $0 === normal })
        XCTAssertTrue(normal.shut)
    }

    func testAPrivateTabClosedLeavesNothingForCommandShiftT() throws {
        let shy = window(privately: true)
        shy.open(page, foreground: true)
        let tab = try XCTUnwrap(shy.active)

        shy.close(tab)

        XCTAssertTrue(shy.recentlyClosed.isEmpty)
    }

    // MARK: - asked for

    func testShiftCommandNIsNewPrivateWindow() throws {
        let command = try XCTUnwrap(Command.named("file.newPrivateTab"))
        XCTAssertEqual(command.title, "New Private Window")
        let normal = window(privately: false)
        let count = Browsers.all.filter(\.isPrivate).count

        command.run(normal)

        let opened = Browsers.all.filter(\.isPrivate)
        XCTAssertEqual(opened.count, count + 1, "a window of its own")
        if let fresh = opened.last {
            made.append(fresh)
            XCTAssertTrue(fresh.tabs.allSatisfy(\.shy))
        }
        XCTAssertTrue(normal.tabs.allSatisfy { !$0.shy }, "nothing private in the window it was asked from")
    }

    func testOpenInPrivateWindowTakesTheAddress() throws {
        let opened = Browsers.newPrivateWindow(opening: page)
        made.append(opened)

        XCTAssertTrue(opened.isPrivate)
        XCTAssertEqual(opened.tabs.count, 1)
        XCTAssertEqual(opened.active?.shy, true)
        XCTAssertEqual(opened.active?.pending ?? opened.active?.address, page)
    }
}
