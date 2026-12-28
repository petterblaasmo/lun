import AppKit
import Combine
import WebKit
import XCTest
@testable import Search

/// The menu bar is drawn again when the page in front changes what greys its
/// items. A tab says that itself and the window says nothing, so Share and
/// Boost stayed grey in the menus on a page opened in an empty tab. It was put
/// right by luck: ⌘ going down drew everything.
@MainActor
final class FrontMenusTests: XCTestCase {
    private var browsers: [Browser] = []
    private var watching: Set<AnyCancellable> = []
    private var told = 0

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
    }

    override func tearDown() async throws {
        watching.removeAll()
        for browser in browsers { browser.closeAll() }
        browsers.removeAll()
    }

    func testAnEmptyTabThatBecomesAPageDrawsTheMenusAgain() async throws {
        let (front, browser) = try await makeFront()
        let tab = try XCTUnwrap(browser.active)
        XCTAssertTrue(tab.isBlank)
        tab.restore(url: try XCTUnwrap(URL(string: "https://example.invalid/one")), title: "one")
        try await turn()
        XCTAssertGreaterThan(told, 0, "the page is there to share, print and boost")

        // Nothing greys on any of these.
        front.menusDrawn()
        told = 0
        tab.name = "Renamed"
        tab.noisy = true
        try await turn()
        XCTAssertEqual(told, 0, "drawn again for what no menu shows")
    }

    func testTheFirstStepOnDrawsBack() async throws {
        let (front, browser) = try await makeFront()
        let tab = browser.open(try XCTUnwrap(URL(string: "about:blank")), foreground: true)
        tab.web.frame = NSRect(x: 0, y: 0, width: 700, height: 500)
        tab.web.loadHTMLString("<h1>First</h1>", baseURL: URL(string: "https://example.invalid/first"))
        try await waitUntil("the page is there") {
            guard !tab.web.isLoading, !tab.loading else { return false }
            return (try? await tab.web.evaluateJavaScript("document.body.innerText")) as? String == "First"
        }
        try await turn()
        front.menusDrawn()
        told = 0
        _ = try await tab.web.evaluateJavaScript("history.pushState({}, '', '/second')")
        try await waitUntil("Back turned on") { tab.canGoBack }
        try await turn()
        XCTAssertGreaterThan(told, 0, "Tabs › Back is grey on a page with one behind it")
    }

    func testOnlyTheTabInFrontCounts() async throws {
        let (front, browser) = try await makeFront()
        let behind = try XCTUnwrap(browser.active)
        behind.restore(url: try XCTUnwrap(URL(string: "https://example.invalid/one")), title: "one")
        browser.newTab()
        let ahead = try XCTUnwrap(browser.active)
        XCTAssertFalse(ahead === behind)
        try await turn()
        front.menusDrawn()
        told = 0
        behind.restore(url: try XCTUnwrap(URL(string: "https://other.invalid/two")), title: "two")
        try await turn()
        XCTAssertEqual(told, 0, "a tab out of sight")
        ahead.restore(url: try XCTUnwrap(URL(string: "https://example.invalid/three")), title: "three")
        try await turn()
        XCTAssertGreaterThan(told, 0, "the one picked since")
    }

    /// A tab that may sleep now says nothing, so Put to Sleep is looked at as
    /// the menu bar is used.
    func testTheMenuBarInUseDrawsTheMenusAgain() async throws {
        let (front, _) = try await makeFront()
        let was = NSApp.mainMenu
        let bar = NSMenu()
        bar.addItem(NSMenuItem(title: "Tabs", action: nil, keyEquivalent: ""))
        NSApp.mainMenu = bar
        defer { NSApp.mainMenu = was }
        try await turn()
        told = 0
        withExtendedLifetime(front) {
            NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: NSMenu())
            XCTAssertEqual(told, 0, "a page's or a tab's own menu shows nothing of these")
            NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: bar)
            XCTAssertEqual(told, 1)
        }
    }

    /// An empty tab in front, the menus drawn with it, and what they are told
    /// after that beyond what the window says itself, counted in `told`.
    private func makeFront() async throws -> (Front, Browser) {
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        if browser.active?.isBlank != true { browser.newTab() }
        let front = Front()
        front.set(browser)
        try await turn()
        front.menusDrawn()
        front.objectWillChange.sink { [weak self] _ in MainActor.assumeIsolated { self?.told += 1 } }.store(in: &watching)
        browser.objectWillChange.sink { [weak self] _ in MainActor.assumeIsolated { self?.told -= 1 } }.store(in: &watching)
        return (front, browser)
    }

    /// Past the end of this turn of the run loop, and the look taken then.
    private func turn() async throws { try await Task.sleep(nanoseconds: 100_000_000) }

    private func waitUntil(_ what: String, _ done: () async -> Bool) async throws {
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            if await done() { return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTFail("never: \(what)")
        throw NSError(domain: "FrontMenusTests", code: 1)
    }
}
