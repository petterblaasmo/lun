import AppKit
import XCTest
@testable import Search

/// Profiles in one window: a swipe past the window's last space to the next
/// profile's first is the same slide as to a space of its own (#494). The
/// other profile's rows are drawn beside these as the fingers go, and as
/// they let go that profile's window comes in at once, its rows going on
/// from where they were drawn.
@MainActor
final class OneWindowSwipeTests: XCTestCase {
    override class func setUp() { TestWorld.enter(); super.setUp() }

    private var opened: [Browser] = []
    private var motion: Bool?

    override func setUp() {
        super.setUp()
        motion = Motion.testReduceMotion
        Motion.testReduceMotion = false
    }

    override func tearDown() {
        SwipeGlide.stop()
        for browser in opened where Browsers.all.contains(where: { $0 === browser }) { Browsers.discard(browser) }
        opened = []
        Motion.testReduceMotion = motion
        super.tearDown()
    }

    /// The first profile's window on screen at its last space, the next
    /// profile's tucked behind it, in one merged window.
    private func merged() throws -> (first: Browser, next: Browser, profile: Profile) {
        let profile = Profiles.shared.add(named: "Beside")
        addTeardownBlock { Profiles.shared.delete(profile.id) }
        let prefs = Shared.prefs
        let (oneWindow, spaces, sidebar) = (prefs.profilesInOneWindow, prefs.usesSpaces, prefs.defaultSidebar)
        addTeardownBlock {
            prefs.profilesInOneWindow = oneWindow
            prefs.usesSpaces = spaces
            prefs.defaultSidebar = sidebar
        }
        prefs.profilesInOneWindow = true
        prefs.usesSpaces = true
        prefs.defaultSidebar = true
        let first = Browser(record: WindowRecord(space: Space.firstID))
        Browsers.open(first, frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
        opened.append(first)
        first.switchSpace(to: try XCTUnwrap(first.spaces.last).id)
        XCTAssertEqual(first.profileBeyond(1), profile.id, "the new profile comes after")
        let next = Browsers.sibling(of: first, in: profile.id, at: profile.home)
        opened.append(next)
        XCTAssertTrue(next.tucked && !first.tucked)
        return (first, next, profile)
    }

    func testTheNextProfilesRowsAreDrawnBesideTheLastSpace() throws {
        let (first, next, profile) = try merged()
        let after = try XCTUnwrap(first.neighbour(1), "drawn after the last space")
        XCTAssertEqual(after.space, profile.home)
        XCTAssertTrue(after.owner === next, "as its own window has them")
        XCTAssertEqual(after.row.tabs.map(\.id), next.tabs.map(\.id))
        XCTAssertEqual(after.row.active, next.activeID)

        // From the other side: this profile's last space, before its first.
        let before = try XCTUnwrap(next.neighbour(-1))
        XCTAssertEqual(before.space, first.spaceID)
        XCTAssertTrue(before.owner === first)
        XCTAssertEqual(before.row.tabs.map(\.id), first.tabs.map(\.id))

        // The card for a new space up: nothing past it.
        first.makingSpace = true
        XCTAssertNil(first.neighbour(1))
        first.makingSpace = false
        // Each profile in its own window: nothing beside.
        Shared.prefs.profilesInOneWindow = false
        XCTAssertNil(first.neighbour(1))
    }

    func testLettingGoBringsTheOtherWindowWithItsRowsWhereTheyWereDrawn() throws {
        let (first, next, _) = try merged()
        let swipe = SpaceSwipe.shared
        swipe.start(for: first)
        swipe.began()
        for _ in 0..<8 { swipe.moved(along: -10) }
        let at = first.spaceSwipe
        XCTAssertEqual(at, -80, "the rows follow the fingers toward the next profile, not held back")
        swipe.ended()

        // At once, as the fingers let go, not after the rows were carried out.
        XCTAssertTrue(Browsers.front === next, "the next profile's window came in as the fingers let go")
        XCTAssertTrue(first.tucked && !next.tucked)
        XCTAssertEqual(first.spaceSwipe, 0, "the window left stands as it was, for coming back")
        XCTAssertEqual(next.spaceStep, 1)
        XCTAssertEqual(next.spaceSwipe, SpaceSwipe.arrival(step: 1, width: SpaceSwipe.page(next), at: at),
                       "its rows start where they were drawn beside the last ones")
        XCTAssertEqual(next.spaceSwipe, SpaceSwipe.page(next) - 80)

        let done = expectation(description: "the rows in place")
        func check() {
            if next.spaceSwipe == 0 { return done.fulfill() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { check() }
        }
        check()
        wait(for: [done], timeout: 3)
    }

    func testWithReduceMotionTheOtherWindowIsSimplyThere() throws {
        let (first, next, _) = try merged()
        Motion.testReduceMotion = true
        let swipe = SpaceSwipe.shared
        swipe.start(for: first)
        swipe.began()
        for _ in 0..<8 { swipe.moved(along: -10) }
        swipe.ended()
        XCTAssertTrue(Browsers.front === next)
        XCTAssertEqual(next.spaceSwipe, 0)
    }
}
