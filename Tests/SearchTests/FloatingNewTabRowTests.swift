import AppKit
import XCTest
@testable import Search

/// ⌘T's floating field over a page, with nothing typed, offers New Tab as
/// its first row, picked: Return or a click opens an ordinary blank tab and
/// puts the field away (#1315). Typing replaces the list as before, and ↓
/// walks past the row. No window is shown.
@MainActor
final class FloatingNewTabRowTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func page() throws -> (Browser, Search.Tab, () -> Void) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let before = (prefs.floatingNewTab, prefs.recentInNewTab)
        prefs.floatingNewTab = true
        prefs.recentInNewTab = false
        let browser = Browser(record: WindowRecord())
        browser.welcoming = false
        browser.newsShowing = false
        browser.newTab()
        let tab = try XCTUnwrap(browser.active)
        tab.go(to: URL(string: "about:blank")!)
        XCTAssertFalse(tab.isBlank)
        XCTAssertFalse(browser.fieldShowing)
        return (browser, tab, {
            browser.closeAll()
            (prefs.floatingNewTab, prefs.recentInNewTab) = before
        })
    }

    private func isNewTabRow(_ offer: Suggestion?) -> Bool {
        if case .command(.newTab) = offer?.kind { return true }
        return false
    }

    func testTheEmptyFieldOffersNewTabFirstAndPicked() throws {
        let (browser, _, done) = try page()
        defer { done() }
        browser.launch()
        XCTAssertTrue(browser.launching)
        XCTAssertTrue(isNewTabRow(browser.offers.first), "\(browser.offers)")
        XCTAssertEqual(browser.offers.first?.key, "New Tab")
        XCTAssertEqual(browser.picked, 0)
        XCTAssertEqual(browser.completed, "", "the field stays empty, its placeholder showing")
    }

    func testTypingReplacesTheListAndEmptyingBringsItBack() throws {
        let (browser, _, done) = try page()
        defer { done() }
        browser.launch()
        browser.typed = "weather"
        XCTAssertFalse(browser.offers.contains(where: isNewTabRow), "\(browser.offers)")
        browser.typed = ""
        XCTAssertTrue(isNewTabRow(browser.offers.first))
        XCTAssertEqual(browser.picked, 0)
    }

    func testReturnOpensABlankTabAndPutsTheFieldAway() throws {
        let (browser, tab, done) = try page()
        defer { done() }
        let count = browser.tabs.count
        browser.launch()
        browser.submit()
        XCTAssertFalse(browser.launching, "the field over the page is put away")
        XCTAssertEqual(browser.tabs.count, count + 1)
        let front = try XCTUnwrap(browser.active)
        XCTAssertTrue(front.isBlank)
        XCTAssertNotEqual(front.id, tab.id)
        XCTAssertTrue(browser.tabs.contains { $0.id == tab.id }, "the page stays open")
    }

    func testAClickOnTheRowOpensABlankTab() throws {
        let (browser, tab, done) = try page()
        defer { done() }
        let count = browser.tabs.count
        browser.launch()
        browser.take(try XCTUnwrap(browser.offers.first))
        XCTAssertFalse(browser.launching)
        XCTAssertEqual(browser.tabs.count, count + 1)
        XCTAssertTrue(browser.active?.isBlank == true)
        XCTAssertNotEqual(browser.activeID, tab.id)
    }

    func testDownWalksPastTheRow() throws {
        let (browser, _, done) = try page()
        defer { done() }
        browser.prefs.recentInNewTab = true
        let recent = URL(string: "https://recent.example/")!
        browser.history.record(recent, title: "Recent")
        defer { browser.history.forget(History.identity(for: recent)) }
        browser.launch()
        XCTAssertTrue(isNewTabRow(browser.offers.first))
        XCTAssertGreaterThan(browser.offers.count, 1, "\(browser.offers)")
        XCTAssertEqual(browser.picked, 0)
        browser.walk(1)
        XCTAssertEqual(browser.picked, 1)
        XCTAssertEqual(browser.completed, browser.offers[1].key, "walked to, the field shows the place")
        browser.walk(-1)
        browser.walk(-1)
        XCTAssertNil(browser.picked)
        XCTAssertEqual(browser.completed, "")
        XCTAssertFalse(isNewTabRow(browser.offers.dropFirst().first))
    }

    func testOnlyInTheFloatingField() throws {
        let (browser, _, done) = try page()
        defer { done() }
        // ⌘L over the page, emptied.
        browser.edit()
        browser.typed = ""
        XCTAssertFalse(browser.offers.contains(where: isNewTabRow))
        browser.dismiss()
        // ⌘K.
        browser.summon()
        XCTAssertFalse(browser.offers.contains(where: isNewTabRow))
        browser.dismiss()
        // A blank tab's own field.
        browser.prefs.floatingNewTab = false
        browser.launch()
        XCTAssertTrue(browser.active?.isBlank == true)
        XCTAssertFalse(browser.offers.contains(where: isNewTabRow))
    }

    func testFromNewTabInGroupTheBlankTabJoinsTheGroup() throws {
        let (browser, tab, done) = try page()
        defer { done() }
        let group = browser.addTabGroup(containing: tab)
        browser.newTab(inGroup: group)
        XCTAssertTrue(browser.launching)
        browser.submit()
        XCTAssertFalse(browser.launching)
        let front = try XCTUnwrap(browser.active)
        XCTAssertTrue(front.isBlank)
        XCTAssertEqual(front.groupID, group)
    }
}
