import AppKit
import XCTest
@testable import Search

/// ⌃⇧↑ and ⌃⇧↓ move the tab in front one place among the tabs beside it,
/// and a pin among the pins of its kind, in its folder.
@MainActor
final class MoveTabKeysTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func browser(_ words: [String]) -> Browser {
        let browser = Browser(record: WindowRecord())
        browser.prefs.usesTabGroups = false
        for word in words {
            if browser.tabs.last?.isBlank == false { browser.newTab() }
            browser.tabs.last?.restore(url: URL(string: "https://example.com/\(word)")!, title: word)
        }
        return browser
    }

    private func titles(_ browser: Browser) -> [String] { browser.tabs.map(\.title) }

    func testMovesOnePlaceAndStopsAtTheEnds() {
        let browser = browser(["one", "two", "three"])
        defer { browser.closeAll() }
        browser.select(browser.tabs[1])
        browser.nudgeTab(1)
        XCTAssertEqual(titles(browser), ["one", "three", "two"])
        XCTAssertEqual(browser.active?.title, "two", "the tab moved stays the one in front")
        browser.nudgeTab(1)
        XCTAssertEqual(titles(browser), ["one", "three", "two"], "the last stays last")
        browser.nudgeTab(-1)
        browser.nudgeTab(-1)
        XCTAssertEqual(titles(browser), ["two", "one", "three"])
        browser.nudgeTab(-1)
        XCTAssertEqual(titles(browser), ["two", "one", "three"], "the first stays first")
    }

    // MARK: - pins

    /// A window with the rows shown, a tab for each word and a loose one
    /// after them, called "loose", in front. None is pinned yet.
    private func window(_ words: [String]) -> (Browser, [Tab]) {
        _ = NSApplication.shared
        let browser = browser(words + ["loose"])
        let prefs = browser.prefs
        prefs.listsPins = true
        prefs.pinFolders = true
        prefs.splitView = true
        browser.sidebar = true
        Browser.lastMove = nil
        return (browser, Array(browser.tabs.prefix(words.count)))
    }

    /// What pins leave outside the window: their folders, and the ones every
    /// space shows.
    private func finish(_ browser: Browser) {
        PinFolders.set(browser.spaceID, [], from: nil)
        for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
        Pins.setShared([], from: browser)
        browser.closeAll()
        Browser.lastMove = nil
    }

    /// The pinned rows as the column draws them, a folder's between its
    /// brackets.
    private func drawn(_ browser: Browser) -> [String] {
        browser.pinRowLines().map { line in
            switch line {
            case .folder(let folder, let depth): String(repeating: ">", count: depth) + "[\(folder.name)]"
            case .pin(let tab, let depth): String(repeating: ">", count: depth) + tab.title
            case .item(let item, _, _): item.title
            }
        }
    }

    func testASquareMovesOnePlaceAndStopsAtTheEnds() {
        let (browser, t) = window(["one", "two", "three", "row"])
        defer { finish(browser) }
        for tab in t.prefix(3) { browser.pin(tab, listed: false) }
        browser.pin(t[3], listed: true)
        browser.select(t[1])
        browser.nudgeTab(1)
        XCTAssertEqual(titles(browser), ["one", "three", "two", "row", "loose"])
        XCTAssertEqual(browser.active?.id, t[1].id, "still the one in front")
        browser.nudgeTab(1)
        XCTAssertEqual(titles(browser), ["one", "three", "two", "row", "loose"], "the last square stays a square")
        XCTAssertFalse(t[1].listed)
        browser.nudgeTab(-1)
        browser.nudgeTab(-1)
        browser.nudgeTab(-1)
        XCTAssertEqual(titles(browser), ["two", "one", "three", "row", "loose"], "the first stays first")
        browser.writeSession(now: true)
        XCTAssertEqual(Pins.defs(browser.spaceID).map(\.title), ["two", "one", "three", "row"], "kept, and in every window")
    }

    func testAPinnedRowMovesAmongTheRowsOnly() {
        let (browser, t) = window(["square", "one", "two", "three"])
        defer { finish(browser) }
        browser.pin(t[0], listed: false)
        for tab in t.dropFirst() { browser.pin(tab, listed: true) }
        browser.select(t[2])
        browser.nudgeTab(-1)
        browser.nudgeTab(-1)
        XCTAssertEqual(titles(browser), ["square", "two", "one", "three", "loose"], "never among the squares")
        for _ in 0..<3 { browser.nudgeTab(1) }
        XCTAssertEqual(titles(browser), ["square", "one", "three", "two", "loose"], "nor among the tabs")
        XCTAssertNotNil(t[2].pin)
        XCTAssertTrue(t[2].listed)
    }

    func testARowInAFolderStaysInIt() throws {
        let (browser, t) = window(["a", "b", "c", "d"])
        defer { finish(browser) }
        for tab in t { browser.pin(tab, listed: true) }
        let work = try XCTUnwrap(browser.newPinFolder(named: "Work", holding: t[1], rename: false))
        browser.movePin(t[2], into: work)
        XCTAssertEqual(drawn(browser), ["[Work]", ">b", ">c", "a", "d"])
        browser.select(t[1])
        browser.nudgeTab(-1)
        XCTAssertEqual(drawn(browser), ["[Work]", ">b", ">c", "a", "d"], "not out over its heading")
        browser.nudgeTab(1)
        XCTAssertEqual(drawn(browser), ["[Work]", ">c", ">b", "a", "d"])
        browser.nudgeTab(1)
        XCTAssertEqual(drawn(browser), ["[Work]", ">c", ">b", "a", "d"], "nor out under it")
        XCTAssertEqual(t[1].pinFolder, work)
        XCTAssertEqual(Pins.defs(browser.spaceID).map(\.title), ["c", "b", "a", "d"], "saved as drawn")
    }

    /// A folder at the pin's own level is one step, whatever it holds.
    func testARowGoesPastAFolderInOnePress() throws {
        let (browser, t) = window(["a", "b", "c", "d"])
        defer { finish(browser) }
        for tab in t { browser.pin(tab, listed: true) }
        let work = try XCTUnwrap(browser.newPinFolder(named: "Work", holding: t[1], rename: false))
        browser.movePin(t[2], into: work)
        browser.select(t[3])
        browser.nudgeTab(-1)
        XCTAssertEqual(drawn(browser), ["[Work]", ">b", ">c", "d", "a"])
        browser.nudgeTab(-1)
        XCTAssertEqual(drawn(browser), ["d", "[Work]", ">b", ">c", "a"], "past the folder, not into it")
        XCTAssertNil(t[3].pinFolder)
        browser.nudgeTab(-1)
        XCTAssertEqual(drawn(browser), ["d", "[Work]", ">b", ">c", "a"], "the first stays first")
        browser.setPinFolderFolded(work, true)
        browser.nudgeTab(1)
        XCTAssertEqual(drawn(browser), ["[Work]", "d", "a"], "folded, the same")
        XCTAssertEqual(browser.listedPins.map(\.title), ["b", "c", "d", "a"])
    }

    /// The page in front is drawn in a folded folder, the pins at rest there
    /// are not: past one of those is a press that shows nothing.
    func testAPinInAFoldedFolderOnlyMovesPastWhatIsDrawn() throws {
        let (browser, t) = window(["a", "b", "c"])
        defer { finish(browser) }
        for tab in t { browser.pin(tab, listed: true) }
        let work = try XCTUnwrap(browser.newPinFolder(named: "Work", holding: t[0], rename: false))
        browser.movePin(t[1], into: work)
        browser.setPinFolderFolded(work, true)
        browser.select(t[0])
        XCTAssertEqual(drawn(browser), ["[Work]", ">a", "c"])
        Browser.lastMove = nil
        browser.nudgeTab(1)
        XCTAssertEqual(browser.listedPins.map(\.title), ["a", "b", "c"])
        XCTAssertFalse(browser.canUndoMove, "nothing moved, nothing to undo")
    }

    func testAPinInEverySpaceStaysAmongThose() throws {
        let (browser, t) = window(["a", "b", "c", "d"])
        defer { finish(browser) }
        browser.prefs.usesSpaces = true
        browser.prefs.sharesPins = true
        for tab in t { browser.pin(tab, listed: true) }
        browser.shareEverywhere(t[0])
        browser.shareEverywhere(t[1])
        XCTAssertEqual(browser.tabs.map(\.everywhere), [true, true, false, false, false])
        // Flat, then the same with a folder among the rows.
        for folder in [false, true] {
            if folder { XCTAssertNotNil(browser.newPinFolder(named: "Work", rename: false)) }
            browser.select(t[0])
            browser.nudgeTab(1)
            XCTAssertEqual(browser.listedPins.map(\.title), ["b", "a", "c", "d"])
            browser.nudgeTab(1)
            XCTAssertEqual(browser.listedPins.map(\.title), ["b", "a", "c", "d"], "not among this space's own")
            browser.writeSession(now: true)
            XCTAssertEqual(Pins.shared(browser.profileID).map(\.title), ["b", "a"], "so in every space")
            browser.nudgeTab(-1)
            browser.select(t[2])
            browser.nudgeTab(-1)
            XCTAssertEqual(browser.listedPins.map(\.title), ["a", "b", "c", "d"], "nor one of its own among those")
            browser.nudgeTab(1)
            XCTAssertEqual(browser.listedPins.map(\.title), ["a", "b", "d", "c"])
            browser.nudgeTab(-1)
        }
    }

    func testAPinnedSplitMovesWhole() throws {
        let (browser, t) = window(["a", "b", "c", "d"])
        defer { finish(browser) }
        browser.pair(t[1], with: t[0], onLeft: false)
        browser.pin(t[0])
        browser.pin(t[2], listed: true)
        browser.pin(t[3], listed: true)
        XCTAssertEqual(browser.pinnedPair(of: t[0])?.tabs, [t[0].id, t[1].id])
        // Flat, then the same with a folder among the rows, holding d.
        for folder in [false, true] {
            if folder { XCTAssertNotNil(browser.newPinFolder(named: "Work", holding: t[3], rename: false)) }
            browser.select(t[1])
            XCTAssertEqual(browser.active?.id, t[1].id, "its second page has the keys")
            browser.nudgeTab(1)
            XCTAssertEqual(browser.listedPins.map(\.title).filter { $0 != "d" }, ["c", "a", "b"])
            browser.nudgeTab(-1)
            XCTAssertEqual(browser.listedPins.map(\.title).filter { $0 != "d" }, ["a", "b", "c"])
            // And a pin goes past all of it.
            browser.select(t[2])
            browser.nudgeTab(-1)
            XCTAssertEqual(browser.listedPins.map(\.title).filter { $0 != "d" }, ["c", "a", "b"])
            browser.nudgeTab(1)
            XCTAssertEqual(browser.listedPins.map(\.title).filter { $0 != "d" }, ["a", "b", "c"])
        }
        XCTAssertEqual(drawn(browser), ["[Work]", ">d", "a", "b", "c"])
        browser.select(t[0])
        browser.nudgeTab(-1)
        XCTAssertEqual(drawn(browser), ["a", "b", "[Work]", ">d", "c"], "past a folder, whole")
        XCTAssertEqual(browser.pinnedPair(of: t[0])?.tabs, [t[0].id, t[1].id], "still a split")
    }

    /// Picked with ⇧-click, they go together, as a drag takes them.
    func testPinsPickedGoAlong() {
        let (browser, t) = window(["a", "b", "c", "d"])
        defer { finish(browser) }
        for tab in t { browser.pin(tab, listed: true) }
        // Flat, then the same with a folder among the rows.
        for folder in [false, true] {
            if folder { XCTAssertNotNil(browser.newPinFolder(named: "Work", rename: false)) }
            browser.select(t[0])
            browser.clearTabSelection()
            browser.extendTabSelection(to: t[1], modifiers: .shift)
            XCTAssertEqual(browser.pickedTabs.map(\.title), ["a", "b"])
            browser.nudgeTab(1)
            XCTAssertEqual(browser.listedPins.map(\.title), ["c", "a", "b", "d"])
            browser.nudgeTab(-1)
            XCTAssertEqual(browser.listedPins.map(\.title), ["a", "b", "c", "d"])
        }
    }

    /// Across the top every pin is a square in one run, and the keys go
    /// along it as a drag does; but a folder, though it isn't drawn there,
    /// still keeps its pins.
    func testAcrossTheTopThePinsAreOneRun() throws {
        let (browser, t) = window(["one", "two", "three"])
        defer { finish(browser) }
        browser.pin(t[0], listed: false)
        browser.pin(t[1], listed: true)
        browser.pin(t[2], listed: true)
        browser.sidebar = false
        browser.select(t[0])
        browser.nudgeTab(1)
        XCTAssertEqual(titles(browser), ["two", "one", "three", "loose"])
        XCTAssertTrue(browser.canUndoMove)
        browser.undoMove()
        XCTAssertEqual(titles(browser), ["one", "two", "three", "loose"])
        XCTAssertFalse(t[0].listed, "a square again")

        browser.sidebar = true
        XCTAssertNotNil(browser.newPinFolder(named: "Work", holding: t[1], rename: false))
        browser.sidebar = false
        browser.select(t[2])
        browser.nudgeTab(-1)
        XCTAssertEqual(titles(browser), ["one", "two", "three", "loose"], "two is in Work")
    }

    /// One press is one ⌘Z, for each kind of pin, with folders and without.
    func testEachPressIsUndone() throws {
        let (browser, t) = window(["one", "two", "a", "b", "c"])
        defer { finish(browser) }
        for tab in t.prefix(2) { browser.pin(tab, listed: false) }
        for tab in t.dropFirst(2) { browser.pin(tab, listed: true) }
        func check(_ what: String, _ tab: Tab, _ direction: Int, line: UInt = #line) {
            browser.select(tab)
            let before = titles(browser) + drawn(browser)
            Browser.lastMove = nil
            browser.nudgeTab(direction)
            XCTAssertNotEqual(titles(browser) + drawn(browser), before, "\(what): nothing moved", line: line)
            XCTAssertTrue(browser.canUndoMove, "\(what): can't be undone", line: line)
            browser.undoMove()
            XCTAssertEqual(titles(browser) + drawn(browser), before, what, line: line)
        }
        check("a square", t[1], -1)
        check("a row", t[2], 1)
        XCTAssertNotNil(browser.newPinFolder(named: "Empty", rename: false))
        XCTAssertEqual(drawn(browser), ["[Empty]", "a", "b", "c"])
        check("past an empty folder", t[2], -1)
        let work = try XCTUnwrap(browser.newPinFolder(named: "Work", holding: t[3], rename: false))
        browser.movePin(t[4], into: work)
        XCTAssertEqual(drawn(browser), ["[Empty]", "[Work]", ">b", ">c", "a"])
        check("past a folder with pins", t[2], -1)
        check("in a folder", t[3], 1)
    }

    /// The loose tabs as ever: they stop under the pins, and never pass them.
    func testALooseTabStaysUnderThePins() {
        let (browser, t) = window(["pin", "one"])
        defer { finish(browser) }
        browser.pin(t[0], listed: true)
        browser.select(t[1])
        browser.nudgeTab(-1)
        XCTAssertEqual(titles(browser), ["pin", "one", "loose"])
        XCTAssertNil(t[1].pin)
        browser.nudgeTab(1)
        XCTAssertEqual(titles(browser), ["pin", "loose", "one"])
    }

    func testBothKeysAreCommandsWithTheirOwnKeys() throws {
        let up = try XCTUnwrap(Command.named("tabs.moveUp"))
        let down = try XCTUnwrap(Command.named("tabs.moveDown"))
        XCTAssertEqual(up.title, "Move Tab Up")
        XCTAssertEqual(down.title, "Move Tab Down")
        XCTAssertNotNil(ShortcutStore.shared.key(for: up.id))
        XCTAssertNotEqual(ShortcutStore.shared.key(for: up.id), ShortcutStore.shared.key(for: down.id))
    }
}
