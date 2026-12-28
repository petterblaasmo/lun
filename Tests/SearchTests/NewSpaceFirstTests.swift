import AppKit
import XCTest
@testable import Search

/// New Space… before Spaces is on: the column's menus and the address field
/// offer it, a look at its card changes nothing, and the space made turns
/// Spaces on, with every tab and pin there was in the space they were in.
@MainActor
final class NewSpaceFirstTests: XCTestCase {
    private var browsers: [Browser] = []
    private var restore: (() -> Void)?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        // The card comes and goes at once: nothing slides.
        Motion.testReduceMotion = true
        let prefs = Shared.prefs
        let was = (prefs.usesSpaces, prefs.commandBar, prefs.favorites, prefs.sharesPins)
        restore = {
            (prefs.usesSpaces, prefs.commandBar, prefs.favorites, prefs.sharesPins) = was
        }
        prefs.usesSpaces = false
        prefs.favorites = false
    }

    override func tearDown() async throws {
        for browser in browsers {
            browser.cancelSpaceCreation()
            browser.makingSpace = false
            for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
            browser.closeAll()
        }
        browsers.removeAll()
        restore?()
        Motion.testReduceMotion = nil
        Browser.lastMove = nil
        Browser.lastClose = nil
        try await Task.sleep(for: .milliseconds(100))
        try await super.tearDown()
    }

    private func make(privately: Bool = false, websitePopup: Bool = false) -> Browser {
        let browser = Browser(record: WindowRecord(), websitePopup: websitePopup, privately: privately)
        browsers.append(browser)
        return browser
    }

    /// A window with Spaces off and `count` tabs, the first in front.
    private func row(_ count: Int = 3) -> (Browser, [Tab]) {
        let browser = make()
        let row = (0..<count).map { number -> Tab in
            let tab = Tab(configuration: Web.configuration(space: browser.spaceID))
            browser.prepare(tab)
            // As a website's: a row's about:blank isn't saved (Browser.kept).
            tab.restore(url: URL(string: "https://page.test/\(number)")!, title: "\(number)")
            return tab
        }
        let old = browser.tabs
        browser.showRow(row, active: row[0].id)
        for tab in old { tab.close() }
        return (browser, row)
    }

    private func titles(_ menu: NSMenu) -> [String] { menu.items.filter { !$0.isSeparatorItem }.map(\.title) }

    // MARK: - where it is offered

    func testEveryMenuOffersItWithSpacesOffAsWithThemOn() {
        let browser = make()
        for on in [false, true] {
            browser.prefs.usesSpaces = on
            for strip in [false, true] {
                XCTAssertTrue(titles(ColumnMenu.make(for: browser, strip: strip)).contains("New Space…"), "Spaces \(on), strip \(strip)")
            }
            XCTAssertEqual(titles(ColumnMenu.making(for: browser)).first, "New Space…", "the + at the foot, Spaces \(on)")
        }
    }

    func testNotWhereASpaceCannotBe() {
        for browser in [make(privately: true), make(websitePopup: true)] {
            for on in [false, true] {
                browser.prefs.usesSpaces = on
                let what = browser.isPrivate ? "private, Spaces \(on)" : "popup, Spaces \(on)"
                XCTAssertFalse(titles(ColumnMenu.make(for: browser)).contains("New Space…"), what)
                XCTAssertFalse(titles(ColumnMenu.make(for: browser, strip: true)).contains("New Space…"), what)
                XCTAssertFalse(titles(ColumnMenu.making(for: browser)).contains("New Space…"), what)
                XCTAssertFalse(AddressCommand.newSpace.available(in: browser), what)
            }
        }
    }

    func testTheAddressFieldOffersIt() {
        let browser = make()
        browser.prefs.commandBar = true
        XCTAssertFalse(browser.prefs.usesSpaces)
        XCTAssertEqual(AddressCommand.matching("new space", in: browser), .newSpace)
        XCTAssertEqual(browser.placeOffers(for: "new space").offers.first?.kind, .command(.newSpace))
    }

    // MARK: - a look costs nothing

    func testTheCardAloneTurnsNothingOnAndPutAwayLeavesNothing() {
        let (browser, tabs) = row()
        let before = browser.spaces
        for leave in ["Cancel", "a stroke back", "another panel"] {
            browser.askForSpace()
            XCTAssertTrue(browser.makingSpace, "\(leave): the card is up")
            XCTAssertTrue(browser.showsSpaces, "\(leave): the bar draws it")
            XCTAssertFalse(browser.prefs.usesSpaces, "\(leave): nothing turned on by looking")
            switch leave {
            case "Cancel": SpaceSwipe.shared.slide(browser, to: 0, from: browser.spaces.count)
            case "a stroke back": SpaceSwipe.shared.slide(browser, to: browser.spaces.count - 1, from: browser.spaces.count)
            default: browser.bookmarksOpen = true; browser.bookmarksOpen = false
            }
            XCTAssertFalse(browser.makingSpace, "\(leave): the card is gone")
            XCTAssertFalse(browser.showsSpaces, leave)
            XCTAssertFalse(browser.prefs.usesSpaces, leave)
            XCTAssertNil(browser.afterSpaceCreated, leave)
            XCTAssertEqual(browser.spaceSwipe, 0, "\(leave): the rows are where they were")
            XCTAssertEqual(browser.spaces, before, leave)
            XCTAssertEqual(browser.tabs.map(\.id), tabs.map(\.id), leave)
        }
    }

    /// Spaces kept from when they were on: the card put away goes back to
    /// the one it came over, whichever way it is left.
    func testPutAwayItGoesBackToTheSpaceItCameOver() {
        let (browser, tabs) = row()
        browser.spaces.append(Space(id: UUID(), name: "Kept", colour: 1))
        let home = browser.spaceID
        browser.askForSpace()
        XCTAssertTrue(browser.makingSpace)
        SpaceSwipe.shared.slide(browser, to: browser.spaces.count - 1, from: browser.spaces.count)
        XCTAssertFalse(browser.makingSpace)
        XCTAssertEqual(browser.spaceID, home)
        XCTAssertEqual(browser.tabs.map(\.id), tabs.map(\.id))
    }

    // MARK: - made

    func testMadeItTurnsSpacesOnAndTheTabsAndPinsStayInTheFirst() throws {
        let (browser, tabs) = row()
        browser.pin(tabs[1], listed: true)
        let first = browser.spaceID
        let order = browser.tabs.map(\.id)
        browser.askForSpace()
        browser.addSpace(named: "Work", icon: "briefcase", colour: 1)

        XCTAssertTrue(browser.prefs.usesSpaces)
        XCTAssertFalse(browser.makingSpace)
        XCTAssertEqual(browser.spaces.count, 2)
        XCTAssertEqual(browser.spaces.first?.id, first, "the first is as it was")
        let work = try XCTUnwrap(browser.spaces.last)
        XCTAssertEqual(work.name, "Work")
        XCTAssertEqual(browser.spaceID, work.id, "and the new one in front")
        XCTAssertEqual(browser.parked[first]?.tabs.map(\.id), order, "every tab in the first, in its place")
        XCTAssertFalse(browser.tabs.contains { order.contains($0.id) })
        XCTAssertEqual(Spaces.read().map(\.id), [first, work.id], "saved")

        browser.switchSpace(to: first)
        XCTAssertEqual(browser.tabs.map(\.id), order)
        XCTAssertNotNil(tabs[1].pin, "the pin too")
        XCTAssertTrue(tabs[1].listed)
    }

    func testARelaunchHasBothSpacesAndTheTabsWhereTheyWere() throws {
        let (browser, tabs) = row()
        browser.pin(tabs[1], listed: true)
        let first = browser.spaceID
        let urls = browser.tabs.map { $0.address?.absoluteString }
        browser.askForSpace()
        browser.addSpace(named: "Work")
        let work = browser.spaceID

        var record = browser.record
        record.space = work
        record.rows = browser.allRows()
        let back = Browser(record: record)
        browsers.append(back)
        XCTAssertEqual(back.spaces.map(\.id), [first, work])
        XCTAssertEqual(back.spaceID, work)
        back.switchSpace(to: first)
        XCTAssertEqual(back.tabs.map { $0.address?.absoluteString }, urls)
        XCTAssertEqual(back.tabs.filter { $0.pin != nil }.count, 1)
    }

    /// With Favorites on, the squares there are become every space's, as
    /// turning Spaces on in Settings has them, not this one space's alone.
    func testWithFavoritesOnTheSquaresAreInTheNewSpaceToo() async throws {
        let (browser, tabs) = row()
        browser.prefs.sharesPins = true
        browser.prefs.favorites = true
        browser.pin(tabs[1], listed: false)
        browser.addSpace(named: "Work")
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(browser.tabs.filter { $0.everywhere }.map { $0.home?.absoluteString }, ["https://page.test/1"])
        Pins.adopt([:], in: browser.spaces.map(\.id), shared: [], profile: browser.profileID)
    }
}
