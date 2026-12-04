import AppKit
import SwiftUI
import XCTest
@testable import Search

/// A tab dragged onto the pins, and a pin dragged out among the tabs, with
/// the column's own gestures: the column is hosted in a borderless window
/// far off every screen (as SidebarPressTests does), never activated, and
/// the mouse events go to that window alone.
@MainActor
final class PinDragTests: XCTestCase {
    private var browsers: [Browser] = []
    private var windows: [NSWindow] = []
    private var restorePreferences: (() -> Void)?
    private var activationPolicy: NSApplication.ActivationPolicy?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    /// This run's world is its own (by pid): gone with it.
    override class func tearDown() {
        if let world = Store.world, world.hasPrefix("pin-drag-") {
            try? FileManager.default.removeItem(at: Store.folder)
            UserDefaults.standard.removePersistentDomain(forName: "com.lunbrowser.lun.test.\(world)")
        }
        super.tearDown()
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        // Pins are kept for the space in every window (Pins.swift): put
        // down, or the next test's window would hold them too.
        for browser in browsers {
            browser.cancelTabEdit()
            for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
            browser.closeAll()
        }
        restorePreferences?()
        if let activationPolicy { NSApp.setActivationPolicy(activationPolicy) }
        windows.removeAll()
        browsers.removeAll()
        try await Task.sleep(for: .milliseconds(250))
        try await super.tearDown()
    }

    // MARK: - the pure parts

    func testZones() {
        XCTAssertEqual(PinDrop.zone(CGPoint(x: 50, y: 10), width: 212, gridBottom: 34, listed: nil), .squares)
        XCTAssertEqual(PinDrop.zone(CGPoint(x: 50, y: 38), width: 212, gridBottom: 34, listed: nil), .squares, "the upper half of the margin is the grid's")
        XCTAssertEqual(PinDrop.zone(CGPoint(x: 50, y: 41), width: 212, gridBottom: 34, listed: nil), .loose)
        XCTAssertEqual(PinDrop.zone(CGPoint(x: 50, y: -20), width: 212, gridBottom: nil, listed: nil), .squares, "no pins: above the rows makes the first")
        XCTAssertEqual(PinDrop.zone(CGPoint(x: 50, y: 5), width: 212, gridBottom: nil, listed: nil), .loose)
        XCTAssertEqual(PinDrop.zone(CGPoint(x: 50, y: 60), width: 212, gridBottom: 34,
                                    listed: CGRect(x: 0, y: 44, width: 212, height: 58)), .listed)
        XCTAssertEqual(PinDrop.zone(CGPoint(x: 400, y: 10), width: 212, gridBottom: 34, listed: nil), .none, "over the page: not the column")
    }

    func testRowSlots() {
        let rows: [CGFloat] = [28, 28, 28]
        XCTAssertEqual(PinDrop.rowSlot(y: 5, heights: rows, gap: 2, ghost: nil), 0)
        XCTAssertEqual(PinDrop.rowSlot(y: 20, heights: rows, gap: 2, ghost: nil), 1)
        XCTAssertEqual(PinDrop.rowSlot(y: 200, heights: rows, gap: 2, ghost: nil), 3)
        // A line open at 1: anywhere on it keeps it, and the rows after it
        // are where they now are.
        XCTAssertEqual(PinDrop.rowSlot(y: 31, heights: rows, gap: 2, ghost: (1, 28)), 1)
        XCTAssertEqual(PinDrop.rowSlot(y: 57, heights: rows, gap: 2, ghost: (1, 28)), 1)
        XCTAssertEqual(PinDrop.rowSlot(y: 70, heights: rows, gap: 2, ghost: (1, 28)), 1, "upper half of the row now under it")
        XCTAssertEqual(PinDrop.rowSlot(y: 80, heights: rows, gap: 2, ghost: (1, 28)), 2)
    }

    func testGridSlots() {
        let cells = (0..<3).map { CGRect(x: CGFloat($0) * 70, y: 0, width: 66, height: 34) }
        XCTAssertEqual(PinDrop.gridSlot(CGPoint(x: 10, y: 17), cells: cells), 0)
        XCTAssertEqual(PinDrop.gridSlot(CGPoint(x: 100, y: 17), cells: cells), 1)
        XCTAssertEqual(PinDrop.gridSlot(CGPoint(x: 300, y: 60), cells: cells), 2)
    }

    func testPinSlotKeepsSharedPinsAhead() {
        let browser = makeBrowser(count: 4)
        let t = browser.tabs
        browser.pin(t[0]); browser.pin(t[1])
        t[0].everywhere = true
        browser.prefs.usesSpaces = true
        browser.prefs.sharesPins = true
        XCTAssertEqual(browser.pinSlot(t[2], listed: false, proposed: 0), 1, "after the one every space shows")
        XCTAssertEqual(browser.pinSlot(t[2], listed: false, proposed: 9), 2)
        browser.prefs.sharesPins = false
        XCTAssertEqual(browser.pinSlot(t[2], listed: false, proposed: 0), 0)
    }

