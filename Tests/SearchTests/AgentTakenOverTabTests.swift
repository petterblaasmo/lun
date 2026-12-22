import AppKit
import WebKit
import XCTest
@testable import Search

/// A live page of an agent's, as your extensions find it (#1718): no tab of
/// any window while the agent has it, the tab in front of the window whose
/// stage shows it while you do, and never after.
@available(macOS 15.4, *)
@MainActor
final class AgentTakenOverTabTests: XCTestCase {
    private var browser: Browser!
    private var page: Tab!
    private var context: WKWebExtensionContext!
    private var folder: URL!
    /// Asked for once the test world is entered, never as the class is made.
    private var owner: Extensions { .shared }

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("taken-over-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: ["manifest_version": 3, "name": "Keyholder", "version": "1"] as [String: Any])
            .write(to: folder.appendingPathComponent("manifest.json"))
        context = WKWebExtensionContext(for: try await WKWebExtension(resourceBaseURL: folder))
        browser = Browser(record: WindowRecord())
        Browsers.register(browser)
        owner.attach(browser)
        browser.open(URL(string: "about:blank")!, foreground: true)
        page = browser.openAgentPage(URL(string: "https://sign-in.example/")!, store: .nonPersistent(), load: false, extensions: true)
        page.asYou = true
        PageRoom.headless.house(page, size: NSSize(width: 1280, height: 800))
        AgentLab.shared.openForTest(in: browser)
        XCTAssertTrue(AgentLab.shared.host(page, client: "Claude Code"))
    }

    override func tearDown() async throws {
        AgentLab.shared.close()
        if browser.agentPages.contains(where: { $0 === page }) { browser.closeAgentPage(page) }
        owner.detach(browser)
        browser.closeAll()
        browser = nil
        page = nil
        context = nil
        try? FileManager.default.removeItem(at: folder)
    }

    private var window: ExtensionWindow { owner.window(of: browser) }
    private var listed: [Tab.ID] { window.tabs(for: context).compactMap { ($0 as? ExtensionTab)?.tab?.id } }
    private var front: Tab.ID? { (window.activeTab(for: context) as? ExtensionTab)?.tab?.id }

    private func assertYoursAlone(_ what: String) {
        XCTAssertEqual(listed, browser.tabs.map(\.id), what)
        XCTAssertEqual(front, browser.activeID, what)
        let adapter = owner.adapter(for: page)
        XCTAssertNil(adapter.window(for: context), what)
        XCTAssertEqual(adapter.indexInWindow(for: context), NSNotFound, what)
        XCTAssertFalse(adapter.isSelected(for: context), what)
    }

    func testInFrontOnlyWhileYouHaveIt() throws {
        assertYoursAlone("only watched")
        AgentWatch.shared.press(page, client: "Claude Code")
        XCTAssertTrue(AgentWatch.shared.held(page.id))
        XCTAssertEqual(listed, browser.tabs.map(\.id) + [page.id], "after your own, whose places stay")
        XCTAssertEqual(front, page.id)
        let adapter = owner.adapter(for: page)
        XCTAssertTrue(adapter.window(for: context) === window)
        XCTAssertEqual(adapter.indexInWindow(for: context), browser.tabs.count)
        XCTAssertTrue(adapter.isSelected(for: context))
        XCTAssertFalse(owner.adapter(for: try XCTUnwrap(browser.active)).isSelected(for: context), "one in front, not two")
        XCTAssertEqual(owner.rowTabs(of: browser, for: context).map(\.id), browser.tabs.map(\.id))

        AgentWatch.shared.press(page.id, take: false)
        assertYoursAlone("handed back")
        AgentWatch.shared.press(page.id, take: true)
        XCTAssertEqual(front, page.id, "taken over again")
    }

    func testOffTheStageItIsNoTabOfYours() {
        AgentWatch.shared.press(page, client: "Claude Code")
        AgentLab.shared.leave()
        XCTAssertTrue(AgentWatch.shared.held(page.id), "still yours")
        assertYoursAlone("but not in front of you")
    }

    func testClosedWhileYouHaveIt() {
        AgentWatch.shared.press(page, client: "Claude Code")
        AgentWatch.shared.close(page.id)
        browser.closeAgentPage(page)
        XCTAssertEqual(listed, browser.tabs.map(\.id))
        XCTAssertEqual(front, browser.activeID)
    }

    /// A headless page has none of your extensions, taken over or not.
    func testAHeadlessPageNever() {
        page.asYou = false
        AgentWatch.shared.press(page, client: "Claude Code")
        assertYoursAlone("not signed in as you")
    }

    /// The menu of a password manager: let in while you have the page, and
    /// no more once you have pressed Hand Back.
    func testFramesOnlyWhileYouHaveIt() {
        XCTAssertFalse(AgentWatch.shared.takesFrames(page.id))
        AgentWatch.shared.press(page, client: "Claude Code")
        XCTAssertTrue(AgentWatch.shared.takesFrames(page.id))
        AgentWatch.shared.press(page.id, take: false)
        XCTAssertFalse(AgentWatch.shared.takesFrames(page.id))
    }
}
