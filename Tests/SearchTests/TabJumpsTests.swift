import AppKit
import XCTest
@testable import Search

/// Previous and Next Visited Tab's trail on its own: each press goes one tab
/// further, rather than back and forth between two as a quick ⌃Tab does.
final class TabJumpsTests: XCTestCase {
    private let a = UUID(), b = UUID(), c = UUID(), d = UUID()

    private func trail(_ ids: UUID...) -> TabJumps {
        var jumps = TabJumps()
        ids.forEach { jumps.visit($0) }
        return jumps
    }

    func testBackGoesFurtherEachPressAndForwardComesAgain() {
        var jumps = trail(a, b, c, d)
        for expected in [c, b, a] { XCTAssertEqual(jumps.step(back: true) { _ in true }, expected) }
        XCTAssertNil(jumps.step(back: true) { _ in true }, "at the start: nowhere further")
        for expected in [b, c, d] { XCTAssertEqual(jumps.step(back: false) { _ in true }, expected) }
        XCTAssertNil(jumps.step(back: false) { _ in true })
    }

    func testATabIsOnTheTrailOnceWhereYouLastWereOnIt() {
        // A, B, A, B: back from B is A, and then nothing, not B again.
        var jumps = trail(a, b, a, b)
        XCTAssertEqual(jumps.trail, [a, b])
        XCTAssertEqual(jumps.step(back: true) { _ in true }, a)
        XCTAssertNil(jumps.step(back: true) { _ in true })
    }

    func testGoingElsewhereAfterWalkingBackDropsTheStepsAhead() {
        var jumps = trail(a, b, c)
        _ = jumps.step(back: true) { _ in true }
        _ = jumps.step(back: true) { _ in true }
        jumps.visit(d)
        XCTAssertEqual(jumps.trail, [a, d])
        XCTAssertNil(jumps.step(back: false) { _ in true })
        XCTAssertEqual(jumps.step(back: true) { _ in true }, a)
    }

    func testTabsOutOfReachArePassedOverAndNothingToGoToMovesNothing() {
        var jumps = trail(a, b, c, d)
        XCTAssertNil(jumps.step(back: true) { _ in false })
        XCTAssertEqual(jumps.index, 3)
        XCTAssertEqual(jumps.step(back: true) { [b, c] in $0 != b && $0 != c }, a)
        XCTAssertEqual(jumps.step(back: false) { [b] in $0 != b }, c)
    }

    func testTheTrailIsKeptShort() {
        var jumps = TabJumps()
        for _ in 0..<(TabJumps.limit + 20) { jumps.visit(UUID()) }
        XCTAssertEqual(jumps.trail.count, TabJumps.limit)
        XCTAssertEqual(jumps.index, TabJumps.limit - 1)
    }

    func testATabThatTakesAnothersPlaceStandsWhereItDid() {
        var jumps = trail(a, b, c)
        _ = jumps.step(back: true) { _ in true }
        jumps.replace(b, with: d)
        XCTAssertEqual(jumps.trail, [a, d, c])
        jumps.visit(d)
        XCTAssertEqual(jumps.trail, [a, d, c], "gone to where the trail already is: nothing dropped")
        // One that was here before is on it once still.
        jumps.replace(c, with: a)
        XCTAssertEqual(jumps.trail, [d, a])
        XCTAssertEqual(jumps.index, 0, "still on the same tab")
    }
}

