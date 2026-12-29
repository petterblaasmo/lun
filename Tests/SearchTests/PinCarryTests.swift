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
