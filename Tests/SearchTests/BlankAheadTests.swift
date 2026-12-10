import AppKit
import XCTest
@testable import Search

/// A space with nothing in it at all, no tabs and no pins, comes in on its
/// empty tab as one with pins does (Browser.blankAhead): the page on the
/// way in is that tab, and the space lands on it (#1394).
@MainActor
final class BlankAheadTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testAnEmptySpaceComesInOnTheEmptyTabItLandsOn() throws {
        try withEmptySpace { browser, other in
            let page = Tab(configuration: Web.configuration(space: browser.spaceID))
            page.show(InternalPage(.settings))
            browser.showRow([page], active: page.id)

            browser.spaceComing = other
            browser.showAhead(other)
            let ahead = try XCTUnwrap(browser.pageAhead, "its page comes ahead, not the old one until it lands")
            XCTAssertTrue(ahead.isBlank)
            XCTAssertEqual(browser.parked[other]?.active, ahead.id, "drawn in its row")

            browser.spaceComing = nil
            browser.pageAhead = nil
            browser.switchSpace(to: other)
            XCTAssertEqual(browser.activeID, ahead.id, "landed on the tab that was drawn")
            XCTAssertEqual(browser.tabs.count, 1, "and no other")
        }
    }

    func testDrawnAgainItIsTheSameTab() {
        withEmptySpace { browser, other in
            browser.blankBeside()
            let first = browser.parked[other]?.active
            XCTAssertNotNil(first)
            browser.blankBeside()
            browser.blankAhead(other)
            XCTAssertEqual(browser.parked[other]?.active, first)
            XCTAssertEqual(browser.parked[other]?.tabs.count, 1)
        }
    }

    /// The field is the tab in front's: an empty tab ahead has none, so
    /// put on the stage for another, the field went halfway and came back.
    func testAnEmptyTabForAnEmptyTabLeavesTheOneOnScreen() {
        withEmptySpace { browser, other in
            browser.showRow([], active: nil, blank: true)
            XCTAssertEqual(browser.active?.isBlank, true)
            browser.spaceComing = other
            browser.showAhead(other)
            XCTAssertNil(browser.pageAhead)
            browser.spaceComing = nil
        }
    }

    /// Words typed in the one on screen aren't the other's.
    func testAnEmptyTabWithWordsInItMakesWay() {
        withEmptySpace { browser, other in
            browser.showRow([], active: nil, blank: true)
            browser.typed = "weather"
            browser.spaceComing = other
            browser.showAhead(other)
            XCTAssertNotNil(browser.pageAhead)
            XCTAssertEqual(browser.pageAhead?.id, browser.parked[other]?.active)
            browser.typed = ""
            browser.spaceComing = nil
        }
    }

    /// A swipe brought back short leaves the empty tab waiting there: a tab
    /// then moved to the space is still the one it opens on.
    func testATabMovedThereTakesTheWaitingTabsPlace() {
        withEmptySpace { browser, other in
            let page = Tab(configuration: Web.configuration(space: browser.spaceID))
            page.show(InternalPage(.settings))
            browser.showRow([page], active: page.id)
            browser.blankBeside()
            XCTAssertNotNil(browser.parked[other]?.active)
            browser.move(page, toSpace: other)
            XCTAssertEqual(browser.parked[other]?.active, page.id)
            XCTAssertEqual(browser.parked[other]?.tabs.map(\.id), [page.id])
        }
    }

    /// A row not read yet says nothing about what is in the space.
    func testARowNotReadYetIsLeftAlone() {
        withEmptySpace { browser, other in
            browser.parked[other] = nil
            browser.blankAhead(other)
            XCTAssertNil(browser.parked[other])
        }
    }

    private func withEmptySpace(_ body: (Browser, UUID) throws -> Void) rethrows {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        browser.leaveFiles()
        let usesSpaces = browser.prefs.usesSpaces
        browser.prefs.usesSpaces = true
        let other = Space(id: UUID(), name: "Other", colour: 1, sharesSignIns: true)
        Spaces.known[other.id] = other
        browser.spaces.append(other)
        browser.parked[other.id] = Parked(tabs: [], active: nil)
        defer {
            browser.pageAhead = nil
            browser.closeAll()
            browser.parked[other.id] = nil
            Spaces.known[other.id] = nil
            browser.prefs.usesSpaces = usesSpaces
        }
        try body(browser, other.id)
    }
}
