import AppKit
import XCTest
@testable import Search

/// The Dock icon's menu: a new window, a private one, and the last window
/// closed, that line only while there is one.
@MainActor
final class DockMenuTests: XCTestCase {
    private var made: [Browser] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        forget()
    }

    override func tearDown() async throws {
        forget()
        for browser in made {
            let window = browser.window
            if Browsers.all.contains(where: { $0 === browser }) { Browsers.discard(browser) }
            browser.closeAll()
            browser.window = nil
            window?.contentView = nil
            window?.close()
        }
        made.removeAll()
        try await super.tearDown()
    }

    func testAClosedWindowIsOfferedOnlyWhileThereIsOne() throws {
        let links = Links()
        func lines() -> [String] { links.applicationDockMenu(NSApp)?.items.map(\.title) ?? [] }
        XCTAssertEqual(lines(), ["New Window", "New Private Window"])

        window("a")
        let second = window("b")
        Browsers.closing(try XCTUnwrap(second.window))
        XCTAssertNotNil(Browsers.lastClosedAt)
        XCTAssertEqual(lines(), ["New Window", "New Private Window", "Reopen Closed Window"])
        for item in links.applicationDockMenu(NSApp)?.items ?? [] {
            XCTAssertTrue(links.responds(to: item.action), item.title)
            XCTAssertTrue(item.target === links, item.title)
        }

        forget()
        XCTAssertEqual(lines(), ["New Window", "New Private Window"])
    }

    /// No window closed before or by this test left for another's ⇧⌘T.
    private func forget() {
        for profile in Set(Browsers.closed.map(\.profile)) { Browsers.forgetClosed(of: profile, since: .distantPast) }
    }

    /// A browser with a window far off every screen, never ordered in, with
    /// one page in it.
    @discardableResult
    private func window(_ name: String) -> Browser {
        let browser = Browser(record: WindowRecord())
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 800, height: 500),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        browser.window = window
        Browsers.register(browser)
        made.append(browser)
        let tab = Search.Tab(configuration: Web.configuration(space: browser.spaceID))
        tab.restore(url: URL(string: "https://\(name).example/")!, title: name)
        browser.showRow([tab], active: tab.id)
        return browser
    }
}
