import AppKit
import XCTest
@testable import Search

/// View › Show Sidebar Briefly (#301): the folded column out over the page from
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

    /// Out and in again before anything is drawn: it stays in. Fading under
    /// Reduce Motion it came out a turn later, after it had been put away.
    func testPressedTwiceAtOnceItStaysAway() async throws {
        defer { Motion.testReduceMotion = nil }
        for reduced in [false, true] {
            Motion.testReduceMotion = reduced
            try await withBrowser { browser, _ in
                browser.folded = true
                press(browser)
                XCTAssertTrue(browser.peeking, "Reduce Motion \(reduced)")
                press(browser)
                try await settle()
                XCTAssertFalse(browser.peeking, "Reduce Motion \(reduced)")
                XCTAssertFalse(browser.peekHeld || browser.fadeComes)
            }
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

    /// The View menu's line for it and the one above, which hides the tabs
    /// for good, are told apart in every state, the strip's as well.
    func testItsLineNeverReadsAsTheOneAboveIt() async throws {
        try await withBrowser { browser, _ in
            let folds = browser.prefs.foldsToIcons
            defer { browser.prefs.foldsToIcons = folds }
            browser.prefs.foldsToIcons = false
            for (sidebar, name) in [(true, "Sidebar"), (false, "Tab Bar")] {
                browser.sidebar = sidebar
                for (folded, held, fold, peek) in [
                    (false, false, "Hide \(name)", "Show \(name) Briefly"),
                    (true, false, "Show \(name)", "Show \(name) Briefly"),
                    (true, true, "Show \(name)", "Hide \(name)"),
                    // Never left so, only on the way there.
                    (false, true, "Hide \(name)", "Show \(name) Briefly"),
                ] {
                    (browser.folded, browser.peekHeld) = (folded, held)
                    XCTAssertEqual(browser.foldTitle, fold)
                    XCTAssertEqual(browser.peekColumnTitle, peek)
                }
            }
            (browser.folded, browser.peekHeld) = (false, false)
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

    /// Whatever is left to a later turn has been done by then.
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
