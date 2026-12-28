import AppKit
import WebKit
import XCTest
@testable import Search

/// A peek kept (Browser.keepPeek): it grows to the place its page will have
/// and is the tab once there, whichever way it was kept, and one put away
/// on the way is never a tab.
@MainActor
final class PeekKeepTests: XCTestCase {
    private var browser: Browser!
    private var windows: [NSWindow] = []
    private var stays = false
    private var instant = false

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        instant = Motion.instant
        Motion.instant = false
        // Whatever the Mac running the tests has chosen.
        Motion.testReduceMotion = false
        Motion.testLowPower = false
        browser = Browser(record: WindowRecord())
        stays = browser.prefs.peekStays
        browser.prefs.peekStays = true
        browser.open(URL(string: "about:blank#one")!, foreground: true)
    }

    override func tearDown() async throws {
        browser.closePeek()
        browser.prefs.peekStays = stays
        for window in windows { window.contentView = nil; window.close() }
        windows.removeAll()
        browser.closeAll()
        browser = nil
        Motion.instant = instant
        Motion.testReduceMotion = nil
        Motion.testLowPower = nil
    }

    private func peek(_ name: String = "peeked", from tab: Search.Tab? = nil) throws -> Search.Tab {
        browser.peek(URL(string: "about:blank#\(name)")!, from: try tab ?? XCTUnwrap(browser.active))
        return try XCTUnwrap(browser.peekTab)
    }

    /// Until `done`, or a good while after a growth would have been over.
    private func wait(_ done: () -> Bool) async throws {
        for _ in 0..<200 where !done() { try await Task.sleep(for: .milliseconds(10)) }
    }

    /// Past the end of any growth begun before now.
    private func pastTheEnd() async throws {
        try await Task.sleep(for: .seconds(Motion.duration(.settle) + 0.25))
    }

    func testKeptItGrowsAndIsThenTheTabInFront() async throws {
        let from = try XCTUnwrap(browser.active)
        let page = try peek()
        let web = page.web
        browser.keepPeek()
        XCTAssertNotNil(browser.peekGrowth, "on its way")
        XCTAssertTrue(browser.peekTab === page, "still the peek until it is there")
        XCTAssertFalse(browser.tabs.contains { $0 === page })

        try await wait { browser.peekTab == nil }
        XCTAssertNil(browser.peekGrowth)
        XCTAssertNil(browser.peekFrom)
        XCTAssertEqual(browser.activeID, page.id)
        XCTAssertTrue(browser.tabs.contains { $0 === from })
        XCTAssertTrue(page.built === web, "the page it was, not one loaded again")
    }

    func testAskedAgainOnTheWayItIsKeptOnce() async throws {
        let page = try peek()
        browser.keepPeek()
        let growth = browser.peekGrowth
        browser.keepPeek()
        browser.keepPeek(beside: true)
        browser.keepPeek(instant: true)
        XCTAssertEqual(browser.peekGrowth, growth, "one growth, the first")
        try await pastTheEnd()
        XCTAssertEqual(browser.tabs.filter { $0 === page }.count, 1)
        XCTAssertNil(browser.split(for: page), "kept as it was asked for first")
    }

    func testPutAwayOnTheWayItIsNeverATab() async throws {
        let from = try XCTUnwrap(browser.active)
        let count = browser.tabs.count
        let page = try peek()
        browser.keepPeek()
        browser.closePeek()
        XCTAssertNil(browser.peekTab)
        XCTAssertNil(browser.peekGrowth)
        try await pastTheEnd()
        XCTAssertEqual(browser.tabs.count, count)
        XCTAssertFalse(browser.tabs.contains { $0 === page })
        XCTAssertEqual(browser.activeID, from.id)
    }

    /// The first growth's end comes while the second peek is up: it is not
    /// that one's to keep, neither as a panel nor growing itself.
    func testAnotherPeekIsNotKeptByTheFirstOnesTimer() async throws {
        _ = try peek("first")
        browser.keepPeek()
        browser.closePeek()
        let second = try peek("second")
        try await pastTheEnd()
        XCTAssertTrue(browser.peekTab === second, "still a peek")
        XCTAssertNil(browser.peekGrowth)
        XCTAssertFalse(browser.tabs.contains { $0 === second })
    }

    func testClosingTheTabItCameFromOnTheWayTakesThePeekToo() async throws {
        let from = try XCTUnwrap(browser.active)
        browser.open(URL(string: "about:blank#other")!, foreground: false)
        let page = try peek(from: from)
        browser.keepPeek()
        browser.close(from)
        try await pastTheEnd()
        XCTAssertNil(browser.peekTab)
        XCTAssertNil(browser.peekGrowth)
        XCTAssertFalse(browser.tabs.contains { $0 === page })
    }

    /// ⌘O and then another tab: kept, as was asked for, and not brought in
    /// front of the tab gone to.
    func testAnotherTabPickedOnTheWayStaysInFront() async throws {
        let from = try XCTUnwrap(browser.active)
        let other = browser.open(URL(string: "about:blank#other")!, foreground: false)
        let page = try peek(from: from)
        browser.keepPeek()
        browser.select(other)
        try await wait { browser.peekTab == nil }
        XCTAssertEqual(browser.activeID, other.id)
        let row = browser.tabs.map(\.id)
        XCTAssertEqual(row.firstIndex(of: page.id), row.firstIndex(of: from.id).map { $0 + 1 }, "beside the page it came from")
    }

    func testBesideItLandsAsAPairWithItsPage() async throws {
        let from = try XCTUnwrap(browser.active)
        let page = try peek()
        browser.keepPeek(beside: true)
        XCTAssertNil(browser.split(for: from), "the pair is made when it is there")
        try await wait { browser.peekTab == nil }
        XCTAssertEqual(browser.split(for: from)?.tabs, [from.id, page.id])
        XCTAssertEqual(browser.activeID, page.id)
    }

    func testUnderReduceMotionItIsTheTabAtOnce() throws {
        Motion.testReduceMotion = true
        let page = try peek()
        browser.keepPeek()
        XCTAssertNil(browser.peekGrowth)
        XCTAssertNil(browser.peekTab)
        XCTAssertEqual(browser.activeID, page.id)
    }

    /// Laid out once more after the page went to the tab's stage, the panel
    /// took it back, and the tab was blank once the panel had gone.
    func testThePanelDoesNotTakeThePageBack() throws {
        let from = try XCTUnwrap(browser.active)
        let stage = self.stage()
        _ = try shown(from, on: stage)
        let page = try peek()
        let panel = StageView(frame: CGRect(x: 300, y: 60, width: 700, height: 500))
        stage.superview?.addSubview(panel)
        panel.show(page.web)
        XCTAssertTrue(page.built?.superview === panel)

        browser.keepPeek(instant: true)
        XCTAssertTrue(page.built?.superview?.superview === stage, "the tab's at once")
        panel.needsLayout = true
        panel.layoutSubtreeIfNeeded()
        XCTAssertTrue(page.built?.superview?.superview === stage, "and still")
        // SwiftUI feeding the panel its page again on its way out (WebStage).
        panel.show(page.built)
        XCTAssertTrue(page.built?.superview?.superview === stage, "and then")
    }

    /// The card that draws in to its link has the page on it: closed at once,
    /// it was an empty one.
    func testPutAwayThePageGoesOnceThePanelHas() async throws {
        let stage = self.stage()
        let page = try peek()
        let web = page.web
        let panel = StageView(frame: CGRect(x: 300, y: 60, width: 700, height: 500))
        stage.superview?.addSubview(panel)
        panel.show(web)

        browser.closePeek()
        XCTAssertNil(browser.peekTab)
        XCTAssertTrue(page.built === web, "still there to be seen going")
        XCTAssertTrue(web.superview === panel)
        XCTAssertNil(web.uiDelegate, "and asks nothing more")
        try await wait { page.built == nil }
        XCTAssertNil(page.built, "gone with the panel")
    }

    func testPutAwayUnseenThePageGoesAtOnce() throws {
        let page = try peek()
        _ = page.web
        browser.closePeek()
        XCTAssertNil(page.built)
    }

    // MARK: - where it grows to

    /// A stage in a window, with the column's room left beside it.
    private func stage(_ size: CGSize = CGSize(width: 1000, height: 640)) -> PaneStage {
        let inset = CGPoint(x: 208, y: 8)
        let window = NSWindow(contentRect: CGRect(x: -20_000, y: -20_000, width: inset.x + size.width + 8, height: inset.y + size.height + 8),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let holder = NSView(frame: CGRect(origin: .zero, size: window.frame.size))
        window.contentView = holder
        // From the bottom, as this holder counts: 8 points under the stage.
        let stage = PaneStage(frame: CGRect(x: inset.x, y: 8, width: size.width, height: size.height))
        holder.addSubview(stage)
        windows.append(window)
        browser.window = window
        return stage
    }

    /// The window's stage as SwiftUI tells it, and where `tab`'s page then is
    /// in the window, from the top left.
    private func shown(_ tab: Search.Tab, on stage: PaneStage) throws -> CGRect {
        let split = browser.split(for: tab)
        let tabs = split.map { split in browser.tabs.filter { split.contains($0.id) } } ?? [tab]
        stage.show(tabs, split: split, focused: browser.activeID)
        stage.layoutSubtreeIfNeeded()
        let slot = try XCTUnwrap(tab.built?.superview, "on the stage at once, with no move to wait for")
        XCTAssertTrue(slot is StageView)
        XCTAssertEqual(slot.alphaValue, 1)
        let frame = slot.convert(slot.bounds, to: nil)
        let height = try XCTUnwrap(stage.window?.contentView).bounds.height
        return CGRect(x: frame.minX, y: height - frame.maxY, width: frame.width, height: frame.height)
    }

    func testItGrowsToThePageThatWillBeThere() async throws {
        let from = try XCTUnwrap(browser.active)
        let stage = stage()
        _ = try shown(from, on: stage)
        let page = try peek()
        browser.keepPeek()
        let place = try XCTUnwrap(browser.peekGrowth?.place)
        XCTAssertEqual(place, CGRect(x: 208, y: 8, width: 1000, height: 640))
        try await wait { browser.peekTab == nil }
        XCTAssertEqual(try shown(page, on: stage), place)
    }

    func testBesideItGrowsToItsHalfAndIsThereAtOnce() async throws {
        let from = try XCTUnwrap(browser.active)
        let stage = stage()
        _ = try shown(from, on: stage)
        let page = try peek()
        browser.keepPeek(beside: true)
        let place = try XCTUnwrap(browser.peekGrowth?.place)
        let half = (1000 - PaneStage.gutter) / 2
        XCTAssertEqual(place.width, half, accuracy: 0.01)
        XCTAssertEqual(place.minX, 208 + half + PaneStage.gutter, accuracy: 0.01)
        try await wait { browser.peekTab == nil }
        let there = try shown(page, on: stage)
        XCTAssertEqual(there.minX, place.minX, accuracy: 0.51, "the same place, on the screen's pixels")
        XCTAssertEqual(there.width, place.width, accuracy: 0.51)
        XCTAssertEqual(there.height, place.height, accuracy: 0.01)
    }

    /// No room for two, and the stage would show the page alone.
    func testWithNoRoomForAPairItGrowsToTheWholePage() throws {
        let from = try XCTUnwrap(browser.active)
        let stage = stage(CGSize(width: 2 * PaneStage.narrowest, height: 640))
        _ = try shown(from, on: stage)
        _ = try peek()
        browser.keepPeek(beside: true)
        XCTAssertEqual(browser.peekGrowth?.place, CGRect(x: 208, y: 8, width: 2 * PaneStage.narrowest, height: 640))
    }

    /// Of a split of two that takes it as its third, the place after its
    /// own page, all three even.
    func testBesideOneOfAPairItGrowsToItsThird() throws {
        let from = try XCTUnwrap(browser.active)
        let right = browser.open(URL(string: "about:blank#right")!, foreground: false)
        browser.pair(right, with: from, onLeft: false)
        let stage = stage()
        _ = try shown(from, on: stage)
        _ = try peek(from: from)
        browser.keepPeek(beside: true)
        let place = try XCTUnwrap(browser.peekGrowth?.place)
        let third = (1000 - 2 * PaneStage.gutter) / 3
        XCTAssertEqual(place.width, third, accuracy: 0.01)
        XCTAssertEqual(place.minX, 208 + third + PaneStage.gutter, accuracy: 0.01)
    }

    /// The panel in its room: in the middle across but for the buttons, and
    /// growing by the room's own place in the window.
    func testThePanelAtRestAndGrown() {
        let rest = PeekPanel.rest(in: CGSize(width: 1000, height: 700))
        XCTAssertEqual(rest, CGRect(x: 111, y: 49, width: 782, height: 602))
        let odd = PeekPanel.rest(in: CGSize(width: 1033, height: 711))
        XCTAssertEqual(odd, odd.integral, "on whole points")
        XCTAssertEqual(PeekPanel.rest(in: .zero).size, .zero, "a room not laid out yet")

        let room = CGRect(x: 208, y: 8, width: 1008, height: 648)
        let growth = PeekGrowth(place: CGRect(x: 208, y: 8, width: 1000, height: 640))
        XCTAssertEqual(PeekPanel.place(growth, in: room), CGRect(x: 0, y: 0, width: 1000, height: 640))
        XCTAssertEqual(PeekPanel.place(PeekGrowth(place: nil), in: room), CGRect(x: 0, y: 0, width: 1008, height: 648))
    }
}
