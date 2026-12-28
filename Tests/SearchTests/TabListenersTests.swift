import AppKit
import WebKit
import XCTest
@testable import Search

/// What a window listens to in its tabs goes with each tab: the window's own
/// set stays the size it was, however many tabs open and close over a run
/// (each closed tab used to leave five there), a tab prepared again is
/// listened to once, and one moved to another window is heard there and no
/// longer here. The row key the column drew it under goes with it. No window
/// is put up: the windows are browsers alone.
@MainActor
final class TabListenersTests: XCTestCase {
    private var made: [Browser] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
    }

    override func tearDown() {
        for browser in made { browser.closeAll() }
        made = []
        super.tearDown()
    }

    private func window() -> Browser {
        let browser = Browser(record: WindowRecord())
        made.append(browser)
        return browser
    }

    private func tab(_ name: String, in browser: Browser) -> Tab {
        let tab = Tab(configuration: Web.configuration(space: browser.spaceID))
        browser.prepare(tab)
        tab.restore(url: URL(string: "about:blank#\(name)")!, title: name)
        browser.insert(tab, at: browser.tabs.count)
        return tab
    }

    func testClosedTabsLeaveNothingInTheWindow() {
        let browser = window()
        let before = browser.listeningCount
        for n in 0..<40 {
            let page = tab("page\(n)", in: browser)
            XCTAssertFalse(page.listeners.isEmpty)
            _ = browser.rowKey(page)
            browser.close(page)
            XCTAssertTrue(page.listeners.isEmpty)
            XCTAssertNil(browser.rowKeys[page.id])
        }
        XCTAssertEqual(browser.listeningCount, before)
    }

    func testATabIsListenedToOnceHoweverOftenItIsPrepared() {
        let browser = window()
        let page = tab("again", in: browser)
        let once = page.listeners.count
        XCTAssertGreaterThan(once, 0)
        browser.prepare(page)
        browser.prepare(page)
        XCTAssertEqual(page.listeners.count, once)
    }

    func testClosingATabKeepsTheOtherRowsKeys() {
        let browser = window()
        let stays = tab("stays", in: browser)
        let key = browser.rowKey(stays)
        for n in 0..<8 {
            let page = tab("page\(n)", in: browser)
            XCTAssertNotEqual(browser.rowKey(page), key)
            browser.close(page)
        }
        XCTAssertEqual(browser.rowKey(stays), key)
    }

    /// The window hears a page's sound stop as the page is let go of, and
    /// only then lets the tab go.
    func testATabClosedWhilePlayingIsQuietInTheWindow() {
        let browser = window()
        let page = tab("song", in: browser)
        page.noisy = true
        XCTAssertEqual(browser.sounding, [page.id])
        browser.close(page)
        XCTAssertTrue(browser.sounding.isEmpty)
    }

    func testAClosedTabBroughtBackIsHeard() throws {
        let browser = window()
        _ = tab("other", in: browser)
        let page = tab("back", in: browser)
        let count = page.listeners.count
        browser.close(page)
        browser.reopen(try XCTUnwrap(browser.recentlyClosed.first))
        let back = try XCTUnwrap(browser.active)
        XCTAssertFalse(back === page)
        XCTAssertEqual(back.listeners.count, count)
        back.noisy = true
        XCTAssertEqual(browser.sounding, [back.id])
    }

    func testATabMovedIsHeardByItsNewWindowAlone() {
        let one = window(), two = window()
        _ = tab("other", in: one)
        let page = tab("moved", in: one)
        let count = page.listeners.count
        let here = one.listeningCount, there = two.listeningCount
        _ = one.rowKey(page)

        one.moveToWindow(page, two)

        XCTAssertTrue(two.tabs.contains { $0 === page })
        XCTAssertEqual(page.listeners.count, count, "listened to once, not by both")
        XCTAssertEqual(one.listeningCount, here)
        XCTAssertEqual(two.listeningCount, there)
        XCTAssertNil(one.rowKeys[page.id])
        page.noisy = true
        XCTAssertEqual(two.sounding, [page.id])
        XCTAssertTrue(one.sounding.isEmpty)
        page.noisy = false
        XCTAssertTrue(two.sounding.isEmpty)
    }

    /// Playing as it goes: the window it came from forgets it, and the one
    /// it comes to, which heard nothing start, knows.
    func testATabMovedWhilePlayingPlaysInItsNewWindow() {
        let one = window(), two = window()
        _ = tab("other", in: one)
        let page = tab("song", in: one)
        _ = page.web
        page.noisy = true
        XCTAssertEqual(one.sounding, [page.id])

        one.moveToWindow(page, two)

        XCTAssertTrue(page.noisy, "the page went over as it was")
        XCTAssertTrue(one.sounding.isEmpty)
        XCTAssertEqual(two.sounding, [page.id])
    }

    /// A small window whose browser window closed is another one's now, and
    /// so is what happens in its page (LittleWindow.rehome).
    func testASmallWindowsTabIsHeardByTheWindowThatKeepsIt() throws {
        let leaving = window(), heir = window()
        let page = Tab(configuration: Web.configuration(space: leaving.spaceID))
        leaving.prepare(page)
        page.restore(url: URL(string: "about:blank#small")!, title: "small")
        LittleWindow.show(page, for: leaving, front: false)
        let little = try XCTUnwrap(LittleWindow.all.last)
        defer { little.close() }

        LittleWindow.rehome(from: leaving, to: heir)

        page.noisy = true
        XCTAssertEqual(heir.sounding, [page.id])
        XCTAssertTrue(leaving.sounding.isEmpty)
    }
}
