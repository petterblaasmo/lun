import AppKit
import WebKit
import XCTest
@testable import Search

/// File › Save Page As…: one web archive of the tab it was asked for, that
/// opens again.
@MainActor
final class PageSaveTests: XCTestCase {
    private var browsers: [Browser] = []
    private var pages: [URL] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
    }

    override func tearDown() async throws {
        // Closed, or their tabs are in the session the next window opens
        // with: PinDragTests, run after, found one too many (#1000).
        browsers.forEach { $0.closeAll() }
        browsers.removeAll()
        pages.forEach { try? FileManager.default.removeItem(at: $0) }
        pages.removeAll()
        XCTAssertTrue(NSApp.windows.allSatisfy { !$0.isVisible }, "a window was shown")
        XCTAssertFalse(NSApp.isActive)
    }

    func testSaveKeepsRequestedTabAfterActiveTabChanges() async throws {
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        let requested = try await page("Requested page", in: browser)
        let other = try await page("Different active page", in: browser)
        browser.activeID = requested.id
        let captured = try XCTUnwrap(browser.active)
        browser.activeID = other.id

        let file = try await save(captured, in: browser)
        defer { try? FileManager.default.removeItem(at: file) }
        let archive = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: Any])
        let main = try XCTUnwrap(archive["WebMainResource"] as? [String: Any])
        let html = String(decoding: try XCTUnwrap(main["WebResourceData"] as? Data), as: UTF8.self)
        XCTAssertTrue(html.contains("Requested page"), "Saved the wrong tab: \(html)")
        XCTAssertFalse(html.contains("Different active page"))
    }

    func testSavedArchiveOpensAgain() async throws {
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        let tab = try await page("Kept for later", in: browser)
        let file = try await save(tab, in: browser)
        defer { try? FileManager.default.removeItem(at: file) }

        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 700, height: 500))
        web.load(try Data(contentsOf: file), mimeType: "application/x-webarchive", characterEncodingName: "utf-8",
                 baseURL: try XCTUnwrap(URL(string: "https://example.invalid/")))
        try await waitFor("Kept for later", in: web)
    }

    func testSavedPageSaysWhereItWasSavedFromUnlessItsTabIsPrivate() async throws {
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        let web = try XCTUnwrap(URL(string: "https://example.invalid/"))
        let kept = try await save(try await page("An ordinary page", in: browser, from: web), in: browser)
        defer { try? FileManager.default.removeItem(at: kept) }
        XCTAssertEqual(MarkDownloadedTests.whereFrom(kept), ["https://example.invalid/"])

        let shy = try await page("A private page", in: browser, privately: true)
        let unkept = try await save(shy, in: browser)
        defer { try? FileManager.default.removeItem(at: unkept) }
        XCTAssertNil(MarkDownloadedTests.whereFrom(unkept), "a private tab's saved page said where it was from")
        let properties = try XCTUnwrap(try unkept.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties)
        XCTAssertEqual(properties[kLSQuarantineAgentNameKey as String] as? String, "Lun")
    }

    private func save(_ tab: Search.Tab, in browser: Browser) async throws -> URL {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Search-Page-\(UUID().uuidString).webarchive")
        let worked = await withCheckedContinuation { continuation in
            browser.savePage(tab, to: file) { continuation.resume(returning: $0) }
        }
        XCTAssertTrue(worked)
        return file
    }

    /// `privately`: a private tab in this window's column, as a private
    /// window's own are. Not open(_:from:) a private tab, which now puts it
    /// in a private window of its own, shown (#352).
    ///
    /// A page of its own, opened as any address is: a tab in no window holds
    /// its first load back for up to a second (Tab.continueLoadAndVerify),
    /// so HTML put into its web view meanwhile was replaced by that load
    /// on a run's first, slow window (#1000). `from`: the same page put in
    /// again as if from that address, once the tab's own load is done, for
    /// what is kept only of a web page's (where it was saved from).
    private func page(_ text: String, in browser: Browser, privately: Bool = false,
                      from address: URL? = nil) async throws -> Search.Tab {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Search-Page-\(UUID().uuidString).html")
        try "<html><body><h1>\(text)</h1></body></html>".write(to: file, atomically: true, encoding: .utf8)
        pages.append(file)
        let tab: Search.Tab
        if privately {
            browser.openShy(file)
            tab = try XCTUnwrap(browser.active)
        } else {
            tab = browser.open(file, foreground: true)
        }
        tab.web.frame = NSRect(x: 0, y: 0, width: 700, height: 500)
        try await waitFor(text, in: tab.web)
        if let address {
            tab.web.loadHTMLString("<html><body><h1>\(text)</h1></body></html>", baseURL: address)
            try await waitFor(text, in: tab.web, at: address)
        }
        XCTAssertFalse(tab.isBlank)
        return tab
    }

    private func waitFor(_ text: String, in web: WKWebView, at address: URL? = nil) async throws {
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            if !web.isLoading, address == nil || web.url == address,
               let body = try? await web.evaluateJavaScript("document.body.innerText"),
               (body as? String)?.contains(text) == true {
                return
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        throw NSError(domain: "PageSaveTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "\"\(text)\" did not load"])
    }
}
