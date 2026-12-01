import XCTest
@testable import Search

/// Which window a link from another app goes to, whether its page is seen,
/// and what one more try does when it isn't (LinkTarget.swift): from the
/// windows' states alone, as the Mac has them after ⌘H, in the Dock, on
/// another desktop or in full screen.
final class LinksTargetTests: XCTestCase {
    private let here = LinkWindow()
    private let elsewhere = LinkWindow(onThisDesktop: false)
    private let fullScreen = LinkWindow(fullScreen: true, onThisDesktop: false)
    private let minimised = LinkWindow(visible: false, minimised: true, onThisDesktop: false)
    private let away = LinkWindow(visible: false, onThisDesktop: false, away: true)
    /// Ordered out by something else: nothing a link does brings it back.
    private let lost = LinkWindow(visible: false, onThisDesktop: false)
    private let closed = LinkWindow(open: false, visible: false)

    // MARK: - a page already open in a tab

    func testATabOnThisDesktopWinsOverTheFrontWindowElsewhere() {
        let windows = [here, fullScreen]
        XCTAssertEqual(LinkTarget.tabWindow(windows, having: [0, 1], front: 1, appHidden: false), 0)
    }

    func testTheFrontWindowFirstOfThoseOnThisDesktop() {
        let windows = [here, here, here]
        XCTAssertEqual(LinkTarget.tabWindow(windows, having: [0, 2], front: 0, appHidden: false), 0)
        XCTAssertEqual(LinkTarget.tabWindow(windows, having: [0, 2], front: 1, appHidden: false), 2, "else the newest")
    }

    func testAWindowInFullScreenOrOnAnotherDesktopIsGoneTo() {
        XCTAssertEqual(LinkTarget.tabWindow([here, fullScreen], having: [1], front: 0, appHidden: false), 1)
        XCTAssertEqual(LinkTarget.tabWindow([here, elsewhere], having: [1], front: 0, appHidden: false), 1)
    }

    func testTheFrontWindowBeforeTheNewestWhenNoneIsHere() {
        let windows = [elsewhere, minimised, fullScreen]
        XCTAssertEqual(LinkTarget.tabWindow(windows, having: [0, 1, 2], front: 0, appHidden: false), 0)
        XCTAssertEqual(LinkTarget.tabWindow(windows, having: [0, 1], front: 2, appHidden: false), 1)
    }

    func testOneInTheDockOrKeptAwayCanBeBroughtBack() {
        XCTAssertEqual(LinkTarget.tabWindow([here, minimised], having: [1], front: 0, appHidden: false), 1)
        XCTAssertEqual(LinkTarget.tabWindow([here, away], having: [1], front: 0, appHidden: false), 1)
    }

    func testOneThatCantBeShownIsPassedOverAndThePageOpensAnew() {
        XCTAssertNil(LinkTarget.tabWindow([here, lost], having: [1], front: 1, appHidden: false))
        XCTAssertNil(LinkTarget.tabWindow([here, closed], having: [1], front: 1, appHidden: false))
        var popup = here
        popup.popup = true
        XCTAssertNil(LinkTarget.tabWindow([here, popup], having: [1], front: 1, appHidden: false))
        XCTAssertEqual(LinkTarget.tabWindow([here, lost, elsewhere], having: [1, 2], front: 1, appHidden: false), 2)
    }

    /// Hidden with ⌘H, every window is out of sight, and comes back with
    /// the app.
    func testWhileTheAppIsHiddenItsWindowsCount() {
        let hidden = LinkWindow(visible: false, onThisDesktop: false)
        XCTAssertEqual(LinkTarget.tabWindow([hidden, hidden], having: [0, 1], front: 0, appHidden: true), 0)
    }

    // MARK: - where a link lands

    func testItLandsInTheFrontWindowWhereverItIs() {
        for front in [here, elsewhere, fullScreen, minimised, away] {
            XCTAssertEqual(LinkTarget.landing([here, front], front: 1, appHidden: false), 1, front.said)
        }
    }

