import AppKit
import WebKit
import XCTest
@testable import Search

/// #354: Settings › Tabs › Close the window with its last page. On, ⌘W on a
/// window's only tab, a page, closes the window with the page still in it,
/// so ⇧⌘T brings both back; off, an empty tab takes the page's place, as
/// before. With a pin beside it, nothing changes.
@MainActor
final class CloseWindowWithLastTests: XCTestCase {
    /// A window that notes being asked to close rather than closing, so no
    /// window is made, shown or let go.
    private final class Asked: NSWindow {
        var closes = 0
        override func performClose(_ sender: Any?) { closes += 1 }
    }

    private var browser: Browser!
    private var window: Asked!
    private var was = false

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        browser = Browser(record: WindowRecord())
        browser.welcoming = false
        was = browser.prefs.closesWindowWithLast
        browser.closeAll()
        window = Asked(contentRect: .init(x: 0, y: 0, width: 200, height: 200),
                       styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        browser.window = window
    }

    override func tearDown() {
        browser?.window = nil
        browser?.closeAll()
        browser?.prefs.closesWindowWithLast = was
        browser = nil
        window = nil
        super.tearDown()
    }

    private func page(_ name: String) -> Tab {
        let tab = Tab(configuration: Web.configuration(space: browser.spaceID))
        tab.restore(url: URL(string: "https://example.com/\(name)")!, title: name)
        return tab
    }

    func testOffByDefault() {
        let store = Store.settings
        let kept = store.object(forKey: "tabs.closeWindow")
        defer {
            if let kept { store.set(kept, forKey: "tabs.closeWindow") } else { store.removeObject(forKey: "tabs.closeWindow") }
        }
        store.removeObject(forKey: "tabs.closeWindow")
        XCTAssertFalse(Preferences().closesWindowWithLast)
    }

    func testOffTheOnlyPageLeavesAnEmptyTab() {
        browser.prefs.closesWindowWithLast = false
        let only = page("only")
        browser.showRow([only], active: only.id)
        browser.closeFront()
        XCTAssertEqual(window.closes, 0)
        XCTAssertEqual(browser.tabs.count, 1)
        XCTAssertTrue(browser.tabs[0].isBlank)
    }

    func testOnTheOnlyPageClosesTheWindowWithIt() {
        browser.prefs.closesWindowWithLast = true
        let only = page("only")
        browser.showRow([only], active: only.id)
        browser.closeFront()
        XCTAssertEqual(window.closes, 1)
        // Still there for the window's record, which ⇧⌘T opens again.
        XCTAssertEqual(browser.tabs.map(\.id), [only.id])
        XCTAssertFalse(browser.tabs[0].isBlank)
    }

    func testOnAPinBesideItLeavesTheWindow() {
        browser.prefs.closesWindowWithLast = true
        let (kept, only) = (page("pin"), page("only"))
        browser.showRow([kept, only], active: only.id)
        browser.pin(kept)
        browser.select(only)
        browser.closeFront()
        XCTAssertEqual(window.closes, 0)
        XCTAssertFalse(browser.tabs.contains { $0.id == only.id })
    }

    /// #1548: the empty tab of one space, closed, took the window and every
    /// other space with it. It stays while the window shows other spaces; with
    /// one space, or spaces off, the window goes as before.
    func testASpacesLastEmptyTabStaysWhileThereAreOtherSpaces() {
        let (uses, spaces, keeps) = (browser.prefs.usesSpaces, browser.spaces, browser.prefs.keepWindowAfterLast)
        defer {
            browser.prefs.usesSpaces = uses
            browser.spaces = spaces
            browser.prefs.keepWindowAfterLast = keeps
        }
        browser.prefs.keepWindowAfterLast = false
        let first = Space(id: browser.spaceID, name: "First", colour: 1)
        browser.prefs.usesSpaces = true
        browser.spaces = [first]
        XCTAssertFalse(browser.keepsEmptyTab, "one space: the window goes")

        browser.spaces = [first, Space(id: UUID(), name: "Second", colour: 2)]
        XCTAssertTrue(browser.keepsEmptyTab)
        let blank = Tab(configuration: Web.configuration(space: browser.spaceID))
        browser.showRow([blank], active: blank.id)
        browser.typed = "half a word"
        browser.closeFront()
        XCTAssertEqual(window.closes, 0)
        XCTAssertEqual(browser.tabs.map(\.id), [blank.id])
        XCTAssertEqual(browser.typed, "", "its field is emptied, as a new tab's")

        browser.prefs.usesSpaces = false
        XCTAssertFalse(browser.keepsEmptyTab, "spaces off: the window goes")
    }

    func testOnOtherTabsLeaveTheWindow() {
        browser.prefs.closesWindowWithLast = true
        let (one, two) = (page("one"), page("two"))
        browser.showRow([one, two], active: two.id)
        browser.closeFront()
        XCTAssertEqual(window.closes, 0)
        XCTAssertEqual(browser.tabs.map(\.id), [one.id])
    }
}
