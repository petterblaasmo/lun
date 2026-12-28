import AppKit
import WebKit
import XCTest
@testable import Search

/// Peek at Link in a link's right-click menu (PageView.willOpenMenu): right
/// after the new tab, for a link a peek can hold, where a Shift-click would
/// peek, and doing just that.
@MainActor
final class PeekLinkMenuTests: XCTestCase {
    private var browser: Browser!
    private var window: NSWindow!
    private var peeks = false
    private var splits = false

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        browser = Browser(record: WindowRecord())
        Browsers.register(browser)
        peeks = browser.prefs.peeksLinks
        splits = browser.prefs.splitView
        browser.prefs.peeksLinks = true
        browser.prefs.splitView = true
        browser.open(URL(string: "about:blank#one")!, foreground: true)
        window = NSWindow(contentRect: CGRect(x: -20_000, y: -20_000, width: 1000, height: 700),
                          styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSView(frame: CGRect(x: 0, y: 0, width: 1000, height: 700))
        browser.window = window
    }

    override func tearDown() async throws {
        browser.closePeek()
        browser.prefs.peeksLinks = peeks
        browser.prefs.splitView = splits
        window.contentView = nil
        window.close()
        browser.closeAll()
        browser = nil
        window = nil
    }

    /// WebKit's menu for a link at (300, 500) from the bottom of the window,
    /// as `tab`'s page has it once it has opened.
    private func menu(on tab: Search.Tab, link: String?) throws -> NSMenu {
        let page = try XCTUnwrap(tab.web as? PageView)
        if page.window !== window {
            page.frame = CGRect(x: 0, y: 0, width: 1000, height: 700)
            window.contentView?.addSubview(page)
        }
        let menu = NSMenu()
        for (title, id) in [("Open Link", "WKMenuItemIdentifierOpenLink"),
                            ("Open Link in New Window", "WKMenuItemIdentifierOpenLinkInNewWindow"),
                            ("Copy Link", "WKMenuItemIdentifierCopyLink")] {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.identifier = NSUserInterfaceItemIdentifier(id)
            menu.addItem(item)
        }
        let press = try XCTUnwrap(NSEvent.mouseEvent(
            with: .rightMouseDown, location: NSPoint(x: 300, y: 500), modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        page.menuLink = link.flatMap(URL.init(string:))
        page.willOpenMenu(menu, with: press)
        XCTAssertNil(page.menuLink, "for that menu alone")
        return menu
    }

    func testItComesRightAfterTheNewTab() throws {
        let items = try menu(on: XCTUnwrap(browser.active), link: "https://two.example/page").items
        XCTAssertEqual(items.prefix(5).map(\.title),
                       ["Open Link in New Tab", "Open Link in New Tab and Go to It", "Peek at Link",
                        "Open Link in Split View", "Open Link in Private Window"])
        XCTAssertNil(items[2].image, "as the items around it")
    }

    func testChosenItPeeksOutOfTheLinkAsAShiftClickDoes() throws {
        let from = try XCTUnwrap(browser.active)
        let count = browser.tabs.count
        // The click on the item itself, further down than the link.
        browser.lastPress = (CGPoint(x: 340, y: 290), CACurrentMediaTime())
        let menu = try menu(on: from, link: "https://two.example/page")
        menu.performActionForItem(at: try XCTUnwrap(menu.items.firstIndex { $0.title == "Peek at Link" }))
        XCTAssertEqual(browser.peekTab?.address, URL(string: "https://two.example/page"))
        XCTAssertEqual(browser.peekFrom, from.id)
        XCTAssertEqual(browser.peekOrigin.press, CGPoint(x: 300, y: 200), "where the menu was opened, from the top")
        XCTAssertEqual(browser.tabs.count, count, "no tab for it")
    }

    func testOnlyForALinkAPeekCanHold() throws {
        let tab = try XCTUnwrap(browser.active)
        for link in ["mailto:ada@post.example", "javascript:void(0)", "data:text/html,hello", "about:blank", nil] {
            XCTAssertFalse(try menu(on: tab, link: link).items.contains { $0.title == "Peek at Link" }, link ?? "no link told")
        }
    }

    /// Where the click does nothing special, the menu offers nothing: in a
    /// peek, and with peeks off.
    func testNotWhereTheClickWouldNotPeek() throws {
        let tab = try XCTUnwrap(browser.active)
        browser.prefs.peeksLinks = false
        XCTAssertFalse(try menu(on: tab, link: "https://two.example/").items.contains { $0.title == "Peek at Link" })
        browser.prefs.peeksLinks = true

        browser.peek(URL(string: "about:blank#peeked")!, from: tab)
        let peeked = try XCTUnwrap(browser.peekTab)
        XCTAssertFalse(try menu(on: peeked, link: "https://two.example/").items.contains { $0.title == "Peek at Link" })
    }

    /// WebKit's word for what is under the pointer, read by name.
    func testTheLinkIsReadOffWhatWebKitSays() {
        final class Hit: NSObject { @objc var absoluteLinkURL: URL? = URL(string: "https://two.example/page") }
        final class Element: NSObject { @objc var hitTestResult: NSObject = Hit() }
        XCTAssertEqual(PageView.link(of: Element()), URL(string: "https://two.example/page"))
        XCTAssertNil(PageView.link(of: NSObject()), "a WebKit without the names")
    }
}