    // MARK: - the model, as the drop calls it

    func testDroppedOnThePinsPinsInPlaceAndKeepsThePage() {
        let browser = makeBrowser(count: 5)
        let t = browser.tabs
        browser.pin(t[0]); browser.pin(t[1])
        let page = t[3].built
        XCTAssertTrue(browser.pinDropped(t[3], listed: false, at: 1))
        XCTAssertEqual(browser.tabs.map(\.id), [t[0], t[3], t[1], t[2], t[4]].map(\.id))
        XCTAssertNotNil(t[3].pin)
        XCTAssertTrue(t[3].built === page, "the same web view, not a reload")
        XCTAssertTrue(browser.unpinDropped(t[0], at: 1))
        XCTAssertEqual(browser.tabs.map(\.id), [t[3], t[1], t[2], t[0], t[4]].map(\.id))
        XCTAssertNil(t[0].pin)
        XCTAssertNil(t[0].home)
    }

    func testAPairIsPinnedWholeByADrag() {
        let browser = makeBrowser(count: 4)
        let t = browser.tabs
        browser.prefs.splitView = true
        browser.pair(t[2], with: t[1], onLeft: false)
        XCTAssertTrue(browser.pinsByDrag(t[2]))
        XCTAssertFalse(browser.pinDropped(t[2], listed: false, at: 0), "never into the squares")
        XCTAssertNil(t[2].pin)
        XCTAssertTrue(browser.pinDropped(t[2], listed: true, at: 0))
        XCTAssertNotNil(t[1].pin)
        XCTAssertNotNil(t[2].pin)
        XCTAssertTrue(t[1].listed && t[2].listed, "rows, both")
        XCTAssertEqual(browser.tabs.prefix(2).map(\.id), [t[1].id, t[2].id], "the split lands whole, in its order")
        XCTAssertEqual(browser.pinnedPair(of: t[1])?.tabs, [t[1].id, t[2].id], "the pair stays a pair")
    }

    // MARK: - the real gestures

    func testRowDraggedOntoTheGridBecomesAPinWhereItWasLetGo() async throws {
        let browser = makeBrowser(count: 5)
        let t = browser.tabs
        browser.pin(t[0]); browser.pin(t[1])
        // On screen first, so its page is made before the drag, as a tab
        // you pick up is selected by the press that picks it up.
        browser.select(t[3])
        let window = makeWindow(browser)
        try await settle()
        let page = t[3].built
        XCTAssertNotNil(page)
        // The rows start under the grid: 32 + 16.
        let start = point(x: 70, y: Shared.prefs.defaultLayout.strip + 48 + 16 + 34, in: window)
        // Between the two squares: the middle of three places.
        let room = browser.prefs.sideWidth - 2 * Metrics.sideInset
        let middle = Metrics.sideInset + room / 2
        try await drag(from: start, through: [
            point(x: 70, y: Shared.prefs.defaultLayout.strip + 48, in: window),
            point(x: middle, y: Shared.prefs.defaultLayout.strip + 30, in: window),
            point(x: middle, y: Shared.prefs.defaultLayout.strip + 16, in: window),
        ], in: window)
        XCTAssertEqual(browser.tabs.map(\.id), [t[0], t[3], t[1], t[2], t[4]].map(\.id))
        XCTAssertNotNil(t[3].pin, "pinned")
        XCTAssertFalse(t[3].listed)
        XCTAssertTrue(t[3].built === page, "the same web view")
    }

    func testPinDraggedAmongTheRowsBecomesATabThere() async throws {
        let browser = makeBrowser(count: 5)
        let t = browser.tabs
        browser.pin(t[0]); browser.pin(t[1])
        try await wake(t[0], then: t[2], in: browser)
        let window = makeWindow(browser)
        try await settle()
        let room = browser.prefs.sideWidth - 2 * Metrics.sideInset
        let start = point(x: Metrics.sideInset + room / 6, y: Shared.prefs.defaultLayout.strip + 16, in: window)
        // Into the upper half of the second row (t[3]), as the rows stand
        // once a line has opened for it above the first: 34 lower.
        try await drag(from: start, through: [
            point(x: Metrics.sideInset + room / 6, y: Shared.prefs.defaultLayout.strip + 40, in: window),
            point(x: 80, y: Shared.prefs.defaultLayout.strip + 48 + 34 + 34 + 4, in: window),
            point(x: 80, y: Shared.prefs.defaultLayout.strip + 48 + 34 + 34 + 4, in: window),
        ], in: window)
        XCTAssertNil(t[0].pin, "unpinned")
        XCTAssertEqual(browser.tabs.map(\.id), [t[1], t[2], t[0], t[3], t[4]].map(\.id))
    }

