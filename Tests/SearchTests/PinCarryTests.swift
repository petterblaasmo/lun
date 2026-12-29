import AppKit
import XCTest
@testable import Search

/// A pin carried among the others is only ever shown where it stays, and
/// what is let go there is there at the next launch (PinCarry.swift).
@MainActor
final class PinCarryTests: XCTestCase {
    private var browsers: [Browser] = []
    private var extraSpaces: [UUID] = []
    private var restorePreferences: (() -> Void)?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for browser in browsers {
            PinFolders.set(browser.spaceID, [], from: nil)
            for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
            for space in extraSpaces { Pins.forget(space) }
            Pins.setShared([], from: browser)
            browser.closeAll()
        }
        for space in extraSpaces { Spaces.known[space] = nil }
        restorePreferences?()
        browsers.removeAll()
        extraSpaces.removeAll()
        Browser.lastMove = nil
        try await Task.sleep(for: .milliseconds(250))
        try await super.tearDown()
    }

    // MARK: - the folders, worked out

    /// a, One (b, Two (c, d), e), f, Three (g), h: every pin let go between
    /// every two others is between them once the folders are counted again,
    /// which is the order of the next launch.
    func testEveryPlaceBetweenTwoPinsHolds() {
        let one = UUID(), two = UUID(), three = UUID()
        let ids = (0..<8).map { _ in UUID() }
        let homes: [UUID?] = [nil, one, two, two, one, nil, three, nil]
        let pins = zip(ids, homes).map { (id: $0, folder: $1) }
        let folders = [PinFolder(id: one, name: "One", pinsAbove: [ids[0]]),
                       PinFolder(id: two, name: "Two", parent: one, pinsAbove: [ids[1]]),
                       PinFolder(id: three, name: "Three", pinsAbove: [ids[0], ids[5]])]
        XCTAssertEqual(PinTree.orderedIDs(pins, folders: folders), ids)
        for (from, pin) in pins.enumerated() {
            var others = pins
            others.remove(at: from)
            for slot in 0...others.count where slot != from {
                func neighbour(_ at: Int) -> PinTree.Neighbour? {
                    others.indices.contains(at) ? PinTree.Neighbour(id: others[at].id, folder: others[at].folder) : nil
                }
                let place = PinTree.place(between: neighbour(slot - 1), and: neighbour(slot), from: pin.folder, folders: folders)
                let placed = PinTree.placing([pin.id], at: place, pins: pins, folders: folders)
                let home = Dictionary(uniqueKeysWithValues: pins.map { ($0.id, $0.id == pin.id ? place.folder : $0.folder) })
                let after = placed.pins.map { (id: $0, folder: home[$0] ?? nil) }
                var wanted = others.map(\.id)
                wanted.insert(pin.id, at: slot)
                XCTAssertEqual(PinTree.orderedIDs(after, folders: placed.folders).map { ids.firstIndex(of: $0) },
                               wanted.map { ids.firstIndex(of: $0) }, "\(from) to \(slot)")
            }
        }
    }

    func testTheFolderAPinIsLetGoIn() {
        let one = UUID(), two = UUID(), live = UUID()
        let folders = [PinFolder(id: one, name: "One"), PinFolder(id: two, name: "Two", parent: one),
                       PinFolder(id: live, name: "Live", feed: URL(string: "https://example.com/feed"))]
        func folder(_ above: UUID?, _ below: UUID?, from own: UUID? = nil) -> UUID? {
            PinTree.place(between: PinTree.Neighbour(id: UUID(), folder: above),
                          and: PinTree.Neighbour(id: UUID(), folder: below), from: own, folders: folders).folder
        }
        XCTAssertEqual(folder(one, one), one, "strictly between two of one folder: joins it")
        XCTAssertNil(folder(one, nil), "right after a folder's last: not in it")
        XCTAssertEqual(folder(one, nil, from: one), one, "to the end of its own: still in it")
        XCTAssertEqual(folder(nil, one, from: one), one, "to the top of its own")
        XCTAssertNil(folder(nil, nil, from: one), "out past it: leaves it")
        XCTAssertEqual(folder(one, two), one, "between a folder's page and the folder inside it")
        XCTAssertEqual(folder(two, two, from: one), two, "into the folder inside its own")
        XCTAssertEqual(folder(two, one, from: two), two)
        XCTAssertNil(folder(live, live), "a live folder takes no pins")
    }

    // MARK: - across the top

    func testAPinDraggedOutOfItsFolderLeavesIt() throws {
        let browser = makeBrowser()
        let t = pages(["a", "b", "c", "d"], in: browser)
        for tab in t { browser.pin(tab, listed: true) }
        let work = try XCTUnwrap(browser.newPinFolder(named: "Work", holding: t[1], rename: false))
        browser.movePin(t[2], into: work)
        browser.movePinFolder(work, to: PinTree.FolderPlace(anchor: t[0].id, after: true))
        browser.sidebar = false
        XCTAssertFalse(browser.layout.showsPinRows)
        XCTAssertEqual(titles(browser), "abcd")
        let before = browser.pinFolders

        browser.moveDisplayedTab(t[1], to: 3, byHand: true)
        XCTAssertEqual(titles(browser), "acdb")
        XCTAssertNil(t[1].pinFolder)
        XCTAssertEqual(titles(Browser.arrangedPins(browser.tabs, folders: browser.pinFolders)), "acdb", "the next launch")

        browser.undoMove()
        XCTAssertEqual(titles(browser), "abcd")
        XCTAssertEqual(t[1].pinFolder, work)
        XCTAssertEqual(browser.pinFolders, before)

        // Within the folder it stays; strictly between its two, one joins.
        browser.moveDisplayedTab(t[1], to: 2, byHand: true)
        XCTAssertEqual(titles(browser), "acbd")
        XCTAssertEqual(t[1].pinFolder, work)
        browser.moveDisplayedTab(t[3], to: 2, byHand: true)
        XCTAssertEqual(titles(browser), "acdb")
        XCTAssertEqual(t[3].pinFolder, work)
    }

    func testASplitPinnedWholeGoesPastAFolderNotIntoIt() throws {
        let browser = makeBrowser()
        let t = pages(["a", "b", "c", "d"], in: browser)
        browser.prefs.splitView = true
        browser.pair(t[1], with: t[0], onLeft: false)
        browser.pin(t[0])
        browser.pin(t[2], listed: true); browser.pin(t[3], listed: true)
        let work = try XCTUnwrap(browser.newPinFolder(named: "Work", holding: t[2], rename: false))
        browser.movePin(t[3], into: work)
        browser.movePinFolder(work, to: PinTree.FolderPlace(anchor: t[1].id, after: true))
        browser.sidebar = false
        XCTAssertEqual(titles(browser), "abcd")
        XCTAssertEqual(browser.pinPlace(t[0], at: 1), 0, "not shown between the folder's two")
        XCTAssertEqual(browser.pinPlace(t[0], at: 2), 2)
        browser.moveDisplayedTab(t[0], to: 2, byHand: true)
        XCTAssertEqual(titles(browser), "cdab")
        XCTAssertNotNil(browser.pinnedPair(of: t[0]))
    }

    // MARK: - the ones every space shows

    func testASquareLetGoAmongTheFavouritesIsOneThere() throws {
        let (browser, second, t) = favourites(on: true)
        XCTAssertEqual(browser.pinPlace(t[3], at: 1), 1)
        XCTAssertEqual(browser.squares(carrying: t[3].id, to: 1).map(\.title).joined(), "adbc")
        browser.moveDisplayedTab(t[3], to: 1, byHand: true)
        browser.writeSession(now: true)
        XCTAssertEqual(titles(browser), "adbc")
        XCTAssertTrue(t[3].everywhere)
        XCTAssertEqual(Pins.shared(browser.profileID).map(\.id), [t[0], t[3], t[1]].map(\.pinID))
        XCTAssertFalse(Pins.defs(browser.spaceID).contains { $0.id == t[3].pinID })

        let first = browser.spaceID
        browser.switchSpace(to: second)
        XCTAssertEqual(browser.squarePins.map(\.pinID), [t[0], t[3], t[1]].map(\.pinID))
        browser.switchSpace(to: first)
    }

    func testUndoGivesTheSquareBackToItsSpace() {
        let (browser, second, t) = favourites(on: true)
        let ids = t.map(\.pinID)
        browser.moveDisplayedTab(t[3], to: 0, byHand: true)
        XCTAssertTrue(t[3].everywhere)
        XCTAssertTrue(browser.canUndoMove)
        browser.undoMove()
        XCTAssertFalse(t[3].everywhere)
        XCTAssertEqual(titles(browser), "abcd")
        XCTAssertEqual(browser.squarePins.map(\.pinID), ids, "every pin the one it was")
        XCTAssertEqual(Pins.shared(browser.profileID).map(\.id), [ids[0], ids[1]])
        XCTAssertEqual(Pins.defs(browser.spaceID).map(\.id), [ids[2], ids[3]])
        XCTAssertTrue(Pins.defs(second).isEmpty)
    }

    func testRightAfterTheLastFavouriteStaysTheSpacesOwn() {
        let (browser, _, t) = favourites(on: true)
        browser.moveDisplayedTab(t[3], to: 2, byHand: true)
        XCTAssertEqual(titles(browser), "abdc")
        XCTAssertFalse(t[3].everywhere)
    }

    func testAFavouriteIsNotCarriedOutOfThem() {
        for on in [true, false] {
            let (browser, _, t) = favourites(on: on)
            XCTAssertEqual(browser.pinPlace(t[0], at: 3), 1)
            browser.moveDisplayedTab(t[0], to: 3, byHand: true)
            XCTAssertEqual(titles(browser), "bacd")
            XCTAssertTrue(t[0].everywhere)
            for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
        }
    }

    func testWithFavoritesOffASquareStopsAtTheSharedOnes() {
        let (browser, _, t) = favourites(on: false)
        XCTAssertEqual(browser.pinPlace(t[3], at: 0), 2)
        browser.moveDisplayedTab(t[3], to: 0, byHand: true)
        XCTAssertEqual(titles(browser), "abdc")
        XCTAssertFalse(t[3].everywhere)
    }

    /// Not a drag that showed it there: an extension's tabs.move, the keys.
    func testOnlyADragSharesAPin() {
        let (browser, _, t) = favourites(on: true)
        browser.moveDisplayedTab(t[3], to: 0)
        XCTAssertEqual(titles(browser), "abdc")
        XCTAssertFalse(t[3].everywhere)
    }

    func testARowDraggedIntoTheFavouritesIsUndoneWhole() {
        let (browser, _, t) = favourites(on: true)
        let row = pages(["e"], in: browser)[0]
        browser.pin(row, listed: true)
        XCTAssertEqual(browser.pinSlot(row, listed: false, proposed: 1), 1, "shown where it lands")
        XCTAssertEqual(browser.pinSlot(row, listed: false, proposed: 4), 2, "no further than the last favourite")
        XCTAssertTrue(browser.pinDropped(row, listed: false, at: 1))
        XCTAssertEqual(titles(browser), "aebcd")
        XCTAssertTrue(row.everywhere)
        browser.undoMove()
        XCTAssertEqual(titles(browser), "abcde")
        XCTAssertTrue(row.listed)
        XCTAssertFalse(row.everywhere)
        XCTAssertTrue(t[0].everywhere && t[1].everywhere)
    }

    /// Among the rows and their folders: the space's own stay below those
    /// every space shows, and the place shown says so.
    func testARowsPlaceIsBelowTheSharedRows() {
        let browser = makeBrowser()
        browser.prefs.usesSpaces = true
        browser.prefs.sharesPins = true
        let t = pages(["a", "b", "c"], in: browser)
        for tab in t { browser.pin(tab, listed: true) }
        browser.shareEverywhere(t[0])
        browser.newPinFolder(named: "Work", holding: t[2], rename: false)
        let last = PinTree.Place(folder: nil, anchor: t[0].id, after: true)
        XCTAssertEqual(browser.holding(PinTree.Place(folder: nil, anchor: t[0].id), for: t[1]), last)
        XCTAssertEqual(browser.holding(last, for: t[1]), last)
        let inside = PinTree.Place(folder: browser.pinFolders[0].id, anchor: t[2].id)
        XCTAssertEqual(browser.holding(inside, for: t[1]), inside)
        XCTAssertNil(browser.holding(inside, for: t[0]), "no other shared row to go beside")
    }

    // MARK: -

    private func titles(_ browser: Browser) -> String { titles(browser.tabs) }
    private func titles(_ row: [Tab]) -> String { row.filter { $0.pin != nil }.map(\.title).joined() }

    private func pages(_ words: [String], in browser: Browser) -> [Tab] {
        words.map { word in
            if browser.tabs.last?.isBlank == false || browser.tabs.last?.pin != nil { browser.newTab() }
            let tab = browser.tabs.last!
            tab.restore(url: URL(string: "https://\(word).example/")!, title: word)
            return tab
        }
    }

    /// Four squares, a and b every space's, c and d this space's own, and a
    /// second space.
    private func favourites(on: Bool) -> (Browser, UUID, [Tab]) {
        let browser = makeBrowser()
        let prefs = browser.prefs
        prefs.usesSpaces = true
        prefs.sharesPins = true
        prefs.favorites = on
        let space = Space(id: UUID(), name: "Second", colour: 1, sharesSignIns: true)
        Spaces.known[space.id] = space
        browser.spaces.append(space)
        extraSpaces.append(space.id)
        let t = pages(["a", "b", "c", "d"], in: browser)
        for tab in t {
            browser.pin(tab)
            browser.setListed(tab, false)
        }
        browser.shareEverywhere(t[0])
        browser.shareEverywhere(t[1])
        XCTAssertEqual(titles(browser), "abcd")
        return (browser, space.id, t)
    }

    private func makeBrowser() -> Browser {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let saved = (prefs.usesSpaces, prefs.listsPins, prefs.pinFolders, prefs.favorites, prefs.sharesPins,
                     prefs.defaultSidebar, prefs.usesTabGroups, prefs.splitView)
        if restorePreferences == nil {
            restorePreferences = {
                (prefs.usesSpaces, prefs.listsPins, prefs.pinFolders, prefs.favorites, prefs.sharesPins,
                 prefs.defaultSidebar, prefs.usesTabGroups, prefs.splitView) = saved
            }
        }
        prefs.usesSpaces = false
        prefs.listsPins = true
        prefs.pinFolders = true
        prefs.favorites = false
        prefs.usesTabGroups = false
        prefs.splitView = false
        let browser = Browser(record: WindowRecord())
        browser.sidebar = true
        browsers.append(browser)
        return browser
    }
}
