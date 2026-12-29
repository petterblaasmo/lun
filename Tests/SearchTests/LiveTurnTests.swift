import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The ground of the tab in front as another tab is picked (LiveTurn): there
/// under the new one from the first frame, faded where it was, and never on
/// a tab between. Down the side, across the top and among pinned squares,
/// drawn in a window far off every screen.
@MainActor
final class LiveTurnTests: XCTestCase {
    private var windows: [NSWindow] = []
    private var browsers: [Browser] = []
    private var was = (liquid: false, sidebar: false, glass: false, reading: false, cards: false)
    private var reduce: Bool?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        let prefs = Shared.prefs
        was = (prefs.liquidTabs, prefs.defaultSidebar, prefs.glass, prefs.showsReading, prefs.cards)
        reduce = Motion.testReduceMotion
        Motion.testReduceMotion = false
        prefs.liquidTabs = false
        prefs.glass = false
        prefs.showsReading = false
        prefs.cards = false
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.closeAll() }
        windows.removeAll()
        browsers.removeAll()
        Motion.testReduceMotion = reduce
        let prefs = Shared.prefs
        (prefs.liquidTabs, prefs.defaultSidebar, prefs.glass, prefs.showsReading, prefs.cards) = was
        try await super.tearDown()
    }

    func testTheGroundIsThereAtOnceDownTheSide() async throws {
        try await film("down the side", sidebar: true)
    }

    func testTheGroundIsThereAtOnceAcrossTheTop() async throws {
        try await film("across the top", sidebar: false)
    }

    /// Alone in its test, as the two above: pins are the space's, and every
    /// window open shows them.
    func testTheGroundIsThereAtOnceAmongPins() async throws {
        try await film("pinned", sidebar: false, pinned: true)
    }

    private func film(_ name: String, sidebar: Bool, pinned: Bool = false) async throws {
        Shared.prefs.defaultSidebar = sidebar
        let browser = try await window()
        if pinned {
            for tab in browser.tabs { browser.pin(tab) }
            try await Task.sleep(for: .milliseconds(500))
        }
        let tabs = browser.tabs
        XCTAssertEqual(tabs.count, 5, "\(name): the tabs made here and no more")
        // Where each tab's ground goes, and how it looks there and away.
        var spots: [CGPoint] = []
        for tab in tabs {
            browser.select(tab)
            try await Task.sleep(for: .milliseconds(500))
            let frame = try XCTUnwrap(sidebar ? SideBar.liveRows[tab.id] : TabBar.liveItems[tab.id], "\(name): \(tab.title) laid out")
            // Near its end, past any title, short of the cross; beside
            // the mark of a pin.
            spots.append(pinned ? CGPoint(x: frame.minX + 4, y: frame.midY) : CGPoint(x: frame.maxX - 34, y: frame.minY + 5))
        }
        let first = try XCTUnwrap(tabs.first), last = try XCTUnwrap(tabs.last)
        browser.select(first)
        try await Task.sleep(for: .milliseconds(500))
        let before = try grounds(browser, spots)
        browser.select(last)
        var film: [[CGFloat]] = []
        for _ in 0..<40 {
            try await Task.sleep(for: .milliseconds(8))
            film.append(try grounds(browser, spots))
        }
        try await Task.sleep(for: .milliseconds(500))
        let after = try grounds(browser, spots)
        let depth = abs(before[0] - after[0])
        XCTAssertGreaterThan(depth, 0.015, "\(name): a live ground can be told from none")

        // The first frame drawn since: what came before it is the wait for
        // a busy Mac to draw at all.
        let opening = try XCTUnwrap(film.first { zip($0, before).contains { abs($0 - $1) > 0.004 } }, "\(name): drawn again")
        XCTAssertEqual(opening[spots.count - 1], after[spots.count - 1], accuracy: depth / 4,
                       "\(name): the tab picked has its ground at once")
        for (at, frame) in film.enumerated() {
            // Two see-through greys at once are darker than either: the
            // tab left went dark for a moment on its way out.
            for end in [0, spots.count - 1] {
                let (low, high) = (min(before[end], after[end]), max(before[end], after[end]))
                XCTAssertGreaterThanOrEqual(frame[end], low - depth / 4, "\(name): frame \(at), tab \(end) no darker than in front")
                XCTAssertLessThanOrEqual(frame[end], high + depth / 4, "\(name): frame \(at), tab \(end) no paler than at rest")
            }
            for between in 1..<(spots.count - 1) {
                XCTAssertEqual(frame[between], before[between], accuracy: depth / 4,
                               "\(name): frame \(at), nothing on tab \(between)")
            }
        }
        print("LIVETURN \(name): last tab's ground", film.map { String(format: "%.3f", $0[0]) }.joined(separator: " "))
    }

    /// A split's own ground, under both its halves or, down the side, under
    /// the one with the keys, fades as a tab's does once another tab is picked. It went in one frame, down the side, across
    /// the top and in the column of icons.
    func testASplitsGroundFadesToo() async throws {
        let browser = filled()
        let pages = Array(browser.tabs.prefix(2))
        for (name, kind) in [("down the side", PairHost.Kind.side), ("across the top", .top), ("as icons", .icons)] {
            let turn = PairTurn()
            let host = NSHostingView(rootView: PairHost(turn: turn, kind: kind, browser: browser, pages: pages))
            // Where the split's ground shows: on the half without the keys,
            // by its far corner, and down the side on the one with them,
            // past its title: that page alone is the card there.
            let spot = switch kind {
            case .side: CGPoint(x: 180, y: 9)
            case .top: CGPoint(x: 180, y: 9)
            case .icons: CGPoint(x: 16, y: 61)
            }
            try await show(host)
            let live = try lightness(of: host, at: spot)
            // A busy Mac can be past the whole fade before it draws again.
            var between = 0
            for _ in 0..<5 where between == 0 {
                turn.live = false
                var film: [CGFloat] = []
                for _ in 0..<30 {
                    try await Task.sleep(for: .milliseconds(8))
                    film.append(try lightness(of: host, at: spot))
                }
                try await Task.sleep(for: .milliseconds(400))
                let resting = try lightness(of: host, at: spot)
                XCTAssertGreaterThan(resting - live, 0.3, "\(name): the two grounds can be told apart")
                between = film.filter { $0 > live + 0.05 && $0 < resting - 0.05 }.count
                turn.live = true
                try await Task.sleep(for: .milliseconds(400))
            }
            XCTAssertGreaterThan(between, 0, "\(name): the split's ground fades")
        }
    }

    /// What a pick still moves: the row a folded group, or a folded folder of
    /// pins, shows the tab in front in, and the rows of a group that opens
    /// for it.
    func testOnlyAFoldedAwayTabMovesTheRows() throws {
        let prefs = Shared.prefs
        let groups = prefs.usesTabGroups
        prefs.usesTabGroups = true
        defer { prefs.usesTabGroups = groups }
        let browser = filled()
        let tabs = browser.tabs
        let group = TabGroup(id: UUID(), name: "Work", collapsed: false)
        browser.tabGroups = [group]
        tabs[1].groupID = group.id
        tabs[2].groupID = group.id

        /// Whether the rows slide for something.
        func slides(_ act: () -> Void) -> Bool {
            let was = browser.rowsTurned
            act()
            return browser.rowsTurned != was
        }
        XCTAssertFalse(slides { browser.select(tabs[3]) }, "a loose tab is always shown")
        XCTAssertFalse(slides { browser.select(tabs[1]) }, "and so is one in an open group")
        XCTAssertFalse(slides { browser.toggleTabGroup(group.id) }, "folding has a motion of its own")
        XCTAssertTrue(slides { browser.select(tabs[3]) }, "the row the folded group showed goes")
        XCTAssertTrue(slides { browser.select(tabs[2]) }, "the group opens for the tab picked in it")
        XCTAssertFalse(slides { browser.select(tabs[4]) }, "and is open from then on")
    }

    // MARK: -

    private func filled() -> Browser {
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.welcoming = false
        for word in ["One", "Two", "Three", "Four", "Five"] {
            if browser.tabs.last?.isBlank == false { browser.newTab() }
            browser.tabs.last?.restore(url: URL(string: "about:blank#\(word)")!, title: word)
        }
        return browser
    }

    private func window() async throws -> Browser {
        let browser = filled()
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 1000, height: 420),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = NSHostingView(rootView: ContentView(browser: browser))
        browser.window = window
        window.orderFrontRegardless()
        windows.append(window)
        try await Task.sleep(for: .milliseconds(1200))
        return browser
    }

    /// A view alone, in a window far off every screen.
    private func show(_ host: NSView) async throws {
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 200, height: 120),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = host
        window.orderFrontRegardless()
        windows.append(window)
        try await Task.sleep(for: .milliseconds(500))
    }

    private func lightness(of host: NSView, at spot: CGPoint) throws -> CGFloat {
        try XCTUnwrap(lightness(of: host, at: [spot]).first)
    }

    /// How light the window is at each spot, 0 to 1, as it is drawn now.
    private func grounds(_ browser: Browser, _ spots: [CGPoint]) throws -> [CGFloat] {
        try lightness(of: XCTUnwrap(browser.window?.contentView), at: spots)
    }

    private func lightness(of host: NSView, at spots: [CGPoint]) throws -> [CGFloat] {
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / host.bounds.width
        return try spots.map { spot in
            let colour = try XCTUnwrap(rep.colorAt(x: Int(spot.x * scale), y: Int(spot.y * scale))?.usingColorSpace(.sRGB))
            return (colour.redComponent + colour.greenComponent + colour.blueComponent) / 3
        }
    }
}

