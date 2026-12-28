import AppKit
import XCTest
@testable import Search

/// Where a folder stands among the pins is written down by the pins' own ids
/// (PinFolder.pinsAbove), which a second window, the next launch and another
/// Mac know. By the tabs' ids, new in each of those, every folder was drawn
/// above every pin there (Tests/pin_folder_places.py has the app itself).
@MainActor
final class PinFolderPlacesTests: XCTestCase {
    private var browsers: [Browser] = []
    private var other: UUID?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for browser in browsers {
            PinFolders.forget(browser.spaceID)
            for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
            if let other { browser.parked[other] = nil }
            browser.closeAll()
        }
        if let other {
            Spaces.known[other] = nil
            Pins.forget(other)
        }
        Browser.lastMove = nil
        browsers.removeAll()
        other = nil
        try await Task.sleep(for: .milliseconds(200))
        try await super.tearDown()
    }

    func testASecondWindowHasTheFolderWhereThisOneHas() throws {
        let (browser, pins) = makeBrowser()
        let work = try XCTUnwrap(browser.newPinFolder(named: "Work", holding: pins[3], rename: false))
        browser.movePinFolder(work, to: PinTree.FolderPlace(parent: nil, anchor: pins[1].id, after: true))
        let placed = ["one", "two", "Work/", "  four", "three"]
        XCTAssertEqual(drawn(browser), placed)
        XCTAssertEqual(above(work), [pins[0].pinID, pins[1].pinID])

        let second = Browser(record: WindowRecord())
        browsers.append(second)
        XCTAssertEqual(drawn(second), placed)
        XCTAssertTrue(Set(second.listedPins.map(\.id)).isDisjoint(with: pins.map(\.id)), "tabs of its own for the same pins")

        // Moved there, beside that window's own tab: here too.
        second.movePinFolder(work, to: PinTree.FolderPlace(parent: nil, anchor: second.listedPins[0].id, after: true))
        let moved = ["one", "Work/", "  four", "two", "three"]
        XCTAssertEqual(drawn(second), moved)
        XCTAssertEqual(drawn(browser), moved)
        XCTAssertEqual(above(work), [pins[0].pinID])
    }

    /// The places written before were by tabs long gone: the folder is above
    /// the pins, as it was drawn then, and nothing is written for it until
    /// something moves.
    func testIdsNoPinHasAreLeftOut() throws {
        let (browser, pins) = makeBrowser()
        let work = try XCTUnwrap(browser.newPinFolder(named: "Work", holding: pins[3], rename: false))
        let gone = [UUID(), UUID()]
        var folders = browser.pinFolders
        folders[0].pinsAbove = gone
        PinFolders.set(browser.spaceID, folders, from: nil)
        XCTAssertEqual(drawn(browser), ["Work/", "  four", "one", "two", "three"])
        XCTAssertEqual(above(work), gone)

        folders[0].pinsAbove = gone + [try XCTUnwrap(pins[0].pinID)]
        PinFolders.set(browser.spaceID, folders, from: nil)
        XCTAssertEqual(drawn(browser), ["one", "Work/", "  four", "two", "three"], "one it knows is enough")

        browser.movePin(pins[2], to: PinTree.Place(folder: nil, anchor: work))
        XCTAssertEqual(drawn(browser), ["one", "three", "Work/", "  four", "two"])
        XCTAssertEqual(above(work), [pins[0].pinID, pins[2].pinID], "and a move leaves the others out")
    }

    func testUndoPutsAPinBackOnItsSideOfTheFolder() throws {
        let (browser, pins) = makeBrowser()
        let work = try XCTUnwrap(browser.newPinFolder(named: "Work", holding: pins[3], rename: false))
        browser.movePinFolder(work, to: PinTree.FolderPlace(parent: nil, anchor: pins[1].id, after: true))
        let before = drawn(browser)
        browser.movePin(pins[0], into: work)
        XCTAssertEqual(drawn(browser), ["two", "Work/", "  four", "  one", "three"])
        browser.undoMove()
        XCTAssertEqual(drawn(browser), before)
        XCTAssertEqual(above(work), [pins[0].pinID, pins[1].pinID])
    }

    func testAFolderInAFolderKeepsItsPlaceInAnotherSpace() throws {
        let (browser, pins) = makeBrowser(spaces: true)
        let space = Space(id: UUID(), name: "Other", colour: 1, sharesSignIns: true)
        other = space.id
        Spaces.known[space.id] = space
        browser.spaces.append(space)
        browser.parked[space.id] = Parked(tabs: [], active: nil)
        let work = try XCTUnwrap(browser.newPinFolder(named: "Work", holding: pins[0], rename: false))
        browser.movePin(pins[1], into: work)
        let inner = try XCTUnwrap(browser.newPinFolder(named: "Inner", in: work, rename: false))
        browser.movePin(pins[2], into: inner)
        browser.movePinFolder(inner, to: PinTree.FolderPlace(parent: work, anchor: pins[0].id, after: true))
        let whole = ["Work/", "  one", "  Inner/", "    three", "  two"]
        XCTAssertEqual(drawn(browser), whole + ["four"])

        browser.move(pinFolder: work, toSpace: space.id)
        XCTAssertEqual(drawn(browser), ["four"])
        let row = browser.parked[space.id]?.tabs.filter { $0.pin != nil && $0.listed } ?? []
        XCTAssertEqual(says(Browser.pinRowLines(row, folders: PinFolders.folders(space.id), showing: nil)), whole)
    }

    /// A pin every space shows, one with no id of its own yet, and two that
    /// were given the same one: each is drawn once, and the row keeps them all.
    func testEveryRowIsDrawnOnce() {
        let shared = pin("shared", id: UUID()), own = pin("own", id: UUID()), new = pin("new", id: nil)
        let twin = pin("twin", id: own.pinID), last = pin("last", id: UUID())
        shared.everywhere = true
        let folder = PinFolder(id: UUID(), name: "Work", pinsAbove: [shared.pinID!, own.pinID!])
        last.pinFolder = folder.id
        let row = [shared, own, new, twin, last]
        XCTAssertEqual(says(Browser.pinRowLines(row, folders: [folder], showing: nil)),
                       ["shared", "own", "Work/", "  last", "new", "twin"])
        XCTAssertEqual(Browser.arrangedPins(row, folders: [folder]).map(\.title), ["shared", "own", "last", "new", "twin"])
        for tab in row { tab.close() }
    }

    // MARK: - helpers

    private func drawn(_ browser: Browser) -> [String] { says(browser.pinRowLines()) }

    private func says(_ lines: [PinRowLine]) -> [String] {
        lines.map { line in
            switch line {
            case .folder(let folder, let depth): String(repeating: "  ", count: depth) + folder.name + "/"
            case .pin(let tab, let depth): String(repeating: "  ", count: depth) + tab.title
            case .item(let item, _, let depth): String(repeating: "  ", count: depth) + item.title
            }
        }
    }

    private func above(_ folder: UUID) -> [UUID?]? {
        PinFolders.folders(browsers[0].spaceID).first { $0.id == folder }?.pinsAbove
    }

    private func pin(_ title: String, id: UUID?) -> Search.Tab {
        let tab = Search.Tab()
        tab.restore(url: URL(string: "https://\(title).example/")!, title: title)
        (tab.pin, tab.pinID, tab.listed) = ("•", id, true)
        return tab
    }

    /// A window with four pinned rows, asleep, and an empty tab in front.
    /// The settings are put back before the next test (TestWorld.reset).
    private func makeBrowser(spaces: Bool = false) -> (Browser, [Search.Tab]) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.prefs.defaultSidebar = true
        browser.prefs.listsPins = true
        browser.prefs.pinFolders = true
        browser.prefs.sharesPins = false
        browser.prefs.usesSpaces = spaces
        let pins = ["one", "two", "three", "four"].map { word in
            let tab = Search.Tab(configuration: Web.configuration(space: browser.spaceID))
            tab.restore(url: URL(string: "https://\(word).example/")!, title: word)
            return tab
        }
        browser.showRow(pins, active: nil, blank: true)
        for tab in pins { browser.pin(tab, listed: true) }
        XCTAssertEqual(browser.listedPins.map(\.title), ["one", "two", "three", "four"])
        return (browser, pins)
    }
}
