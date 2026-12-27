import AppKit
import Combine
import SwiftUI
import XCTest
@testable import Search

/// A row carried down the column: the tabs stay where they are until it is
/// let go, and the place it would take is shown by a ghost (SideBar's
/// columnPlan). Moved on every step, each crossing published the whole
/// window and laid it out again. Nothing is published now. Hosted as
/// RowCarryTests does, in a borderless window far off every screen.
@MainActor
final class ColumnDragPaceTests: XCTestCase {
    private var browsers: [Browser] = []
    private var windows: [NSWindow] = []
    private var restorePreferences: (() -> Void)?
    private var activationPolicy: NSApplication.ActivationPolicy?
    private var bag: Set<AnyCancellable> = []
    private var published = 0

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        bag.removeAll()
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.closeAll() }
        restorePreferences?()
        if let activationPolicy { NSApp.setActivationPolicy(activationPolicy) }
        windows.removeAll()
        browsers.removeAll()
        try await Task.sleep(for: .milliseconds(250))
        try await super.tearDown()
    }

    func testCarryingARowPublishesNothingUntilItIsLetGo() async throws {
        let browser = makeBrowser(tabs: 15)
        browser.select(browser.tabs[0])
        // Tall enough for every row: scrolled to the row pressed, as a slow
        // Mac did, another place is under the hand. And no taller than a
        // small screen: with 25 rows and 768 points the press fell under
        // the last row in sight, and nothing was carried.
        let window = makeWindow(browser, height: 700)
        try await settle()
        let order = browser.tabs.map(\.id)
        let step = browser.layout.sideRow + 2  // and the gap under it (SideBar.gap)
        // The middle of the thirteenth row, carried up ten rows.
        var y = step * 12 + step / 2
        try await send(.leftMouseDown, at: point(y: y, in: window), in: window)
        // Picking it up selects it, which is the window's business, not the
        // carry's: from here the count is the carry's alone.
        try await settle()
        XCTAssertEqual(browser.activeID, order[12], "The row pressed is the one picked up")
        published = 0
        let moves = 60
        for _ in 0..<moves {
            y -= step * 10 / CGFloat(moves)
            try await send(.leftMouseDragged, at: point(y: y, in: window), in: window, pause: 5)
        }
        XCTAssertEqual(published, 0, "The tabs are not told where the row is going, nor moved for it")
        XCTAssertEqual(browser.tabs.map(\.id), order, "They stay where they are while it is carried")

        try await send(.leftMouseUp, at: point(y: y, in: window), in: window)
        try await settle()
        XCTAssertGreaterThan(published, 0, "Moved when the hand lets go")
        var after = order
        after.remove(at: 12)
        after.insert(order[12], at: 2)
        XCTAssertEqual(browser.tabs.map(\.id), after, "It lands where it was shown it would")
    }

    func testCarryingAPairPublishesNothingEither() async throws {
        let browser = makeBrowser(tabs: 6)
        let t = browser.tabs
        browser.pair(t[3], with: t[2], onLeft: false)
        browser.select(t[0])
        let window = makeWindow(browser, height: 400)
        try await settle()
        let order = browser.tabs.map(\.id)
        let step = browser.layout.sideRow + 2  // and the gap under it (SideBar.gap)
        // Two single rows, then the pair, two lines tall: its top line.
        var y = step * 2 + step / 2
        try await send(.leftMouseDown, at: point(y: y, in: window), in: window)
        try await settle()
        published = 0
        // Down past the row under it, to the place after it: not lying
        // across it, where letting go would make a split of the two.
        for _ in 0..<6 {
            y += step / 6
            try await send(.leftMouseDragged, at: point(y: y, in: window), in: window, pause: 5)
        }
        XCTAssertEqual(published, 0, "A pair is carried the same way, and moves nothing")
        XCTAssertEqual(browser.tabs.map(\.id), order, "Its tabs stay where they are while it is carried")
        try await send(.leftMouseUp, at: point(y: y, in: window), in: window)
        try await settle()
        XCTAssertEqual(Array(browser.tabs.map(\.id).prefix(5)), [order[0], order[1], order[4], order[2], order[3]],
                       "It lands a place on, both its tabs together")
        XCTAssertNotNil(browser.split(for: t[2]), "the pair stays a pair")
    }

    /// Carried down a place, the gap opens under the row it passed, which
    /// makes way at once, and the tab lands in that gap. The gap was a row
    /// short of it: shown where the tab had been, with the row passed not
    /// moving, and the tab let go there landed under that row. Nor do the
    /// rows under it step down two points while it is held and back up when
    /// it is let go.
    func testCarriedDownTheGapIsWhereItLands() async throws {
        let browser = makeBrowser(tabs: 6)
        let t = browser.tabs
        browser.select(t[0])
        let window = makeWindow(browser, height: 400)
        try await settle()
        let before = tops(browser)
        let step = browser.layout.sideRow + 2  // and the gap under it (SideBar.gap)
        var y = step + step / 2
        try await send(.leftMouseDown, at: point(y: y, in: window), in: window)
        for _ in 0..<12 {
            y += step * 1.2 / 12
            try await send(.leftMouseDragged, at: point(y: y, in: window), in: window, pause: 5)
        }
        try await settle()
        let held = tops(browser)
        let ghost = try XCTUnwrap(SideBar.planned.first { $0.id == AnyHashable("ghost") }, "a gap is shown")
        XCTAssertEqual(held[t[2].id], before[t[1].id], "the row passed has made way")
        XCTAssertEqual(ghost.y, before[t[2].id], "the gap is under it, where the tab was carried")
        XCTAssertEqual(held[t[1].id], before[t[1].id], "held, it keeps the place it was picked up from")
        for tab in t[3...] { XCTAssertEqual(held[tab.id], before[tab.id], "the rows under it stay where they were") }

        try await send(.leftMouseUp, at: point(y: y, in: window), in: window)
        try await settle()
        XCTAssertEqual(browser.tabs.map(\.id), [t[0], t[2], t[1], t[3], t[4], t[5]].map(\.id), "it lands in the gap")
        let after = tops(browser)
        XCTAssertEqual(after[t[1].id], ghost.y, "where the gap was")
        for tab in [t[0], t[2], t[3], t[4], t[5]] {
            XCTAssertEqual(after[tab.id], held[tab.id], "no other row moves when it is let go")
        }
    }

    /// Carried up a place, the same: it always was, but checked beside the
    /// way down.
    func testCarriedUpTheGapIsWhereItLands() async throws {
        let browser = makeBrowser(tabs: 6)
        let t = browser.tabs
        browser.select(t[0])
        let window = makeWindow(browser, height: 400)
        try await settle()
        let before = tops(browser)
        let step = browser.layout.sideRow + 2
        var y = step * 4 + step / 2
        try await send(.leftMouseDown, at: point(y: y, in: window), in: window)
        for _ in 0..<12 {
            y -= step * 1.2 / 12
            try await send(.leftMouseDragged, at: point(y: y, in: window), in: window, pause: 5)
        }
        try await settle()
        let held = tops(browser)
        let ghost = try XCTUnwrap(SideBar.planned.first { $0.id == AnyHashable("ghost") }, "a gap is shown")
        XCTAssertEqual(ghost.y, before[t[3].id], "the gap is where the row passed was")
        // Moved to where it would stand among the others, the place under
        // the hand sprang there and the row jumped a row off the hand.
        XCTAssertEqual(held[t[4].id], before[t[4].id], "held, it keeps the place it was picked up from")
        XCTAssertEqual(held[t[3].id], before[t[4].id], "and that row has made way")
        XCTAssertEqual(held[t[5].id], before[t[5].id], "the row under where it was stays")

        try await send(.leftMouseUp, at: point(y: y, in: window), in: window)
        try await settle()
        XCTAssertEqual(browser.tabs.map(\.id), [t[0], t[1], t[2], t[4], t[3], t[5]].map(\.id), "it lands in the gap")
        let after = tops(browser)
        XCTAssertEqual(after[t[4].id], ghost.y, "where the gap was")
        for tab in [t[0], t[1], t[2], t[3], t[5]] {
            XCTAssertEqual(after[tab.id], held[tab.id], "no other row moves when it is let go")
        }
    }

    /// The first row carried down: the rows it leaves stand where they did,
    /// not a gap's two points lower.
    func testCarryingTheFirstRowMovesNoOtherButTheOnePassed() async throws {
        let browser = makeBrowser(tabs: 4)
        // It rests half across the row it passed: on a slow Mac long enough
        // for letting go to make a split of the two.
        browser.prefs.splitView = false
        let t = browser.tabs
        browser.select(t[0])
        let window = makeWindow(browser, height: 300)
        try await settle()
        let before = tops(browser)
        let step = browser.layout.sideRow + 2
        var y = step / 2
        try await send(.leftMouseDown, at: point(y: y, in: window), in: window)
        for _ in 0..<12 {
            y += step * 0.6 / 12
            try await send(.leftMouseDragged, at: point(y: y, in: window), in: window, pause: 5)
        }
        try await settle()
        let held = tops(browser)
        XCTAssertEqual(held[t[1].id], before[t[0].id], "the row passed has made way")
        XCTAssertEqual(held[t[2].id], before[t[2].id], "the others stay")
        XCTAssertEqual(held[t[3].id], before[t[3].id], "the others stay")
        try await send(.leftMouseUp, at: point(y: y, in: window), in: window)
        try await settle()
        XCTAssertEqual(browser.tabs.map(\.id), [t[1], t[0], t[2], t[3]].map(\.id))
        XCTAssertEqual(tops(browser)[t[2].id], before[t[2].id], "and stay when it is let go")
    }

    /// A pair's gap is two rows tall, its ghost drawn as tall as that, and
    /// the pair lands there whole.
    func testAPairsGapIsWhereItLands() async throws {
        let browser = makeBrowser(tabs: 6)
        let t = browser.tabs
        browser.pair(t[2], with: t[1], onLeft: false)
        browser.select(t[0])
        let window = makeWindow(browser, height: 400)
        try await settle()
        let before = tops(browser)
        let step = browser.layout.sideRow + 2
        var y = step + step / 2
        // Down past the row under it, to the place after it, quickly: not
        // resting across it, where letting go would make a split.
        try await send(.leftMouseDown, at: point(y: y, in: window), in: window)
        for _ in 0..<6 {
            y += step * 1.4 / 6
            try await send(.leftMouseDragged, at: point(y: y, in: window), in: window, pause: 5)
        }
        // Drawn, and not long enough for a pair's half to come apart.
        try await Task.sleep(for: .milliseconds(100))
        let held = tops(browser)
        let ghost = try XCTUnwrap(SideBar.planned.first { $0.id == AnyHashable("ghost") }, "a gap is shown")
        XCTAssertEqual(ghost.height, browser.layout.sideRow * 2, "two rows tall")
        XCTAssertEqual(held[t[3].id], before[t[1].id], "the row passed has made way")
        XCTAssertEqual(held[t[4].id], before[t[4].id], "the rows under the gap stay")
        try await send(.leftMouseUp, at: point(y: y, in: window), in: window)
        try await settle()
        XCTAssertEqual(Array(browser.tabs.map(\.id).prefix(4)), [t[0], t[3], t[1], t[2]].map(\.id), "it lands in the gap")
        XCTAssertEqual(tops(browser)[t[1].id], ghost.y, "where the gap was")
    }

    /// With tab groups on, a row carried on up over a group goes into it,
    /// where it is let go: the gap it had opened among its own rows closes.
    /// It stayed open, showing a place it would not land. The group opens
    /// a ghost where it would go in instead, and nothing moves when it is
    /// let go there.
    func testOverAGroupTheGapAmongTheRowsCloses() async throws {
        let browser = makeBrowser(tabs: 5)
        browser.prefs.usesTabGroups = true
        let t = browser.tabs
        let group = browser.addTabGroup(containing: t[0])
        // Not named as it is made: that field would take the press.
        browser.editingGroupID = nil
        browser.select(t[1])
        let window = makeWindow(browser, height: 400)
        try await settle()
        let rows = tops(browser)
        let heading = try XCTUnwrap(SideBar.planned.first { $0.id == AnyHashable(group) }, "the group is drawn")
        let step = browser.layout.sideRow + 2
        var y = try XCTUnwrap(rows[t[3].id]) + step / 2
        try await send(.leftMouseDown, at: point(y: y, in: window), in: window)
        // Up a place among the rows: a gap opens there.
        for _ in 0..<12 {
            y -= step * 1.2 / 12
            try await send(.leftMouseDragged, at: point(y: y, in: window), in: window, pause: 5)
        }
        try await settle()
        XCTAssertNotNil(SideBar.planned.first { $0.id == AnyHashable("ghost") }, "a gap among the rows")
        // On up, over the group's heading.
        let target = heading.y + 6
        for _ in 0..<12 {
            y -= (y - target) / 3
            try await send(.leftMouseDragged, at: point(y: y, in: window), in: window, pause: 5)
        }
        try await send(.leftMouseDragged, at: point(y: target, in: window), in: window, pause: 5)
        try await settle()
        XCTAssertNil(SideBar.planned.first { $0.id == AnyHashable("ghost") }, "over the group, no gap among the rows")
        let held = tops(browser)
        XCTAssertEqual(held[t[2].id], rows[t[2].id].map { $0 + step }, "the row it had passed is back in its place, under the group's ghost")
        XCTAssertEqual(held[t[4].id], rows[t[4].id], "the row under its own place stays: it gave that up")
        try await send(.leftMouseUp, at: point(y: target, in: window), in: window)
        try await settle()
        XCTAssertEqual(t[3].groupID, group, "it goes into the group")
        let after = tops(browser)
        for tab in [t[1], t[2], t[4]] { XCTAssertEqual(after[tab.id], held[tab.id], "no row moves when it is let go") }
    }

    /// A tab of a group carried along it: the rows of the group make way
    /// and the gap is where it lands, as for the loose rows. It showed
    /// nothing until it was let go, and then every row moved at once.
    func testAGroupsTabMakesWayAlongItsGroup() async throws {
        let (browser, t, group, window) = try await grouped()
        let before = SideBar.drawnMembers
        let step = browser.layout.sideRow + 2
        var y = try XCTUnwrap(before[t[1].id]).minY + 8
        try await send(.leftMouseDown, at: point(y: y, in: window), in: window)
        published = 0
        for _ in 0..<12 {
            y += step * 1.2 / 12
            try await send(.leftMouseDragged, at: point(y: y, in: window), in: window, pause: 5)
        }
        try await settle()
        XCTAssertEqual(published, 0, "nothing is published while it is carried")
        let held = SideBar.drawnMembers
        XCTAssertEqual(held[t[2].id]?.minY, before[t[1].id]?.minY, "the row passed has made way")
        XCTAssertEqual(held[t[3].id]?.minY, before[t[3].id]?.minY, "the rows under the gap stay")
        XCTAssertEqual(held[t[1].id]?.height, 0, "held, it keeps no room of its own")
        try await send(.leftMouseUp, at: point(y: y, in: window), in: window)
        try await settle()
        XCTAssertEqual(browser.tabs(in: group).map(\.id), [t[0], t[2], t[1], t[3]].map(\.id), "it lands in the gap")
        let after = SideBar.drawnMembers
        XCTAssertEqual(after[t[1].id]?.minY ?? 0, before[t[2].id]?.minY ?? 0, accuracy: 0.5, "where the gap was")
        for tab in [t[0], t[2], t[3]] {
            XCTAssertEqual(after[tab.id]?.minY, held[tab.id]?.minY, "no other row moves when it is let go")
        }
    }

    /// Carried out of its group over the loose rows: a ghost opens among
    /// them where it would land, its group keeps its room, and it lands
    /// in the ghost.
    func testAGroupsTabCarriedOutOpensItsPlaceAmongTheLoose() async throws {
        let (browser, t, group, window) = try await grouped()
        let rows = tops(browser)
        var y = try XCTUnwrap(SideBar.drawnMembers[t[3].id]).minY + 8
        let target = try XCTUnwrap(rows[t[5].id]) + 4
        try await send(.leftMouseDown, at: point(y: y, in: window), in: window)
        while y < target {
            y = min(target, y + 3)
            try await send(.leftMouseDragged, at: point(y: y, in: window), in: window, pause: 5)
        }
        try await settle()
        let ghost = try XCTUnwrap(SideBar.planned.first { $0.id == AnyHashable("ghost") }, "a ghost among the loose")
        let held = tops(browser)
        let members = SideBar.drawnMembers
        XCTAssertEqual(members[t[3].id]?.height, 0, "it gives its room in the group up")
        XCTAssertEqual(ghost.y, held[t[4].id].map { $0 + browser.layout.sideRow + 2 }, "under the row above where it is")
        try await send(.leftMouseUp, at: point(y: y, in: window), in: window)
        try await settle()
        XCTAssertNil(browser.group(of: t[3]), "out of its group")
        XCTAssertEqual(browser.looseRow.map(\.id), [t[4], t[3], t[5]].map(\.id), "where the ghost was")
        XCTAssertEqual(browser.tabs(in: group).count, 3)
        let after = tops(browser)
        XCTAssertEqual(after[t[3].id], ghost.y, "in the ghost's place")
        for tab in [t[4], t[5]] { XCTAssertEqual(after[tab.id], held[tab.id], "no row moves when it is let go") }
        for tab in t[0...2] { XCTAssertEqual(SideBar.drawnMembers[tab.id]?.minY, members[tab.id]?.minY, "nor any in the group") }
    }

    /// A loose row carried up over a group's tabs: a ghost opens among
    /// them where it would go in, and it lands there.
    func testALooseRowCarriedIntoAGroupOpensItsPlaceThere() async throws {
        let (browser, t, group, window) = try await grouped()
        let rows = tops(browser)
        let members = SideBar.drawnMembers
        var y = try XCTUnwrap(rows[t[4].id]) + 8
        // The top of the third tab of the group: before it.
        let target = try XCTUnwrap(members[t[2].id]).minY + 4
        try await send(.leftMouseDown, at: point(y: y, in: window), in: window)
        while y > target {
            y = max(target, y - 3)
            try await send(.leftMouseDragged, at: point(y: y, in: window), in: window, pause: 5)
        }
        try await settle()
        let held = SideBar.drawnMembers
        XCTAssertEqual(held[t[1].id]?.minY, members[t[1].id]?.minY, "the rows above the ghost stay")
        XCTAssertGreaterThan(held[t[2].id]?.minY ?? 0, members[t[2].id]?.minY ?? 0, "the row under it makes way")
        // Its place is where it was picked up, not moved down by the room
        // the ghost opened above it: moved, it jumped a row off the hand.
        XCTAssertEqual(tops(browser)[t[4].id], rows[t[4].id], "it is held where it was picked up")
        try await send(.leftMouseUp, at: point(y: y, in: window), in: window)
        try await settle()
        XCTAssertEqual(browser.tabs(in: group).map(\.id), [t[0], t[1], t[4], t[2], t[3]].map(\.id), "where the ghost was")
        XCTAssertEqual(SideBar.drawnMembers[t[2].id]?.minY, held[t[2].id]?.minY, "no other row moves when it is let go")
    }

    /// A tab carried along the top: the others slide over to show where it
    /// would land, the tabs are not moved (nor the window told) until it is
    /// let go, and it lands there. Moved at every tab it passed, each
    /// crossing published the whole window.
    func testATabCarriedAlongTheTopPublishesNothingUntilItIsLetGo() async throws {
        let browser = makeBrowser(tabs: 5)
        browser.prefs.defaultSidebar = false
        let t = browser.tabs
        browser.select(t[0])
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 1100, height: Shared.prefs.defaultLayout.strip),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: TabBar(browser: browser))
        window.orderFrontRegardless()
        XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "never on a screen")
        windows.append(window)
        try await settle()
        TabDrag.testPointer = NSPoint(x: window.frame.midX, y: window.frame.midY)
        defer { TabDrag.testPointer = nil }
        let y = Shared.prefs.defaultLayout.strip / 2
        // The second of five, each about 150 wide after the lights, carried
        // on past the middle of the fourth.
        var x: CGFloat = 330
        try await send(.leftMouseDown, at: NSPoint(x: x, y: y), in: window)
        try await settle()
        published = 0
        for _ in 0..<60 {
            x += 4
            try await send(.leftMouseDragged, at: NSPoint(x: x, y: y), in: window, pause: 5)
        }
        try await settle()
        XCTAssertEqual(published, 0, "nothing is published while it is carried")
        XCTAssertEqual(browser.tabs.map(\.id), t.map(\.id), "nor moved")
        try await send(.leftMouseUp, at: NSPoint(x: x, y: y), in: window)
        try await settle()
        XCTAssertEqual(browser.tabs.map(\.id), [t[0], t[2], t[3], t[1], t[4]].map(\.id), "it lands where it was shown")
    }

    /// Six tabs with groups on: the first four in a group, the last two
    /// loose under it, the column drawn.
    private func grouped() async throws -> (Browser, [Search.Tab], UUID, NSWindow) {
        let browser = makeBrowser(tabs: 6)
        browser.prefs.usesTabGroups = true
        let t = browser.tabs
        let group = browser.addTabGroup(containing: t[0])
        // Not named as it is made: that field would take the press.
        browser.editingGroupID = nil
        for tab in t[1...3] { browser.move(tab, toGroup: group) }
        browser.select(t[5])
        SideBar.drawnMembers = [:]
        let window = makeWindow(browser, height: 500)
        try await settle()
        XCTAssertEqual(browser.tabs(in: group).map(\.id), t[0...3].map(\.id))
        return (browser, t, group, window)
    }

    /// Each loose tab's row top in the plan last drawn (SideBar.planned).
    private func tops(_ browser: Browser) -> [UUID: CGFloat] {
        var found: [UUID: CGFloat] = [:]
        for tab in browser.tabs {
            let key = AnyHashable(browser.rowKey(tab))
            if let unit = SideBar.planned.first(where: { $0.id == key }) { found[tab.id] = unit.y }
        }
        return found
    }

    private func makeBrowser(tabs: Int) -> Browser {
        _ = NSApplication.shared
        activationPolicy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let previous = (prefs.defaultSidebar, prefs.usesTabGroups, prefs.splitView, prefs.listsPins, prefs.roomyTabs)
        restorePreferences = {
            (prefs.defaultSidebar, prefs.usesTabGroups, prefs.splitView, prefs.listsPins, prefs.roomyTabs) = previous
        }
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.prefs.defaultSidebar = true
        browser.prefs.addressLine = false
        browser.prefs.usesTabGroups = false
        browser.prefs.splitView = true
        browser.prefs.listsPins = false
        browser.prefs.roomyTabs = false
        for n in 0..<tabs {
            if browser.tabs.last?.isBlank == false { browser.newTab() }
            browser.tabs.last?.restore(url: URL(string: "about:blank#\(n)")!, title: "tab\(n)")
        }
        browser.objectWillChange.sink { [weak self] in self?.published += 1 }.store(in: &bag)
        return browser
    }

    private func makeWindow(_ browser: Browser, height: CGFloat) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: browser.prefs.sideWidth, height: height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SideBar(browser: browser, prefs: browser.prefs))
        window.orderFrontRegardless()
        XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "never on a screen")
        windows.append(window)
        return window
    }

    /// A point down the rows, from their top, in the window's terms.
    private func point(y: CGFloat, in window: NSWindow) -> NSPoint {
        NSPoint(x: 70, y: window.frame.height - Shared.prefs.defaultLayout.strip - y)
    }

    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(250))
    }

    private func send(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow, pause: Int = 30) async throws {
        let event = try XCTUnwrap(NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
            pressure: type == .leftMouseUp ? 0 : 1
        ))
        window.sendEvent(event)
        try await Task.sleep(for: .milliseconds(pause))
    }
}
