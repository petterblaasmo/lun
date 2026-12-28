import AppKit
import Network
import SwiftUI
import XCTest
@testable import Search

/// The column as icons only (idea 413), with its own gestures: hosted in a
/// borderless window far off every screen (as PinDragTests does), never
/// activated, the mouse events sent to that window alone.
@MainActor
final class IconColumnTests: XCTestCase {
    private var browsers: [Browser] = []
    private var windows: [NSWindow] = []
    private var restorePreferences: (() -> Void)?
    private var activationPolicy: NSApplication.ActivationPolicy?
    private var dwell: HandDwell?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override class func tearDown() {
        if let world = Store.world, world.hasPrefix("bld-ai-iconcol-") {
            try? FileManager.default.removeItem(at: Store.folder)
            UserDefaults.standard.removePersistentDomain(forName: "com.lunbrowser.lun.test.\(world)")
        }
        super.tearDown()
    }

    override func tearDown() async throws {
        IconTile.dwell = IconTile.usualDwell
        dwell?.passes()
        dwell = nil
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.closeAll() }
        restorePreferences?()
        if let activationPolicy { NSApp.setActivationPolicy(activationPolicy) }
        windows.removeAll()
        browsers.removeAll()
        try await Task.sleep(for: .milliseconds(250))
        try await super.tearDown()
    }

    func testTilesOfAFixedNarrowWidth() async throws {
        let browser = makeBrowser(count: 4)
        let window = makeWindow(browser)
        try await settle()
        XCTAssertEqual(browser.layout.columnWidth, Metrics.iconColumn)
        let frames = browser.tabs.compactMap { IconTiles.frames[$0.id] }
        XCTAssertEqual(frames.count, 4, "every tab a tile")
        for frame in frames {
            XCTAssertEqual(frame.size, CGSize(width: Metrics.iconTile, height: Metrics.iconTile))
            XCTAssertEqual(frame.minX, 10)
            XCTAssertLessThanOrEqual(frame.maxX, window.frame.width)
        }
        // The title and, on every tile, where the page is: a tile has no
        // room to say it (X, 26 Nov).
        let tips = browser.tabs.compactMap { IconTiles.tips[$0.id] }
        XCTAssertEqual(tips, ["one", "two", "three", "four"].map { "\($0)\nexample.com" })
        // A pulled width is kept, not used.
        XCTAssertGreaterThanOrEqual(browser.prefs.sideWidth, Metrics.sideMin)
    }

    func testNothingGrowsUnderThePointer() async throws {
        let browser = makeBrowser(count: 3)
        _ = makeWindow(browser)
        try await settle()
        let tab = browser.tabs[1]
        let before = try XCTUnwrap(IconTiles.frames[tab.id])
        XCTAssertNotNil(Bench.hoverRows[tab.id], "the tile can be hovered from here")
        Bench.hoverRows[tab.id]?(true)
        try await settle()
        XCTAssertEqual(IconTiles.frames[tab.id], before, "the tile stays the tile under the pointer")
        XCTAssertEqual(browser.layout.columnWidth, Metrics.iconColumn, "the column doesn't widen")
        Bench.hoverRows[tab.id]?(false)
    }

    func testATileCarriedUpTheColumnMovesItsTab() async throws {
        let browser = makeBrowser(count: 4)
        let window = makeWindow(browser)
        try await settle()
        let order = browser.tabs.map(\.id)
        let from = try XCTUnwrap(IconTiles.frames[order[3]])
        let to = try XCTUnwrap(IconTiles.frames[order[0]])
        try await drag(from: point(from.midX, from.midY, window), to: point(to.midX, to.minY + 6, window), in: window)
        XCTAssertEqual(browser.tabs.map(\.id), [order[3], order[0], order[1], order[2]])
        try await settle()
        let moved = try XCTUnwrap(IconTiles.frames[order[3]])
        XCTAssertEqual(moved.minY, to.minY, accuracy: 0.5, "drawn at the top")
    }

    func testAPairIsOneTileOfTwo() async throws {
        let browser = makeBrowser(count: 3, split: true)
        _ = makeWindow(browser)
        try await settle()
        browser.pair(browser.tabs[2], with: browser.tabs[1], onLeft: false)
        try await Task.sleep(for: .milliseconds(800))
        let left = browser.tabs[1].id, right = browser.tabs[2].id
        XCTAssertEqual(IconTiles.pairs[left], right)
        let top = try XCTUnwrap(IconTiles.frames[left]), bottom = try XCTUnwrap(IconTiles.frames[right])
        XCTAssertEqual(top.minX, bottom.minX)
        XCTAssertEqual(bottom.minY - top.minY, Metrics.iconTile, accuracy: 0.5, "one above the other, in one tile")
        XCTAssertEqual(IconTiles.tips[right], "three")
    }

    /// The cross sits in a corner, small, clear of the middle a click to
    /// pick the tab (or open its address) lands on.
    func testTheCrossIsInACornerClearOfTheMiddle() {
        let cross = IconTile.crossFrame, tile = Metrics.iconTile
        let centre = CGPoint(x: tile / 2, y: tile / 2)
        XCTAssertFalse(cross.contains(centre))
        XCTAssertLessThanOrEqual(cross.maxX, tile / 3, "in the leading third")
        XCTAssertLessThanOrEqual(cross.maxY, tile / 3, "in the top third")
        // The mark (16 pt in the middle) is left all but a sliver.
        let mark = CGRect(x: centre.x - 8, y: centre.y - 8, width: 16, height: 16)
        let shared = cross.intersection(mark)
        XCTAssertLessThanOrEqual(shared.width * shared.height, 4)
        XCTAssertLessThan(cross.width * cross.height, tile * tile * 0.2)
        XCTAssertGreaterThanOrEqual(IconTile.crossDwell, .milliseconds(400), "a pass over the column is quicker")
    }

    func testHoveredActiveTileClosesOnlyFromTheCornerAfterTheDwell() async throws {
        let browser = makeBrowser(count: 3)
        let tab = try XCTUnwrap(browser.active)
        let window = makeWindow(browser)
        try await settle()
        let frame = try XCTUnwrap(IconTiles.frames[tab.id])
        let dwell = dwellByHand()
        Bench.hoverRows[tab.id]?(true)
        await eventually("the tile to see the pointer") { dwell.begun > 0 }
        // Until the dwell is over, the corner is still the tile's: nothing closes.
        try await click(corner(frame), in: window)
        XCTAssertTrue(browser.tabs.contains { $0.id == tab.id }, "no cross before the dwell")
        if browser.editing { browser.edit() }
        await theDwellPasses(dwell, in: window)
        // After the dwell, a click in the middle is still the tab's.
        try await click(frame, in: window)
        XCTAssertTrue(browser.tabs.contains { $0.id == tab.id }, "a click in the middle never closes")
        if browser.editing { browser.edit() }
        // ⌘L (Open Address…): the field over the page, with the address in it.
        browser.edit()
        XCTAssertTrue(browser.editing)
        XCTAssertTrue(browser.typed.contains("example.com/"), browser.typed)
        browser.edit()
        // The cross, in its corner, closes.
        Bench.hoverRows[tab.id]?(false)
        await eventually("the cross to go with the pointer") { crosses(in: window).isEmpty }
        Bench.hoverRows[tab.id]?(true)
        await theDwellPasses(dwell, in: window)
        try await click(corner(frame), in: window)
        XCTAssertFalse(browser.tabs.contains { $0.id == tab.id })
        XCTAssertEqual(browser.tabs.count, 2)
        XCTAssertEqual(browser.ghosts.last?.url, tab.address)
        XCTAssertNil(browser.editingTab)
        _ = window
    }

    /// A tab behind has the same cross (#1435), after the same wait: a quick
    /// click in its corner picks it, and the cross then waits again.
    func testHoveredBackgroundTileSelectsBeforeItCanClose() async throws {
        let browser = makeBrowser(count: 3)
        let tab = browser.tabs[1]
        let window = makeWindow(browser)
        try await settle()
        let frame = try XCTUnwrap(IconTiles.frames[tab.id])
        let dwell = dwellByHand()
        Bench.hoverRows[tab.id]?(true)
        await eventually("the tile to see the pointer") { dwell.begun > 0 }
        // Quick taps, inside the cross's dwell however slow the Mac is.
        let begun = dwell.begun
        try await tap(corner(frame), in: window)
        XCTAssertEqual(browser.activeID, tab.id)
        XCTAssertEqual(browser.tabs.count, 3, "The selecting click must not also close the tab")
        XCTAssertTrue(browser.ghosts.isEmpty)
        XCTAssertNil(browser.editingTab)
        // Picked, its cross waits the dwell again.
        await eventually("the dwell to begin again") { dwell.begun > begun }
        try await tap(corner(frame), in: window)
        XCTAssertEqual(browser.tabs.count, 3, "no cross the instant it is picked")
        if browser.editing { browser.edit() }
        await theDwellPasses(dwell, in: window)
        try await click(corner(frame), in: window)
        XCTAssertFalse(browser.tabs.contains { $0.id == tab.id })
    }

    /// After the wait a tab behind closes from its corner, and is
    /// picked neither on the press nor on the release: you stay where you are.
    func testTheCornerCrossClosesATabBehindAndLeavesYouWhereYouAre() async throws {
        let browser = makeBrowser(count: 4)
        let front = try XCTUnwrap(browser.activeID)
        let tab = browser.tabs[1]
        let window = makeWindow(browser)
        try await settle()
        let frame = try XCTUnwrap(IconTiles.frames[tab.id])
        Bench.hoverRows[tab.id]?(true)
        await theCrossComes(in: window)
        XCTAssertEqual(crosses(in: window), [corner(frame)], "the one tile's, in the same corner at the same size")
        let at = point(corner(frame).midX, corner(frame).midY, window)
        try await send(.leftMouseDown, at: at, in: window)
        XCTAssertEqual(browser.activeID, front, "the press is the cross's alone")
        XCTAssertEqual(browser.tabs.count, 4, "and closes on the release")
        try await send(.leftMouseUp, at: at, in: window)
        try await settle()
        XCTAssertFalse(browser.tabs.contains { $0.id == tab.id })
        XCTAssertEqual(browser.tabs.count, 3)
        XCTAssertEqual(browser.ghosts.last?.url, tab.address)
        XCTAssertEqual(browser.activeID, front)
        XCTAssertNil(browser.editingTab)
        XCTAssertEqual(crosses(in: window), [], "the tile that takes its place waits for its own")
    }

    /// With its cross up, the rest of a tile behind is still the tab's.
    func testTheMiddleOfATileBehindPicksItWithTheCrossShowing() async throws {
        let browser = makeBrowser(count: 3)
        let tab = browser.tabs[1]
        let window = makeWindow(browser)
        try await settle()
        let frame = try XCTUnwrap(IconTiles.frames[tab.id])
        Bench.hoverRows[tab.id]?(true)
        await theCrossComes(in: window)
        XCTAssertEqual(crosses(in: window).count, 1)
        try await click(frame, in: window)
        XCTAssertEqual(browser.activeID, tab.id)
        XCTAssertEqual(browser.tabs.count, 3)
        XCTAssertFalse(browser.editing, "a click that picks a tab opens no field")
    }

    /// A pass of the pointer down the column meets no cross, on any tile.
    func testAFastPassOverTheColumnShowsNoCross() async throws {
        let browser = makeBrowser(count: 6)
        let window = makeWindow(browser)
        try await settle()
        // The dwell by the test's hand: on GitHub's Macs four looks of 20 ms
        // took up to half a second, and that is no pass.
        let dwell = dwellByHand()
        var most = 0
        for _ in 0..<2 {
            for tab in browser.tabs {
                let begun = dwell.begun
                Bench.hoverRows[tab.id]?(true)
                await eventually("the tile to see the pointer") { dwell.begun > begun }
                for _ in 0..<4 {
                    try await Task.sleep(for: .milliseconds(20))
                    most = max(most, crosses(in: window).count)
                }
                Bench.hoverRows[tab.id]?(false)
            }
        }
        try await settle()
        // The pointer long gone as each dwell is over.
        dwell.passes()
        for _ in 0..<8 {
            try await Task.sleep(for: .milliseconds(100))
            most = max(most, crosses(in: window).count)
        }
        XCTAssertEqual(most, 0)
        // And on the one it stays on, there it is.
        Bench.hoverRows[browser.tabs[1].id]?(true)
        await theDwellPasses(dwell, in: window)
    }

    func testAPinsTileWearsNoCross() async throws {
        let browser = makeBrowser(count: 3)
        browser.prefs.listsPins = true
        let tab = browser.tabs[0]
        browser.pin(tab, listed: true)
        let window = makeWindow(browser)
        try await settle()
        XCTAssertNotNil(IconTiles.frames[tab.id], "a pinned row is a tile here")
        Bench.hoverRows[tab.id]?(true)
        try await Task.sleep(for: .milliseconds(800))
        XCTAssertEqual(crosses(in: window), [])
    }

    /// Playing sound, a tile behind has its speaker in one corner and its
    /// cross in the other, each with its own press.
    func testATileBehindPlayingSoundMutesAndCloses() async throws {
        let browser = makeBrowser(count: 3)
        let front = browser.activeID
        let tab = browser.tabs[1]
        tab.noisy = true
        let window = makeWindow(browser)
        try await settle()
        let frame = try XCTUnwrap(IconTiles.frames[tab.id])
        Bench.hoverRows[tab.id]?(true)
        await theCrossComes(in: window)
        XCTAssertEqual(crosses(in: window), [corner(frame)])
        // The speaker, 13 pt and 3 past the bottom-trailing corner.
        let speaker = CGRect(x: frame.maxX - 10, y: frame.maxY - 10, width: 13, height: 13)
        XCTAssertFalse(corner(frame).intersects(speaker))
        try await click(speaker, in: window)
        XCTAssertTrue(tab.muted)
        XCTAssertEqual(browser.tabs.count, 3, "the speaker never closes")
        try await click(corner(frame), in: window)
        XCTAssertFalse(browser.tabs.contains { $0.id == tab.id })
        XCTAssertEqual(browser.tabs.count, 2)
        XCTAssertEqual(browser.activeID, front)
    }

    /// A group's tabs behind: one with its page is put away, its tile left
    /// in the group, and then goes for good, as from a row's cross.
    func testAGroupsTabBehindIsPutAwayThenCloses() async throws {
        let browser = makeBrowser(count: 4)
        browser.prefs.usesTabGroups = true
        let t = browser.tabs
        _ = browser.addTabGroup(containing: t[1])
        let window = makeWindow(browser)
        browser.select(t[1])
        try await rested(t[1])
        browser.select(t[3])
        try await rested(t[3])
        XCTAssertTrue(browser.putsAway(t[1]))
        Bench.hoverRows[t[1].id]?(true)
        await theCrossComes(in: window)
        var frame = try XCTUnwrap(IconTiles.frames[t[1].id])
        XCTAssertEqual(crosses(in: window), [corner(frame)])
        let touched = t[1].touched
        try await click(corner(frame), in: window)
        XCTAssertEqual(t[1].touched, touched, "never gone to on the way")
        XCTAssertTrue(browser.tabs.contains { $0.id == t[1].id }, "put away, not closed")
        XCTAssertTrue(t[1].asleep)
        XCTAssertNotNil(browser.group(of: t[1]))
        XCTAssertEqual(browser.activeID, t[3].id)
        frame = try XCTUnwrap(IconTiles.frames[t[1].id])
        try await click(corner(frame), in: window)
        XCTAssertFalse(browser.tabs.contains { $0.id == t[1].id })
        XCTAssertEqual(browser.activeID, t[3].id)
    }

    /// The cross up, the tile behind is still carried by its middle, and
    /// the other buttons and a click with a key held go past the cross.
    func testATileBehindWithItsCrossUpIsCarriedAndLeavesOtherPressesAlone() async throws {
        let browser = makeBrowser(count: 4)
        let window = makeWindow(browser)
        try await settle()
        let order = browser.tabs.map(\.id)
        let from = try XCTUnwrap(IconTiles.frames[order[2]])
        let to = try XCTUnwrap(IconTiles.frames[order[0]])
        Bench.hoverRows[order[2]]?(true)
        await theCrossComes(in: window)
        XCTAssertEqual(crosses(in: window), [corner(from)])
        let at = point(corner(from).midX, corner(from).midY, window)
        for (type, flags, takes) in [(NSEvent.EventType.leftMouseDown, NSEvent.ModifierFlags(), true),
                                     (.leftMouseDown, .command, false), (.leftMouseDown, .shift, false),
                                     (.rightMouseDown, [], false), (.otherMouseDown, [], false)] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: at, modifierFlags: flags,
                                                         timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                         context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            NSApp.postEvent(event, atStart: true)
            _ = NSApp.nextEvent(matching: .any, until: .distantPast, inMode: .default, dequeue: true)
            XCTAssertEqual(window.contentView?.hitTest(at) is CloseClick.Cross, takes, "\(type.rawValue) \(flags.rawValue)")
        }
        try await drag(from: point(from.midX, from.midY, window), to: point(to.midX, to.minY + 6, window), in: window)
        XCTAssertEqual(browser.tabs.map(\.id), [order[2], order[0], order[1], order[3]])
    }

    /// The middle button closes a tile behind with its cross up, once.
    func testTheMiddleButtonStillClosesATileBehind() async throws {
        let browser = makeBrowser(count: 4)
        let front = browser.activeID
        let tab = browser.tabs[1]
        let window = makeWindow(browser)
        try await settle()
        let frame = try XCTUnwrap(IconTiles.frames[tab.id])
        Bench.hoverRows[tab.id]?(true)
        await theCrossComes(in: window)
        let at = point(corner(frame).midX, corner(frame).midY, window)
        // The button's number comes only from a CGEvent, which can't say
        // where in a window off every screen it is: which view takes it is
        // asked, and that view's own close made.
        let made = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: .otherMouseDown, mouseCursorPosition: .zero, mouseButton: .center))
        NSApp.postEvent(try XCTUnwrap(NSEvent(cgEvent: made)), atStart: true)
        _ = NSApp.nextEvent(matching: .any, until: .distantPast, inMode: .default, dequeue: true)
        let taker = try XCTUnwrap(window.contentView?.hitTest(at) as? MiddleClick.Catch, "the cross lets it by")
        taker.act()
        try await settle()
        XCTAssertFalse(browser.tabs.contains { $0.id == tab.id })
        XCTAssertEqual(browser.tabs.count, 3)
        XCTAssertEqual(browser.activeID, front)
    }

    /// Close button in the middle of the icon (#778): off unless turned
    /// on; on, the tab you're on closes from a click in the middle at once,
    /// with no dwell, and the corner no longer closes it.
    func testCloseButtonInTheMiddleWhenTurnedOn() async throws {
        XCTAssertFalse(Preferences().iconCrossInMiddle, "off unless turned on")
        let browser = makeBrowser(count: 3)
        let previous = browser.prefs.iconCrossInMiddle
        defer { browser.prefs.iconCrossInMiddle = previous }
        browser.prefs.iconCrossInMiddle = true
        let tab = try XCTUnwrap(browser.active)
        let window = makeWindow(browser)
        try await settle()
        let frame = try XCTUnwrap(IconTiles.frames[tab.id])
        // A background tile's middle picks it, and never closes it.
        let other = browser.tabs[0]
        Bench.hoverRows[other.id]?(true)
        try await click(try XCTUnwrap(IconTiles.frames[other.id]), in: window)
        XCTAssertEqual(browser.activeID, other.id)
        XCTAssertEqual(browser.tabs.count, 3, "the selecting click must not also close the tab")
        if browser.editing { browser.edit() }
        Bench.hoverRows[other.id]?(false)
        browser.select(tab)
        try await settle()
        // Its corner has the small cross, as any tab behind (#1435).
        Bench.hoverRows[other.id]?(true)
        await theCrossComes(in: window)
        XCTAssertEqual(crosses(in: window), [corner(try XCTUnwrap(IconTiles.frames[other.id]))])
        Bench.hoverRows[other.id]?(false)
        try await settle()
        // The corner is the tile's again: nothing closes there.
        Bench.hoverRows[tab.id]?(true)
        try await Task.sleep(for: .milliseconds(700))
        try await click(corner(frame), in: window)
        XCTAssertTrue(browser.tabs.contains { $0.id == tab.id }, "no corner cross")
        if browser.editing { browser.edit() }
        // The middle closes at once, with no dwell, and no field opens.
        Bench.hoverRows[tab.id]?(false)
        Bench.hoverRows[tab.id]?(true)
        try await settle()
        try await click(frame, in: window)
        XCTAssertFalse(browser.tabs.contains { $0.id == tab.id })
        XCTAssertEqual(browser.tabs.count, 2)
        XCTAssertNil(browser.editingTab)
        _ = window
    }

    func testHoveredSplitHalfClosesOnlyFocusedPage() async throws {
        let browser = makeBrowser(count: 3, split: true)
        let left = browser.tabs[1], right = browser.tabs[2]
        browser.pair(right, with: left, onLeft: false)
        let window = makeWindow(browser)
        try await settle()
        browser.focusPane(right)
        Bench.hoverRows[right.id]?(true)
        await theCrossComes(in: window)
        try await click(corner(try XCTUnwrap(IconTiles.frames[right.id])), in: window)
        XCTAssertEqual(browser.tabs.count, 2)
        XCTAssertTrue(browser.tabs.contains { $0.id == left.id })
        XCTAssertFalse(browser.tabs.contains { $0.id == right.id })
        XCTAssertNil(browser.split(for: left))
        XCTAssertNil(browser.editingTab)
    }

    /// The half the keys aren't on has its own cross, at its own corner.
    func testTheOtherHalfOfASplitClosesFromItsOwnCorner() async throws {
        let browser = makeBrowser(count: 3, split: true)
        let left = browser.tabs[1], right = browser.tabs[2]
        browser.pair(right, with: left, onLeft: false)
        let window = makeWindow(browser)
        try await settle()
        browser.focusPane(left)
        Bench.hoverRows[right.id]?(true)
        await theCrossComes(in: window)
        let at = corner(try XCTUnwrap(IconTiles.frames[right.id]))
        XCTAssertEqual(crosses(in: window), [at])
        try await click(at, in: window)
        XCTAssertFalse(browser.tabs.contains { $0.id == right.id })
        XCTAssertEqual(browser.tabs.count, 2)
        XCTAssertEqual(browser.activeID, left.id)
    }

    /// Another space's tab come into the tile under the pointer
    /// (Browser.rowKey) waits for its own cross.
    func testATabComeIntoTheTileWaitsForItsOwnCross() async throws {
        let browser = makeBrowser(count: 3)
        let shown = Shown(browser.tabs[0])
        let window = makeWindow(browser, root: OneTile(browser: browser, shown: shown))
        try await settle()
        Bench.hoverRows[browser.tabs[0].id]?(true)
        await theCrossComes(in: window)
        XCTAssertEqual(crosses(in: window).count, 1)
        shown.tab = browser.tabs[1]
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(crosses(in: window).count, 0)
        await theCrossComes(in: window)
        XCTAssertEqual(crosses(in: window).count, 1)
    }

    // MARK: - a tile is drawn again only for what it shows

    /// Something in the window no tile shows (the downloads card hung and
    /// taken down): watching the whole window, every tile was built again.
    func testAChangeNoTileShowsBuildsNone() async throws {
        let browser = makeBrowser(count: 6)
        _ = makeWindow(browser)
        try await settle()
        var announced = 0
        let watch = browser.objectWillChange.sink { _ in announced += 1 }
        defer { watch.cancel() }
        let up = try await built { browser.downloadsHanging = true }
        let down = try await built { browser.downloadsHanging = false }
        XCTAssertGreaterThanOrEqual(announced, 2, "the window did change")
        XCTAssertEqual(up, 0)
        XCTAssertEqual(down, 0)
    }

    /// What a tile takes from the window is held in the tile and compared by
    /// hand, which goes stale silently: each must still build it again.
    func testTheTabYouAreOnAndThePickBuildTheirTiles() async throws {
        let browser = makeBrowser(count: 6)
        let t = browser.tabs
        browser.select(t[0])
        _ = makeWindow(browser)
        try await settle()
        // There and back: the first visit wakes the tab, which draws its
        // tile for its own reasons; the way back is the window's alone.
        browser.select(t[2])
        try await rested(t[2])
        let back = try await built { browser.select(t[0]) }
        XCTAssertGreaterThan(back, 0, "the tab you're on")
        let again = try await built { browser.select(t[2]) }
        XCTAssertGreaterThan(again, 0, "and the one you go to")
        let picked = try await built { browser.extendTabSelection(to: t[4], modifiers: .command) }
        XCTAssertGreaterThan(picked, 0, "picked with ⌘")
        XCTAssertTrue(browser.isPickedAmongOthers(t[4]))
        // Left the only one picked, then let go: picked changes alone,
        // picked along with others having ended a step before.
        try await built { browser.extendTabSelection(to: t[2], modifiers: .command) }
        XCTAssertEqual(browser.selectedTabIDs, [t[4].id])
        XCTAssertFalse(browser.isPickedAmongOthers(t[4]))
        let letGo = try await built { browser.clearTabSelection() }
        XCTAssertGreaterThan(letGo, 0, "and let go")
    }

    /// As SidebarPressTests' row: picked along with the tab you're on, then
    /// left the only one picked, its press is a plain press again. The tile
    /// holds that apart from being picked, which did not change.
    func testATileLeftPickedAloneSelectsOnPressAgain() async throws {
        let browser = makeBrowser(count: 4)
        let t = browser.tabs
        browser.select(t[0])
        let window = makeWindow(browser)
        try await settle()
        browser.extendTabSelection(to: t[2], modifiers: .command)
        try await settle()
        XCTAssertTrue(browser.isPickedAmongOthers(t[2]))
        browser.extendTabSelection(to: t[0], modifiers: .command)
        try await settle()
        XCTAssertEqual(browser.selectedTabIDs, [t[2].id])
        XCTAssertFalse(browser.isPickedAmongOthers(t[2]))
        let frame = try XCTUnwrap(IconTiles.frames[t[2].id])
        let centre = point(frame.midX, frame.midY, window)
        try await send(.leftMouseDown, at: centre, in: window)
        XCTAssertEqual(browser.activeID, t[2].id, "The page must change while the button is held")
        try await send(.leftMouseUp, at: centre, in: window)
    }

    func testAPeekOpenedFromATileBuildsIt() async throws {
        let browser = makeBrowser(count: 6)
        let t = browser.tabs
        _ = makeWindow(browser)
        try await settle()
        let page = Tab(bench: true)
        let opened = try await built {
            browser.peekTab = page
            browser.peekFrom = t[1].id
        }
        XCTAssertGreaterThan(opened, 0, "its badge comes")
        XCTAssertLessThan(opened, 6)
        let closed = try await built {
            browser.peekFrom = nil
            browser.peekTab = nil
        }
        XCTAssertGreaterThan(closed, 0, "and goes")
    }

    func testATabJoiningAGroupBuildsItsTile() async throws {
        let browser = makeBrowser(count: 6)
        let t = browser.tabs
        browser.prefs.usesTabGroups = true
        _ = makeWindow(browser)
        try await settle()
        XCTAssertFalse(browser.putsAway(t[3]))
        let joined = try await built { _ = browser.addTabGroup(containing: t[3]) }
        XCTAssertNotNil(browser.group(of: t[3]))
        XCTAssertGreaterThan(joined, 0, "its cross is a minus there")
    }

    /// The numbers under ⌘ watch it for themselves (TabNumbers), and no
    /// tile is built for them; nor is a number for a press as short as ⌘C.
    func testTheShortcutNumbersLeaveTheTilesAlone() async throws {
        let browser = makeBrowser(count: 6)
        let shows = browser.prefs.showsTabShortcuts
        browser.prefs.showsTabShortcuts = true
        defer { browser.prefs.showsTabShortcuts = shows }
        _ = makeWindow(browser)
        try await settle()
        let quick = try await built {
            browser.tabNumbers.hold(true)
            browser.tabNumbers.hold(false)
        }
        XCTAssertEqual(quick, 0)
        XCTAssertEqual(Bench.bodies["tabNumber"] ?? 0, 0, "let go of before it could be read")
        let shown = try await built { browser.tabNumbers.hold(true, after: 0) }
        XCTAssertEqual(browser.tabNumbers.shown.count, 6)
        XCTAssertEqual(shown, 0, "the tiles stay as they are")
        XCTAssertGreaterThanOrEqual(Bench.bodies["tabNumber"] ?? 0, 6, "every tile wears its number")
        let hidden = try await built { browser.tabNumbers.hold(false) }
        XCTAssertEqual(hidden, 0)
        XCTAssertGreaterThanOrEqual(Bench.bodies["tabNumber"] ?? 0, 6, "and its mark again")
    }

    func testTheHalfOfAPairTheKeysGoToBuildsItsTiles() async throws {
        let browser = makeBrowser(count: 4, split: true)
        let left = browser.tabs[1], right = browser.tabs[2]
        browser.pair(right, with: left, onLeft: false)
        browser.select(left)
        _ = makeWindow(browser)
        try await Task.sleep(for: .milliseconds(800))
        browser.focusPane(right)
        try await rested(right)
        try await rested(left)
        XCTAssertEqual(browser.activeID, right.id)
        // Both pages awake by now: the way back is the window's alone.
        let back = try await built { browser.focusPane(left) }
        XCTAssertEqual(browser.activeID, left.id)
        XCTAssertGreaterThan(back, 0, "the ground moves to the other half")
        let again = try await built { browser.focusPane(right) }
        XCTAssertGreaterThan(again, 0, "and back")
    }

    /// The tab's own: still watched by its tile.
    func testSoundAndLoadingBuildTheirTile() async throws {
        let browser = makeBrowser(count: 6)
        let t = browser.tabs
        _ = makeWindow(browser)
        try await settle()
        let sound = try await built { t[1].noisy = true }
        XCTAssertGreaterThan(sound, 0, "the speaker")
        XCTAssertLessThan(sound, 6)
        // A page that never answers: loading for as long as the test runs.
        let listener = try NWListener(using: .tcp, on: .any)
        var held: [NWConnection] = []
        listener.newConnectionHandler = { connection in
            connection.start(queue: .main)
            MainActor.assumeIsolated { held.append(connection) }
        }
        listener.start(queue: .main)
        defer { held.forEach { $0.cancel() }; listener.cancel() }
        for _ in 0..<50 where listener.port == nil { try await Task.sleep(for: .milliseconds(20)) }
        let port = try XCTUnwrap(listener.port?.rawValue)
        try await settle()
        Bench.bodies = [:]
        t[4].go(to: try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/slow")))
        for _ in 0..<150 where !t[4].loading { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(t[4].loading, "the page is loading")
        try await settle()
        XCTAssertGreaterThan(Bench.bodies["row"] ?? 0, 0, "the ring")
    }

    /// Until a tab just woken has its page, or has given up on it: what it
    /// says of itself on the way draws its tile whatever the window does.
    private func rested(_ tab: Search.Tab) async throws {
        // Not `settle`: nothing here says when it will begin to load.
        try await Task.sleep(for: .milliseconds(400))
        for _ in 0..<100 where tab.loading { try await Task.sleep(for: .milliseconds(100)) }
        try await Task.sleep(for: .milliseconds(400))
    }

    /// How many tiles `change` had built, once the column has drawn it.
    @discardableResult
    private func built(_ change: () -> Void) async throws -> Int {
        try await settle()
        Bench.bodies = [:]
        change()
        try await settle()
        return Bench.bodies["row"] ?? 0
    }

    // MARK: -

    /// The cross's middle, as a frame to click the middle of.
    private func corner(_ frame: CGRect) -> CGRect {
        IconTile.crossFrame.offsetBy(dx: frame.minX, dy: frame.minY)
    }

    /// Where the crosses that would take a press are, from the top-left.
    private func crosses(in window: NSWindow) -> [CGRect] {
        guard let host = window.contentView else { return [] }
        var found: [CGRect] = []
        func walk(_ view: NSView) {
            if let cross = view as? CloseClick.Cross, cross.armed {
                let frame = view.convert(view.bounds, to: nil)
                found.append(CGRect(x: frame.minX, y: window.frame.height - frame.maxY, width: frame.width, height: frame.height))
            }
            view.subviews.forEach(walk)
        }
        walk(host)
        return found
    }

    /// A click with only a moment after it, for what must happen at once.
    private func tap(_ frame: CGRect, in window: NSWindow) async throws {
        let centre = point(frame.midX, frame.midY, window)
        try await send(.leftMouseDown, at: centre, in: window)
        try await send(.leftMouseUp, at: centre, in: window)
        try await Task.sleep(for: .milliseconds(80))
    }

    private func click(_ frame: CGRect, in window: NSWindow) async throws {
        let centre = point(frame.midX, frame.midY, window)
        try await send(.leftMouseDown, at: centre, in: window)
        try await send(.leftMouseUp, at: centre, in: window)
        try await settle()
    }

    private func makeBrowser(count: Int, split: Bool = false) -> Browser {
        _ = NSApplication.shared
        activationPolicy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let previous = (prefs.defaultSidebar, prefs.sideIcons, prefs.usesTabGroups, prefs.splitView, prefs.listsPins, prefs.usesSpaces, prefs.sharesPins)
        restorePreferences = {
            (prefs.defaultSidebar, prefs.sideIcons, prefs.usesTabGroups, prefs.splitView, prefs.listsPins, prefs.usesSpaces, prefs.sharesPins) = previous
        }
        // Each test its own tabs: the profile's first window reads the
        // session files the last test's window left (Browser.usesFiles), so
        // run alone, these tests found every earlier test's tabs. In the
        // whole suite another class's window still held the files.
        Disk.drain()
        for name in (try? FileManager.default.contentsOfDirectory(atPath: Store.folder.path)) ?? []
        where name.hasPrefix("session") && name.hasSuffix(".json") {
            try? FileManager.default.removeItem(at: Store.folder.appendingPathComponent(name))
        }
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.prefs.tabsLayout = .icons
        browser.prefs.usesTabGroups = false
        browser.prefs.splitView = split
        browser.prefs.listsPins = false
        browser.prefs.sharesPins = false
        for word in ["one", "two", "three", "four", "five", "six"].prefix(count) {
            if browser.tabs.last?.isBlank == false { browser.newTab() }
            browser.tabs.last?.restore(url: URL(string: "https://example.com/\(word)")!, title: word)
        }
        return browser
    }

    private func makeWindow(_ browser: Browser) -> NSWindow {
        makeWindow(browser, root: SideBar(browser: browser, prefs: browser.prefs))
    }

    private func makeWindow<Root: View>(_ browser: Browser, root: Root) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: browser.layout.columnWidth, height: 600),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: root)
        window.orderFrontRegardless()
        XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "never on a screen")
        windows.append(window)
        return window
    }

    /// From the column's top-left, in the window's terms.
    private func point(_ x: CGFloat, _ y: CGFloat, _ window: NSWindow) -> NSPoint {
        NSPoint(x: x, y: window.frame.height - y)
    }

    /// Until all these tests ask about has come to rest: the tiles and where
    /// they are, the crosses, and how many tiles were built.
    private func settle() async throws {
        struct Look: Equatable {
            let tabs: [Search.Tab.ID], frames: [Search.Tab.ID: CGRect], pairs: [Search.Tab.ID: Search.Tab.ID]
            let crosses: [[CGRect]], built: Int
        }
        func look() -> Look {
            Look(tabs: browsers.flatMap { $0.tabs.map(\.id) }, frames: IconTiles.frames, pairs: IconTiles.pairs,
                 crosses: windows.map { crosses(in: $0) }, built: Bench.bodies["row"] ?? 0)
        }
        try await atRest(within: 0.8, look)
    }

    /// The cross's dwell from here on by the test's hand (see HandDwell).
    private func dwellByHand() -> HandDwell {
        let dwell = HandDwell()
        self.dwell = dwell
        IconTile.dwell = { await dwell.stays() }
        return dwell
    }

    /// The pointer stays past the dwell, and the cross comes.
    private func theDwellPasses(_ dwell: HandDwell, in window: NSWindow, line: UInt = #line) async {
        await eventually("the cross to come", line: line) { dwell.passes(); return !crosses(in: window).isEmpty }
    }

    /// The cross of the tile under the pointer, up after its dwell
    /// (IconTile.crossDwell).
    private func theCrossComes(in window: NSWindow, line: UInt = #line) async {
        await eventually("the cross to come", line: line) { !crosses(in: window).isEmpty }
    }

    private func drag(from start: NSPoint, to end: NSPoint, in window: NSWindow) async throws {
        try await send(.leftMouseDown, at: start, in: window)
        let steps = max(1, Int((hypot(end.x - start.x, end.y - start.y) / 4).rounded(.up)))
        for step in 1...steps {
            let f = CGFloat(step) / CGFloat(steps)
            try await send(.leftMouseDragged, at: NSPoint(x: start.x + (end.x - start.x) * f, y: start.y + (end.y - start.y) * f), in: window)
        }
        try await Task.sleep(for: .milliseconds(120))
        try await send(.leftMouseUp, at: end, in: window)
        try await settle()
    }

    private func send(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow) async throws {
        let event = try XCTUnwrap(NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
            pressure: type == .leftMouseUp ? 0 : 1
        ))
        // CloseClick checks the current event, as it does in the app's loop.
        NSApp.postEvent(event, atStart: true)
        let queued = try XCTUnwrap(NSApp.nextEvent(matching: .any, until: .distantPast, inMode: .default, dequeue: true))
        NSApp.sendEvent(queued)
        try await Task.sleep(for: .milliseconds(30))
    }
}

/// One tile whose tab is swapped under it, as a change of space does.
@MainActor
private final class Shown: ObservableObject {
    @Published var tab: Search.Tab
    init(_ tab: Search.Tab) { self.tab = tab }
}

private struct OneTile: View {
    let browser: Browser
    @ObservedObject var shown: Shown

    var body: some View {
        IconTile(browser: browser, prefs: browser.prefs, tab: shown.tab, live: false, close: {})
            .padding(10)
    }
}

/// How long the pointer stays on a tile, in place of the half second its
/// cross waits (IconTile.dwell): over when the test says so, and never
/// before. The tests of the cross itself wait out the real one.
@MainActor
private final class HandDwell {
    /// How many times a tile has begun to wait.
    private(set) var begun = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func stays() async {
        begun += 1
        await withCheckedContinuation { waiting.append($0) }
    }

    func passes() {
        let over = waiting
        waiting = []
        over.forEach { $0.resume() }
    }
}