    func testAFrontWindowThatCantBeShownGivesWayToOneThatCan() {
        XCTAssertEqual(LinkTarget.landing([here, elsewhere, lost], front: 2, appHidden: false), 1, "the newest")
        XCTAssertEqual(LinkTarget.landing([lost, lost], front: 0, appHidden: false), 0, "the front one as it is")
        XCTAssertEqual(LinkTarget.landing([lost, lost], front: 0, appHidden: true), 0)
    }

    func testNeverAPopupOrAPrivateWindow() {
        var popup = here
        popup.popup = true
        var shy = here
        shy.isPrivate = true
        XCTAssertEqual(LinkTarget.landing([elsewhere, popup, shy], front: 2, appHidden: false), 0)
        XCTAssertEqual(LinkTarget.landing([elsewhere, popup, shy], front: 1, appHidden: false), 0)
        XCTAssertNil(LinkTarget.landing([popup, shy, closed], front: 0, appHidden: false), "one is brought back")
        XCTAssertNil(LinkTarget.landing([], front: nil, appHidden: false))
    }

    // MARK: - seen or not

    func testShownIsTheTabInFrontInTheKeyWindowOnThisDesktop() {
        var shown = here
        shown.key = true
        XCTAssertEqual(LinkTarget.missing(shown, tab: .front, active: true, hidden: false), [])
    }

    func testWhatStandsInTheWay() {
        var key = here
        key.key = true
        XCTAssertEqual(LinkTarget.missing(key, tab: .behind, active: true, hidden: false), [.behind])
        XCTAssertEqual(LinkTarget.missing(key, tab: .gone, active: true, hidden: false), [.tabGone])
        XCTAssertEqual(LinkTarget.missing(here, tab: .front, active: false, hidden: false), [.inactive, .notKey])
        XCTAssertEqual(LinkTarget.missing(fullScreen, tab: .front, active: true, hidden: false), [.elsewhere, .notKey])
        XCTAssertEqual(LinkTarget.missing(minimised, tab: .front, active: true, hidden: false),
                       [.minimised, .elsewhere, .notKey])
        XCTAssertEqual(LinkTarget.missing(away, tab: .front, active: true, hidden: false), [.away, .elsewhere, .notKey])
        XCTAssertEqual(LinkTarget.missing(lost, tab: .front, active: true, hidden: false),
                       [.offScreen, .elsewhere, .notKey])
        XCTAssertEqual(LinkTarget.missing(LinkWindow(visible: false), tab: .front, active: false, hidden: true),
                       [.hidden, .inactive, .notKey])
        XCTAssertEqual(LinkTarget.missing(closed, tab: .front, active: true, hidden: false), [.gone])
        XCTAssertEqual(LinkTarget.missing(nil, tab: .front, active: true, hidden: false), [.gone])
    }

    // MARK: - one more try

    func testOnlyAnotherDesktopIsASwitchUnderWay() {
        XCTAssertTrue(LinkTarget.switching([.elsewhere]))
        XCTAssertFalse(LinkTarget.switching([.elsewhere, .notKey]))
        XCTAssertFalse(LinkTarget.switching([.elsewhere, .inactive]))
        XCTAssertFalse(LinkTarget.switching([]))
    }

    func testEachThingInTheWayHasItsStepThenTheWindowAndTheAppInFront() {
        XCTAssertEqual(LinkTarget.healing([.hidden, .inactive, .away, .minimised, .behind, .elsewhere, .notKey]),
                       [.unhide, .bringBack, .deminiaturize, .selectTab, .orderFront, .activate])
        XCTAssertEqual(LinkTarget.healing([.elsewhere, .notKey]), [.orderFront, .activate])
        XCTAssertEqual(LinkTarget.healing([.behind]), [.selectTab, .orderFront, .activate])
    }

    func testNothingToTryWhenShownOrGone() {
        XCTAssertEqual(LinkTarget.healing([]), [])
        XCTAssertEqual(LinkTarget.healing([.gone]), [])
        XCTAssertEqual(LinkTarget.healing([.tabGone]), [], "its tab closed by now")
        XCTAssertEqual(LinkTarget.healing([.tabGone, .notKey]), [.orderFront, .activate])
    }
}
