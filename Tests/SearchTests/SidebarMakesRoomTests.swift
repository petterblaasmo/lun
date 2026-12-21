import AppKit
import XCTest
@testable import Search

/// Settings' "Page makes room for the sidebar" (Preferences.sideMakesRoom):
/// off unless asked for, the folded column comes out over the page as a
/// card, as it always did; on, it comes out beside the page, which makes
/// room for it at its new size at once (PageRide.whole).
/// PageRideRestTests has the page itself, frame by frame.
@MainActor
final class SidebarMakesRoomTests: XCTestCase {
    private var browsers: [Browser] = []
    private var restore: (() -> Void)?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for browser in browsers { browser.closeAll() }
        browsers = []
        restore?()
        restore = nil
        Motion.testDockResponse = nil
        Motion.testReduceMotion = nil
        try await super.tearDown()
    }

    func testOffUnlessAskedFor() {
        let store = Store.settings
        let was = store.object(forKey: Motion.makesRoomKey)
        defer { store.set(was, forKey: Motion.makesRoomKey) }
        store.removeObject(forKey: Motion.makesRoomKey)
        XCTAssertFalse(Preferences().sideMakesRoom)
        XCTAssertFalse(Motion.makesRoom)
        store.set(true, forKey: Motion.makesRoomKey)
        XCTAssertTrue(Preferences().sideMakesRoom, "read back at the next launch")
        XCTAssertTrue(Motion.makesRoom)
        // A switch of its own, not one of the retired ones fixed at a value.
        XCTAssertFalse(RetiredSettings.keys.contains(Motion.makesRoomKey))
        XCTAssertFalse(RetiredSettings.fixed.contains { $0.key == Motion.makesRoomKey })
    }

    /// Found from Settings' field, in the Tabs row it is drawn in.
    func testItsRowIsFound() {
        let row = SettingsIndex.items.first { $0.keys.contains(Motion.makesRoomKey) }
        XCTAssertEqual(row?.id, "tabs.layout")
        XCTAssertTrue(SettingsIndex.find("make room").contains { $0.id == "tabs.layout" })
    }

    /// Off: out over the page as a card, the page keeping the whole window.
    func testOffTheColumnComesOutOverThePage() {
        let browser = make(makesRoom: false)
        browser.folded = true
        XCTAssertTrue(browser.tabsAway)
        XCTAssertTrue(browser.columnFloats, "a card of its own")
        browser.peek(true)
        XCTAssertTrue(browser.peeking)
        XCTAssertTrue(browser.folded)
        XCTAssertTrue(browser.tabsAway, "the page keeps the column's room")
        XCTAssertTrue(browser.columnFloats)
        XCTAssertFalse(browser.foldHold.on, "nothing holds the page: it doesn't move")
        browser.peek(false)
        XCTAssertFalse(browser.peeking)
        XCTAssertFalse(browser.foldHold.on)
    }

    /// On: beside the page, which is laid out once at its new size.
    func testOnTheColumnComesOutBesideThePage() {
        let browser = make(makesRoom: true)
        browser.folded = true
        XCTAssertTrue(browser.tabsAway)
        XCTAssertFalse(browser.columnFloats, "never a card")
        browser.peek(true)
        XCTAssertTrue(browser.peeking)
        XCTAssertTrue(browser.folded, "out for a look, not docked")
        XCTAssertFalse(browser.tabsAway, "the page has made room")
        XCTAssertTrue(browser.foldHold.on, "the stage held while the page goes along")
        XCTAssertTrue(browser.foldHold.whole, "laid out at its new size at once")
        browser.peek(false)
        XCTAssertFalse(browser.peeking)
        XCTAssertTrue(browser.tabsAway)
        XCTAssertTrue(browser.foldHold.whole)
    }

    /// ⌘S keeps the slide it always had, either way: a page laid out as it
    /// goes, on the same spring.
    func testCommandSIsAsItWas() {
        for makesRoom in [false, true] {
            let browser = make(makesRoom: makesRoom)
            browser.toggleFold()
            XCTAssertTrue(browser.folded)
            XCTAssertTrue(browser.foldHold.on)
            XCTAssertFalse(browser.foldHold.whole, "makes room \(makesRoom)")
            XCTAssertEqual(Motion.dockResponse, 0.26)
        }
    }

    /// ⌘S with the column out over the page docks it, the page moving over;
    /// out beside the page, it only stays.
    func testCommandSWithTheColumnOut() {
        for makesRoom in [false, true] {
            let browser = make(makesRoom: makesRoom)
            browser.folded = true
            browser.peek(true)
            let held = browser.holdTicket
            browser.toggleFold()
            XCTAssertFalse(browser.folded)
            XCTAssertFalse(browser.peeking)
            XCTAssertEqual(browser.holdTicket != held, !makesRoom, "makes room \(makesRoom): the page moves only from under a card")
        }
    }

    /// The column's place to the pointer: a card stands a gap in, with its
    /// edge to pull just past it; beside the page, the column's own width.
    func testWhereTheColumnLies() throws {
        for makesRoom in [false, true] {
            let browser = make(makesRoom: makesRoom)
            browser.prefs.cards = true
            let window = NSWindow(contentRect: CGRect(x: -20_000, y: 0, width: 1000, height: 600),
                                  styleMask: [.borderless], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            browser.window = window
            defer { browser.window = nil }
            let width = browser.layout.columnWidth
            let past = NSPoint(x: width + Metrics.cardGap + 2, y: 300)
            XCTAssertEqual(browser.columnLies(at: past), !makesRoom, "makes room \(makesRoom)")
            XCTAssertTrue(browser.columnLies(at: NSPoint(x: width - 1, y: 300)))
        }
    }

    /// Laid out whole, what WebKit drew stays against the edge that doesn't
    /// move: wider, its near side under the column; narrower, the room
    /// beside the column in the page's own colour until the column is there.
    func testAWholeRideKeepsTheDrawingAgainstTheFarEdge() {
        let goal = CGSize(width: 1000, height: 800)
        for behind in [0, 0.5, 1] as [CGFloat] {
            let left = PageRide(goal: goal, left: 0.6, leading: true, whole: true)
            XCTAssertEqual(left.shift(drawn: 1250, width: 1100, behind: behind), -150)
            XCTAssertEqual(left.shift(drawn: 1000, width: 1100, behind: behind), 100)
            XCTAssertEqual(left.shift(drawn: 1100, width: 1100, behind: behind), 0)
            // The column on the right: the page's leading edge stays.
            let right = PageRide(goal: goal, left: 0.6, leading: false, whole: true)
            XCTAssertEqual(right.shift(drawn: 1250, width: 1100, behind: behind), 0)
        }
        // ⌘S's, carried: no more than a few points bare beside the column.
        XCTAssertLessThanOrEqual(PageRide(goal: goal, left: 0.6, leading: true).shift(drawn: 1000, width: 1100, behind: 0), PageRide.bare)
    }

    /// Laid out whole: the size it ends at, whatever was asked or drawn.
    func testAWholeRideAsksForItsGoalAtOnce() {
        let wide = CGSize(width: 1250, height: 800)
        let narrow = CGSize(width: 1000, height: 800)
        let stage = CGSize(width: 1125, height: 800)
        for (goal, asked) in [(narrow, wide), (wide, narrow)] {
            for left in [1, 0.6, 0.1] as [CGFloat] {
                for (drawn, slow) in [(false, false), (true, false), (true, true)] {
                    let ride = PageRide(goal: goal, left: left, leading: true, whole: true)
                    XCTAssertEqual(ride.size(asked: asked, drawn: drawn, slow: slow, stage: stage), goal)
                }
            }
        }
        // Not whole, ⌘S's: the stage's size once the last is drawn.
        XCTAssertEqual(PageRide(goal: narrow, left: 0.5, leading: true).size(asked: wide, drawn: true, slow: false, stage: stage), stage)
    }

    // MARK: - harness

    private func make(makesRoom: Bool) -> Browser {
        _ = NSApplication.shared
        let prefs = Shared.prefs
        if restore == nil {
            let was = (prefs.defaultSidebar, prefs.sideMakesRoom, prefs.sideHides, prefs.foldsToIcons, prefs.cards)
            restore = {
                (prefs.defaultSidebar, prefs.sideMakesRoom, prefs.sideHides, prefs.foldsToIcons, prefs.cards) = was
            }
        }
        (prefs.defaultSidebar, prefs.sideHides, prefs.foldsToIcons, prefs.cards) = (true, false, false, true)
        prefs.sideMakesRoom = makesRoom
        // The slide, not the Mac's Reduce Motion, which gives the page its room first.
        Motion.testReduceMotion = false
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        return browser
    }
}
