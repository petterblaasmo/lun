import AppKit
import XCTest
@testable import Search

/// ⌘T on a new tab with words typed in it keeps them there and opens
/// another tab (#743). With nothing typed, ⌘T still stays on the empty
/// tab, so no row of empty tabs builds up. No window is shown.
@MainActor
final class CommandTKeepsTypedTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func window(privately: Bool = false) -> (Browser, () -> Void) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let floating = prefs.floatingNewTab
        prefs.floatingNewTab = false
        let browser = Browser(record: WindowRecord(), privately: privately)
        browser.welcoming = false
        browser.newsShowing = false
        return (browser, {
            browser.closeAll()
            prefs.floatingNewTab = floating
        })
    }

    private func blanks(_ browser: Browser) -> [Tab] {
        browser.tabs.filter { $0.pin == nil && $0.isBlank }
    }

    func testCommandTOnAnEmptyNewTabStaysThere() {
        let (browser, done) = window()
        defer { done() }
        browser.tabs.last?.restore(url: URL(string: "https://one.example/")!, title: "one")
        browser.launch()
        let first = browser.activeID
        browser.launch()
        browser.launch()
        XCTAssertEqual(blanks(browser).count, 1, "no row of empty tabs")
        XCTAssertEqual(browser.activeID, first)
    }

    func testWordsTypedInANewTabStayAndCommandTOpensAnother() throws {
        let (browser, done) = window()
        defer { done() }
        browser.tabs.last?.restore(url: URL(string: "https://one.example/")!, title: "one")
        browser.launch()
        let first = try XCTUnwrap(browser.active)
        XCTAssertTrue(first.isBlank)
        browser.typed = "weather in hel"
        browser.launch()
        XCTAssertNotEqual(browser.activeID, first.id, "⌘T opened another tab")
        XCTAssertEqual(blanks(browser).count, 2)
        XCTAssertEqual(browser.typed, "", "the new one is empty")
        XCTAssertEqual(first.draft, "weather in hel", "what was typed was not cleared")
        // An empty one now: ⌘T again stays on it.
        let second = browser.activeID
        browser.launch()
        XCTAssertEqual(browser.activeID, second)
        XCTAssertEqual(blanks(browser).count, 2)
        // Back on the first, the words are still there.
        browser.select(first)
        XCTAssertEqual(browser.typed, "weather in hel")
    }

    func testOnlySpacesTypedStillStays() {
        let (browser, done) = window()
        defer { done() }
        browser.tabs.last?.restore(url: URL(string: "https://one.example/")!, title: "one")
        browser.launch()
        let first = browser.activeID
        browser.typed = "   "
        browser.launch()
        XCTAssertEqual(browser.activeID, first)
        XCTAssertEqual(blanks(browser).count, 1)
    }

    func testAPrivateNewTabKeepsItsWordsToo() throws {
        let (browser, done) = window(privately: true)
        defer { done() }
        browser.launch()
        let first = try XCTUnwrap(browser.active)
        XCTAssertTrue(first.isBlank && first.shy)
        browser.typed = "gift ideas"
        browser.launch()
        XCTAssertNotEqual(browser.activeID, first.id, "⌘T opened another private tab")
        XCTAssertEqual(first.draft, "gift ideas")
        XCTAssertEqual(blanks(browser).count, 2)
    }
}