    func testDropsWhileTheRowsScroll() async throws {
        // More rows than the window holds: they scroll, under the grid.
        let browser = makeBrowser(count: 20)
        let t = browser.tabs
        browser.pin(t[0]); browser.pin(t[1])
        try await wake(t[0], then: t[2], in: browser)
        let window = makeWindow(browser)
        try await settle()
        let room = browser.prefs.sideWidth - 2 * Metrics.sideInset
        try await drag(from: point(x: Metrics.sideInset + room / 6, y: Shared.prefs.defaultLayout.strip + 16, in: window), through: [
            point(x: Metrics.sideInset + room / 6, y: Shared.prefs.defaultLayout.strip + 40, in: window),
            point(x: 80, y: Shared.prefs.defaultLayout.strip + 48 + 34 + 34 + 4, in: window),
        ], in: window)
        XCTAssertNil(t[0].pin)
        XCTAssertEqual(browser.tabs.prefix(4).map(\.id), [t[1], t[2], t[0], t[3]].map(\.id))
        // And back up into the grid, first.
        try await drag(from: point(x: 70, y: Shared.prefs.defaultLayout.strip + 48 + 16 + 34, in: window), through: [
            point(x: 30, y: Shared.prefs.defaultLayout.strip + 30, in: window),
            point(x: 20, y: Shared.prefs.defaultLayout.strip + 16, in: window),
        ], in: window)
        XCTAssertEqual(browser.squarePins.map(\.id), [t[0], t[1]].map(\.id))
    }

    func testFirstPinMadeAboveTheRows() async throws {
        let browser = makeBrowser(count: 3)
        let t = browser.tabs
        let window = makeWindow(browser)
        try await settle()
        try await drag(from: point(x: 70, y: Shared.prefs.defaultLayout.strip + 16 + 34, in: window), through: [
            point(x: 70, y: Shared.prefs.defaultLayout.strip + 4, in: window),
            point(x: 70, y: Shared.prefs.defaultLayout.strip - 12, in: window),
            point(x: 70, y: Shared.prefs.defaultLayout.strip + 10, in: window),
        ], in: window)
        XCTAssertNotNil(t[1].pin)
        XCTAssertEqual(browser.tabs.first?.id, t[1].id)
    }

    func testReorderingStaysWithinEachBlock() async throws {
        let browser = makeBrowser(count: 5)
        let t = browser.tabs
        browser.pin(t[0]); browser.pin(t[1])
        browser.select(t[2])
        let window = makeWindow(browser)
        try await settle()
        // A row carried down its own list.
        try await drag(from: point(x: 70, y: Shared.prefs.defaultLayout.strip + 48 + 16, in: window), through: [
            point(x: 70, y: Shared.prefs.defaultLayout.strip + 48 + 16 + 34, in: window),
            point(x: 70, y: Shared.prefs.defaultLayout.strip + 48 + 16 + 70, in: window),
        ], in: window)
        XCTAssertEqual(browser.tabs.map(\.id), [t[0], t[1], t[3], t[4], t[2]].map(\.id))
        XCTAssertEqual(browser.pinnedCount, 2)
        // A square carried along the grid.
        let room = browser.prefs.sideWidth - 2 * Metrics.sideInset
        try await drag(from: point(x: Metrics.sideInset + room / 6, y: Shared.prefs.defaultLayout.strip + 16, in: window), through: [
            point(x: Metrics.sideInset + room / 2, y: Shared.prefs.defaultLayout.strip + 16, in: window),
            point(x: Metrics.sideInset + room / 2 + 4, y: Shared.prefs.defaultLayout.strip + 16, in: window),
        ], in: window)
        XCTAssertEqual(browser.tabs.prefix(2).map(\.id), [t[1], t[0]].map(\.id))
        XCTAssertEqual(browser.pinnedCount, 2)
    }