/// The commands on a window of the test world, never shown.
@MainActor
final class TabJumpsBrowserTests: XCTestCase {
    private var browser: Browser!
    private var saved = (false, false, false, false)

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        browser = Browser(record: WindowRecord())
        browser.leaveFiles()
        let prefs = browser.prefs
        saved = (prefs.usesTabGroups, prefs.splitView, prefs.usesSpaces, prefs.peekStays)
        prefs.usesTabGroups = false
        prefs.splitView = false
        prefs.peekStays = false
    }

    override func tearDown() {
        let prefs = browser.prefs
        // Pins are kept for every window: none left for the next test.
        for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
        browser.closeAll()
        prefs.usesTabGroups = saved.0
        prefs.splitView = saved.1
        prefs.usesSpaces = saved.2
        prefs.peekStays = saved.3
        browser = nil
        super.tearDown()
    }

    private func made(_ count: Int, shy: Bool = false) -> [Tab] {
        (1...count).map { number in
            let tab = shy ? Tab(shy: true) : Tab(configuration: Web.configuration(space: browser.spaceID))
            tab.restore(url: URL(string: "about:blank#\(number)")!, title: "Tab \(number)")
            return tab
        }
    }

    /// A row of tabs, gone to in this order.
    private func row(_ count: Int, visited: [Int]) -> [Tab] {
        let tabs = made(count)
        for tab in tabs { browser.prepare(tab) }
        browser.showRow(tabs, active: tabs[visited[0]].id)
        for index in visited { browser.select(tabs[index]) }
        return tabs
    }

    /// As a key of your own or the field runs them, through the command.
    private func press(back: Bool) {
        guard let command = Command.named(back ? "tabs.visitedBack" : "tabs.visitedForward") else {
            return XCTFail("no such command")
        }
        command.run(browser)
    }

    func testAPressGoesOneTabFurtherBackAndForwardAgain() {
        let tabs = row(4, visited: [0, 2, 1, 3])
        press(back: true)
        XCTAssertEqual(browser.activeID, tabs[1].id)
        press(back: true)
        XCTAssertEqual(browser.activeID, tabs[2].id, "a second press goes further, not back again")
        press(back: false)
        XCTAssertEqual(browser.activeID, tabs[1].id)
        XCTAssertEqual(browser.tabSwitcher.lastLeft(among: Set(tabs.map(\.id)), other: tabs[1].id), tabs[2].id,
                       "⌃Tab goes back to the tab just left, as after any other way of going")
    }

    func testAClosedTabIsSkippedAndOneAsleepWakes() {
        let tabs = row(4, visited: [0, 1, 2, 3])
        browser.close(tabs[2])
        tabs[1].sleep(picture: nil)
        XCTAssertTrue(tabs[1].asleep)
        press(back: true)
        XCTAssertEqual(browser.activeID, tabs[1].id)
        XCTAssertFalse(tabs[1].asleep, "awake, as after a click on it")
    }

    /// ⌘W puts a pin down where it is, closed as far as you can tell, and
    /// closes a grouped tab as it does any other.
    func testAPinPutDownAndAGroupedTabClosedAreSkipped() {
        browser.prefs.usesTabGroups = true
        let tabs = row(4, visited: [0, 1, 2, 3])
        browser.pin(tabs[1])
        _ = browser.addTabGroup(containing: tabs[2])
        XCTAssertTrue(browser.canJumpTab(back: true))
        browser.closeTab(tabs[2])
        browser.closeTab(tabs[1])
        XCTAssertTrue(tabs[1].asleep)
        XCTAssertEqual(browser.tabs.map(\.id), [tabs[1], tabs[0], tabs[3]].map(\.id), "the pin still in the row, first, and the other gone")
        press(back: true)
        XCTAssertEqual(browser.activeID, tabs[0].id)
    }

    func testOffWithNowhereToGo() throws {
        let tabs = row(2, visited: [0])
        let back = AddressCommand.menu("tabs.visitedBack"), forward = AddressCommand.menu("tabs.visitedForward")
        XCTAssertFalse(browser.canJumpTab(back: true))
        XCTAssertFalse(browser.canJumpTab(back: false))
        press(back: true)
        XCTAssertEqual(browser.activeID, tabs[0].id)
        XCTAssertFalse(AddressCommand.listed("visited tab", in: browser).contains(back))

        browser.select(tabs[1])
        XCTAssertTrue(browser.canJumpTab(back: true))
        XCTAssertFalse(browser.canJumpTab(back: false))
        XCTAssertEqual(AddressCommand.listed("visited tab", in: browser), [back])
        press(back: true)
        XCTAssertFalse(browser.canJumpTab(back: true))
        XCTAssertEqual(AddressCommand.listed("visited tab", in: browser), [forward])

        for id in ["tabs.visitedBack", "tabs.visitedForward"] {
            let command = try XCTUnwrap(Command.named(id))
            XCTAssertNil(command.baseKey, "no key until you give one")
            XCTAssertEqual(command.section, .tabs)
        }
    }

    /// Each space has its own trail, there again when you come back to it.
    func testItStaysInTheSpaceOnScreen() {
        browser.prefs.usesSpaces = true
        let home = browser.spaceID
        let here = row(3, visited: [0, 1, 2])
        press(back: true)

        let other = Space(id: UUID(), name: "Other", colour: 1, sharesSignIns: true)
        let there = made(2)
        for tab in there { browser.prepare(tab) }
        Spaces.known[other.id] = other
        browser.spaces.append(other)
        browser.parked[other.id] = Parked(tabs: there, active: there[0].id)
        defer { Spaces.known[other.id] = nil }
        browser.switchSpace(to: other.id)
        XCTAssertEqual(browser.activeID, there[0].id)
        XCTAssertFalse(browser.canJumpTab(back: true), "never back into the space left")
        browser.select(there[1])
        press(back: true)
        XCTAssertEqual(browser.activeID, there[0].id)
        XCTAssertFalse(browser.canJumpTab(back: true))

        browser.switchSpace(to: home)
        XCTAssertEqual(browser.activeID, here[1].id)
        press(back: false)
        XCTAssertEqual(browser.activeID, here[2].id, "forward still goes on")
    }

    func testASplitIsOnePlace() {
        browser.prefs.splitView = true
        let tabs = row(4, visited: [0, 1])
        browser.pair(tabs[2], with: tabs[1], onLeft: false)
        browser.focusPane(tabs[1])
        browser.focusPane(tabs[2])
        browser.select(tabs[3])
        press(back: true)
        XCTAssertEqual(browser.activeID, tabs[2].id, "on the page that had the keys")
        press(back: true)
        XCTAssertEqual(browser.activeID, tabs[0].id, "not from one page of it to the other")
    }

    func testAPeekGoesAwayAsWithAnyOtherTabChange() throws {
        let tabs = row(2, visited: [0, 1])
        browser.peek(try XCTUnwrap(URL(string: "https://peek.invalid/")), from: tabs[1])
        XCTAssertNotNil(browser.peekTab)
        press(back: true)
        XCTAssertEqual(browser.activeID, tabs[0].id)
        XCTAssertNil(browser.peekTab)
    }

    func testAPrivateWindowKeepsItsOwn() {
        let normal = row(3, visited: [0, 1, 2])
        let shy = Browser(record: WindowRecord(), privately: true)
        defer { shy.closeAll() }
        let tabs = made(2, shy: true)
        for tab in tabs { shy.prepare(tab) }
        shy.showRow(tabs, active: tabs[0].id)
        XCTAssertFalse(shy.canJumpTab(back: true))
        shy.select(tabs[1])
        shy.jumpTab(back: true)
        XCTAssertEqual(shy.activeID, tabs[0].id)
        XCTAssertEqual(browser.activeID, normal[2].id)
        let known = Set(browser.tabJumps.values.flatMap(\.trail))
        XCTAssertTrue(known.isDisjoint(with: tabs.map(\.id)), "nothing of it in the other window's")
    }
}
