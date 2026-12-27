import AppKit
import WebKit
import XCTest
@testable import Search

/// "Which tab is this?" is asked for every port an extension opens, and goes
/// through all of a window's tabs. The answer is kept for a turn of the run
/// loop; none of these tests lets one pass, so every change they make is one
/// made in the same turn, after the answer was kept.
@available(macOS 15.4, *)
@MainActor
final class ExtensionTabLookupTests: XCTestCase {
    private var made: [Browser] = []
    private var folder: URL?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
    }

    override func tearDown() async throws {
        for browser in made {
            if Browsers.all.contains(where: { $0 === browser }) { Browsers.discard(browser) }
            browser.closeAll()
        }
        made.removeAll()
        folder.map { try? FileManager.default.removeItem(at: $0) }
        folder = nil
        try await super.tearDown()
    }

    private func context() async throws -> WKWebExtensionContext {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tab-lookup-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        self.folder = folder
        try Data(#"{"manifest_version": 3, "name": "Lookup", "version": "1"}"#.utf8)
            .write(to: folder.appendingPathComponent("manifest.json"))
        return WKWebExtensionContext(for: try await WKWebExtension(resourceBaseURL: folder))
    }

    private func window(_ pages: Int) -> Browser {
        let browser = Browser(record: WindowRecord())
        Browsers.register(browser)
        made.append(browser)
        for page in 0..<pages { browser.open(URL(string: "https://example.com/\(page)")!, foreground: false) }
        return browser
    }

    /// Each way it is asked, against the row itself.
    private func check(_ browser: Browser, _ context: WKWebExtensionContext, _ when: String, line: UInt = #line) {
        let extensions = Extensions.shared
        let row = browser.tabs.map(\.id)
        XCTAssertEqual(extensions.visibleTabs(of: browser, for: context).map(\.id), row, when, line: line)
        XCTAssertEqual(ExtensionWindow(owner: extensions, browser: browser).tabs(for: context).map { ($0 as? ExtensionTab)?.tab?.id }, row, when, line: line)
        for (place, tab) in browser.tabs.enumerated() {
            XCTAssertTrue(extensions.browser(of: tab) === browser, when, line: line)
            XCTAssertEqual(extensions.visibleIndex(of: tab, in: browser, for: context), place, when, line: line)
        }
    }

    func testAChangeInTheSameTurnIsSeenAtOnce() async throws {
        let context = try await context()
        let browser = window(4)
        check(browser, context, "to begin with")
        check(browser, context, "asked again")

        browser.open(URL(string: "https://example.com/new")!, foreground: false)
        check(browser, context, "after one was opened")

        let last = try XCTUnwrap(browser.tabs.last)
        browser.move(last, to: 0)
        check(browser, context, "after one was moved")

        let gone = browser.tabs[1]
        browser.close(gone)
        XCTAssertFalse(browser.tabs.contains { $0 === gone })
        check(browser, context, "after one was closed")
        XCTAssertNil(Extensions.shared.browser(of: gone), "a closed tab is in no window")
        XCTAssertEqual(Extensions.shared.visibleIndex(of: gone, in: browser, for: context), NSNotFound)
    }

    func testATabIsFoundInItsOwnWindow() async throws {
        let context = try await context()
        let one = window(2), other = window(3)
        check(one, context, "the first window")
        check(other, context, "the second")
        other.open(URL(string: "https://example.com/more")!, foreground: false)
        check(one, context, "the first, once the second changed")
        check(other, context, "the second, once it changed")
    }

    func testAPrivateTabIsStillKeptFromAnExtensionNotLetIn() async throws {
        let context = try await context()
        XCTAssertFalse(context.hasAccessToPrivateData)
        let shy = Browser(record: WindowRecord(), privately: true)
        Browsers.register(shy)
        made.append(shy)
        XCTAssertFalse(shy.tabs.isEmpty)
        for _ in 0..<2 {
            XCTAssertTrue(Extensions.shared.visibleTabs(of: shy, for: context).isEmpty)
            XCTAssertTrue(ExtensionWindow(owner: Extensions.shared, browser: shy).tabs(for: context).isEmpty)
        }
    }

    /// What tells a kept answer from an old one: the array itself, not what
    /// is in it. An equal row that is another array is looked at anew.
    func testARowIsTheSameOnlyWhileItIsTheSameArray() {
        var row = window(3).tabs
        let kept = row
        XCTAssertTrue(Extensions.same(kept, row))
        row.swapAt(0, 1)
        XCTAssertFalse(Extensions.same(kept, row), "moved: as long as before, but another array")
        row.swapAt(0, 1)
        XCTAssertFalse(Extensions.same(kept, row), "moved back: equal, still another")
        XCTAssertTrue(Extensions.same([], []))
    }
}