    /// #1406: among pin folders, a row carried down onto the lower half of
    /// the row under it went nowhere (carried up, it moved). The carried
    /// row, drawn under the hand, was found there first.
    func testPinnedRowCarriedDownAmongFolders() async throws {
        let prefs = Shared.prefs
        let hadFolders = prefs.pinFolders
        defer { prefs.pinFolders = hadFolders }
        for (over, expected) in [(CGFloat(-6), [0, 1, 2]), (4, [0, 2, 1]), (12, [0, 2, 1])] {
            let browser = makeBrowser(count: 4, rows: true)
            prefs.pinFolders = true
            let t = browser.tabs
            for tab in t.prefix(3) { browser.pin(tab, listed: true) }
            browser.newPinFolder(named: "Kept", holding: t[0], rename: false)
            browser.select(t[3])
            let window = makeWindow(browser)
            try await settle()
            XCTAssertTrue(browser.showsPinFolderRows)
            // The folder, its pin, then the two rows at the top: the second
            // carried onto the last, `over` from its middle.
            let from = try XCTUnwrap(SideBar.drawnPinFrames[t[1].id])
            let onto = try XCTUnwrap(SideBar.drawnPinFrames[t[2].id])
            let end = onto.midY + over
            var through: [NSPoint] = []
            var y = from.midY
            while y < end { y = min(end, y + 6); through.append(point(x: 70, y: Shared.prefs.defaultLayout.strip + y, in: window)) }
            try await drag(from: point(x: 70, y: Shared.prefs.defaultLayout.strip + from.midY, in: window), through: through, in: window)
            let order = browser.listedPins.map { pin in t.firstIndex { $0 === pin } ?? -1 }
            XCTAssertEqual(order, expected, "let go \(over) from the last row's middle")
            for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
            for folder in browser.pinFolders { browser.deletePinFolder(folder.id) }
            window.contentView = nil
            window.close()
        }
    }

    func testRowDraggedOntoThePinnedRows() async throws {
        let browser = makeBrowser(count: 5, rows: true)
        let t = browser.tabs
        browser.pin(t[0]); browser.pin(t[1], listed: true)
        browser.select(t[2])
        let window = makeWindow(browser)
        try await settle()
        // Grid 32 + 16; the pinned row 32 + 2 under it; the line 18 + 2; the rows.
        let rowsTop = Shared.prefs.defaultLayout.strip + 48 + 34 + 20
        try await drag(from: point(x: 70, y: rowsTop + 16 + 34, in: window), through: [
            point(x: 70, y: rowsTop, in: window),
            point(x: 70, y: Shared.prefs.defaultLayout.strip + 48 + 20, in: window),
            point(x: 70, y: Shared.prefs.defaultLayout.strip + 48 + 22, in: window),
        ], in: window)
        XCTAssertNotNil(t[3].pin)
        XCTAssertTrue(t[3].listed, "a pinned row")
        XCTAssertEqual(browser.listedPins.map(\.id), [t[1], t[3]].map(\.id))
        // And that pinned row carried up into the grid: a square, first.
        try await drag(from: point(x: 70, y: Shared.prefs.defaultLayout.strip + 48 + 30 + 14, in: window), through: [
            point(x: 40, y: Shared.prefs.defaultLayout.strip + 30, in: window),
            point(x: 20, y: Shared.prefs.defaultLayout.strip + 16, in: window),
        ], in: window)
        XCTAssertFalse(t[3].listed)
        XCTAssertEqual(browser.squarePins.map(\.id), [t[3], t[0]].map(\.id))
    }

    /// Pinned rows on and none yet, nor a pin folder: the band under the
    /// squares takes a carried tab, and it is the first row.
    func testFirstPinnedRowMadeWithNoneYet() async throws {
        let browser = makeBrowser(count: 4, rows: true)
        let t = browser.tabs
        browser.pin(t[0])
        browser.select(t[1])
        let window = makeWindow(browser)
        try await settle()
        XCTAssertTrue(browser.listedPins.isEmpty)
        XCTAssertFalse(browser.showsPinFolderRows, "no folder either: the rows' block has no height")
        // Grid 34 + 10; no pinned row; the line 18 + 2; the rows.
        let rowsTop = Shared.prefs.defaultLayout.strip + 44
        try await drag(from: point(x: 70, y: rowsTop + 20 + 30 + 14, in: window), through: [
            point(x: 70, y: rowsTop + 20, in: window),
            point(x: 70, y: rowsTop + 4, in: window),
            point(x: 70, y: rowsTop + 3, in: window),
        ], in: window)
        XCTAssertNotNil(t[2].pin)
        XCTAssertTrue(t[2].listed, "a pinned row, the first")
        XCTAssertEqual(browser.listedPins.map(\.id), [t[2].id])
        XCTAssertEqual(browser.squarePins.map(\.id), [t[0].id])
    }

