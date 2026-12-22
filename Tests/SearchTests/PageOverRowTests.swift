import AppKit
import WebKit
import XCTest
@testable import Search

/// A peek and a small window, as your extensions find them (#1733): a peek
/// is the tab in front of its window for as long as you see it, and a small
/// window is a window of its own with its page in front.
@available(macOS 15.4, *)
@MainActor
final class PageOverRowTests: XCTestCase {
    private var browser: Browser!
    private var context: WKWebExtensionContext!
    private var folder: URL!
    private var stays = false
    /// Asked for once the test world is entered, never as the class is made.
    private var owner: Extensions { .shared }

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("over-row-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: ["manifest_version": 3, "name": "Keyholder", "version": "1"] as [String: Any])
            .write(to: folder.appendingPathComponent("manifest.json"))
        context = WKWebExtensionContext(for: try await WKWebExtension(resourceBaseURL: folder))
        browser = Browser(record: WindowRecord())
        Browsers.register(browser)
        owner.attach(browser)
        browser.open(URL(string: "about:blank")!, foreground: true)
        stays = browser.prefs.peekStays
    }

    override func tearDown() async throws {
        browser.closePeek()
        for little in LittleWindow.all { little.close() }
        browser.prefs.peekStays = stays
        owner.detach(browser)
        browser.closeAll()
        browser = nil
        context = nil
        try? FileManager.default.removeItem(at: folder)
    }

    private var window: ExtensionWindow { owner.window(of: browser) }
    private func ids(_ window: ExtensionWindow) -> [Tab.ID] {
        window.tabs(for: context).compactMap { ($0 as? ExtensionTab)?.tab?.id }
    }
    private func front(_ window: ExtensionWindow) -> Tab.ID? { (window.activeTab(for: context) as? ExtensionTab)?.tab?.id }

    private func peek() throws -> Tab {
        browser.peek(URL(string: "about:blank")!, from: try XCTUnwrap(browser.active))
        return try XCTUnwrap(browser.peekTab)
    }

    func testAPeekIsTheTabInFrontWhileItIsOpen() throws {
        let yours = try XCTUnwrap(browser.active)
        let page = try peek()
        XCTAssertEqual(ids(window), browser.tabs.map(\.id) + [page.id], "after your own, whose places stay")
        XCTAssertEqual(front(window), page.id)
        let adapter = owner.adapter(for: page)
        XCTAssertTrue(adapter.window(for: context) === window)
        XCTAssertTrue(adapter.isSelected(for: context))
        XCTAssertFalse(owner.adapter(for: yours).isSelected(for: context), "one in front, not two")
        XCTAssertEqual(owner.rowTabs(of: browser, for: context).map(\.id), browser.tabs.map(\.id))
        browser.closePeek()
        XCTAssertEqual(ids(window), browser.tabs.map(\.id))
        XCTAssertEqual(front(window), yours.id)
        XCTAssertNil(owner.windowInFront(of: page))
    }

    func testAHiddenPeekIsInNoWindow() throws {
        browser.prefs.peekStays = true
        let yours = try XCTUnwrap(browser.active)
        let page = try peek()
        let other = browser.open(URL(string: "about:blank")!, foreground: true)
        XCTAssertTrue(browser.peekTab === page, "hidden, not put away")
        XCTAssertEqual(ids(window), browser.tabs.map(\.id))
        XCTAssertEqual(front(window), other.id)
        XCTAssertNil(owner.adapter(for: page).window(for: context))
        browser.select(yours)
        XCTAssertEqual(front(window), page.id, "back with its tab")
    }

    func testAKeptPeekIsTheSameTabOnce() async throws {
        let page = try peek()
        let adapter = owner.adapter(for: page)
        browser.keepPeek(instant: true)
        XCTAssertEqual(ids(window).filter { $0 == page.id }.count, 1, "before the row is followed, too")
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(owner.adapter(for: page) === adapter)
        XCTAssertFalse(adapter.aside)
        XCTAssertEqual(ids(window), browser.tabs.map(\.id))
        XCTAssertEqual(front(window), page.id)
    }

    /// A private page is for the extensions let into private pages.
    func testAPrivatePeekIsNoneOfAnExtensionNotLetIn() throws {
        let yours = try XCTUnwrap(browser.active)
        browser.openShy(URL(string: "about:blank")!)
        let page = try peek()
        XCTAssertTrue(page.shy)
        XCTAssertFalse(ids(window).contains(page.id))
        XCTAssertEqual(front(window), yours.id, "your last ordinary tab, never none")
        XCTAssertFalse(owner.seesPrivate(context))
    }

    func testASmallWindowIsAWindowOfItsOwn() throws {
        let yours = try XCTUnwrap(browser.active)
        LittleWindow.show(URL(string: "about:blank")!, for: browser, front: false)
        let little = try XCTUnwrap(LittleWindow.all.last)
        let small = try XCTUnwrap(owner.littleWindow(of: little.tab))
        XCTAssertEqual(ids(small), [little.tab.id])
        XCTAssertEqual(front(small), little.tab.id)
        XCTAssertEqual(small.windowType(for: context), .popup)
        XCTAssertEqual(ids(window), browser.tabs.map(\.id), "your row as it was")
        XCTAssertEqual(front(window), yours.id)
        let open = owner.webExtensionController(owner.controller, openWindowsFor: context)
        XCTAssertTrue(open.last === small)
        func focused() -> AnyObject? { owner.webExtensionController(owner.controller, focusedWindowFor: context) }
        XCTAssertFalse(focused() === small, "not in front yet")
        little.front()
        XCTAssertTrue(focused() === small)
        LittleWindow.wentBehind()
        XCTAssertFalse(focused() === small)
        little.close()
        XCTAssertNil(owner.littleWindow(of: little.tab))
        XCTAssertEqual(owner.webExtensionController(owner.controller, openWindowsFor: context).count, open.count - 1)
    }

    func testLiftedAndKeptItIsTheSameTab() async throws {
        let page = try XCTUnwrap(browser.active)
        page.setAddressOptimistically(URL(string: "https://little.example/")!)
        try await Task.sleep(for: .milliseconds(100))
        let adapter = owner.adapter(for: page)
        browser.openInLittleWindow(page)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertNotNil(LittleWindow.holding(page.id))
        XCTAssertTrue(owner.adapter(for: page) === adapter)
        XCTAssertTrue(adapter.window(for: context) === owner.littleWindow(of: page))
        XCTAssertFalse(ids(window).contains(page.id))
        // Back in the row, as Open in Lun takes it.
        browser.receive(page)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(owner.adapter(for: page) === adapter)
        XCTAssertFalse(adapter.aside)
        XCTAssertTrue(adapter.window(for: context) === window)
        XCTAssertTrue(ids(window).contains(page.id))
        XCTAssertNil(owner.littleWindow(of: page))
    }
}
