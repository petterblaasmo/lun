import AppKit
import XCTest
@testable import Search

/// Return on an address finished in grey goes to the row it was finished
/// from, at that row's own address, as a click on the row does: "tubefin"
/// finished as tubefinish.example, from a visit to www.tubefinish.example,
/// goes to the www (#1397, ported from upstream Search 8a2322de). What is
/// typed past the ending, or in its place, goes where the words say.
@MainActor
final class CompletedAddressTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private let home = URL(string: "https://www.tubefinish.example/")!
    private let deep = URL(string: "https://www.tubefinish.example:8443/Feed/Open?id=2")!
    private let results = URL(string: "https://www.reddit.com/search/?q=tube%20finish")!
    private let local = URL(string: "http://www.tubelocal.localhost:3999/dash")!
    /// The page the field is raised over.
    private let front = URL(string: "https://front.example/")!

    // MARK: - the window's field

    func testReturnGoesToTheRowsOwnAddress() throws {
        try withBrowser { browser in
            browser.launch()
            browser.typed = "tubefin"
            XCTAssertEqual(browser.completed, "tubefinish.example", "shown without the www, as before")
            browser.submit()
            XCTAssertEqual(browser.active?.address, home, "⌘T's field")

            try over(browser)
            browser.edit()
            browser.typed = "tubefin"
            browser.submit()
            XCTAssertEqual(browser.active?.address, home, "⌘L's field")
        }
    }

    func testThePortAndThePathAreTheRows() throws {
        try withBrowser(visited: [deep]) { browser in
            browser.launch()
            browser.typed = "tubefinish.example:8443/Fe"
            XCTAssertEqual(browser.completed, "tubefinish.example:8443/Feed/Open?id=2")
            browser.submit()
            XCTAssertEqual(browser.active?.address, deep)
        }
    }

    func testASiteOnThisMacKeepsItsHTTP() throws {
        try withBrowser(visited: [local]) { browser in
            browser.launch()
            browser.typed = "tubelocal.localhost:3999/d"
            XCTAssertEqual(browser.completed, "tubelocal.localhost:3999/dash")
            browser.submit()
            XCTAssertEqual(browser.active?.address, local)
        }
    }

    /// A search page's row reads as the words it searched, not as the
    /// address in grey: the row is still the one the ending came from.
    func testARowReadAsASearchIsStillTheRow() throws {
        try withBrowser(visited: [results]) { browser in
            browser.launch()
            browser.typed = "reddit.com/sea"
            XCTAssertEqual(browser.completed, "reddit.com/search/?q=tube%20finish")
            XCTAssertTrue(browser.offers.contains { $0.kind == .searched }, "got \(browser.offers.map(\.key))")
            browser.submit()
            XCTAssertEqual(browser.active?.address, results)
        }
    }

    func testCommandReturnOpensTheRowsAddressInANewTab() throws {
        try withBrowser { browser in
            let below = try XCTUnwrap(browser.active)
            let before = Set(browser.tabs.map(\.id))
            browser.edit()
            browser.typed = "tubefin"
            browser.submit(aside: true)
            XCTAssertEqual(browser.active?.id, below.id, "behind the page")
            XCTAssertEqual(below.address, front, "which stays")
            let made = browser.tabs.filter { !before.contains($0.id) }
            XCTAssertEqual(made.map { $0.address ?? $0.pending }, [home])
        }
    }

    /// ⌘Return in ⌘T's field takes an ending only once it is in the field:
    /// with → (`taken`, read from the editor in App.swift).
    func testCommandReturnInTheFloatingFieldTakesAnEndingOnlyOnceTaken() throws {
        try withBrowser { browser in
            browser.launch()
            browser.typed = "tubefin"
            browser.submit(aside: true, taken: true)
            XCTAssertEqual(browser.active?.address, home)

            try over(browser)
            browser.launch()
            browser.typed = "tubefi"
            browser.submit(aside: true)
            XCTAssertEqual(browser.active?.address, browser.searchURL(for: "tubefi"))
        }
    }

    /// An open tab's ending has no query and no www to show; the tab's whole
    /// address is the one opened again beside it.
    func testAnEndingFromAnOpenTabIsTheTabsWholeAddress() throws {
        let page = URL(string: "https://www.tubeopen.example/watch?v=1")!
        try withBrowser(visited: []) { browser in
            browser.newTab()
            let open = try XCTUnwrap(browser.active)
            open.go(to: page)
            try over(browser)
            browser.launch()
            browser.typed = "tubeop"
            XCTAssertEqual(browser.completed, "tubeopen.example/watch")
            browser.submit(aside: true, taken: true)
            XCTAssertNotEqual(browser.active?.id, open.id, "a tab of its own")
            XCTAssertEqual(browser.active?.address, page)
        }
    }

    func testReturnInAPeekGoesToTheRowsAddress() throws {
        try withBrowser { browser in
            let below = try XCTUnwrap(browser.active)
            browser.peek(URL(string: "https://peeked.example/")!, from: below)
            let peek = try XCTUnwrap(browser.peekTab)
            defer { browser.closePeek() }
            browser.edit()
            browser.typed = "tubefin"
            browser.submit()
            XCTAssertEqual(peek.address, home)
            XCTAssertEqual(below.address, front)
        }
    }

    // MARK: - the person's own address

    func testWhatIsTypedPastTheEndingGoesWhereItSays() throws {
        try withBrowser { browser in
            for (typed, to) in [
                ("tubefinish.example", "https://tubefinish.example/"),
                ("tubefinish.example/other", "https://tubefinish.example/other"),
                ("http://tubefinish.example", "http://tubefinish.example/"),
                ("tubefinish.example:8080", "https://tubefinish.example:8080/"),
            ] {
                try over(browser)
                browser.launch()
                // The ending first, then the text changed by hand.
                browser.typed = "tubefin"
                XCTAssertNotNil(browser.ending)
                browser.typed = typed
                XCTAssertNil(browser.ending, typed)
                XCTAssertNil(browser.picked, typed)
                browser.submit()
                XCTAssertEqual(browser.active?.address?.absoluteString, to)
                browser.active.map { browser.close($0) }
            }
        }
    }

    // MARK: - the tab's own field

    func testReturnInTheTabsFieldGoesToTheRowsAddress() throws {
        try withBrowser { browser in
            let tab = try XCTUnwrap(browser.active)
            @MainActor func type(_ text: String, taking: Bool = true) {
                browser.beginTabEdit(tab, card: false)
                // As its field does: the ending goes into the text, selected.
                let ending = browser.tabTyped(text)
                browser.tabDraft = text + (taking ? ending ?? "" : "")
            }
            type("tubefin")
            XCTAssertEqual(browser.tabDraft, "tubefinish.example")
            browser.commitTabEdit()
            XCTAssertEqual(tab.address, home)

            type("tubefinish.example")
            browser.commitTabEdit()
            XCTAssertEqual(tab.address?.absoluteString, "https://tubefinish.example/", "typed out")

            // A letter taken off: the ending is worked out, but not put back.
            type("tubefinish.exampl", taking: false)
            browser.commitTabEdit()
            XCTAssertEqual(tab.address?.absoluteString, "https://tubefinish.exampl/")
        }
    }

    // MARK: - the field over other apps

    func testTheFieldOverOtherAppsGoesToTheRowsAddress() throws {
        try withLauncher { browser, launcher in
            launcher.show()
            launcher.type("tubefin")
            XCTAssertEqual(launcher.completed, "tubefinish.example")
            launcher.submit()
            XCTAssertEqual(browser.active?.address, home)
            browser.active.map { browser.close($0) }

            launcher.show()
            launcher.type("tubefinish.example")
            launcher.submit()
            XCTAssertEqual(browser.active?.address?.absoluteString, "https://tubefinish.example/", "typed out")
        }
    }

    /// The page open in a tab takes its row's place in the list, and the
    /// ending still says it: Return goes to that tab.
    func testTheFieldOverOtherAppsGoesToTheTabThatHasIt() throws {
        try withLauncher { browser, launcher in
            browser.newTab()
            let open = try XCTUnwrap(browser.active)
            open.go(to: home)
            try over(browser)
            let count = browser.tabs.count
            launcher.show()
            launcher.type("tubefin")
            XCTAssertEqual(launcher.completed, "tubefinish.example")
            launcher.submit()
            XCTAssertEqual(browser.active?.id, open.id)
            XCTAssertEqual(browser.tabs.count, count, "not a second one")
        }
    }

    // MARK: - the world

    /// A tab of its own in front, at `front`.
    private func over(_ browser: Browser) throws {
        browser.newTab()
        try XCTUnwrap(browser.active).go(to: front)
    }

    private func withBrowser(visited: [URL]? = nil, _ body: (Browser) throws -> Void) throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        browser.welcoming = false
        browser.newsShowing = false
        let prefs = browser.prefs
        let saved = (prefs.returnTakesTop, prefs.arcTabPopup, prefs.engineSuggests, prefs.commandBar, prefs.floatingNewTab)
        let pages = visited ?? [home]
        for url in pages { browser.history.record(url, title: "Tube Finish") }
        defer {
            // A page's visit counts as one to its site's front door too.
            for url in pages {
                browser.history.forget(History.identity(for: url))
                if let site = URL(string: "/", relativeTo: url) { browser.history.forget(History.identity(for: site.absoluteURL)) }
            }
            browser.closeAll()
            (prefs.returnTakesTop, prefs.arcTabPopup, prefs.engineSuggests, prefs.commandBar, prefs.floatingNewTab) = saved
        }
        // As Lun has them for everyone (RetiredSettings).
        prefs.returnTakesTop = true
        prefs.arcTabPopup = true
        prefs.engineSuggests = false
        prefs.commandBar = false
        prefs.floatingNewTab = true
        try over(browser)
        try body(browser)
    }

    private func withLauncher(_ body: (Browser, Launcher) throws -> Void) throws {
        try withBrowser { browser in
            let window = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            browser.window = window
            let previous = Front.shared.browser
            let prefs = browser.prefs
            let saved = (prefs.launcher, prefs.launcherLittle, prefs.littleLinks, prefs.bench)
            let launcher = Launcher()
            Front.shared.set(browser)
            defer {
                launcher.dismiss(keeping: false)
                (prefs.launcher, prefs.launcherLittle, prefs.littleLinks, prefs.bench) = saved
                Front.shared.set(previous)
                window.close()
            }
            prefs.launcher = true
            prefs.launcherLittle = false
            prefs.littleLinks = false
            // The panel is never shown: the model alone is worked.
            prefs.bench = true
            try body(browser, launcher)
        }
    }
}
