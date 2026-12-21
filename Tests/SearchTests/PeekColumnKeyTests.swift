import AppKit
import XCTest
@testable import Search

/// View › Peek at Sidebar (#301): the folded column out over the page from
/// the keyboard, as the pointer at the edge brings it, nothing docked. Held
/// out until the key again, a tab picked or ⌘S; with the column beside the
/// page there is nothing for it to do.
@MainActor
final class PeekColumnKeyTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testTheKeyBringsTheFoldedColumnOutAndPutsItAway() async throws {
        try await withBrowser { browser, _ in
            browser.folded = true
            XCTAssertTrue(browser.canPeekColumn)
            press(browser)
            try await settle()
            XCTAssertTrue(browser.peekHeld, "held by the key")
            XCTAssertTrue(browser.peeking, "out over the page")
            XCTAssertTrue(browser.folded, "nothing docked")
            press(browser)
            try await settle()
            XCTAssertFalse(browser.peekHeld)
            XCTAssertFalse(browser.peeking, "the same key puts it away")
            XCTAssertTrue(browser.folded)
        }
    }

    func testPickingATabPutsItAway() async throws {
        try await withBrowser { browser, first in
            browser.newTab()
            let second = try XCTUnwrap(browser.tabs.last)
            second.restore(url: URL(string: "about:blank#second")!, title: "Second")
            browser.select(first)
            browser.folded = true
            press(browser)
            try await settle()
            XCTAssertTrue(browser.peeking)
            browser.select(second)
            try await settle()
            XCTAssertFalse(browser.peekHeld)
            XCTAssertFalse(browser.peeking, "a tab picked puts it away")
        }
    }

    func testDockingItEndsTheHold() async throws {
        try await withBrowser { browser, _ in
            browser.folded = true
            press(browser)
            try await settle()
            browser.toggleFold()
            try await settle()
            XCTAssertFalse(browser.folded, "⌘S docks it")
            XCTAssertFalse(browser.peekHeld, "and the key has nothing left to put away")
            XCTAssertFalse(browser.canPeekColumn)
        }
    }

    func testNothingToDoWithTheColumnBesideThePage() async throws {
        try await withBrowser { browser, _ in
            browser.folded = false
            XCTAssertFalse(browser.canPeekColumn, "disabled")
            press(browser)
            try await settle()
            XCTAssertFalse(browser.peekHeld)
            XCTAssertFalse(browser.peeking)
        }
    }

    func testHasNoKeyUntilYouGiveIt() {
        let command = Command.named("view.peekColumn")
        XCTAssertNotNil(command)
        XCTAssertEqual(command?.section, .view)
        XCTAssertNil(command?.baseKey, "⌘S is the fold's")
    }

    /// As a key of your own runs it, through its command.
    private func press(_ browser: Browser) {
        guard let command = Command.named("view.peekColumn") else { return XCTFail("no view.peekColumn command") }
        command.run(browser)
    }

    /// Under Reduce Motion the column fades, and comes out on the next turn.
    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(100))
    }

    private func withBrowser(_ body: (Browser, Tab) async throws -> Void) async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        let prefs = browser.prefs
        let saved = (prefs.defaultSidebar, prefs.sideHides)
        prefs.defaultSidebar = true
        prefs.sideHides = false
        browser.newTab()
        let tab = try XCTUnwrap(browser.tabs.last)
        tab.restore(url: URL(string: "about:blank#peek")!, title: "Peek")
        browser.select(tab)
        do {
            try await body(browser, tab)
        } catch {
            browser.closeAll()
            (prefs.defaultSidebar, prefs.sideHides) = saved
            throw error
        }
        browser.closeAll()
        (prefs.defaultSidebar, prefs.sideHides) = saved
    }
}