    /// A tab carried up from the tabs into the pinned rows stays under the
    /// hand, drawn once, and the pinned rows open by one row however far up
    /// it goes. Held above its own rows, it was laid out there: the rows
    /// grew to hold it, it stayed under the pinned rows beside the place
    /// opened for it, and the gap under it grew with the hand.
    func testRowCarriedIntoThePinnedRowsStaysUnderTheHand() async throws {
        let browser = makeBrowser(count: 5, rows: true)
        let t = browser.tabs
        browser.pin(t[0], listed: true); browser.pin(t[1], listed: true)
        browser.select(t[3])
        let window = makeWindow(browser)
        try await settle()
        let row = try XCTUnwrap(SideBar.liveRows[t[3].id], "the carried row is drawn")
        let rows = try XCTUnwrap(SideBar.drawnRows)
        let step = row.height + 2
        let start = point(x: 70, y: row.midY, in: window)
        // Past the line and the first tab, into the pinned rows, then up
        // over the first of them.
        let heights = [row.midY - 2 * step - 20, row.midY - 3 * step - 20]
        var last = try await carry(from: start, through: [point(x: 70, y: heights[0], in: window)], in: window)
        try await Task.sleep(for: .milliseconds(300))
        for (index, y) in heights.enumerated() {
            if index > 0 {
                last = try await carry(from: last, through: [point(x: 70, y: y, in: window)], in: window, pressed: true)
                try await Task.sleep(for: .milliseconds(300))
            }
            // A hand never rests quite still. The place opening among the
            // pins moves the tabs down as it grows, and the last move came
            // before it was done: the row is where the next move puts it.
            try await send(.leftMouseDragged, at: last, in: window)
            try await Task.sleep(for: .milliseconds(100))
            let held = try XCTUnwrap(SideBar.liveRows[t[3].id])
            let now = try XCTUnwrap(SideBar.drawnRows)
            XCTAssertEqual(held.midY, y, accuracy: 2, "carried \(index): the row is under the hand")
            XCTAssertEqual(now.height, rows.height, accuracy: 1, "carried \(index): the tabs' block keeps its height")
            XCTAssertEqual(now.minY - rows.minY, step, accuracy: 1, "carried \(index): the pinned rows open by one row")
        }
        try await send(.leftMouseUp, at: last, in: window)
        try await settle()
        XCTAssertTrue(t[3].listed, "a pinned row")
        XCTAssertEqual(browser.listedPins.map(\.id), [t[0], t[3], t[1]].map(\.id))
        XCTAssertEqual(try XCTUnwrap(SideBar.drawnRows).height, rows.height - step, accuracy: 1, "one tab fewer below")
    }

    /// The other way: a pinned row carried down among the tabs stays under
    /// the hand, and the tabs open by one row.
    func testPinnedRowCarriedIntoTheTabsStaysUnderTheHand() async throws {
        let browser = makeBrowser(count: 5, rows: true)
        let t = browser.tabs
        browser.pin(t[0], listed: true); browser.pin(t[1], listed: true)
        browser.select(t[1])
        let window = makeWindow(browser)
        try await settle()
        let row = try XCTUnwrap(SideBar.liveRows[t[1].id], "the carried row is drawn")
        let rows = try XCTUnwrap(SideBar.drawnRows)
        let step = row.height + 2
        let y = row.midY + 2 * step + 20
        let last = try await carry(from: point(x: 70, y: row.midY, in: window), through: [point(x: 70, y: y, in: window)], in: window)
        try await Task.sleep(for: .milliseconds(300))
        let held = try XCTUnwrap(SideBar.liveRows[t[1].id])
        XCTAssertEqual(held.midY, y, accuracy: 2, "the row is under the hand")
        XCTAssertEqual(try XCTUnwrap(SideBar.drawnRows).height, rows.height + step, accuracy: 1, "the tabs open by one row")
        try await send(.leftMouseUp, at: last, in: window)
        try await settle()
        XCTAssertNil(t[1].pin)
        XCTAssertEqual(browser.listedPins.map(\.id), [t[0].id])
    }

    func testAPairRowGetsNoPlaceInTheGrid() async throws {
        let browser = makeBrowser(count: 4)
        let t = browser.tabs
        browser.prefs.splitView = true
        browser.pin(t[0])
        browser.pair(t[2], with: t[1], onLeft: false)
        browser.select(t[3])
        let window = makeWindow(browser)
        try await settle()
        try await drag(from: point(x: 70, y: Shared.prefs.defaultLayout.strip + 48 + 16, in: window), through: [
            point(x: 70, y: Shared.prefs.defaultLayout.strip + 30, in: window),
            point(x: 70, y: Shared.prefs.defaultLayout.strip + 16, in: window),
        ], in: window)
        XCTAssertNil(t[1].pin)
        XCTAssertNil(t[2].pin)
        XCTAssertNotNil(browser.split(for: t[1]))
        XCTAssertEqual(browser.pinnedCount, 1)
    }

    // MARK: - onto a space's button (#684)

