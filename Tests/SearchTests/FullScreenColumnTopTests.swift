import XCTest
@testable import Search

/// #1094 (upstream #2136): in full screen, with titles and the address
/// above the page, the lights' row had nothing left in it and the pins
/// started under an empty band. It goes when it is empty, as the column of
/// icons' band does, and stays whenever anything is still in it.
@MainActor
final class FullScreenColumnTopTests: XCTestCase {
    private var restore: (() -> Void)?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() {
        restore?()
        super.tearDown()
    }

    func testTheEmptyRowGoesInFullScreen() {
        let prefs = Shared.prefs
        let saved = (prefs.defaultSidebar, prefs.sideIcons, prefs.addressLine, prefs.addressPlace, prefs.foldButton,
                     prefs.hidesBack, prefs.hidesForward, prefs.hidesReload)
        restore = {
            (prefs.defaultSidebar, prefs.sideIcons, prefs.addressLine, prefs.addressPlace, prefs.foldButton,
             prefs.hidesBack, prefs.hidesForward, prefs.hidesReload) = saved
        }
        prefs.defaultSidebar = true
        prefs.sideIcons = false
        prefs.addressLine = true
        prefs.addressPlace = .page
        prefs.foldButton = false
        prefs.hidesBack = false
        prefs.hidesForward = false
        prefs.hidesReload = false
        let width = Metrics.side

        XCTAssertTrue(prefs.defaultLayout.toolbar)
        XCTAssertTrue(SideBar.rowEmpty(prefs.defaultLayout, width: width, fullScreen: true, doorsUp: false),
                      "full screen, back, forward and reload above the page: nothing left in the row")
        XCTAssertFalse(SideBar.rowEmpty(prefs.defaultLayout, width: width, fullScreen: false, doorsUp: false),
                       "out of full screen the lights are in it")
        XCTAssertFalse(SideBar.rowEmpty(prefs.defaultLayout, width: width, fullScreen: true, doorsUp: true),
                       "Buttons at the top are in it")

        prefs.foldButton = true
        XCTAssertFalse(SideBar.rowEmpty(prefs.defaultLayout, width: width, fullScreen: true, doorsUp: false),
                       "the fold door is in it")
        prefs.foldButton = false

        // The address in the column: back, forward and reload stay in the row.
        prefs.addressPlace = .side
        XCTAssertFalse(SideBar.rowEmpty(prefs.defaultLayout, width: width, fullScreen: true, doorsUp: false))

        // No address at all: the pinned extensions go right of reload, so
        // with the three hidden the row still has them.
        prefs.addressLine = false
        prefs.hidesBack = true
        prefs.hidesForward = true
        prefs.hidesReload = true
        XCTAssertFalse(SideBar.rowEmpty(prefs.defaultLayout, width: width, fullScreen: true, doorsUp: false),
                       "the site controls and the puzzle are in it")
    }
}
