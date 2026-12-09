import AppKit
import WebKit
import XCTest
@testable import Search

/// A tab the bench opens in a window, or one put in for an extension's new
/// tab page, has that window's sign-ins, not those of the space last in
/// front (Spaces.current), which can be another profile's (#1307, upstream
/// Search #2276). Without a window on screen.
@MainActor
final class BenchTabSpaceTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testABenchTabHasItsWindowsStoreNotTheFrontOnes() throws {
        try withSpaceInFront { browser, front in
            let tab = browser.benchOpen(URL(string: "about:blank#bench")!)
            XCTAssertTrue(tab.store === Spaces.store(for: browser.spaceID), "The window's own sign-ins")
            XCTAssertFalse(tab.store === Spaces.store(for: front), "…not the front space's")
        }
    }

    func testAPrivateBenchTabStaysPrivate() throws {
        try withSpaceInFront { browser, front in
            let tab = browser.benchOpen(URL(string: "about:blank#shy")!, shy: true)
            XCTAssertTrue(tab.shy)
            XCTAssertFalse(tab.store.isPersistent, "A store of its own that leaves nothing behind")
            XCTAssertFalse(tab.store === Spaces.store(for: front))
        }
    }

    func testANewTabPageSwapHasItsWindowsStore() throws {
        try withSpaceInFront { browser, front in
            let blank = try XCTUnwrap(browser.active)
            browser.replaceNewTab(blank, with: URL(string: "about:blank#page")!)
            let page = try XCTUnwrap(browser.active)
            XCTAssertFalse(page === blank)
            XCTAssertTrue(page.store === Spaces.store(for: browser.spaceID), "The window's own sign-ins")
            XCTAssertFalse(page.store === Spaces.store(for: front), "…not the front space's")
        }
    }

    /// A window on its first space, while a space signed out of it, with a
    /// store of its own, was the last in front.
    private func withSpaceInFront(_ body: (Browser, UUID) throws -> Void) throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        browser.leaveFiles()
        let prefs = browser.prefs
        let saved = (prefs.usesSpaces, Spaces.current)
        prefs.usesSpaces = true
        let front = Space(id: UUID(), name: "Front", colour: 1, sharesSignIns: false)
        Spaces.known[front.id] = front
        Spaces.current = front.id
        defer {
            browser.closeAll()
            Spaces.known[front.id] = nil
            prefs.usesSpaces = saved.0
            Spaces.current = saved.1
        }
        XCTAssertNotEqual(browser.spaceID, front.id)
        XCTAssertFalse(Spaces.store(for: browser.spaceID) === Spaces.store(for: front.id), "Two stores to tell apart")
        try body(browser, front.id)
    }
}
