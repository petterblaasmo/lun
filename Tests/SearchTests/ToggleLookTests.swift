import AppKit
import XCTest
@testable import Search

/// View › Toggle Dark Mode (#1744): Lun light or dark from the menu, a key
/// of your own or the address field, where it is only ever offered: Return
/// on "dark" still searches.
@MainActor
final class ToggleLookTests: XCTestCase {
    private let id = "view.look"
    private let words = ["dark", "light", "dark mode", "light mode", "toggle dark mode", "theme", "appearance"]
    private var was: (look: Look, appearance: NSAppearance?, commandBar: Bool, top: Bool, dusk: Bool, floating: Bool)?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        was = (prefs.look, NSApp.appearance, prefs.commandBar, prefs.returnTakesTop, prefs.darkensPages, prefs.floatingNewTab)
        prefs.commandBar = true
        // On for everyone (RetiredSettings).
        prefs.returnTakesTop = true
    }

    override func tearDown() {
        if let was {
            let prefs = Shared.prefs
            (prefs.look, prefs.commandBar, prefs.returnTakesTop) = (was.look, was.commandBar, was.top)
            (prefs.darkensPages, prefs.floatingNewTab) = (was.dusk, was.floating)
            settle()
            NSApp.appearance = was.appearance
        }
        super.tearDown()
    }

    func testIsAViewCommandWithNoKeyUntilYouGiveIt() throws {
        let command = try XCTUnwrap(Command.named(id))
        XCTAssertEqual(command.section, .view)
        XCTAssertEqual(command.title, "Toggle Dark Mode")
        XCTAssertNil(command.defaultKey)
        XCTAssertTrue(Command.once.contains(id), "a key held down doesn't flash the windows")
    }

    func testGoesToTheOther() {
        for dark in [true, false] {
            XCTAssertEqual(Look.light.opposite(darkNow: dark), .dark)
            XCTAssertEqual(Look.dark.opposite(darkNow: dark), .light)
        }
        XCTAssertEqual(Look.system.opposite(darkNow: true), .light)
        XCTAssertEqual(Look.system.opposite(darkNow: false), .dark)
    }

    func testTheCommandChangesTheSettingAndTheApp() throws {
        try withBrowser { browser in
            let prefs = browser.prefs
            let command = try XCTUnwrap(Command.named(id))
            prefs.look = .light
            settle()
            command.run(browser)
            settle()
            XCTAssertEqual(prefs.look, .dark)
            XCTAssertEqual(Store.settings.string(forKey: "look"), "dark", "kept, as Settings keeps it")
            XCTAssertEqual(NSApp.appearance?.name, .darkAqua)
            command.run(browser)
            settle()
            XCTAssertEqual(prefs.look, .light)
            XCTAssertEqual(NSApp.appearance?.name, .aqua)
        }
    }

    func testFromAutoItGoesToTheOppositeOfWhatIsShown() {
        withBrowser { browser in
            let prefs = browser.prefs
            for (shown, wanted) in [(NSAppearance.Name.darkAqua, Look.light), (.aqua, .dark)] {
                prefs.look = .system
                settle()
                // In the Mac's place, which a test can't switch.
                NSApp.appearance = NSAppearance(named: shown)
                Command.named(id)?.run(browser)
                XCTAssertEqual(prefs.look, wanted, "from Auto, showing \(shown.rawValue)")
            }
        }
    }

    func testOfferedByTheWordsPeopleType() {
        withBrowser { browser in
            for typed in words + ["Dark", "dark mo", "lig"] {
                browser.typed = typed
                XCTAssertEqual(rows(browser).filter { $0 == .menu(id) }.count, 1, typed)
            }
            browser.typed = "appearance"
            XCTAssertTrue(rows(browser).contains(.page(.appearance)), "beside the Settings page")
            for typed in ["da", "dark.com", "darkroom", "lightroom"] {
                browser.typed = typed
                XCTAssertFalse(rows(browser).contains(.menu(id)), typed)
            }
        }
    }

    /// Both start with or hold "dark", and a site in front offers both.
    func testDarkenThisSiteIsStillOfferedBesideIt() {
        withBrowser { browser in
            browser.active?.restore(url: URL(string: "https://example.com/recipes")!, title: "Recipes")
            browser.prefs.darkensPages = true
            browser.typed = "dark"
            XCTAssertEqual(rows(browser), [.menu("view.dusk"), .menu(id), .menu("view.duskPause")], "a name's start first")
            browser.prefs.darkensPages = false
            browser.typed = "dar"
            XCTAssertEqual(rows(browser), [.menu("view.dusk"), .menu(id)])
        }
    }

    func testReturnStillSearches() throws {
        // The tab's own field, and ⌘T's over a page.
        for floating in [false, true] {
            for typed in words {
                try withBrowser(floating: floating) { browser in
                    XCTAssertEqual(browser.launching, floating)
                    let look = browser.prefs.look
                    browser.typed = typed
                    XCTAssertTrue(rows(browser).contains(.menu(id)), typed)
                    XCTAssertEqual(browser.offers.first?.kind, .search, "\(typed): the search is on top")
                    XCTAssertNil(browser.picked, "\(typed): and no row is picked by the typing")
                    let search = try XCTUnwrap(browser.searchURL(for: typed))
                    browser.submit()
                    XCTAssertEqual(browser.active?.address, search, "\(typed): Return searched the words")
                    XCTAssertEqual(browser.prefs.look, look, "\(typed): and changed nothing else")
                }
            }
        }
    }

    func testAPlaceOnTopKeepsReturn() {
        withBrowser { browser in
            let page = URL(string: "https://beans.example/roasts/7")!
            browser.history.record(page, title: "Dark roast")
            defer { browser.history.forget(History.identity(for: page)) }
            let look = browser.prefs.look
            browser.typed = "dark"
            XCTAssertEqual(browser.picked, 0, "the place on top is picked, as for any word")
            XCTAssertTrue(rows(browser).contains(.menu(id)))
            browser.submit()
            XCTAssertEqual(browser.active?.address, page)
            XCTAssertEqual(browser.prefs.look, look)
        }
    }

    func testTheRowTakenRunsIt() throws {
        try withBrowser { browser in
            browser.prefs.look = .light
            browser.typed = "light"
            let row = try XCTUnwrap(browser.offers.first { $0.kind == .command(.menu(id)) })
            browser.take(row)
            XCTAssertEqual(browser.prefs.look, .dark, "the other one, whichever word found it")
            XCTAssertFalse(browser.editing, "and the field is put away")
        }
    }

    private func rows(_ browser: Browser) -> [AddressCommand] {
        browser.offers.compactMap { offer in
            if case .command(let command) = offer.kind { return command }
            return nil
        }
    }

    /// The app takes a look on the main queue's next turn (Look.apply): once
    /// a turn asked for after it has come, it has it, however slow the Mac.
    private func settle() {
        let turn = expectation(description: "the main queue's next turn")
        DispatchQueue.main.async { turn.fulfill() }
        wait(for: [turn], timeout: 30)
    }

    /// A new tab with its field up, or with `floating` a page with ⌘T's over it.
    private func withBrowser(floating: Bool = false, _ body: (Browser) throws -> Void) rethrows {
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        browser.newTab()
        if floating {
            browser.prefs.floatingNewTab = true
            browser.active?.go(to: URL(string: "about:blank")!)
            browser.launch()
        } else {
            browser.edit()
        }
        try body(browser)
    }
}