    func testTheSpaceButtonUnderThePoint() {
        let one = UUID(), two = UUID()
        let buttons = [one: CGRect(x: 80, y: 470, width: 26, height: 26),
                       two: CGRect(x: 108, y: 470, width: 26, height: 26)]
        XCTAssertEqual(PinDrop.space(at: CGPoint(x: 90, y: 480), buttons: buttons), one)
        XCTAssertEqual(PinDrop.space(at: CGPoint(x: 120, y: 490), buttons: buttons), two)
        XCTAssertNil(PinDrop.space(at: CGPoint(x: 107, y: 480), buttons: buttons), "the gap between two is neither's")
        XCTAssertNil(PinDrop.space(at: CGPoint(x: 90, y: 400), buttons: buttons), "above the foot")
    }

    func testLetGoOnASpaceMovesItAsMoveToSpaceDoes() throws {
        let browser = makeBrowser(count: 4)
        let (home, other) = twoSpaces(browser)
        defer { browser.deleteSpace(other) }
        let t = browser.tabs
        XCTAssertFalse(browser.takesToSpace(t[1], home), "not the space it is in")
        XCTAssertFalse(browser.takesToSpace(t[1], UUID()), "nor one this window hasn't")
        XCTAssertTrue(browser.takesToSpace(t[1], other))
        browser.drop(t[1], onSpace: other)
        XCTAssertFalse(browser.tabs.contains { $0 === t[1] }, "gone from here")
        // The new space has a tab of its own already.
        XCTAssertEqual(browser.parked[other]?.tabs.last?.id, t[1].id, "and there")
        // Picked with another: both go, the one not picked stays.
        browser.select(t[2])
        browser.extendTabSelection(to: t[3], modifiers: [.command])
        XCTAssertTrue(browser.isPickedAmongOthers(t[2]))
        browser.drop(t[2], onSpace: other)
        XCTAssertEqual(browser.tabs.map(\.id), [t[0].id])
        XCTAssertTrue(Set(browser.parked[other]?.tabs.map(\.id) ?? []).isSuperset(of: [t[1], t[2], t[3]].map(\.id)))
        // A pin every space shows is in the other space already.
        browser.newTab()
        let shared = try XCTUnwrap(browser.tabs.last)
        browser.pin(shared)
        shared.everywhere = true
        XCTAssertFalse(browser.takesToSpace(shared, other))
        browser.drop(shared, onSpace: other)
        XCTAssertTrue(browser.tabs.contains { $0 === shared })
    }

    func testTabCarriedOntoASpaceButtonMovesThere() async throws {
        let browser = makeBrowser(count: 4)
        let (_, other) = twoSpaces(browser)
        defer { browser.deleteSpace(other) }
        let t = browser.tabs
        browser.select(t[0])
        let window = makeWindow(browser)
        try await settle()
        let button = try spaceButton(other, in: window)
        // Held over the button a moment, then let go: the tab goes, and the
        // others keep their order here.
        try await drag(from: point(x: 70, y: Shared.prefs.defaultLayout.strip + 16 + 34 * 2, in: window), through: [
            NSPoint(x: button.x, y: button.y + 30), button, NSPoint(x: button.x + 1, y: button.y),
        ], in: window)
        XCTAssertEqual(browser.tabs.map(\.id), [t[0], t[1], t[3]].map(\.id))
        XCTAssertEqual(browser.parked[other]?.tabs.last?.id, t[2].id)
        let there = browser.parked[other]?.tabs.count
        XCTAssertEqual(browser.spaceID, browser.spaces[0].id, "Move to Space stays where it is")
        // Let go beside the buttons instead: nothing goes anywhere.
        try await drag(from: point(x: 70, y: Shared.prefs.defaultLayout.strip + 16 + 34, in: window), through: [
            NSPoint(x: 20, y: button.y + 30), NSPoint(x: 20, y: button.y),
        ], in: window)
        XCTAssertEqual(browser.tabs.count, 3)
        XCTAssertEqual(browser.parked[other]?.tabs.count, there)
    }

