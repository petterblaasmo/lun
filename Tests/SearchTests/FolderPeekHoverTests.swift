import AppKit
import XCTest
@testable import Search

/// The pointer going from one folded pin folder's heading straight to the
/// next with List a folded folder's pages on (FolderPeek.hover, #1740): the
/// next one's list comes, whatever becomes of the last one's. The headings
/// are bare views in a window off every screen, and the test says what
/// SwiftUI would: which is come to, left or gone.
@MainActor
final class FolderPeekHoverTests: XCTestCase {
    private var browsers: [Browser] = []
    private var window: NSWindow!
    private var restorePreferences: (() -> Void)?
    /// Two folded folders of a page each, and the views behind their headings.
    private var folders: [UUID] = []
    private var headings: [NSView] = []

    private var browser: Browser { browsers[0] }

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        let prefs = Shared.prefs
        let previous = (prefs.defaultSidebar, prefs.usesTabGroups, prefs.listsPins, prefs.pinFolders,
                        prefs.sharesPins, prefs.pinFolderPeek)
        restorePreferences = {
            (prefs.defaultSidebar, prefs.usesTabGroups, prefs.listsPins, prefs.pinFolders,
             prefs.sharesPins, prefs.pinFolderPeek) = previous
        }
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        prefs.defaultSidebar = true
        prefs.usesTabGroups = false
        prefs.listsPins = true
        prefs.pinFolders = true
        prefs.sharesPins = false
        prefs.pinFolderPeek = true

        window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 400, height: 300),
                          styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderFrontRegardless()
        XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "never on a screen")
        browser.window = window

        var pages: [Search.Tab] = []
        for word in ["one", "two"] {
            if browser.tabs.last?.isBlank == false { browser.newTab() }
            let tab = try XCTUnwrap(browser.tabs.last)
            tab.restore(url: URL(string: "https://\(word).example/")!, title: word)
            pages.append(tab)
        }
        for tab in pages { browser.pin(tab, listed: true) }
        browser.newTab()
        for (row, tab) in pages.enumerated() {
            let folder = try XCTUnwrap(browser.newPinFolder(named: tab.title, holding: tab, rename: false))
            browser.setPinFolderFolded(folder, true)
            folders.append(folder)
            let heading = NSView(frame: NSRect(x: 0, y: 200 - 34 * row, width: 200, height: 32))
            window.contentView?.addSubview(heading)
            headings.append(heading)
        }
        FolderPeek.testInFront = true
        for folder in folders { XCTAssertNil(FolderPeek.refusal(folder, in: browser)) }
    }

    override func tearDown() async throws {
        FolderPeek.hide()
        FolderPeek.testInFront = false
        FolderPeek.testPointer = nil
        window?.close()
        for browser in browsers {
            PinFolders.set(browser.spaceID, [], from: nil)
            for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
            browser.closeAll()
            Session.write(now: true, space: browser.spaceID, Session.Shape(tabs: [], active: 0))
        }
        window = nil
        browsers.removeAll()
        folders.removeAll()
        headings.removeAll()
        restorePreferences?()
        try await super.tearDown()
    }

    /// The ordinary case: a rest on one heading brings its list.
    func testARestOnAHeadingBringsItsList() async {
        come(to: 0)
        await expectList(of: 0, "the folder's list never came")
    }

    /// The first folder's list is up as the pointer goes to the second. It
    /// goes before the second's delay is over, and took the second's with it.
    func testFromAnOpenListToTheNextFolder() async {
        come(to: 0)
        await expectList(of: 0, "the first folder's list never came")
        leave(0)
        come(to: 1)
        await expectList(of: 1, "the first list, going, called off the second's")
    }

    /// SwiftUI may tell of the heading come to before the one left.
    func testTheHeadingLeftIsToldOfLast() async {
        come(to: 0)
        come(to: 1)
        leave(0)
        await expectList(of: 1, "leaving the first heading called off the second's list")
    }

    /// Another heading scrolled out of the column, or folded away with the
    /// folder it is in.
    func testAnotherHeadingGoneFromTheColumn() async {
        come(to: 1)
        FolderPeek.gone(folders[0], from: browser)
        await expectList(of: 1, "another heading gone called off the list")
    }

    /// Two windows of a space draw the same folders: one's heading left or
    /// gone says nothing of the other's.
    func testTheSameFolderInAnotherWindow() async {
        let other = Browser(record: WindowRecord())
        browsers.append(other)
        come(to: 1)
        FolderPeek.hover(false, folder: folders[1], view: nil, in: other)
        FolderPeek.gone(folders[1], from: other)
        await expectList(of: 1, "the other window's heading called off this one's list")
    }

    /// Off every folder before the delay is over: no list, neither the
    /// last one's nor one before it.
    func testNoListOnceThePointerHasLeftEveryFolder() async {
        come(to: 0)
        leave(0)
        come(to: 1)
        leave(1)
        FolderPeek.testPointer = NSPoint(x: window.frame.maxX, y: window.frame.minY)
        await expectNoList()
    }

    /// The heading rested on gone itself: its list doesn't come.
    func testNoListOnceItsOwnHeadingIsGone() async {
        come(to: 0)
        FolderPeek.gone(folders[0], from: browser)
        await expectNoList()
    }

    /// Put away by a click, a key or a scroll elsewhere or as Lun goes to
    /// the back (`hide`), or by a page opened from the list: a list on its
    /// way for the next folder goes too.
    func testPutAwayCallsOffTheListOnItsWay() async throws {
        let page = try XCTUnwrap(browser.folderPeek(folders[0]).first)
        for putAway in [{ FolderPeek.hide() }, { FolderPeek.open(page, in: self.browser) }] {
            come(to: 0)
            await expectList(of: 0, "the first folder's list never came")
            leave(0)
            come(to: 1)
            putAway()
            await expectNoList()
        }
    }

    // MARK: - helpers

    /// The pointer onto a heading: told to FolderPeek, and where the open
    /// list looks for it.
    private func come(to row: Int) {
        let rect = window.convertToScreen(headings[row].convert(headings[row].bounds, to: nil))
        FolderPeek.testPointer = NSPoint(x: rect.midX, y: rect.midY)
        FolderPeek.hover(true, folder: folders[row], view: headings[row], in: browser)
    }

    private func leave(_ row: Int) {
        FolderPeek.hover(false, folder: folders[row], view: headings[row], in: browser)
    }

    private func expectList(of row: Int, _ message: String, line: UInt = #line) async {
        for _ in 0..<100 where FolderPeek.shown != folders[row] {
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(FolderPeek.shown, folders[row], message, line: line)
    }

    private func expectNoList(line: UInt = #line) async {
        try? await Task.sleep(for: .seconds(FolderPeek.delay + 0.3))
        XCTAssertFalse(FolderPeek.isShown, line: line)
    }
}
