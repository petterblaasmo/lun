import AppKit
import WebKit
import XCTest
@testable import Search

/// #713: an agent's page in the room off every screen counts as seen, a
/// live tab of yours it works in as well as a headless one, so a UI that
/// fades in on an animation frame shows and read finds its controls. Out
/// of the room it is as any page again. And the window hello binds an
/// agent to with Lun not in front.
@MainActor
final class AgentRoomSeenTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() {
        super.setUp()
        // In, as it is in the app from the first agent page on: each test's
        // cleanup puts it away (TestWorld.reset).
        PageRoom.headless.made().orderBack(nil)
    }

    override func tearDown() {
        PageRoom.headless.window?.orderOut(nil)
        super.tearDown()
    }

    private static let fade = """
        <!doctype html><style>.app{opacity:0;transition:opacity .2s}.app.in{opacity:1}</style>
        <div class="app" id="app"><button>Create release</button></div>
        <script>requestAnimationFrame(() => requestAnimationFrame(() => app.classList.add('in')))</script>
        """

    private func visibility(_ web: WKWebView) async throws -> String {
        try await web.evaluateJavaScript("document.visibilityState") as? String ?? "?"
    }

    private func opacity(_ web: WKWebView) async throws -> String {
        try await web.evaluateJavaScript("getComputedStyle(document.getElementById('app')).opacity") as? String ?? "?"
    }

    func testALiveAgentTabWaitingInTheRoomIsSeenAndInAWindowIsNot() async throws {
        _ = NSApplication.shared
        // A live tab: in your row, out of sight, as `open` with live makes.
        let tab = Tab(bench: true)
        tab.agent = true
        PageRoom.headless.house(tab)
        let web = tab.web
        web.loadHTMLString(Self.fade, baseURL: URL(string: "https://agent-room.invalid/"))
        for _ in 0..<100 where web.isLoading || web.url == nil {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try await Task.sleep(nanoseconds: 1_000_000_000)
        let inRoom = try await visibility(web)
        XCTAssertEqual(inRoom, "visible", "in the room an agent's page is seen")
        let shown = try await opacity(web)
        XCTAssertEqual(shown, "1", "and what fades in on an animation frame shows")

        // Picked in your window: WebKit's own check again, so a covered
        // window's page isn't kept running.
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 800, height: 600),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil) }
        web.removeFromSuperview()
        window.contentView?.addSubview(web)
        XCTAssertTrue(Web.occlusionDetection(web), "out of the room, seen only when it is")

        // And seen once it is back in the room.
        web.removeFromSuperview()
        PageRoom.headless.house(tab)
        XCTAssertFalse(Web.occlusionDetection(web))
        web.removeFromSuperview()
    }

    func testAScriptsTabInTheRoomIsLeftAsItIs() {
        _ = NSApplication.shared
        let tab = Tab(bench: true)
        PageRoom.shared.house(tab)
        defer { tab.web.removeFromSuperview() }
        XCTAssertTrue(Web.occlusionDetection(tab.web), "only an agent's page is counted as seen")
    }

    // MARK: - hello's window

    private func opened(_ browser: Browser) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 400, height: 300),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        browser.window = window
        return window
    }

    func testHelloTakesTheWindowLastInFrontWhenNoneIsKey() {
        _ = NSApplication.shared
        let first = Browser(record: WindowRecord())
        let second = Browser(record: WindowRecord())
        let windows = [opened(first), opened(second)]
        XCTAssertFalse(windows.contains(where: \.isKeyWindow))
        let all = [first, second]
        XCTAssertTrue(AgentControl.window(in: all, front: second) === second,
                      "Lun not in front: the window you were last in, not the first")
        XCTAssertTrue(AgentControl.window(in: all, front: nil) === first)

        // One closed since, a popup's or a private one: the first, as before.
        let gone = Browser(record: WindowRecord())
        XCTAssertTrue(AgentControl.window(in: all + [gone], front: gone) === first)
        let popup = Browser(record: WindowRecord(), websitePopup: true)
        _ = opened(popup)
        XCTAssertTrue(AgentControl.window(in: all + [popup], front: popup) === first)
        let secret = Browser(record: WindowRecord(), privately: true)
        _ = opened(secret)
        XCTAssertTrue(AgentControl.window(in: [secret] + all, front: secret) === first)
        // One that isn't among the windows any more.
        XCTAssertTrue(AgentControl.window(in: [first], front: second) === first)
    }
}
