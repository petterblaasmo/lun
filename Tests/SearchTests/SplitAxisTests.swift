import AppKit
import WebKit
import XCTest
@testable import Search

/// A split's pages one above the other: where a tab is let go for it, what
/// Rotate keeps, what the stage makes of it, the divider lying down, the
/// keys, and what the session has. The slide is in Tests/split_slide.py, and
/// a turned split's life in the app in Tests/split_turned.py.
@MainActor
final class SplitAxisTests: XCTestCase {
    private var browsers: [Browser] = []
    private var windows: [NSWindow] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        Motion.testReduceMotion = nil
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.closeAll() }
        windows.removeAll()
        browsers.removeAll()
        try await Task.sleep(for: .milliseconds(100))
        try await super.tearDown()
    }

    private let all = Set(TabSplit.Edge.allCases)
    private let row = Set(TabSplit.Axis.horizontal.edges), column = Set(TabSplit.Axis.vertical.edges)

    // MARK: - where a tab is let go

    func testTheEdgesOfAPageAndItsCorners() {
        let page = CGSize(width: 650, height: 600)
        func at(_ x: CGFloat, _ y: CGFloat, of edges: Set<TabSplit.Edge>? = nil, shown: TabSplit.Edge? = nil) -> TabSplit.Edge? {
            TabSplit.Edge.at(CGPoint(x: x, y: y), on: page, of: edges ?? all, shown: shown, slack: TabDrag.slack)
        }
        XCTAssertEqual(at(10, 300), .left)
        XCTAssertEqual(at(640, 300), .right)
        XCTAssertEqual(at(325, 10), .top)
        XCTAssertEqual(at(325, 590), .bottom)
        XCTAssertNil(at(325, 300), "the middle is none of them")
        for y in [5, 595] as [CGFloat] {
            XCTAssertEqual(at(10, y), .left, "the corners are the sides'")
            XCTAssertEqual(at(640, y), .right)
        }
        // The sides as they were: 24 % of the width.
        XCTAssertEqual(at(155, 300), .left)
        XCTAssertNil(at(157, 300))
        // And 18 % of the height, 20 more once shown.
        XCTAssertEqual(at(325, 107), .top)
        XCTAssertNil(at(325, 109))
        XCTAssertEqual(at(325, 127, shown: .top), .top)
        XCTAssertNil(at(325, 129, shown: .top))
        XCTAssertNil(at(325, 127, shown: .bottom), "only the one shown goes further")
    }

    func testASplitOfMoreTakesOnlyTheEdgesItsWay() {
        let page = CGSize(width: 320, height: 600)
        func at(_ x: CGFloat, _ y: CGFloat, of edges: Set<TabSplit.Edge>) -> TabSplit.Edge? {
            TabSplit.Edge.at(CGPoint(x: x, y: y), on: page, of: edges)
        }
        XCTAssertNil(at(160, 5, of: row), "a row's page has no top to go to")
        XCTAssertEqual(at(5, 5, of: row), .left)
        XCTAssertNil(at(5, 300, of: column))
        XCTAssertEqual(at(5, 5, of: column), .top, "with no sides, the corners too")
        XCTAssertNil(at(5, 5, of: []))
    }

    /// Large enough to hit in a window 900 points wide: the page beside the
    /// column, and half of a pair there.
    func testTheBandsInASmallWindow() {
        for page in [CGSize(width: 650, height: 560), CGSize(width: 321, height: 560)] {
            let between = page.width - 2 * TabSplit.Edge.left.reach(in: page)
            XCTAssertGreaterThanOrEqual(between, 80, "\(page)")
            XCTAssertGreaterThanOrEqual(TabSplit.Edge.bottom.reach(in: page), 64, "\(page)")
        }
        let low = CGSize(width: 650, height: 100)
        XCTAssertEqual(TabSplit.Edge.top.reach(in: low), 50, "never past the page's middle")
    }

    func testWhichEdgesABrowserOffers() throws {
        try withBrowser { browser, t in
            XCTAssertEqual(browser.edges(for: t[1], beside: t[0]), all, "a page alone")
            XCTAssertEqual(browser.edges(for: t[0], beside: t[0]), [], "never beside itself")
            browser.pair(t[1], with: t[0], at: .right)
            XCTAssertEqual(browser.edges(for: t[1], beside: t[0]), all, "half of a pair on the other half turns it")
            XCTAssertEqual(browser.edges(for: t[2], beside: t[0]), row, "a third page goes into the row")
            browser.pair(t[2], with: t[1], at: .right)
            XCTAssertEqual(browser.edges(for: t[2], beside: t[0]), row, "nor is a row of three turned by one of its own")
            browser.pair(t[3], with: t[2], at: .right)
            XCTAssertEqual(browser.edges(for: t[4], beside: t[0]), [], "none on a full one")
            browser.detachSplit(t[0])
            browser.pair(t[1], with: t[0], at: .bottom)
            XCTAssertEqual(browser.edges(for: t[2], beside: t[0]), column, "and into the column")
        }
    }

    // MARK: - made

    func testLetGoAboveAndBelow() throws {
        try withBrowser { browser, t in
            browser.pair(t[2], with: t[0], at: .bottom)
            var split = try XCTUnwrap(browser.split(for: t[0]))
            XCTAssertEqual(split.axis, .vertical)
            XCTAssertEqual(split.tabs, [t[0].id, t[2].id], "below: after it")
            XCTAssertEqual(browser.activeID, t[2].id)
            browser.pair(t[1], with: t[0], at: .top)
            split = try XCTUnwrap(browser.split(for: t[0]))
            XCTAssertEqual(split.tabs, [t[1].id, t[0].id, t[2].id], "above: before it")
            XCTAssertEqual(split.axis, .vertical, "a column of three")
            XCTAssertEqual(browser.tabs.prefix(3).map(\.id), split.tabs, "in the row too")
            // Open in Split View, and a tab held across another in the column.
            browser.pair(t[3], with: t[2], onLeft: false)
            XCTAssertEqual(browser.split(for: t[0])?.tabs.last, t[3].id, "after the last, under it")
            XCTAssertEqual(browser.split(for: t[0])?.axis, .vertical)
        }
    }

    /// The same split goes on: its name, Scroll Together, its place.
    func testAHalfLetGoAtAnotherEdgeTurnsThePairItIsIn() throws {
        try withBrowser { browser, t in
            browser.pair(t[1], with: t[0], at: .right)
            browser.toggleScrollTogether()
            let first = try XCTUnwrap(browser.split(for: t[0]))
            browser.rename(split: first.id, to: "Invoices")
            browser.pair(t[1], with: t[0], at: .bottom)
            var now = try XCTUnwrap(browser.split(for: t[0]))
            XCTAssertEqual(now.tabs, [t[0].id, t[1].id])
            XCTAssertEqual(now.axis, .vertical)
            browser.pair(t[1], with: t[0], at: .left)
            now = try XCTUnwrap(browser.split(for: t[0]))
            XCTAssertEqual(now.tabs, [t[1].id, t[0].id])
            XCTAssertEqual(now.axis, .horizontal)
            XCTAssertEqual([now.id.uuidString, now.name], [first.id.uuidString, "Invoices"])
            XCTAssertTrue(now.scrollsTogether)
            XCTAssertEqual(browser.tabs.map(\.id), [t[1].id, t[0].id, t[2].id, t[3].id, t[4].id])
            XCTAssertEqual(browser.splits.count, 1)
        }
    }

    func testCommandZTurnsItBack() throws {
        try withBrowser { browser, t in
            browser.pair(t[1], with: t[0], at: .right)
            browser.pair(t[1], with: t[0], at: .bottom)
            XCTAssertTrue(browser.canUndoMove, "turned is a step, though the pages and their shares are the same")
            browser.undoMove()
            XCTAssertEqual(browser.split(for: t[0])?.axis, .horizontal)
            XCTAssertEqual(browser.split(for: t[0])?.tabs, [t[0].id, t[1].id])
        }
    }

    func testClosedAndReopenedItLiesAsItDid() throws {
        try withBrowser { browser, t in
            browser.pair(t[1], with: t[0], at: .top)
            browser.close(t[1])
            XCTAssertNil(browser.split(for: t[0]))
            browser.reopen()
            var split = try XCTUnwrap(browser.split(for: t[0]))
            XCTAssertEqual(split.axis, .vertical)
            XCTAssertEqual(split.right, t[0].id, "above it again")
            // Both at once.
            browser.closeSplit()
            XCTAssertTrue(browser.splits.isEmpty)
            browser.reopen()
            split = try XCTUnwrap(browser.splits.first)
            XCTAssertEqual(split.axis, .vertical)
        }
    }

    // MARK: - Rotate

    func testRotateKeepsTheOrderAndTheShares() throws {
        // Sites, as the session has no blank page in it, nor a split of two.
        try withBrowser(sites: true) { browser, t in
            browser.rotateSplit()
            XCTAssertTrue(browser.splits.isEmpty, "nothing to turn")
            browser.pair(t[1], with: t[0], at: .right)
            browser.pair(t[2], with: t[1], at: .right)
            let split = try XCTUnwrap(browser.activeSplit)
            browser.setSplitSizes(split.id, [0.5, 0.2, 0.3])
            let before = try XCTUnwrap(browser.activeSplit)
            browser.rotateSplit()
            let turned = try XCTUnwrap(browser.activeSplit)
            XCTAssertEqual(turned.axis, .vertical)
            XCTAssertEqual(turned.tabs, before.tabs)
            XCTAssertEqual(turned.sizes, before.sizes)
            let written = browser.session(browser.tabs, active: browser.activeID, groups: browser.tabGroups, splits: browser.splits)
            XCTAssertEqual(written.splits.map(\.axis), [.vertical])
            let read = try JSONDecoder().decode(Session.Split.self, from: JSONEncoder().encode(try XCTUnwrap(written.splits.first)))
            XCTAssertEqual(read.axis, .vertical, "kept in the file")
            browser.rotateSplit()
            XCTAssertEqual(browser.activeSplit, before, "twice is where it was")
        }
    }

    // MARK: - the keys

    func testUpAndDownWhereThePagesLieSo() throws {
        try withBrowser { browser, t in
            @MainActor func run(_ id: String) { Command.named(id)?.run(browser) }
            @MainActor func offered(_ typed: String) -> [String] { AddressCommand.listed(typed, in: browser).compactMap(\.commandID) }
            browser.pair(t[1], with: t[0], at: .right)
            run("tabs.focusUpperPane")
            XCTAssertEqual(browser.activeID, t[1].id, "side by side, up is the page's own")
            XCTAssertEqual(offered("focus left"), ["tabs.focusLeftPane"])
            XCTAssertEqual(offered("focus upper"), [])
            run("tabs.rotateSplit")
            XCTAssertEqual(browser.activeSplit?.axis, .vertical)
            run("tabs.focusUpperPane")
            XCTAssertEqual(browser.activeID, t[0].id)
            run("tabs.focusUpperPane")
            XCTAssertEqual(browser.activeID, t[0].id, "none past the first")
            run("tabs.focusLowerPane")
            XCTAssertEqual(browser.activeID, t[1].id)
            run("tabs.focusLeftPane")
            XCTAssertEqual(browser.activeID, t[0].id, "the sides' go on stepping through")
            XCTAssertEqual(offered("focus upper"), ["tabs.focusUpperPane"])
            XCTAssertEqual(offered("focus left"), [])
        }
        for (id, key) in [("tabs.focusUpperPane", "up"), ("tabs.focusLowerPane", "down")] {
            XCTAssertEqual(Command.all.filter { $0.defaultKey == KeyCombo(key, control: true) }.map(\.id), [id])
        }
    }

    // MARK: - the stage

    func testTheStageLaysThemOneAboveTheOther() throws {
        let (stage, tabs) = try stage(CGSize(width: 900, height: 600), pages: 3)
        stage.show(tabs, split: TabSplit(tabs: tabs.map(\.id), axis: .vertical, sizes: [0.5, 0.25, 0.25]), focused: tabs[0].id)
        stage.layoutSubtreeIfNeeded()
        // 586 between two gutters: 293, and two of 146.5 brought to 160.
        let frames = tabs.compactMap { $0.built?.superview?.frame }
        XCTAssertEqual(frames, [CGRect(x: 0, y: 0, width: 900, height: 266), CGRect(x: 0, y: 273, width: 900, height: 160),
                                CGRect(x: 0, y: 440, width: 900, height: 160)])
        XCTAssertEqual(stage.dividerFrames, [[0, 266, 900, 7], [0, 433, 900, 7]])
        XCTAssertTrue(dividers(stage).filter { !$0.isHidden }.allSatisfy(\.lies))
    }

    func testTooLowForTwoItShowsTheOneWithTheKeys() throws {
        let (stage, tabs) = try stage(CGSize(width: 900, height: 320), pages: 2)
        stage.show(tabs, split: TabSplit(tabs: tabs.map(\.id), axis: .vertical), focused: tabs[1].id)
        stage.layoutSubtreeIfNeeded()
        XCTAssertNil(tabs[0].built?.superview)
        XCTAssertEqual(tabs[1].built?.superview?.frame, stage.bounds)
        XCTAssertEqual(stage.dividerFrames, [])
        stage.show(tabs, split: TabSplit(tabs: tabs.map(\.id)), focused: tabs[1].id)
        stage.layoutSubtreeIfNeeded()
        XCTAssertNotNil(tabs[0].built?.superview, "side by side both have room")
        XCTAssertFalse(try rotate(in: stage).isEnabled, "and there is none to rotate them")
        stage.setFrameSize(NSSize(width: 900, height: 330))
        stage.layoutSubtreeIfNeeded()
        XCTAssertTrue(try rotate(in: stage).isEnabled)
    }

    func testOnlyThePageOnTopIsSquareUnderTheRows() throws {
        let (stage, tabs) = try stage(CGSize(width: 900, height: 600), pages: 2)
        stage.show(tabs, split: TabSplit(tabs: tabs.map(\.id), axis: .vertical), focused: tabs[0].id)
        stage.clip(card: nil, corner: 10, squareTop: true)
        stage.joined = true
        stage.layoutSubtreeIfNeeded()
        let slots = tabs.compactMap { $0.built?.superview as? StageView }
        XCTAssertEqual(slots.map(\.squaresTop), [true, false])
        XCTAssertEqual(slots.map(\.joined), [true, false])
        stage.show(tabs, split: TabSplit(tabs: tabs.map(\.id)), focused: tabs[0].id)
        stage.layoutSubtreeIfNeeded()
        XCTAssertEqual(slots.map(\.squaresTop), [true, true], "side by side, both")
        XCTAssertEqual(slots.map(\.joined), [true, true])
    }

    // MARK: - its divider

    func testTheLyingDividerFollowsTheHandUpAndDown() throws {
        let (stage, tabs) = try stage(CGSize(width: 900, height: 607), pages: 2)
        let split = TabSplit(tabs: tabs.map(\.id), axis: .vertical)
        var kept: [[Double]] = []
        stage.onCommit = { id, sizes in
            XCTAssertEqual(id, split.id)
            kept.append(sizes)
        }
        stage.show(tabs, split: split, focused: tabs[0].id)
        stage.layoutSubtreeIfNeeded()
        let line = try XCTUnwrap(dividers(stage).first)
        XCTAssertEqual(line.frame, CGRect(x: 0, y: 300, width: 900, height: 7))

        func hand(_ kind: NSEvent.EventType, _ y: CGFloat, clicks: Int = 1) throws {
            // Across the window as it likes: only up and down counts.
            let event = try XCTUnwrap(NSEvent.mouseEvent(
                with: kind, location: stage.convert(CGPoint(x: y / 2, y: y), to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: stage.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1))
            switch kind {
            case .leftMouseDown: line.mouseDown(with: event)
            case .leftMouseDragged: line.mouseDragged(with: event)
            default: line.mouseUp(with: event)
            }
        }
        func upper() -> CGFloat { tabs[0].built?.superview?.frame.height ?? 0 }

        try hand(.leftMouseDown, 303.5)
        try hand(.leftMouseDragged, 318.5)
        XCTAssertEqual(upper(), 300, accuracy: 0.001, "even holds on for a bit")
        try hand(.leftMouseDragged, 423.5)
        XCTAssertEqual(upper(), 420, accuracy: 0.001)
        try hand(.leftMouseDragged, 600)
        XCTAssertEqual(upper(), 440, accuracy: 0.001, "the lower page keeps its 160")
        try hand(.leftMouseDragged, 5)
        XCTAssertEqual(upper(), 160, accuracy: 0.001, "and so does the upper")
        try hand(.leftMouseDragged, 313)
        XCTAssertEqual(upper(), 300, accuracy: 0.001, "near even, it settles there")
        try hand(.leftMouseDragged, 243.5)
        try hand(.leftMouseUp, 243.5)
        XCTAssertEqual(try XCTUnwrap(kept.last)[0], 0.4, accuracy: 0.0001)
        try hand(.leftMouseDown, 243.5, clicks: 2)
        XCTAssertEqual(kept.last, [0.5, 0.5], "a double click makes them even")
        XCTAssertEqual(line.accessibilityOrientation(), .horizontal)
    }

    func testTheDividersMenuRotates() throws {
        let (stage, tabs) = try stage(CGSize(width: 900, height: 600), pages: 2)
        stage.show(tabs, split: TabSplit(tabs: tabs.map(\.id)), focused: tabs[0].id)
        stage.layoutSubtreeIfNeeded()
        var asked: [PaneStage.Action] = []
        stage.onAction = { asked.append($0) }
        let item = try rotate(in: stage)
        XCTAssertTrue(item.isEnabled)
        _ = try (item.target as? NSObject)?.perform(XCTUnwrap(item.action), with: item)
        XCTAssertEqual(asked, [.rotate])
        XCTAssertFalse(try XCTUnwrap(dividers(stage).first).lies)
    }

    /// Turned, each page slides from where it was to where it lies: nothing
    /// is a cut, and nothing goes round by another place.
    func testTurnedThePagesSlideToTheirPlaces() throws {
        Motion.testReduceMotion = false
        let (stage, tabs) = try stage(CGSize(width: 907, height: 607), pages: 2)
        var split = TabSplit(tabs: tabs.map(\.id))
        stage.show(tabs, split: split, focused: tabs[0].id)
        stage.layoutSubtreeIfNeeded()
        split.axis = .vertical
        stage.show(tabs, split: split, focused: tabs[0].id)
        stage.layoutSubtreeIfNeeded()
        let moves = stage.motionNow
        XCTAssertEqual(moves.compactMap { $0["from"] }, [[0, 0, 450, 607], [457, 0, 450, 607]])
        XCTAssertEqual(moves.compactMap { $0["to"] }, [[0, 0, 907, 300], [0, 307, 907, 300]])
    }

    // MARK: - the address field on a low page

    func testTheFieldsListFitsALowPage() {
        XCTAssertEqual(Omnibox.top(in: CGSize(width: 900, height: 800)), 192, accuracy: 0.01, "a page of its own as it was")
        XCTAssertGreaterThan(Omnibox.rows(in: CGSize(width: 900, height: 800)), 8)
        for height in stride(from: 160, through: 500, by: 20) as StrideThrough<CGFloat> {
            let page = CGSize(width: 900, height: height)
            let rows = Omnibox.rows(in: page)
            XCTAssertGreaterThanOrEqual(rows, 2)
            guard rows > 2 else { continue }
            // Half of the last one showing says there are more.
            XCTAssertLessThanOrEqual(Omnibox.under(in: page) + 17 + (CGFloat(rows) - 0.5) * 44, height, "\(height)")
        }
    }

    // MARK: - helpers

    private func dividers(_ stage: PaneStage) -> [PaneDivider] { stage.subviews.compactMap { $0 as? PaneDivider } }

    private func rotate(in stage: PaneStage) throws -> NSMenuItem {
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                     windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        let menu = try XCTUnwrap(dividers(stage).first?.menu(for: event))
        return try XCTUnwrap(menu.items.first { $0.title == "Rotate" })
    }

    /// A stage of that size with as many pages, in a window off every screen.
    private func stage(_ size: CGSize, pages: Int) throws -> (PaneStage, [Search.Tab]) {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        let tabs = (0..<pages).map { _ in browser.benchOpen(URL(string: "about:blank")!) }
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let holder = NSView(frame: NSRect(origin: .zero, size: size))
        window.contentView = holder
        window.orderFrontRegardless()
        XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "never on a screen")
        windows.append(window)
        let stage = PaneStage(frame: holder.bounds)
        holder.addSubview(stage)
        return (stage, tabs)
    }

    private func withBrowser(sites: Bool = false, _ body: (Browser, [Search.Tab]) throws -> Void) rethrows {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        let prefs = browser.prefs
        let saved = (prefs.usesTabGroups, prefs.splitView)
        defer { (prefs.usesTabGroups, prefs.splitView) = saved }
        prefs.usesTabGroups = false
        prefs.splitView = true
        for number in 1...5 {
            if browser.tabs.last?.isBlank == false { browser.newTab() }
            browser.tabs.last?.restore(url: URL(string: sites ? "https://tab\(number).example/" : "about:blank#\(number)")!, title: "Tab \(number)")
        }
        let tabs = Array(browser.tabs.suffix(5))
        browser.select(tabs[0])
        try body(browser, tabs)
    }
}
