import WebKit
import XCTest
@testable import Search

/// A tab moved to a window in a space with other sign-ins reopens there, and
/// what was typed and not sent goes with the old page: asked first, once for
/// all the tabs moved, from the menu and from a drag, which both end in
/// moveToWindow (#1608). No window is put up, and Ask answers for itself.
@MainActor
final class WindowMoveDraftTests: XCTestCase {
    private var browsers: [Browser] = []
    private var pages: [Tab] = []
    /// Held here: a browser keeps its window weakly.
    private var windows: [NSWindow] = []
    private var spaces: [Space] = []
    private var usedSpaces = false

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        spaces = Spaces.read()
        usedSpaces = Shared.prefs.usesSpaces
        Shared.prefs.usesSpaces = true
        Ask.testing = false
        Ask.asked = []
    }

    override func tearDown() async throws {
        for browser in browsers {
            let window = browser.window
            if Browsers.all.contains(where: { $0 === browser }) { Browsers.discard(browser) }
            if !browser.retired { browser.closeAll() }
            browser.window = nil
            window?.close()
        }
        for page in pages { page.close() }
        browsers = []
        pages = []
        windows = []
        Spaces.write(spaces)
        Shared.prefs.usesSpaces = usedSpaces
        Ask.testing = nil
        Ask.asked = []
    }

    private func browser(in space: UUID) -> Browser {
        let browser = Browser(record: WindowRecord(space: space))
        browsers.append(browser)
        return browser
    }

    /// A window in the first space, and one in a space signed out of it.
    private func two() -> (Browser, Browser) {
        let apart = Space(id: UUID(), name: "Apart", colour: 1, sharesSignIns: false)
        Spaces.write(Spaces.read() + [apart])
        return (browser(in: Space.firstID), browser(in: apart.id))
    }

    /// A page with a field, and something typed in it and not sent.
    private func page(in browser: Browser, typed: Bool) async throws -> Tab {
        let tab = Tab(configuration: Web.configuration(space: browser.spaceID))
        pages.append(tab)
        let url = try XCTUnwrap(URL(string: "https://draft.invalid/"))
        tab.setAddressOptimistically(url)
        let web = tab.web
        web.loadHTMLString("<title>Form</title><textarea></textarea>", baseURL: url)
        let deadline = Date().addingTimeInterval(10)
        while web.title != "Form" || web.isLoading, Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(web.title, "Form")
        if typed {
            _ = try await web.evaluateJavaScript("""
                document.querySelector('textarea').focus();
                document.execCommand('insertText', false, 'half an answer'); 0
                """)
            // The page says so on its own; asked too soon, it has no draft.
            while web.draftFrames.isEmpty, Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
            XCTAssertFalse(web.draftFrames.isEmpty)
        }
        return tab
    }

    /// A window for it far off every screen, clear and never ordered in,
    /// known to Browsers as a real one is, for a drag to land in. Placed
    /// once made: macOS makes a titled window on a screen wherever it's asked.
    private func give(_ browser: Browser, windowAt x: CGFloat) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 500),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.setFrame(NSRect(x: x, y: -9_000, width: 800, height: 500), display: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        windows.append(window)
        browser.window = window
        Browsers.register(browser)
    }

    /// The pages answer whether they hold a draft a moment later.
    private func until(_ done: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(10)
        while !done(), Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
    }

    private func holds(_ browser: Browser, _ tab: Tab) -> Bool { browser.tabs.contains { $0 === tab } }

    func testCancelLeavesThemAllAndMoveTakesThemAllAskedOnce() async throws {
        let (here, there) = two()
        let clean = try await page(in: here, typed: false)
        let one = try await page(in: here, typed: true)
        let two = try await page(in: here, typed: true)
        here.showRow([clean, one, two], active: one.id)
        let view = one.built
        let row = there.tabs.map(\.id)

        here.moveToWindow([clean, one, two], there)
        try await until { !Ask.asked.isEmpty }
        XCTAssertEqual(Ask.asked, ["Move Tabs?"], "once, for the three of them")
        XCTAssertEqual(here.tabs.map(\.id), [clean, one, two].map(\.id))
        XCTAssertEqual(there.tabs.map(\.id), row)
        XCTAssertTrue(one.built === view, "the page as it was, with what was typed")

        Ask.testing = true
        here.moveToWindow([clean, one, two], there)
        try await until { holds(there, two) }
        XCTAssertEqual(Ask.asked, ["Move Tabs?", "Move Tabs?"])
        XCTAssertEqual(there.tabs.map(\.id), [clean, one, two].map(\.id), "together, in their order")
        XCTAssertTrue(one.store === Spaces.store(for: there.spaceID))
    }

    func testOneTabIsAskedAbout() async throws {
        let (here, there) = two()
        let tab = try await page(in: here, typed: true)
        here.showRow([tab], active: tab.id)
        here.moveToWindow(tab, there)
        try await until { !Ask.asked.isEmpty }
        XCTAssertEqual(Ask.asked, ["Move Tab?"])
        XCTAssertTrue(holds(here, tab))
    }

    /// Dragged out over the other window, with the tabs picked along with it.
    func testADragAsksOnceAndCancelLeavesThemAll() async throws {
        let (here, there) = two()
        give(here, windowAt: -9_000)
        give(there, windowAt: -7_000)
        let one = try await page(in: here, typed: true)
        let two = try await page(in: here, typed: true)
        let rest = try await page(in: here, typed: false)
        here.showRow([rest, one, two], active: one.id)
        here.extendTabSelection(to: two, modifiers: .command)
        XCTAssertEqual(here.pickedTabs.map(\.id), [one, two].map(\.id))
        let row = there.tabs.map(\.id)

        let over = try XCTUnwrap(there.window).frame
        let point = NSPoint(x: over.midX, y: over.midY)
        XCTAssertTrue(here.dragOut(one, at: point), "let go over the other window")
        try await until { !Ask.asked.isEmpty }
        XCTAssertEqual(Ask.asked, ["Move Tabs?"])
        XCTAssertEqual(here.tabs.map(\.id), [rest, one, two].map(\.id))
        XCTAssertEqual(there.tabs.map(\.id), row)
    }

    func testNothingTypedMovesWithoutAsking() async throws {
        let (here, there) = two()
        let tab = try await page(in: here, typed: false)
        here.showRow([tab], active: tab.id)
        here.moveToWindow(tab, there)
        XCTAssertTrue(holds(there, tab))
        XCTAssertEqual(Ask.asked, [])
    }

    /// Two windows with the same sign-ins: the page goes as it is.
    func testAMoveThatKeepsThePageIsSilent() async throws {
        let here = browser(in: Space.firstID), there = browser(in: Space.firstID)
        let tab = try await page(in: here, typed: true)
        here.showRow([tab], active: tab.id)
        let view = tab.built
        here.moveToWindow(tab, there)
        XCTAssertTrue(holds(there, tab))
        XCTAssertTrue(tab.built === view)
        XCTAssertEqual(Ask.asked, [])
    }

    /// The other window closed while the page was being asked.
    func testAWindowGoneMeanwhileTakesNothing() async throws {
        let (here, there) = two()
        let tab = try await page(in: here, typed: true)
        here.showRow([tab], active: tab.id)
        Ask.testing = true
        here.moveToWindow(tab, there)
        there.shut = true
        try await until { !Ask.asked.isEmpty }
        XCTAssertEqual(Ask.asked, ["Move Tab?"])
        XCTAssertTrue(holds(here, tab))
    }
}
