import AppKit
import XCTest
@testable import Search

/// The address above the page (Toolbar.swift): only with the address in
/// sight, put there, and the tabs down a side; while it is, the column
/// gives up back, forward, reload and the extensions, so each is drawn
/// once, and the card from the top edge stays away.
@MainActor
final class ToolbarTests: XCTestCase {
    override class func setUp() { TestWorld.enter(); super.setUp() }

    func testOnlyAboveThePageWithTheTabsDownASide() {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        let prefs = browser.prefs
        prefs.hidesExtensionsDoor = false
        prefs.addressLine = true
        prefs.defaultSidebar = true
        prefs.addressPlace = .side
        XCTAssertFalse(prefs.defaultLayout.toolbar, "In the column: no row above the page")
        XCTAssertEqual(prefs.defaultLayout.rowHelmDoors, prefs.helmDoors, "the lights' row keeps its doors")
        XCTAssertTrue(prefs.defaultLayout.footPuzzle, "and the foot its puzzle")
        XCTAssertTrue(prefs.defaultLayout.footDownloads, "and downloads")

        prefs.addressPlace = .page
        XCTAssertTrue(prefs.defaultLayout.toolbar, "Above the page with the tabs down a side")
        XCTAssertEqual(prefs.defaultLayout.rowHelmDoors, 0, "back, forward and reload go up to the row")
        XCTAssertEqual(Metrics.helm(prefs.defaultLayout), 0, "and the lights' row makes no room for them")
        XCTAssertFalse(prefs.defaultLayout.footPuzzle, "the puzzle goes up to the row too")
        XCTAssertFalse(prefs.defaultLayout.footDownloads, "and downloads, there with the column folded away")

        prefs.defaultSidebar = false
        XCTAssertFalse(prefs.defaultLayout.toolbar, "Tabs across the top: the row under them has all of it")
        XCTAssertEqual(prefs.defaultLayout.rowHelmDoors, prefs.helmDoors)

        prefs.defaultSidebar = true
        prefs.addressLine = false
        XCTAssertFalse(prefs.defaultLayout.toolbar, "The address not shown: no row for it")
        XCTAssertTrue(prefs.defaultLayout.footDownloads, "downloads back at the column's foot")
    }

    /// Folded away, the card that comes down from the top edge has back,
    /// forward and the address (EdgeBar): not while the row above the page
    /// is there with the same three.
    func testTheTopEdgesCardStaysAwayWhileTheRowIsUp() {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        let prefs = browser.prefs
        prefs.addressLine = true
        prefs.defaultSidebar = true
        prefs.addressPlace = .side
        browser.folded = true
        XCTAssertTrue(browser.edgeBarWanted, "folded, nothing of the column in the window")
        prefs.addressPlace = .page
        XCTAssertFalse(browser.edgeBarWanted, "the row has them, folded or not")
        prefs.addressLine = false
        XCTAssertTrue(browser.edgeBarWanted, "no address in sight: the edge brings it again")
    }

    /// ⌘L opens the address where it is in sight (Browser.edit): above the
    /// page that is with the column folded away too, where the column's own
    /// line is gone and the field comes up over the page.
    func testCommandLOpensInTheRowWithTheColumnFoldedAway() throws {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        browser.welcoming = false
        browser.newsShowing = false
        let prefs = browser.prefs
        prefs.addressLine = true
        prefs.defaultSidebar = true
        browser.newTab()
        try XCTUnwrap(browser.active).go(to: URL(string: "about:blank")!)
        browser.folded = true

        prefs.addressPlace = .side
        browser.edit()
        XCTAssertFalse(browser.editingInline, "folded, the column's line is out of the window")
        browser.editing = false

        prefs.addressPlace = .page
        browser.edit()
        XCTAssertTrue(browser.editingInline, "the row above the page is still there")
        browser.editing = false
    }

    func testInTheColumnUnlessAskedFor() {
        let store = UserDefaults(suiteName: "toolbar-\(UUID().uuidString)")!
        XCTAssertNil(store.string(forKey: "address.place").flatMap(AddressPlace.init))
        XCTAssertEqual(AddressPlace(rawValue: "page"), .page)
        XCTAssertNil(AddressPlace(rawValue: "nonsense"), "an unknown value falls back to the column")
    }

    /// Address bar: Hidden, In the column or Above the page, one choice
    /// over the two switches' keys, so whatever they held reads as the same
    /// layout (1 Dec 2026).
    func testTheAddressBarIsOneChoiceOverTwoKeys() {
        XCTAssertNil(SettingsIndex.item("address.place"), "folded into Address bar")
        XCTAssertTrue(RetiredSettings.rows.contains("address.place"))
        XCTAssertFalse(RetiredSettings.keys.contains("address.place"), "its key is the choice's")
        XCTAssertTrue(SettingsIndex.find("above the page").contains { $0.id == "address.shown" })

        let prefs = Shared.prefs
        let was = (prefs.addressLine, prefs.defaultSidebar, prefs.addressPlace)
        defer { (prefs.addressLine, prefs.defaultSidebar, prefs.addressPlace) = was }
        prefs.defaultSidebar = true
        let old: [(Bool, AddressPlace, AddressBar)] = [(false, .side, .hidden), (false, .page, .hidden), (true, .side, .column), (true, .page, .above)]
        for (shown, place, bar) in old {
            prefs.addressLine = shown
            prefs.addressPlace = place
            XCTAssertEqual(prefs.addressBar, bar, "\(shown) \(place)")
        }
        prefs.defaultSidebar = false
        prefs.addressLine = true
        prefs.addressPlace = .side
        XCTAssertEqual(prefs.addressBar, .above, "across the top, shown is over the page")
        XCTAssertEqual(AddressBar.choices(sidebar: false), [.hidden, .above])

        prefs.defaultSidebar = true
        prefs.addressBar = .above
        XCTAssertTrue(prefs.addressLine)
        XCTAssertEqual(prefs.addressPlace, .page)
        prefs.addressBar = .column
        XCTAssertTrue(prefs.addressLine)
        XCTAssertEqual(prefs.addressPlace, .side)
        prefs.addressBar = .hidden
        XCTAssertFalse(prefs.addressLine)
        XCTAssertEqual(prefs.addressPlace, .side, "hidden keeps the place for when it's back")
        XCTAssertTrue(SettingsIndex.apply("address.bar", "above", to: prefs))
        XCTAssertEqual(SettingsIndex.values(prefs)["address.bar"] as? String, "above")
    }

    /// Inside the card the row is centred on the lights' line, as the
    /// column's top row is: one title bar across the two.
    func testTheRowInTheCardIsOnTheLightsLine() {
        let prefs = Shared.prefs
        prefs.defaultSidebar = true
        XCTAssertEqual(Metrics.cardGap + Toolbar.inCard / 2, Shared.prefs.defaultLayout.strip / 2)
        XCTAssertLessThan(Toolbar.height, Shared.prefs.defaultLayout.strip, "edge to edge it is slimmer than the column's top row (#396)")
        XCTAssertGreaterThanOrEqual(Toolbar.inCard, 30, "room for the 28 point address and the buttons' band")
    }
}
