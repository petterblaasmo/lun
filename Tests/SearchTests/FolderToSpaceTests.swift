import AppKit
import XCTest
@testable import Search

/// #1471: a pinned folder's menu › Move Folder to Space takes the folder,
/// the folders inside it and their pins into another space, where it is
/// the same folder, at the top of the rows after that space's own; a pin
/// that can't go stays at the top of the rows here, and the page on screen
/// goes with the folder.
@MainActor
final class FolderToSpaceTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testTheFolderGoesWholeWithItsPinsInOrder() {
        withTwoSpaces { browser, other in
            let (a, b, c, stay) = (tab("a", in: browser), tab("b", in: browser), tab("c", in: browser),
                                   tab("stay", in: browser))
            browser.showRow([a, b, c, stay], active: stay.id)
            for pin in [a, b, c] { browser.pin(pin, listed: true) }
            guard let outer = browser.newPinFolder(named: "Work", holding: a, rename: false),
                  let inner = browser.newPinFolder(named: "Inner", in: outer, rename: false)
            else { return XCTFail("no folders made") }
            browser.movePin(b, into: outer)
            browser.movePin(c, into: inner)
            browser.setPinFolderFolded(outer, true)
            // A folder of that space's own, which it lands after.
            PinFolders.set(other, [PinFolder(id: UUID(), name: "Theirs")], from: nil)
            browser.select(b)
            let order = browser.listedPins.map(\.id)
            let folderOf = Dictionary(uniqueKeysWithValues: [a, b, c].map { ($0.id, $0.pinFolder) })

            browser.move(pinFolder: outer, toSpace: other)

            XCTAssertTrue(browser.pinFolders.isEmpty, "both folders left this space")
            XCTAssertFalse(browser.tabs.contains { [a.id, b.id, c.id].contains($0.id) }, "and their pins")
            XCTAssertEqual(browser.activeID, stay.id, "the page that stays comes to the front")
            let there = PinFolders.folders(other)
            XCTAssertEqual(there.map(\.name), ["Theirs", "Work", "Inner"], "after that space's own")
            XCTAssertEqual(there.first { $0.id == outer }?.parent, nil, "at the top")
            XCTAssertEqual(there.first { $0.id == outer }?.collapsed, true, "folded as it was")
            XCTAssertEqual(there.first { $0.id == inner }?.parent, outer, "the inner one still inside")
            let row = browser.parked[other]?.tabs.filter { $0.pin != nil } ?? []
            XCTAssertEqual(row.map(\.id), order, "its pins, in their order")
            XCTAssertEqual(row.map(\.pinFolder), order.map { folderOf[$0] ?? nil })
            XCTAssertEqual(Set(row.compactMap(\.pinFolder)), [outer, inner])
            let saved = Pins.defs(other).filter { $0.listed == true }
            XCTAssertEqual(saved.map(\.folder), order.map { folderOf[$0] ?? nil }, "pins.json has them in their folders")
        }
    }

    func testAnEmptyFolderGoesToo() {
        withTwoSpaces { browser, other in
            let stay = tab("stay", in: browser)
            browser.showRow([stay], active: stay.id)
            guard let made = browser.newPinFolder(named: "Empty", rename: false) else { return XCTFail("no folder") }
            browser.move(pinFolder: made, toSpace: other)
            XCTAssertTrue(browser.pinFolders.isEmpty)
            XCTAssertEqual(PinFolders.folders(other).map(\.name), ["Empty"])
        }
    }

    func testNotToItsOwnSpaceNorWithoutSpaces() {
        withTwoSpaces { browser, other in
            let stay = tab("stay", in: browser)
            browser.showRow([stay], active: stay.id)
            guard let made = browser.newPinFolder(named: "Here", rename: false) else { return XCTFail("no folder") }
            XCTAssertFalse(browser.takesPinFolderToSpace(made, browser.spaceID))
            XCTAssertTrue(browser.takesPinFolderToSpace(made, other))
            browser.prefs.usesSpaces = false
            XCTAssertFalse(browser.takesPinFolderToSpace(made, other))
            browser.move(pinFolder: made, toSpace: other)
            XCTAssertEqual(browser.pinFolders.map(\.name), ["Here"], "spaces off: it stays")
        }
    }

    private func tab(_ name: String, in browser: Browser) -> Tab {
        let tab = Tab(configuration: Web.configuration(space: browser.spaceID))
        tab.restore(url: URL(string: "about:blank#\(name)")!, title: name)
        return tab
    }

    private func withTwoSpaces(_ body: (Browser, UUID) -> Void) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        browser.leaveFiles()
        let (usesSpaces, listsPins, pinFolders, sidebar) = (browser.prefs.usesSpaces, browser.prefs.listsPins,
                                                             browser.prefs.pinFolders, browser.prefs.defaultSidebar)
        // The pinned rows, and so their folders, are only in the side column:
        // the runner's own default may be the strip across the top.
        browser.prefs.defaultSidebar = true
        browser.prefs.usesSpaces = true
        browser.prefs.listsPins = true
        browser.prefs.pinFolders = true
        let other = Space(id: UUID(), name: "Other", colour: 1, sharesSignIns: true)
        Spaces.known[other.id] = other
        browser.spaces.append(other)
        browser.parked[other.id] = Parked(tabs: [], active: nil)
        let here = browser.spaceID
        defer {
            for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
            browser.closeAll()
            browser.parked[other.id] = nil
            Spaces.known[other.id] = nil
            PinFolders.forget(other.id)
            PinFolders.forget(here)
            Pins.forget(other.id)
            browser.prefs.usesSpaces = usesSpaces
            browser.prefs.listsPins = listsPins
            browser.prefs.pinFolders = pinFolders
            browser.prefs.defaultSidebar = sidebar
        }
        body(browser, other.id)
    }
}
