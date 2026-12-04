import AppKit
import XCTest
@testable import Search

/// #502: each window has its tabs down a side or across the top on its own.
/// ⇧⌘S turns over the window it is pressed in; a new window starts as the
/// one it is opened from; Settings sets every window and the default; and a
/// window's choice is kept with its session.
@MainActor
final class TabLayoutPerWindowTests: XCTestCase {
    private var made: [Browser] = []
    private var was = true
    private var front: Browser?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        was = Shared.prefs.defaultSidebar
        front = Front.shared.browser
        Shared.prefs.tabsLayout = .left
    }

    override func tearDown() {
        made.forEach { $0.closeAll() }
        made = []
        Front.shared.set(front)
        Shared.prefs.defaultSidebar = was
        super.tearDown()
    }

    private func window(_ record: WindowRecord = WindowRecord()) -> Browser {
        let browser = Browser(record: record)
        browser.welcoming = false
        made.append(browser)
        return browser
    }

    func testTwoWindowsCanDiffer() {
        let side = window()
        let top = window()
        XCTAssertTrue(side.sidebar)
        XCTAssertTrue(top.sidebar)

        top.toggleSidebar()
        XCTAssertFalse(top.sidebar, "⇧⌘S turns over the window it is pressed in")
        XCTAssertTrue(side.sidebar, "and no other")
        XCTAssertTrue(Shared.prefs.defaultSidebar, "nor what Settings has")

        // What follows from where the tabs are follows each window's own.
        XCTAssertEqual(side.layout.strip, 48)
        XCTAssertLessThan(top.layout.strip, 48)
        XCTAssertEqual(side.layout.tabsLayout, .left)
        XCTAssertEqual(top.layout.tabsLayout, .top)
        XCTAssertFalse(top.layout.showsPinRows, "across the top every pin is a square")
        XCTAssertFalse(top.asCards)
    }

    func testNewWindowTakesTheLayoutOfTheOneItIsOpenedFrom() {
        let from = window()
        from.toggleSidebar()
        Front.shared.set(from)
        XCTAssertFalse(window(WindowRecord(space: from.spaceID)).sidebar, "across the top, as the window in front")

        from.toggleSidebar()
        XCTAssertTrue(window(WindowRecord(space: from.spaceID)).sidebar)
    }

    func testTheLastWindowUsedIsRememberedForWhenNoneIsOpen() {
        let only = window()
        only.toggleSidebar()
        XCTAssertEqual(Browsers.lastSidebar, false)
        only.toggleSidebar()
        XCTAssertEqual(Browsers.lastSidebar, true)
    }

    func testSettingsChangesEveryWindowAndTheDefault() {
        let one = window()
        let two = window()
        two.toggleSidebar()
        XCTAssertNotEqual(one.sidebar, two.sidebar)

        Shared.prefs.tabsLayout = .top
        XCTAssertFalse(one.sidebar)
        XCTAssertFalse(two.sidebar)
        XCTAssertFalse(Shared.prefs.defaultSidebar)
        XCTAssertEqual(Browsers.lastSidebar, false, "a window opened with none open starts so too")

        Shared.prefs.tabsLayout = .right
        XCTAssertTrue(one.sidebar)
        XCTAssertTrue(two.sidebar)
        XCTAssertTrue(Shared.prefs.defaultSidebar)
    }

    func testKeptWithTheSessionAcrossARelaunch() throws {
        let side = window()
        let top = window()
        top.toggleSidebar()
        let record = Browsers.record(of: top, rows: false)
        XCTAssertEqual(record.sidebar, false)

        let read = try JSONDecoder().decode(WindowRecord.self, from: JSONEncoder().encode(record))
        XCTAssertEqual(read.sidebar, false)
        // Opened again with its record, it is across the top whatever the
        // window in front has.
        Front.shared.set(side)
        XCTAssertTrue(side.sidebar)
        XCTAssertFalse(window(read).sidebar)
    }

    func testALineWrittenBeforeHasNoLayoutOfItsOwn() throws {
        let old = try JSONDecoder().decode(WindowRecord.self, from: Data(#"{"space":"\#(Space.firstID.uuidString)"}"#.utf8))
        XCTAssertNil(old.sidebar, "as Settings has it, or as the window in front")
    }
}
