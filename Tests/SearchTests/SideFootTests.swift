import XCTest
@testable import Search

/// The column's foot as Arc's and Zen's: the Library at one end, the spaces
/// in the middle, the + at the other, and the extensions moved out of it,
/// by the address or right of reload. Bookmarks and downloads are in the
/// Library.
@MainActor
final class SideFootTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private let keys = ["sidebar", "sidebar.icons", "sidebar.narrowIcons", "sidebar.narrowed", "sidebar.position",
                        "sidebar.foldButton", "address.shown", "address.place", "spaces", Preferences.spaceButtonsKey,
                        "foot.extensions.hidden", "foot.bookmarks.hidden", "foot.profile.hidden", "downloads.button",
                        "helm.back.hidden", "helm.forward.hidden", "helm.reload.hidden"]
    private var saved: [(String, Any?)] = []

    override func setUp() async throws {
        saved = keys.map { ($0, Store.settings.object(forKey: $0)) }
    }

    override func tearDown() async throws {
        for (key, value) in saved { Store.settings.set(value, forKey: key) }
    }

    private func laidOut() -> Preferences {
        let prefs = Preferences()
        prefs.defaultSidebar = true
        prefs.sideIcons = false
        prefs.narrowsToIcons = false
        prefs.narrowed = false
        prefs.foldButton = false
        prefs.addressLine = true
        prefs.addressPlace = .side
        prefs.usesSpaces = true
        prefs.spaceButtons = true
        prefs.hidesExtensionsDoor = false
        prefs.hidesBookmarksDoor = false
        prefs.hidesProfileDoor = true
        prefs.hidesBack = false
        prefs.hidesForward = false
        prefs.hidesReload = false
        return prefs
    }

    // MARK: - the foot's order

    func testTheLibraryFirstTheSpacesBetweenThePlusLast() {
        let row = SideFoot.row(laidOut().defaultLayout, isPrivate: false, extensions: false)
        XCTAssertEqual(row.lead, [.library])
        XCTAssertEqual(row.middle, [.spaces])
        XCTAssertEqual(row.end, [.new])
    }

    func testNoExtensionsInTheFootWhereTheyHaveAPlaceUpTop() {
        let prefs = laidOut()
        for width: CGFloat in [176, 248, 400] {
            XCTAssertEqual(SideBar.extensionsPlace(prefs.defaultLayout, width: width, fullScreen: false), .address, "\(width)")
        }
        prefs.addressLine = false
        XCTAssertNotEqual(SideBar.extensionsPlace(prefs.defaultLayout, width: 248, fullScreen: false), .foot)
        let row = SideFoot.row(prefs.defaultLayout, isPrivate: false, extensions: false)
        XCTAssertFalse((row.lead + row.middle + row.end).contains(.extensions))
    }

    func testOneSpaceDotWithoutAButtonPerSpaceAndTheProfileFirst() {
        let prefs = laidOut()
        prefs.spaceButtons = false
        prefs.hidesProfileDoor = false
        let row = SideFoot.row(prefs.defaultLayout, isPrivate: false, extensions: false)
        if prefs.showsProfileDoor {
            XCTAssertEqual(row.lead, [.profile, .library], "the profile before the Library")
        } else {
            XCTAssertEqual(row.lead, [.library], "one profile: no badge")
        }
        XCTAssertEqual(row.middle, [.spaceDot])
        XCTAssertEqual(SideFoot.row(prefs.defaultLayout, isPrivate: true, extensions: false).middle, [.privateMark])
    }

    func testSpacesOffLeavesTheTwoEnds() {
        let prefs = laidOut()
        prefs.usesSpaces = false
        let row = SideFoot.row(prefs.defaultLayout, isPrivate: false, extensions: false)
        XCTAssertEqual(row.lead, [.library])
        XCTAssertEqual(row.middle, [])
        XCTAssertEqual(row.end, [.new], "a folder or a tab, with no space to make")
    }

    func testAddressAboveThePageLeavesTheSameRow() {
        let prefs = laidOut()
        prefs.addressPlace = .page
        XCTAssertTrue(prefs.defaultLayout.toolbar)
        XCTAssertEqual(SideBar.extensionsPlace(prefs.defaultLayout, width: 248, fullScreen: false), .elsewhere)
        let row = SideFoot.row(prefs.defaultLayout, isPrivate: false, extensions: false)
        XCTAssertEqual(row.lead, [.library])
        XCTAssertEqual(row.middle, [.spaces])
        XCTAssertEqual(row.end, [.new])
    }

    func testExtensionsAtTheFootGoBeforeThePlus() {
        let row = SideFoot.row(laidOut().defaultLayout, isPrivate: false, extensions: true)
        XCTAssertEqual(row.end, [.extensions, .new], "the + keeps the far end")
    }

    // MARK: - where the extensions are

    func testWithTheAddressHiddenRightOfReloadAsRoomAllows() {
        let prefs = laidOut()
        prefs.addressLine = false
        // 248 - 16 of insets - 80 of lights - 90 of back, forward and reload: 62, two doors.
        XCTAssertEqual(SideBar.extensionsPlace(prefs.defaultLayout, width: 248, fullScreen: false), .top(room: 0), "the site controls and the puzzle")
        XCTAssertEqual(SideBar.extensionsPlace(prefs.defaultLayout, width: 248, fullScreen: true), .top(room: 3), "no lights in full screen")
        prefs.hidesExtensionsDoor = true
        XCTAssertEqual(SideBar.extensionsPlace(prefs.defaultLayout, width: 248, fullScreen: false), .top(room: 1), "the puzzle hidden: its room too")
    }

    func testNoRoomRightOfReloadKeepsThemAtTheFoot() {
        let prefs = laidOut()
        prefs.addressLine = false
        // 176, the column's least before it went down to Metrics.sideMin (#767).
        let narrow: CGFloat = 176
        XCTAssertEqual(SideBar.extensionsPlace(prefs.defaultLayout, width: Metrics.sideMin, fullScreen: false), .foot)
        XCTAssertEqual(SideBar.extensionsPlace(prefs.defaultLayout, width: narrow, fullScreen: false), .foot)
        prefs.hidesBack = true
        prefs.hidesForward = true
        XCTAssertEqual(SideBar.extensionsPlace(prefs.defaultLayout, width: narrow, fullScreen: false), .foot,
                       "with reload alone, room for one door: not the site controls and the puzzle both")
        prefs.hidesExtensionsDoor = true
        XCTAssertEqual(SideBar.extensionsPlace(prefs.defaultLayout, width: narrow, fullScreen: false), .top(room: 0),
                       "the puzzle hidden: the site controls alone")
    }

    func testTheColumnOfIconsKeepsItsOwn() {
        let prefs = laidOut()
        prefs.sideIcons = true
        XCTAssertEqual(SideBar.extensionsPlace(prefs.defaultLayout, width: 248, fullScreen: false), .foot)
    }

    /// The column of icons has the Library's door too, among those its rows
    /// stop short of, whatever else is hidden.
    func testTheColumnOfIconsMakesRoomForTheLibrarysDoor() {
        let prefs = laidOut()
        prefs.sideIcons = true
        prefs.usesSpaces = false
        prefs.alwaysShowsDownloads = false
        prefs.hidesExtensionsDoor = true
        prefs.hidesBookmarksDoor = true
        XCTAssertEqual(SideFoot.doors(prefs.defaultLayout, Fetches()), 1, "it alone")
        prefs.hidesBookmarksDoor = false
        XCTAssertEqual(SideFoot.doors(prefs.defaultLayout, Fetches(), spaces: 3), 5, "with the bookmarks and a button per space")
    }

    // MARK: - at the address

    func testHowManyFitBesideTheAddress() {
        XCTAssertEqual(ExtensionsAtAddress.beside(width: 156), 0, "the narrowest column: none")
        XCTAssertEqual(ExtensionsAtAddress.beside(width: 220), 2)
        XCTAssertEqual(ExtensionsAtAddress.beside(width: 300), 5)
    }

    /// Boost has no button beside the address any more: the puzzle counts
    /// for the room, and the site controls are in addressRoom.
    func testThePuzzleCountsForTheRoomBesideTheAddress() {
        let field = Metrics.side - 2 * Metrics.sideInset
        XCTAssertTrue(ExtensionsAtAddress.fits(2, puzzle: true, width: field))
        XCTAssertFalse(ExtensionsAtAddress.fits(3, puzzle: true, width: field), "under the address")
        XCTAssertTrue(ExtensionsAtAddress.fits(3, puzzle: false, width: field))
        XCTAssertTrue(ExtensionsAtAddress.fits(0, puzzle: true, width: 156), "the puzzle is never sent under")
    }

    func testFiveColumnsAtMostAndFortyPointsAtLeast() {
        XCTAssertEqual(columns(10, width: 260), 5)
        XCTAssertEqual(columns(10, width: 600), 5, "never more than five")
        XCTAssertEqual(columns(10, width: 156), 3, "the narrowest column: three of 40 or more")
        XCTAssertTrue(ExtensionsAtAddress.cells(10, width: 156).allSatisfy { $0.width >= ExtensionsAtAddress.narrowest })
    }

    func testRowsAreEvenedOutAndEachFillsTheLine() {
        let cells = ExtensionsAtAddress.cells(7, width: 156)
        let rows = Dictionary(grouping: cells, by: \.minY).sorted { $0.key < $1.key }.map(\.value)
        XCTAssertEqual(rows.map(\.count), [3, 2, 2])
        for row in rows {
            XCTAssertEqual(row.map(\.minX).min() ?? -1, 0, accuracy: 0.01)
            XCTAssertEqual(row.map(\.maxX).max() ?? 0, 156, accuracy: 0.01)
        }
        XCTAssertEqual(rows[1][0].width, (156 - ExtensionsAtAddress.gap) / 2, accuracy: 0.01)
        XCTAssertEqual(rows[1][0].minY, ExtensionsAtAddress.height + ExtensionsAtAddress.gap)
        XCTAssertEqual(ExtensionsAtAddress.cells(0, width: 240), [])
    }

    private func columns(_ count: Int, width: CGFloat) -> Int {
        ExtensionsAtAddress.cells(count, width: width).filter { $0.minY == 0 }.count
    }

    // MARK: - popups

    func testPopupsHangDownFromTheTopAndUpFromTheFoot() throws {
        guard #available(macOS 15.4, *) else { throw XCTSkip("extensions need macOS 15.4") }
        let window = NSRect(x: 0, y: 0, width: 248, height: 600)
        let top = NSRect(x: 200, y: 560, width: 26, height: 26), foot = NSRect(x: 10, y: 10, width: 26, height: 26)
        XCTAssertTrue(ExtensionPopup.hangsUnder(top, in: window, flipped: false))
        XCTAssertFalse(ExtensionPopup.hangsUnder(foot, in: window, flipped: false))
        XCTAssertTrue(ExtensionPopup.hangsUnder(NSRect(x: 200, y: 14, width: 26, height: 26), in: window, flipped: true),
                      "a flipped window's top is at its minY")
    }
}