/// Whether a split is in front, for a view of it alone.
@MainActor
private final class PairTurn: ObservableObject {
    @Published var live = true
}

/// A split as each layout draws it, on white, its two grounds further apart
/// than they are in the window: there they are a few steps of grey from each
/// other, with hardly room for a shade between.
private struct PairHost: View {
    enum Kind { case side, top, icons }

    @ObservedObject var turn: PairTurn
    let kind: Kind
    let browser: Browser
    let pages: [Search.Tab]

    private static let greys: Greys = {
        let clear = Color.clear, front = Color.black.opacity(0.6), rest = Color.black.opacity(0.1)
        return Greys(wash: front, hover: clear, tile: rest, tileHover: rest, pinLive: clear,
                     washOnTile: clear, hoverOnTile: clear, raised: front, lifts: false,
                     muted: .black, faint: .black, hairlineOnTile: clear, hairlineOnRaised: clear)
    }()

    var body: some View {
        Group {
            switch kind {
            case .side, .top:
                SplitTabItem(browser: browser, prefs: browser.prefs, pages: pages,
                             width: kind == .top ? 200 : nil, height: 36, live: turn.live,
                             focusedID: pages.first?.id, interactive: false)
            case .icons:
                IconPair(browser: browser, prefs: browser.prefs, pages: pages, live: turn.live,
                         focusedID: pages.first?.id, interactive: false)
            }
        }
        .frame(width: 200, height: 120, alignment: .topLeading)
        .environment(\.greys, Self.greys)
        .background(Color.white)
    }
}
