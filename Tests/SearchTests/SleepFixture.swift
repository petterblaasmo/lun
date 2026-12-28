import WebKit
import XCTest
@testable import Search

/// A tab put to sleep and woken as the browser does it, for the tests of
/// what comes back with it. No window is shown: the page lives in none.
@MainActor
enum SleepFixture {
    /// A tab of `browser`, out of sight, with sites' data of its own.
    static func tab(in browser: Browser) -> Search.Tab {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        // In no window, the page's timers would be slowed.
        configuration.preferences.inactiveSchedulingPolicy = .none
        let tab = Search.Tab(configuration: configuration)
        browser.prepare(tab)
        browser.insert(tab, at: browser.tabs.count)
        return tab
    }

    /// Sent to `url`, and there.
    static func open(_ url: URL, in tab: Search.Tab, file: StaticString = #filePath, line: UInt = #line) async throws {
        size(tab)
        let before = tab.documentGeneration
        tab.go(to: url)
        try await arrived(tab, at: url, after: before, file: file, line: line)
    }

    /// What `Browser.sleep` answers: "asleep", or why not.
    static func sleep(_ tab: Search.Tab, in browser: Browser) async -> String {
        await withCheckedContinuation { c in browser.sleep(tab) { c.resume(returning: $0) } }
    }

    /// Woken, and its page there again. Loaded about a second late: it
    /// waits that long for a window first (Tab.continueLoadAndVerify).
    static func wake(_ tab: Search.Tab, file: StaticString = #filePath, line: UInt = #line) async throws {
        let url = try XCTUnwrap(tab.address, file: file, line: line)
        let before = tab.documentGeneration
        XCTAssertTrue(tab.wake(), file: file, line: line)
        size(tab)
        try await arrived(tab, at: url, after: before, file: file, line: line)
    }

    /// A document of its own at `url`, come in since the tab's `before`th.
    static func arrived(_ tab: Search.Tab, at url: URL, after before: UInt64, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<500 {
            if tab.documentGeneration != before, let web = tab.built, web.url == url, !web.isLoading, !tab.loading { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("\(url) never arrived", file: file, line: line)
    }

    /// Asked again until it is `wanted`, for what a page does a moment later.
    static func value<T: Equatable>(_ script: String, in tab: Search.Tab, until wanted: T) async throws -> T? {
        var value: T?
        for _ in 0..<200 {
            value = try await tab.web.evaluateJavaScript(script) as? T
            if value == wanted { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        return value
    }

    private static func size(_ tab: Search.Tab) {
        tab.web.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
    }
}

extension KeptSession.Kept {
    /// Whether `text`, in plain letters, is somewhere in it.
    func holds(_ text: String) -> Bool {
        switch self {
        case .whole(let data): data.range(of: Data(text.utf8)) != nil
        case .page(let json): json.contains(text)
        }
    }
}
