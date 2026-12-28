import XCTest
@testable import Search

/// Settings › Appearance › Tabs › Narrow to icons: off unless asked for;
/// on, the column is never drawn under the line with titles, and pulled
/// under it is the strip of icons until it is pulled back out. On the
/// model only.
@MainActor
final class NarrowStripTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private let keys = ["sidebar", "sidebar.icons", "sidebar.narrowIcons", "sidebar.narrowed", "sidebar.width"]
    private var saved: [(String, Any?)] = []

    override func setUp() async throws {
        saved = keys.map { ($0, Store.settings.object(forKey: $0)) }
        keys.forEach(Store.settings.removeObject(forKey:))
        Store.settings.set(true, forKey: "sidebar")
    }

    override func tearDown() async throws {
        for (key, value) in saved { Store.settings.set(value, forKey: key) }
    }

    func testOffUnlessAskedFor() {
        let prefs = Preferences()
        XCTAssertFalse(prefs.narrowsToIcons)
        prefs.sideWidth = Metrics.sideMin
        prefs.narrowed = true
        XCTAssertFalse(prefs.defaultLayout.narrowStrip)
        XCTAssertFalse(prefs.defaultLayout.iconColumn)
        XCTAssertEqual(prefs.defaultLayout.columnWidth, Metrics.sideMin)
    }

    func testNeverUnderTheLineWithTitles() {
        let prefs = Preferences()
        prefs.narrowsToIcons = true
        prefs.sideWidth = Metrics.sideMin - 30
        XCTAssertEqual(prefs.defaultLayout.columnWidth, Metrics.sideMin)
        prefs.sideWidth = 300
        XCTAssertEqual(prefs.defaultLayout.columnWidth, 300)
    }

    func testNarrowedIsTheStripAndKeepsTheWidthForLater() {
        let prefs = Preferences()
        prefs.narrowsToIcons = true
        prefs.sideWidth = 260
        prefs.narrowed = true
        XCTAssertTrue(prefs.defaultLayout.narrowStrip)
        XCTAssertTrue(prefs.defaultLayout.iconColumn)
        XCTAssertEqual(prefs.defaultLayout.columnWidth, Metrics.iconColumn)
        XCTAssertTrue(Preferences().defaultLayout.narrowStrip, "still a strip after a relaunch")
        prefs.narrowed = false
        XCTAssertEqual(prefs.defaultLayout.columnWidth, 260)
    }

    func testTheEdgeHeldNarrowsAtTheLineAndBack() {
        // Off: clamped as it always was, never the strip.
        XCTAssertEqual(SideBar.held(100, narrows: false).width, Metrics.sideMin)
        XCTAssertFalse(SideBar.held(100, narrows: false).narrow)
        // On: under the line is the strip, at it and past it titles, held at
        // the least width until pulled out past it, then any width at all
        // down to the least, as Chrome's vertical tabs go (no jump from 200).
        XCTAssertLessThan(Metrics.narrowLine, Metrics.sideMin)
        XCTAssertTrue(SideBar.held(Metrics.narrowLine - 1, narrows: true).narrow)
        XCTAssertNil(SideBar.held(Metrics.narrowLine - 1, narrows: true).width)
        XCTAssertEqual(SideBar.held(Metrics.narrowLine, narrows: true).width, Metrics.sideMin)
        XCTAssertFalse(SideBar.held(Metrics.sideMin - 1, narrows: true).narrow)
        XCTAssertEqual(SideBar.held(Metrics.sideMin - 1, narrows: true).width, Metrics.sideMin)
        for wanted in stride(from: Metrics.sideMin, through: 200, by: 10) {
            XCTAssertEqual(SideBar.held(wanted, narrows: true).width, wanted, "\(Int(wanted)) is held as it is")
        }
        XCTAssertEqual(SideBar.held(1000, narrows: true).width, Metrics.sideMax)
        // Taken from the strip, a short pull brings titles back.
        let fromStrip = Metrics.narrowLine - SideBar.stripPull
        XCTAssertTrue(SideBar.held(fromStrip + SideBar.stripPull - 1, narrows: true).narrow)
        XCTAssertFalse(SideBar.held(fromStrip + SideBar.stripPull, narrows: true).narrow)
    }

    /// The usual width can be found again by hand: within five points of it,
    /// from either side, the column is held at it. The edge is never further
    /// than that from the pointer, held or let go.
    func testTheEdgeHoldsAtTheUsualWidth() {
        XCTAssertEqual(Metrics.side, 248)
        for narrows in [false, true] {
            // Wider from the narrow side, then back from the wide one: the
            // hold is the same whichever way the hand came.
            for wanted in Array(stride(from: CGFloat(236), through: 260, by: 0.5)).flatMap({ [$0, 496 - $0] }) {
                let width = SideBar.held(wanted, narrows: narrows).width
                XCTAssertEqual(width, (243...253).contains(wanted) ? 248 : wanted, "\(wanted)")
                XCTAssertLessThanOrEqual(abs((width ?? 0) - wanted), 5, "\(wanted)")
            }
            XCTAssertEqual(SideBar.held(242, narrows: narrows).width, 242)
            XCTAssertEqual(SideBar.held(243, narrows: narrows).width, 248)
            XCTAssertEqual(SideBar.held(253, narrows: narrows).width, 248)
            XCTAssertEqual(SideBar.held(254, narrows: narrows).width, 254)
        }
    }

    func testIconsOnlyIsNotTheStrip() {
        let prefs = Preferences()
        prefs.narrowsToIcons = true
        prefs.narrowed = true
        prefs.sideIcons = true
        XCTAssertFalse(prefs.defaultLayout.narrowStrip, "icons only keeps back, forward and reload")
        XCTAssertTrue(prefs.defaultLayout.iconColumn)
        prefs.sideIcons = false
        prefs.defaultSidebar = false
        XCTAssertFalse(prefs.defaultLayout.narrowStrip)
        XCTAssertFalse(prefs.defaultLayout.iconColumn)
    }
}
