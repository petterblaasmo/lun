import AppKit
import XCTest
@testable import Search

/// An empty new tab left with nothing typed in it closes, as in Arc and
/// Safari: another tab picked, a link landing in a tab of its own, another
/// space. Kept with words typed in it, pinned, in a split, a script's or an
/// agent's, and as the row's only tab, a private window's too. Nothing goes
/// to ⇧⌘T or ⌘Z for it, and a session read back holds no idle empty tab.
@MainActor
final class BlankLeftTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private var browsers: [Browser] = []
    private var oldUsesSpaces = false
    private var oldSplitView = false
    private var oldFloating = false
    private var files: [URL] = []

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        oldUsesSpaces = Shared.prefs.usesSpaces
        oldSplitView = Shared.prefs.splitView
        oldFloating = Shared.prefs.floatingNewTab
    }

    override func tearDown() async throws {
        for browser in browsers { browser.closeAll() }
        browsers.removeAll()
        Shared.prefs.usesSpaces = oldUsesSpaces
        Shared.prefs.splitView = oldSplitView
        Shared.prefs.floatingNewTab = oldFloating
        Disk.drain()
        for file in files { try? FileManager.default.removeItem(at: file) }
    }

    /// A window with a page in front: "one", restored, and so asleep; or,
    /// `empty`, the empty tab a window opens with.
    private func window(privately: Bool = false, empty: Bool = false) -> Browser {
        let browser = Browser(record: WindowRecord(), privately: privately)
        browsers.append(browser)
        browser.welcoming = false
        if !privately, !empty { browser.tabs.last?.restore(url: URL(string: "https://one.example/")!, title: "one") }
        return browser
    }

    /// ⌘T's empty tab, in front, with the floating field off.
    private func blank(in browser: Browser) throws -> Tab {
        browser.prefs.floatingNewTab = false
        browser.newTab()
        let tab = try XCTUnwrap(browser.active)
        XCTAssertTrue(tab.isBlank)
        return tab
    }

    /// The drop waits for the change of tab to be through.
    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(50))
    }

    private func page(_ browser: Browser) throws -> Tab {
        try XCTUnwrap(browser.tabs.first { $0.title == "one" })
    }

    // MARK: - leaving it closes it

    func testPickingAnotherTabClosesIt() async throws {
        let browser = window()
        let ghosts = browser.ghosts.count
        let blank = try blank(in: browser)
        XCTAssertEqual(browser.tabs.count, 2)

        browser.select(try page(browser))
        try await settle()
        XCTAssertFalse(browser.tabs.contains { $0 === blank }, "the empty tab went")
        XCTAssertEqual(browser.tabs.count, 1)
        XCTAssertEqual(browser.ghosts.count, ghosts, "nothing for ⇧⌘T to bring back")
        XCTAssertFalse(Browser.lastClose?.browser === browser, "nothing for ⌘Z to undo")
    }

    func testALinkLandingInATabOfItsOwnClosesIt() async throws {
        let browser = window()
        let blank = try blank(in: browser)
        _ = browser.open(URL(string: "https://two.example/")!, foreground: true)
        try await settle()
        XCTAssertFalse(browser.tabs.contains { $0 === blank })
        XCTAssertEqual(browser.tabs.count, 2)
    }

    /// ⌘K over the empty tab, a tab found with it and picked: the words were
    /// for finding the tab, not the empty one's own.
    func testWordsTypedToFindATabAreNotItsOwn() async throws {
        let browser = window()
        let blank = try blank(in: browser)
        browser.summon()
        XCTAssertTrue(browser.summoning)
        browser.typed = "one"
        browser.select(try page(browser))
        try await settle()
        XCTAssertFalse(browser.tabs.contains { $0 === blank })
    }

    func testComingBackBeforeItGoesKeepsIt() async throws {
        let browser = window()
        let blank = try blank(in: browser)
        browser.select(try page(browser))
        browser.select(blank)
        try await settle()
        XCTAssertTrue(browser.tabs.contains { $0 === blank })
        XCTAssertEqual(browser.activeID, blank.id)
    }

    func testAnotherSpaceClosesItAndComesBackOnTheTabBefore() throws {
        let browser = window()
        browser.prefs.usesSpaces = true
        let away = UUID()
        let home = browser.spaceID
        browser.spaces = [Space(id: home, name: "Home", colour: 0), Space(id: away, name: "Away", colour: 1)]
        files.append(Store.file("session-\(away.uuidString).json"))
        let one = try page(browser)
        let blank = try blank(in: browser)

        browser.switchSpace(to: away)
        XCTAssertEqual(browser.spaceID, away)
        let row = try XCTUnwrap(browser.parked[home])
        XCTAssertFalse(row.tabs.contains { $0 === blank }, "the empty tab went with the space left")
        XCTAssertEqual(row.active, one.id)

        browser.switchSpace(to: home)
        XCTAssertEqual(browser.activeID, one.id)
        XCTAssertFalse(browser.tabs.contains(where: \.isBlank))
    }

    /// Spaces with nothing in them, passed through one after another: the
    /// empty tab each makes goes as it is left, so none is left behind
    /// (#901), and coming back makes a fresh one.
    func testPassingThroughEmptySpacesLeavesNoEmptyTab() throws {
        let browser = window(empty: true)
        browser.prefs.usesSpaces = true
        let home = browser.spaceID
        let away = [UUID(), UUID(), UUID()]
        browser.spaces = [Space(id: home, name: "Home", colour: 0)]
            + away.enumerated().map { Space(id: $1, name: "Away \($0)", colour: $0 + 1) }
        files += away.map { Store.file("session-\($0.uuidString).json") }
        XCTAssertEqual(browser.tabs.count, 1)

        for id in away {
            browser.switchSpace(to: id)
            XCTAssertEqual(browser.tabs.count, 1, "an empty tab while in it")
            XCTAssertTrue(try XCTUnwrap(browser.active).isBlank)
        }
        browser.switchSpace(to: home)
        for id in away {
            XCTAssertEqual(try XCTUnwrap(browser.parked[id]).tabs.count, 0, "no empty tab left behind")
        }
        XCTAssertEqual(browser.tabs.count, 1)
        XCTAssertTrue(try XCTUnwrap(browser.active).isBlank, "a fresh one on coming back")
    }

    // MARK: - kept

    func testWordsTypedInItKeepIt() async throws {
        let browser = window()
        let blank = try blank(in: browser)
        browser.typed = "fjords"
        browser.select(try page(browser))
        try await settle()
        XCTAssertTrue(browser.tabs.contains { $0 === blank })
        XCTAssertEqual(blank.draft, "fjords")
    }

    func testWordsTypedInItKeepItThroughALink() async throws {
        let browser = window()
        let blank = try blank(in: browser)
        browser.typed = "fjords"
        _ = browser.open(URL(string: "https://two.example/")!, foreground: true)
        try await settle()
        XCTAssertTrue(browser.tabs.contains { $0 === blank })
        XCTAssertEqual(blank.draft, "fjords")
    }

    func testWordsTypedInItKeepItThroughAnotherSpace() throws {
        let browser = window()
        browser.prefs.usesSpaces = true
        let away = UUID()
        let home = browser.spaceID
        browser.spaces = [Space(id: home, name: "Home", colour: 0), Space(id: away, name: "Away", colour: 1)]
        files.append(Store.file("session-\(away.uuidString).json"))
        let blank = try blank(in: browser)
        browser.typed = "fjords"

        browser.switchSpace(to: away)
        XCTAssertTrue(try XCTUnwrap(browser.parked[home]).tabs.contains { $0 === blank })
        browser.switchSpace(to: home)
        XCTAssertEqual(browser.activeID, blank.id)
        XCTAssertEqual(browser.typed, "fjords", "the words are there to go on with")
    }

    func testTheOnlyTabStays() throws {
        let browser = window(empty: true)
        let only = try XCTUnwrap(browser.tabs.first)
        XCTAssertTrue(only.isBlank)
        XCTAssertEqual(browser.tabs.count, 1)
        XCTAssertFalse(browser.goesWhenLeft(only), "the window would be empty")
    }

    func testAPrivateWindowsOnlyTabStays() throws {
        let browser = window(privately: true)
        XCTAssertTrue(browser.isPrivate)
        let only = try XCTUnwrap(browser.tabs.first)
        XCTAssertTrue(only.isBlank)
        XCTAssertEqual(browser.tabs.count, 1)
        XCTAssertFalse(browser.goesWhenLeft(only))
    }

    func testPinnedScriptsAgentsAndSplitOnesStay() async throws {
        let browser = window()
        let one = try page(browser)
        let blank = try blank(in: browser)
        XCTAssertTrue(browser.goesWhenLeft(blank), "as it is, it would go")

        blank.pin = "P"
        XCTAssertFalse(browser.goesWhenLeft(blank), "pinned")
        blank.pin = nil

        blank.agent = true
        XCTAssertFalse(browser.goesWhenLeft(blank), "an agent's")
        blank.agent = false

        let script = Tab(bench: true)
        browser.prepare(script)
        browser.insert(script, at: browser.tabs.count)
        XCTAssertTrue(script.isBlank)
        XCTAssertFalse(browser.goesWhenLeft(script), "a script's")

        // Left while pinned: still there once the change is through.
        blank.pin = "P"
        browser.select(one)
        try await settle()
        XCTAssertTrue(browser.tabs.contains { $0 === blank })
        blank.pin = nil

        browser.prefs.splitView = true
        browser.pair(one, with: blank, onLeft: true)
        XCTAssertNotNil(browser.split(for: blank))
        XCTAssertFalse(browser.goesWhenLeft(blank), "half of a split")
    }

    // MARK: - the session

    /// An empty tab is never written: one out of sight is gone from the row
    /// read back, and one in front comes back as the empty tab in front.
    func testASessionReadBackHoldsNoIdleEmptyTab() throws {
        let browser = window()
        let one = try page(browser)
        let blank = try blank(in: browser)
        // Out of sight, as one left from before this change would have been.
        blank.draft = "x"
        browser.select(one)
        blank.draft = ""

        let idle = browser.session(browser.tabs, active: one.id)
        XCTAssertEqual(idle.tabs.map(\.title), ["one"])
        XCTAssertEqual(idle.active, 0)

        let front = browser.session(browser.tabs, active: blank.id)
        XCTAssertEqual(front.tabs.map(\.title), ["one"])
        XCTAssertEqual(front.active, -1, "an empty tab in front, beside the pins (frontBlank)")
    }
}
