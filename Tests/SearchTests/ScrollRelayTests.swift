import AppKit
import WebKit
import XCTest
@testable import Search

/// A page says where it is as it scrolls only while the reading fill or
/// Scroll Together wants it, and how tall it is whatever is on (#994). The
/// page is never put in a window.
@MainActor
final class ScrollRelayTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testReadingSettingControlsAnAlreadyLoadedPage() async throws {
        let (browser, tab) = try await loaded()
        defer { withExtendedLifetime(browser) {} }
        let prefs = Shared.prefs
        let saved = prefs.showsReading
        let stored = Store.settings.object(forKey: "tabs.reading")
        defer {
            tab.close()
            prefs.showsReading = saved
            Store.settings.set(stored, forKey: "tabs.reading")
        }

        let height = try XCTUnwrap(tab.screens)
        _ = try await tab.web.callAsyncJavaScript(
            "document.body.style.height = '8000px';", arguments: [:], in: nil, contentWorld: Web.world)
        try await waitFor("the new page height while the fill is off") { (tab.screens ?? 0) > height }

        try await scroll(tab, to: 500)
        XCTAssertEqual(tab.reading, 0)

        prefs.showsReading = true
        try await waitFor("where it is once the fill is on") { tab.reading > 0 }

        prefs.showsReading = false
        let stopped = tab.reading
        try await scroll(tab, to: 1000)
        XCTAssertEqual(tab.reading, stopped)

        prefs.showsReading = true
        try await waitFor("where it is once the fill is on again") { tab.reading > stopped }
    }

    func testScrollTogetherHasThePageSayWhereItIs() async throws {
        let (browser, tab) = try await loaded()
        defer { withExtendedLifetime(browser) {} }
        let prefs = Shared.prefs
        let saved = prefs.showsReading
        let stored = Store.settings.object(forKey: "tabs.reading")
        defer {
            tab.close()
            prefs.showsReading = saved
            Store.settings.set(stored, forKey: "tabs.reading")
        }

        try await scroll(tab, to: 500)
        XCTAssertEqual(tab.reading, 0)

        tab.scrollsTogether = true
        try await waitFor("where it is with Scroll Together on") { tab.reading > 0 }
        let first = tab.reading
        try await scroll(tab, to: 1500)
        try await waitFor("where it went with Scroll Together on") { tab.reading > first }

        tab.scrollsTogether = false
        try await Task.sleep(for: .milliseconds(100))
        let stopped = tab.reading
        try await scroll(tab, to: 2500)
        XCTAssertEqual(tab.reading, stopped)
    }

    /// A tall page in a bench tab, the fill off and nothing paired.
    private func loaded() async throws -> (Browser, Tab) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        Shared.prefs.showsReading = false
        let browser = Browser(record: WindowRecord())
        let tab = Tab(bench: true)
        browser.prepare(tab)
        tab.web.frame = CGRect(x: 0, y: 0, width: 600, height: 400)
        tab.web.loadHTMLString("<!doctype html><body style='height: 4000px'></body>", baseURL: nil)
        try await waitFor("the page's height") { (tab.screens ?? 0) > 1 }
        return (browser, tab)
    }

    private func scroll(_ tab: Tab, to y: Int) async throws {
        _ = try await tab.web.callAsyncJavaScript(
            "window.scrollTo(0, y); window.dispatchEvent(new Event('scroll'));",
            arguments: ["y": y], in: nil, contentWorld: Web.world)
        try await Task.sleep(for: .milliseconds(250))
    }

    private func waitFor(_ report: String, _ condition: () -> Bool) async throws {
        for _ in 0..<100 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("The page did not report \(report)")
    }
}
