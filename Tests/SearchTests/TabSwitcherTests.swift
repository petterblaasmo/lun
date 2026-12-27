import AppKit
import XCTest
@testable import Search

@MainActor
final class TabSwitcherTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testResetCancelsDelayedRevealAndDiscardsPictures() async throws {
        let switcher = TabSwitcher()
        let first = UUID(), second = UUID()
        let address = try XCTUnwrap(URL(string: "https://example.test"))
        switcher.step(row: [first, second], current: first, backwards: false)
        switcher.step(row: [first, second], current: first, backwards: false)
        switcher.cachePreview(NSImage(size: NSSize(width: 1, height: 1)), for: first, address: address)
        XCTAssertNotNil(switcher.preview(for: first, address: address))

        switcher.reset()
        XCTAssertNil(switcher.preview(for: first, address: address))
        // A result arriving after reset cannot repopulate the cache.
        switcher.cachePreview(NSImage(size: NSSize(width: 1, height: 1)), for: first, address: address)
        XCTAssertNil(switcher.preview(for: first, address: address))

        switcher.step(row: [first, second], current: first, backwards: false)
        switcher.reset()
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertFalse(switcher.visible)
        XCTAssertFalse(switcher.active)
        XCTAssertNil(switcher.selectedID)
    }

    // MARK: the pictures

    /// Tabs with an address and no page built: pictured only by a test's own.
    private func pages(_ count: Int) throws -> [Tab] {
        try (0..<count).map { index in
            let tab = Tab()
            tab.setAddressOptimistically(try XCTUnwrap(URL(string: "https://example.test/\(index)")))
            return tab
        }
    }

    /// The pages' end of it: each answers in the next turn, not at once.
    @MainActor
    private final class Pictures {
        var requests: [Tab.ID] = []
        var underWay = 0
        var most = 0
        func asked(for tab: Tab.ID) {
            requests.append(tab)
            underWay += 1
            most = max(most, underWay)
        }
    }

    /// By itself, a moment after the tabs have stopped going by.
    func testABurstPicturesTheTenLatestOneAtATime() async throws {
        let tabs = try pages(14)
        let row = tabs.map(\.id)
        let pictures = Pictures()
        let tenth = expectation(description: "the tenth is pictured")
        let switcher = TabSwitcher { tab, done in
            pictures.asked(for: tab.id)
            DispatchQueue.main.async {
                pictures.underWay -= 1
                done(nil)
                if pictures.requests.count == 10, pictures.underWay == 0 { tenth.fulfill() }
            }
        }
        defer { switcher.reset() }
        for tab in tabs.dropLast() { switcher.left(tab, alive: Set(row), current: row.last) }
        XCTAssertTrue(pictures.requests.isEmpty, "Nothing while the tabs go by")
        await fulfillment(of: [tenth], timeout: 5)
        XCTAssertEqual(pictures.requests, Array(row.dropLast().reversed().prefix(10)), "The ten latest, latest first")
        XCTAssertEqual(pictures.most, 1, "One on its way at a time")
    }

    /// ⌃Tab before that: its cards are about to be seen, and none waits for
    /// another.
    func testTheSwitcherBeginningAsksForAllStillWaiting() throws {
        let tabs = try pages(14)
        let row = tabs.map(\.id)
        var requests: [Tab.ID] = []
        let switcher = TabSwitcher { tab, _ in requests.append(tab.id) }
        defer { switcher.reset() }
        for tab in tabs.dropLast() { switcher.left(tab, alive: Set(row), current: row.last) }
        XCTAssertTrue(requests.isEmpty)
        switcher.step(row: row, current: row[13], backwards: false)
        XCTAssertEqual(requests, Array(row.dropLast().reversed().prefix(10)))
    }

    func testATabGoneBackToAndAResetDropWhatWasWaiting() throws {
        let tabs = try pages(3)
        let row = tabs.map(\.id)
        var requests: [Tab.ID] = []
        var finish: ((NSImage?) -> Void)?
        let switcher = TabSwitcher { tab, done in
            requests.append(tab.id)
            finish = done
        }
        switcher.left(tabs[0], alive: Set(row), current: row[1])
        switcher.left(tabs[1], alive: Set(row), current: row[0])
        switcher.step(row: row, current: row[0], backwards: false)
        XCTAssertEqual(requests, [row[1]], "The tab gone back to is on screen: none of it")
        switcher.reset()
        finish?(NSImage(size: NSSize(width: 1, height: 1)))
        XCTAssertNil(switcher.preview(for: row[1], address: tabs[1].address), "One arriving after a reset is not kept")

        switcher.left(tabs[0], alive: Set(row), current: row[2])
        switcher.reset()
        switcher.step(row: row, current: row[2], backwards: false)
        XCTAssertEqual(requests, [row[1]], "and nothing waiting is asked for")
        switcher.reset()
    }

    func testAPageThatNeverAnswersDoesNotHoldUpTheRest() async throws {
        let tabs = try pages(4)
        let row = tabs.map(\.id)
        let second = expectation(description: "the next page gets its turn")
        var completions: [(NSImage?) -> Void] = []
        let switcher = TabSwitcher { _, done in
            completions.append(done)
            if completions.count == 2 { second.fulfill() }
        }
        defer { switcher.reset() }
        for tab in tabs.dropLast() { switcher.left(tab, alive: Set(row), current: row.last) }
        await fulfillment(of: [second], timeout: 5)
        guard completions.count == 2 else { return XCTFail("Expected two pictures on their way: \(completions.count)") }
        completions[0](nil)
        XCTAssertEqual(completions.count, 2, "The late answer starts no third beside the second")
        completions[1](nil)
        XCTAssertEqual(completions.count, 3)
    }

    func testAPictureStillToBeTakenKeepsNoClosedTab() throws {
        let switcher = TabSwitcher()
        defer { switcher.reset() }
        weak var closed: Tab?
        try autoreleasepool {
            let tab = try XCTUnwrap(pages(1).first)
            closed = tab
            switcher.left(tab, alive: [tab.id])
        }
        XCTAssertNil(closed)
    }

    func testForgettingATabDropsItsPictureWaitingOrOnItsWay() throws {
        let tabs = try pages(3)
        let row = tabs.map(\.id)
        var requests: [Tab.ID] = []
        var finish: ((NSImage?) -> Void)?
        let switcher = TabSwitcher { tab, done in
            requests.append(tab.id)
            finish = done
        }
        defer { switcher.reset() }
        for tab in tabs.prefix(2) { switcher.left(tab, alive: Set(row), current: row.last) }
        switcher.forget(row[0])
        switcher.step(row: row, current: row[2], backwards: false)
        XCTAssertEqual(requests, [row[1]], "The one waiting is not asked for")
        switcher.forget(row[1])
        finish?(NSImage(size: NSSize(width: 8, height: 8)))
        XCTAssertNil(switcher.preview(for: row[1], address: tabs[1].address), "and the one on its way is not kept")
    }

    /// Closed behind the page: nothing else is left or gone to, and its
    /// picture goes all the same.
    func testClosingATabBehindThePageDropsItsPicture() throws {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        let first = try XCTUnwrap(browser.active)
        let tabs = try pages(2)
        let switcher = browser.tabSwitcher
        let image = NSImage(size: NSSize(width: 8, height: 8))
        for tab in tabs {
            browser.prepare(tab)
            browser.insert(tab, at: browser.tabs.count)
            switcher.left(tab, alive: Set(browser.tabs.map(\.id)), current: first.id)
            switcher.cachePreview(image, for: tab.id, address: try XCTUnwrap(tab.address))
        }
        let address = try XCTUnwrap(tabs[0].address)
        XCTAssertNotNil(switcher.preview(for: tabs[0].id, address: address))
        browser.close(tabs[0])
        XCTAssertEqual(browser.activeID, first.id)
        XCTAssertNil(switcher.preview(for: tabs[0].id, address: address))
        XCTAssertNotNil(switcher.preview(for: tabs[1].id, address: tabs[1].address), "The other keeps its own")
    }

    // MARK: the press

    /// A switcher up over three cards in a row, each where the window's
    /// monitor would find it. Two steps: the first only arms the reveal.
    private func up() -> (switcher: TabSwitcher, ids: [Tab.ID]) {
        let switcher = TabSwitcher()
        let ids = [UUID(), UUID(), UUID()]
        switcher.step(row: ids, current: ids[0], backwards: false)
        switcher.step(row: ids, current: ids[0], backwards: false)
        switcher.panelFrame = CGRect(x: 100, y: 100, width: 320, height: 120)
        for (index, id) in ids.enumerated() {
            switcher.cardFrames[id] = CGRect(x: 110 + CGFloat(index) * 100, y: 110, width: 90, height: 100)
        }
        return (switcher, ids)
    }

    private func middle(_ switcher: TabSwitcher, _ id: Tab.ID) -> CGPoint {
        let frame = switcher.cardFrames[id] ?? .zero
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    /// The button going down on a card picks it and holds it pressed, the
    /// switcher still up; the tab is taken when the button comes up on it.
    func testACardGivesUnderThePressAndIsTakenWhenLetGo() {
        let (switcher, ids) = up()
        XCTAssertTrue(switcher.visible)
        XCTAssertEqual(switcher.selectedID, ids[2])
        var taken: [Tab.ID] = []

        XCTAssertTrue(switcher.press(at: middle(switcher, ids[1])), "The switcher's press")
        XCTAssertEqual(switcher.pressedID, ids[1])
        XCTAssertEqual(switcher.selectedID, ids[1], "The card pressed is the pick")
        XCTAssertTrue(switcher.visible, "Still up while the button is down")
        XCTAssertTrue(taken.isEmpty)

        XCTAssertTrue(switcher.lift(at: middle(switcher, ids[1])) { taken.append($0) })
        XCTAssertEqual(taken, [ids[1]], "Taken once, on the way up")
        XCTAssertNil(switcher.pressedID)
    }

    /// Let go beside the card, the press is called off, as a button's is.
    func testLettingGoBesideTheCardTakesNothing() {
        let (switcher, ids) = up()
        var taken: [Tab.ID] = []
        XCTAssertTrue(switcher.press(at: middle(switcher, ids[0])))
        XCTAssertTrue(switcher.lift(at: middle(switcher, ids[2])) { taken.append($0) }, "The press's own end")
        XCTAssertTrue(taken.isEmpty)
        XCTAssertNil(switcher.pressedID)
        XCTAssertTrue(switcher.visible, "The switcher stays for another go")
        // Outside the window altogether (the monitor's -1, -1).
        XCTAssertTrue(switcher.press(at: middle(switcher, ids[0])))
        XCTAssertTrue(switcher.lift(at: CGPoint(x: -1, y: -1)) { taken.append($0) })
        XCTAssertTrue(taken.isEmpty)
    }

    func testAPressBesideThePanelPutsTheSwitcherAway() {
        let (switcher, _) = up()
        var taken: [Tab.ID] = []
        XCTAssertTrue(switcher.press(at: CGPoint(x: 5, y: 5)))
        XCTAssertFalse(switcher.visible)
        XCTAssertNil(switcher.pressedID)
        XCTAssertFalse(switcher.lift(at: CGPoint(x: 5, y: 5)) { taken.append($0) }, "No press of the switcher's to end")
        XCTAssertFalse(switcher.press(at: CGPoint(x: 5, y: 5)), "Not up: the click is the window's")
        XCTAssertTrue(taken.isEmpty)
    }

    /// Between two cards the press is the switcher's and nothing gives, and
    /// the button coming up after it is nobody's.
    func testAPressBetweenTwoCardsPressesNothing() {
        let (switcher, ids) = up()
        var taken: [Tab.ID] = []
        XCTAssertTrue(switcher.press(at: CGPoint(x: 205, y: 150)))
        XCTAssertNil(switcher.pressedID)
        XCTAssertEqual(switcher.selectedID, ids[2], "The pick is where the keys left it")
        XCTAssertFalse(switcher.lift(at: CGPoint(x: 205, y: 150)) { taken.append($0) })
        XCTAssertTrue(taken.isEmpty)
        XCTAssertTrue(switcher.visible)
    }

    /// ⌃ let go with the button still down: the card pressed is the pick,
    /// so it is the one taken, and the button coming up finds nothing left.
    func testLettingGoOfTheKeysWhilePressedTakesThePressedCard() {
        let (switcher, ids) = up()
        var taken: [Tab.ID] = []
        XCTAssertTrue(switcher.press(at: middle(switcher, ids[0])))
        XCTAssertEqual(switcher.finish(), ids[0])
        XCTAssertNil(switcher.pressedID)
        XCTAssertFalse(switcher.visible)
        XCTAssertFalse(switcher.lift(at: middle(switcher, ids[0])) { taken.append($0) })
        XCTAssertTrue(taken.isEmpty)
    }

    /// A card closed from the keys while it is held (⌃W) is no longer held.
    func testACardClosedWhilePressedIsNotTakenWhenLetGo() {
        let (switcher, ids) = up()
        var taken: [Tab.ID] = []
        let spot = middle(switcher, ids[1])
        XCTAssertTrue(switcher.press(at: spot))
        switcher.remove(ids[1])
        XCTAssertNil(switcher.pressedID)
        XCTAssertFalse(switcher.lift(at: spot) { taken.append($0) })
        XCTAssertTrue(taken.isEmpty)
    }

    // MARK: fading away

    /// `body` with the fades the app has, whatever this Mac or a test before
    /// set.
    private func withFades(instant: Bool = false, _ body: () async throws -> Void) async rethrows {
        let was = Motion.instant
        Motion.instant = instant
        defer { Motion.instant = was }
        try await body()
    }

    /// Put away, its cards are still drawn as they stood while they fade,
    /// and the switcher itself is through: no key, click or pointer is its.
    func testFadingAwayItKeepsItsCardsAndTakesNothing() async throws {
        try await withFades {
            let (switcher, ids) = up()
            let spot = middle(switcher, ids[1])
            let picture = NSImage(size: NSSize(width: 1, height: 1))
            let tab = Tab()
            defer { tab.close() }
            tab.setAddressOptimistically(try XCTUnwrap(URL(string: "https://example.test")))
            switcher.showAll(row: [tab.id] + ids, current: ids[0])
            switcher.cachePreview(picture, for: tab.id, address: try XCTUnwrap(tab.address))
            let gesture = try XCTUnwrap(switcher.board?.gesture)

            XCTAssertEqual(switcher.finish(picking: ids[2]), ids[2], "The tab is taken at once")
            XCTAssertTrue(switcher.fading)
            XCTAssertFalse(switcher.visible)
            XCTAssertFalse(switcher.active, "⌃ and the arrows are the page's")
            XCTAssertNil(switcher.home)
            let board = try XCTUnwrap(switcher.board)
            XCTAssertEqual(board.gesture, gesture, "The same panel")
            XCTAssertEqual(board.candidates, [tab.id] + ids)
            XCTAssertTrue(board.preview(for: tab) === picture, "with its pictures, kept no longer or not")
            XCTAssertNil(switcher.preview(for: tab))

            XCTAssertFalse(switcher.press(at: spot), "The click is the page's")
            XCTAssertNil(switcher.pressedID)
            XCTAssertFalse(switcher.lift(at: spot) { _ in XCTFail("Nothing is taken") })
            switcher.hover(at: spot)
            switcher.move(.right)
            XCTAssertNil(switcher.selectedID)
            XCTAssertNil(switcher.finish())

            try await Task.sleep(for: .milliseconds(400))
            XCTAssertFalse(switcher.fading)
            XCTAssertNil(switcher.board, "Gone once it has faded")
        }
    }

    /// ⌃Tab again before the last has faded: up whole, a gesture of its own,
    /// and the last one's end doesn't take it down.
    func testAnotherGestureWhileItFadesIsWhole() async throws {
        try await withFades {
            let (switcher, ids) = up()
            let gesture = try XCTUnwrap(switcher.board?.gesture)
            switcher.cancel()
            XCTAssertTrue(switcher.fading)

            let row = [ids[2], ids[0], ids[1]]
            switcher.step(row: row, current: ids[2], backwards: false)
            XCTAssertTrue(switcher.active)
            XCTAssertEqual(switcher.board?.gesture, gesture, "Not up yet: what is drawn is still the last one's")
            switcher.step(row: row, current: ids[2], backwards: false)
            XCTAssertTrue(switcher.visible)
            XCTAssertFalse(switcher.fading)
            let board = try XCTUnwrap(switcher.board)
            XCTAssertNotEqual(board.gesture, gesture, "Its own panel")
            XCTAssertEqual(board.candidates, row)
            XCTAssertEqual(board.selectedID, ids[1])

            try await Task.sleep(for: .milliseconds(400))
            XCTAssertTrue(switcher.visible)
            XCTAssertEqual(switcher.board?.gesture, board.gesture)
            XCTAssertEqual(switcher.finish(), ids[1])
        }
    }

    /// Reduce animations: gone in the same turn, as it always was. So is one
    /// never seen, a quick ⌃Tab.
    func testNothingFadesWhereNothingShould() async throws {
        await withFades(instant: true) {
            let (switcher, _) = up()
            switcher.cancel()
            XCTAssertFalse(switcher.fading)
            XCTAssertNil(switcher.board)
        }
        await withFades {
            let switcher = TabSwitcher()
            let ids = [UUID(), UUID()]
            switcher.step(row: ids, current: ids[0], backwards: false)
            XCTAssertNil(switcher.board)
            XCTAssertEqual(switcher.finish(), ids[1])
            XCTAssertNil(switcher.board)
        }
    }
}
