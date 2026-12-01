import AppKit
import WebKit
import XCTest
@testable import Search

/// Tabs › Put to Sleep on a key of your own (#312): the tab on screen never
/// sleeps, so the command goes back to the tab you were on before, as a
/// quick ⌃Tab does, and then lets the one left go, a pin in the space on
/// screen too (#399). With nowhere to go, or with the tab in front kept
/// awake for another reason, it does nothing.
@MainActor
final class SleepFrontTests: XCTestCase {
    private var browser: Browser!

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        browser = Browser(record: WindowRecord())
    }

    override func tearDown() {
        browser.closeAll()
        browser = nil
    }

    func testGoesBackToTheTabBeforeThenSleepsTheOneLeft() async throws {
        let first = try await page("first")
        let second = try await page("second")
        browser.select(first)
        browser.select(second)
        let planned = try XCTUnwrap(browser.frontSleep)
        XCTAssertTrue(planned.tab === second)
        XCTAssertTrue(planned.back === first, "the tab you were on before")
        press()
        XCTAssertEqual(browser.activeID, first.id, "gone back first")
        let deadline = Date().addingTimeInterval(5)
        while !second.asleep, Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(second.asleep, "then put to sleep")
        XCTAssertNil(second.built)
        XCTAssertFalse(first.asleep)
    }

    func testDisabledWithNoOtherTab() async throws {
        let only = try await page("only")
        browser.select(only)
        // A new window's own empty tab, gone: nothing else in the row.
        for other in browser.tabs where other !== only { browser.close(other) }
        XCTAssertEqual(browser.tabs.count, 1)
        XCTAssertNil(browser.frontSleep)
        press()
        XCTAssertEqual(browser.activeID, only.id)
        XCTAssertFalse(only.asleep)
    }

    func testStaysPutWhenTheTabInFrontIsKeptAwake() async throws {
        let first = try await page("first")
        let playing = try await page("playing")
        playing.noisy = true
        browser.select(first)
        browser.select(playing)
        XCTAssertNil(browser.frontSleep, "a tab playing sound stays awake")
        press()
        XCTAssertEqual(browser.activeID, playing.id, "not gone from for nothing")
        playing.noisy = false
    }

    /// By hand, a pin in the space on screen goes to sleep too (#399).
    func testPutsAPinInFrontToSleep() async throws {
        let first = try await page("first")
        let pinned = try await page("pinned")
        pinned.pin = "P"
        browser.select(first)
        browser.select(pinned)
        let planned = try XCTUnwrap(browser.frontSleep)
        XCTAssertTrue(planned.tab === pinned)
        press()
        XCTAssertEqual(browser.activeID, first.id, "gone back first")
        let deadline = Date().addingTimeInterval(5)
        while !pinned.asleep, Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(pinned.asleep, "then put to sleep")
        XCTAssertTrue(browser.tabs.contains { $0 === pinned }, "still in its row")
        pinned.pin = nil
    }

    func testHasNoKeyUntilYouGiveIt() {
        let command = Command.named("tabs.sleep")
        XCTAssertEqual(command?.section, .tabs)
        XCTAssertNil(command?.baseKey)
    }

    /// As a key of your own runs it, through its command.
    private func press() {
        guard let command = Command.named("tabs.sleep") else { return XCTFail("no tabs.sleep command") }
        command.run(browser)
    }

    /// A tab in the row with its page loaded and done loading.
    private func page(_ name: String) async throws -> Tab {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let tab = Tab(configuration: configuration)
        let url = try XCTUnwrap(URL(string: "https://\(name).example/"))
        tab.setAddressOptimistically(url)
        let web = tab.web
        web.loadHTMLString("<title>\(name)</title>", baseURL: url)
        let deadline = Date().addingTimeInterval(5)
        while (web.title != name || web.isLoading || tab.loading) && Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        browser.prepare(tab)
        browser.insert(tab, at: browser.tabs.count)
        return tab
    }
}