    /// A tab held over another space's button, in light and dark: only when
    /// PIN_DRAG_SHOTS names a folder.
    func testHeldOverASpaceButtonLooks() async throws {
        guard let folder = ProcessInfo.processInfo.environment["PIN_DRAG_SHOTS"] else { return }
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let browser = makeBrowser(count: 5)
            let (_, other) = twoSpaces(browser)
            let t = browser.tabs
            browser.select(t[0])
            let window = makeWindow(browser)
            window.appearance = NSAppearance(named: appearance)
            try await settle()
            let button = try spaceButton(other, in: window)
            let last = try await carry(from: point(x: 70, y: Shared.prefs.defaultLayout.strip + 16 + 34 * 2, in: window), through: [
                NSPoint(x: button.x, y: button.y + 30), button], in: window)
            try await Task.sleep(for: .milliseconds(350))
            let view = try XCTUnwrap(window.contentView)
            let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/over-space-\(name).png"))
            try await send(.leftMouseUp, at: last, in: window)
            try await settle()
            window.contentView = nil
            window.close()
            browser.deleteSpace(other)
        }
    }

    /// Spaces on, a button for each, and a second space: the window's and
    /// the new one.
    private func twoSpaces(_ browser: Browser) -> (home: UUID, other: UUID) {
        let prefs = browser.prefs
        let had = prefs.spaceButtons
        let restore = restorePreferences
        restorePreferences = { prefs.spaceButtons = had; restore?() }
        prefs.usesSpaces = true
        prefs.spaceButtons = true
        let home = browser.spaceID
        let before = Set(browser.spaces.map(\.id))
        browser.addSpace(named: "Other")
        let other = browser.spaces.first { !before.contains($0.id) }?.id ?? home
        browser.switchSpace(to: home)
        return (home, other)
    }

    /// The middle of space `id`'s button at the foot, in the window.
    private func spaceButton(_ id: UUID, in window: NSWindow) throws -> NSPoint {
        let rect = try XCTUnwrap(SpaceButtons.drawnForDrop[id])
        return point(x: rect.midX, y: rect.midY, in: window)
    }

    // MARK: - helpers

    /// `pin`'s page loaded before it is carried, and `front` in front again.
    /// The press that picks up a sleeping pin wakes it, and a page off every
    /// window waits a second before it loads (Tab.continueLoadAndVerify,
    /// exactly a second since #1074): about as long as a carry here takes.
    /// The ring then put in place of its letter changed the square under the
    /// hand, and SwiftUI called the carry off (see CarryGuard), so the pin
    /// stayed put. A hand on screen is pressing a page that loads at once.
    private func wake(_ pin: Search.Tab, then front: Search.Tab, in browser: Browser) async throws {
        browser.select(pin)
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline, pin.built?.url == nil || pin.loading {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertNotNil(pin.built?.url, "the pin's page loaded")
        browser.select(front)
    }

    private func makeBrowser(count: Int, rows: Bool = false) -> Browser {
        _ = NSApplication.shared
        activationPolicy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let previous = (prefs.defaultSidebar, prefs.usesTabGroups, prefs.splitView, prefs.listsPins, prefs.roomyTabs,
                        prefs.usesSpaces, prefs.sharesPins)
        // Once a test: a second window in it would keep the first's.
        if restorePreferences == nil {
            restorePreferences = {
                (prefs.defaultSidebar, prefs.usesTabGroups, prefs.splitView, prefs.listsPins, prefs.roomyTabs,
                 prefs.usesSpaces, prefs.sharesPins) = previous
            }
        }
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.prefs.defaultSidebar = true
        browser.prefs.addressLine = false
        browser.prefs.usesTabGroups = false
        browser.prefs.splitView = false
        browser.prefs.listsPins = rows
        browser.prefs.roomyTabs = false
        browser.prefs.sharesPins = false
        for word in ["one", "two", "three", "four", "five", "six"].prefix(count) {
            if browser.tabs.last?.isBlank == false { browser.newTab() }
            browser.tabs.last?.restore(url: URL(string: "about:blank#\(word)")!, title: word)
        }
        return browser
    }

    private func makeWindow(_ browser: Browser) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: browser.prefs.sideWidth, height: 500),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SideBar(browser: browser, prefs: browser.prefs))
        window.orderFrontRegardless()
        XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "never on a screen")
        windows.append(window)
        return window
    }

    /// A point given from the column's top-left, in the window's terms.
    private func point(x: CGFloat, y: CGFloat, in window: NSWindow) -> NSPoint {
        NSPoint(x: x, y: window.frame.height - y)
    }

    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(250))
    }

    /// Down at `start`, through `points` a few points at a time, and up at
    /// the last. Not held still long before letting go: a window that isn't
    /// on a screen gets these events from the test, not from the mouse, so
    /// AppKit doesn't know a button is down and puts up a pin's tooltip after
    /// half a second at rest, which ends the drag. A real hand's button is
    /// down, and no tooltip comes during a drag.
    private func drag(from start: NSPoint, through points: [NSPoint], in window: NSWindow) async throws {
        let last = try await carry(from: start, through: points, in: window)
        try await Task.sleep(for: .milliseconds(120))
        try await send(.leftMouseUp, at: last, in: window)
        try await settle()
    }

    /// `pressed`: the button is already down, the carry goes on from `start`.
    private func carry(from start: NSPoint, through points: [NSPoint], in window: NSWindow,
                       pressed: Bool = false) async throws -> NSPoint {
        if !pressed { try await send(.leftMouseDown, at: start, in: window) }
        var last = start
        for target in points {
            // As a hand moves: a few points at a time.
            let steps = max(1, Int((hypot(target.x - last.x, target.y - last.y) / 4).rounded(.up)))
            for step in 1...steps {
                let f = CGFloat(step) / CGFloat(steps)
                let p = NSPoint(x: last.x + (target.x - last.x) * f, y: last.y + (target.y - last.y) * f)
                try await send(.leftMouseDragged, at: p, in: window)
            }
            last = target
        }
        return last
    }

    /// What the column looks like mid-drag, for looking at by eye: only
    /// when PIN_DRAG_SHOTS names a folder. The column is drawn into a
    /// picture, never onto a screen.
    func testLooks() async throws {
        guard let folder = ProcessInfo.processInfo.environment["PIN_DRAG_SHOTS"] else { return }
        func shoot(_ name: String, _ window: NSWindow) async throws {
            try await Task.sleep(for: .milliseconds(350))
            guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
        }
        let room = Shared.prefs.sideWidth - 2 * Metrics.sideInset
        for (name, rows) in [("row-over-grid", false), ("pin-over-rows", false), ("row-over-pinned-rows", true), ("first-pin", false), ("pair-refused", false)] {
            let browser = makeBrowser(count: 5, rows: rows)
            let t = browser.tabs
            if name == "pair-refused" { browser.prefs.splitView = true; browser.pair(t[3], with: t[2], onLeft: false) }
            if name != "first-pin" { browser.pin(t[0]); browser.pin(t[1], listed: rows) }
            browser.select(t[4])
            let window = makeWindow(browser)
            try await settle()
            var last: NSPoint
            switch name {
            case "row-over-grid", "pair-refused":
                last = try await carry(from: point(x: 70, y: Shared.prefs.defaultLayout.strip + 48 + 14 + (name == "pair-refused" ? 0 : 30), in: window), through: [
                    point(x: Metrics.sideInset + room / 2, y: Shared.prefs.defaultLayout.strip + 30, in: window), point(x: Metrics.sideInset + room / 2, y: Shared.prefs.defaultLayout.strip + 16, in: window)], in: window)
            case "pin-over-rows":
                last = try await carry(from: point(x: Metrics.sideInset + room / 6, y: Shared.prefs.defaultLayout.strip + 16, in: window), through: [
                    point(x: 80, y: Shared.prefs.defaultLayout.strip + 48 + 64, in: window)], in: window)
            case "row-over-pinned-rows":
                let rowsTop = Shared.prefs.defaultLayout.strip + 48 + 34 + 20
                last = try await carry(from: point(x: 70, y: rowsTop + 16 + 34, in: window), through: [
                    point(x: 70, y: Shared.prefs.defaultLayout.strip + 48 + 22, in: window)], in: window)
            default:
                last = try await carry(from: point(x: 70, y: Shared.prefs.defaultLayout.strip + 16 + 34, in: window), through: [
                    point(x: 70, y: Shared.prefs.defaultLayout.strip - 12, in: window), point(x: 70, y: Shared.prefs.defaultLayout.strip + 10, in: window)], in: window)
            }
            try await shoot(name, window)
            try await send(.leftMouseUp, at: last, in: window)
            try await settle()
            try await shoot(name + "-after", window)
            for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
            window.contentView = nil
            window.close()
        }
    }

    /// A tab carried up into the pinned rows, held there, in light and in
    /// dark: only when PIN_DRAG_SHOTS names a folder.
    func testCarriedIntoThePinnedRowsLooks() async throws {
        guard let folder = ProcessInfo.processInfo.environment["PIN_DRAG_SHOTS"] else { return }
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let browser = makeBrowser(count: 5, rows: true)
            let t = browser.tabs
            browser.pin(t[0], listed: true); browser.pin(t[1], listed: true)
            browser.select(t[3])
            let window = makeWindow(browser)
            window.appearance = NSAppearance(named: appearance)
            try await settle()
            let row = try XCTUnwrap(SideBar.liveRows[t[3].id])
            let step = row.height + 2
            let last = try await carry(from: point(x: 70, y: row.midY, in: window), through: [
                point(x: 70, y: row.midY - 2 * step - 20, in: window),
                point(x: 70, y: row.midY - 3 * step - 20, in: window)], in: window)
            try await Task.sleep(for: .milliseconds(350))
            let view = try XCTUnwrap(window.contentView)
            let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/into-pinned-rows-\(name).png"))
            try await send(.leftMouseUp, at: last, in: window)
            try await settle()
            for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
            window.contentView = nil
            window.close()
        }
    }

    private func send(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow) async throws {
        let event = try XCTUnwrap(NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
            pressure: type == .leftMouseUp ? 0 : 1
        ))
        window.sendEvent(event)
        try await Task.sleep(for: .milliseconds(30))
    }
}
