import AppKit
import XCTest
@testable import Search

/// Launches that died before their window (LaunchMark.swift): when one is
/// careful, and that a careful one keeps every tab there was.
@MainActor
final class LaunchMarkTests: XCTestCase {
    private var browsers: [Browser] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        Launch.careful = false
        for browser in browsers { browser.closeAll() }
        browsers = []
        try await super.tearDown()
    }

    private func at(_ minutes: Double) -> Date { Date(timeIntervalSinceReferenceDate: 1_000_000 + minutes * 60) }

    func testTwoInARowAndNotOneMakeTheNextCareful() {
        var mark = LaunchMark()
        var next = mark.begin(at: at(0))
        XCTAssertFalse(next.careful)
        XCTAssertNil(next.previous, "nothing known of the launch before the first one")
        // Force quit as it opened, or the power went.
        next = mark.begin(at: at(1))
        XCTAssertFalse(next.careful, "once is not a pattern")
        XCTAssertEqual(next.previous, at(0))
        next = mark.begin(at: at(2))
        XCTAssertTrue(next.careful)
        // The careful one got to its window: the next is as any other.
        mark.arrive()
        XCTAssertFalse(mark.begin(at: at(3)).careful)
        XCTAssertFalse(mark.begin(at: at(4)).careful)
        // And one that dies being careful is followed by another.
        XCTAssertTrue(mark.begin(at: at(5)).careful)
        XCTAssertTrue(mark.begin(at: at(6)).careful)
    }

    func testALaunchThatGotThereCountsForNothing() {
        var mark = LaunchMark()
        for minute in 0..<20 {
            XCTAssertFalse(mark.begin(at: at(Double(minute))).careful)
            // A window, a launch without one, or a quit before either.
            mark.arrive()
        }
        XCTAssertEqual(mark.unfinished, 0)
    }

    func testCrashesAreLookedForSinceTheLaunchBeforeAndOnlyOnce() {
        var mark = LaunchMark()
        XCTAssertNil(mark.since(previous: nil), "years of old reports aren't gone through the first time")
        XCTAssertEqual(mark.since(previous: at(10)), at(10))
        mark.offered = at(12)
        XCTAssertEqual(mark.since(previous: at(10)), at(12), "the one from 12 has been offered")
        XCTAssertEqual(mark.since(previous: at(20)), at(20))
    }

    /// Never a reason of its own for a launch to go wrong.
    func testAFileItCantReadIsAsGoodAsNone() throws {
        func read(_ text: String) -> LaunchMark? { try? JSONDecoder().decode(LaunchMark.self, from: Data(text.utf8)) }
        XCTAssertEqual(read("{}"), LaunchMark())
        XCTAssertEqual(read(#"{"unfinished":"two","began":"now","more":1}"#), LaunchMark())
        XCTAssertNil(read("not json"))
        var mark = LaunchMark()
        _ = mark.begin(at: at(1))
        mark.offered = at(0)
        XCTAssertEqual(try JSONDecoder().decode(LaunchMark.self, from: JSONEncoder().encode(mark)), mark)
    }

    /// A test run is started and stopped by its script and leaves no mark.
    func testATestRunLeavesNoMark() {
        Launch.begin()
        XCTAssertFalse(Launch.careful)
        XCTAssertEqual(Launch.mark, LaunchMark())
        XCTAssertFalse(FileManager.default.fileExists(atPath: Store.file("launch.json").path))
    }

    // MARK: - what is kept

    /// A row with one of everything: a pin, a pair, a tab with a name and a
    /// group.
    private func shape() -> Session.Shape {
        let group = TabGroup(id: UUID(), name: "Trip", collapsed: false)
        let pin = PinDef(id: UUID(), letter: "P", home: "https://pinned.example/", title: "Pinned", name: nil)
        let first = Browser(record: nil)
        Pins.set(first.spaceID, [pin], from: first)
        first.closeAll()
        var tabs = (0..<6).map { n in
            Session.Entry(url: "https://site\(n).example/page", title: "Page \(n)", pin: nil, name: n == 5 ? "Mine" : nil, home: nil,
                          groupID: n < 2 ? group.id : nil)
        }
        tabs.insert(Session.Entry(url: "https://pinned.example/", title: "Pinned", pin: pin.letter, name: nil, home: pin.home,
                                  groupID: nil, pinID: pin.id), at: 0)
        return Session.Shape(tabs: tabs, active: 3, groups: [group], splits: [Session.Split(tabs: [4, 5], sizes: [0.5, 0.5])])
    }

    private func same(_ found: Session.Shape, _ wanted: Session.Shape, _ when: String) {
        XCTAssertEqual(found.tabs.map(\.url), wanted.tabs.map(\.url), when)
        XCTAssertEqual(found.tabs.map(\.title), wanted.tabs.map(\.title), when)
        XCTAssertEqual(found.tabs.map(\.pin), wanted.tabs.map(\.pin), when)
        XCTAssertEqual(found.tabs.map(\.name), wanted.tabs.map(\.name), when)
        XCTAssertEqual(found.tabs.map(\.groupID), wanted.tabs.map(\.groupID), when)
        XCTAssertEqual(found.groups?.map(\.id), wanted.groups?.map(\.id), when)
        XCTAssertEqual(found.splits.map(\.tabs), wanted.splits.map(\.tabs), when)
    }

    /// Every tab is in the row, asleep, and in the file after any save; no
    /// page is loaded until it is asked for; and the next launch finds what
    /// this one did.
    func testACarefulLaunchLoadsNothingAndLosesNothing() throws {
        let wanted = shape()
        Session.write(now: true, wanted)
        Launch.careful = true
        let browser = Browser(record: nil)
        browsers.append(browser)
        XCTAssertEqual(browser.tabs.filter { !$0.isBlank }.count, 7)
        XCTAssertTrue(browser.active?.isBlank == true, "an empty tab in front")
        XCTAssertTrue(browser.tabs.filter { !$0.isBlank }.allSatisfy { $0.built == nil }, "no page made")
        browser.writeSession(now: true, held: true)
        same(Session.read(), wanted, "saved by a careful launch")
        // Tabs whose time has run out aren't put in the archive by this one.
        browser.closeLeftAlone()
        XCTAssertEqual(browser.tabs.filter { !$0.isBlank }.count, 7)

        // The next launch, and nothing has gone.
        Launch.careful = false
        browser.closeAll()
        browsers = []
        Session.write(now: true, wanted)
        Launch.careful = true
        let again = Browser(record: nil)
        browsers.append(again)
        again.bringBackHeld()
        XCTAssertEqual(again.active?.title, "Page 2", "back to the tab that was in front")
        again.writeSession(now: true, held: true)
        same(Session.read(), wanted, "saved once its tab was brought back")
        XCTAssertEqual(Session.read().active, 3)
    }
}
