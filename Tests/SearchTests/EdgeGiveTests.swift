import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The column's edge pulled past its widest and its narrowest: how far it
/// gives, what the hand is told, and what is kept (EdgeGive.swift). That the
/// page goes along without being laid out again is in ColumnDragTests.
@MainActor
final class EdgeGiveTests: XCTestCase {
    private var windows: [NSWindow] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        windows = []
    }

    func testTheEdgeGivesLessAndLessPastItsLimits() {
        func give(_ wanted: CGFloat, narrows: Bool = false) -> CGFloat {
            SideBar.give(wanted, narrows: narrows, reduced: false)
        }
        for wanted in stride(from: Metrics.sideMin, through: Metrics.sideMax, by: 1) {
            XCTAssertEqual(give(wanted), 0, "nothing at \(wanted), inside them")
        }
        // Never back as the hand goes on, never as far as the hand, never
        // past its reach.
        var was: CGFloat = 0, steps: [CGFloat] = []
        for over in stride(from: CGFloat(1), through: 400, by: 1) {
            let now = give(Metrics.sideMax + over)
            XCTAssertGreaterThanOrEqual(now, was, "\(over)")
            XCTAssertLessThanOrEqual(now, min(over, SideBar.giveReach), "\(over)")
            XCTAssertEqual(give(Metrics.sideMin - over), -now, "the same past the narrowest, the other way")
            if over.truncatingRemainder(dividingBy: 20) == 0, over <= 80 { steps.append(now - (steps.reduce(0, +))) }
            was = now
        }
        XCTAssertEqual(give(Metrics.sideMax + 60), 11, "sixty points past, eleven")
        XCTAssertEqual(steps, steps.sorted(by: >), "each twenty points of the hand give less: \(steps)")
        XCTAssertGreaterThan(give(Metrics.sideMax + 2), 0, "seen at once")
    }

    func testTheEdgeStandsOnWholePixels() {
        for scale in [CGFloat(1), 2, 3] {
            for over in stride(from: CGFloat(0.5), through: 90, by: 0.5) {
                let pixels = SideBar.give(Metrics.sideMax + over, narrows: false, scale: scale, reduced: false) * scale
                XCTAssertEqual(pixels, pixels.rounded(), accuracy: 0.0001, "\(over) at \(scale)x")
            }
        }
    }

    func testItStopsWhereThePullDoesSomethingElseAndUnderReduceMotion() {
        for wanted in [Metrics.sideMin - 1, Metrics.narrowLine, Metrics.narrowLine - 40] {
            XCTAssertEqual(SideBar.give(wanted, narrows: true, reduced: false), 0, "to icons from \(wanted)")
        }
        XCTAssertGreaterThan(SideBar.give(Metrics.sideMax + 30, narrows: true, reduced: false), 0, "its widest gives all the same")
        for wanted in [CGFloat(0), Metrics.sideMin - 60, Metrics.sideMax + 60] {
            XCTAssertEqual(SideBar.give(wanted, narrows: false, reduced: true), 0, "the hard stop at \(wanted)")
        }
    }

    /// What the page is laid out for as the edge is taken: never less room
    /// than the narrowest the column is drawn.
    func testThePageHasWhatTheNarrowestGives() {
        XCTAssertEqual(SideBar.leastDrawn(narrows: true, reduced: false), Metrics.sideMin)
        XCTAssertEqual(SideBar.leastDrawn(narrows: false, reduced: true), Metrics.sideMin)
        let least = SideBar.leastDrawn(narrows: false, reduced: false)
        XCTAssertLessThanOrEqual(least, Metrics.sideMin + SideBar.give(-10_000, narrows: false, reduced: false))
    }

    func testWhatIsOnlyGivenIsToldFromTheWidth() {
        let edges = HeldEdges()
        XCTAssertEqual(edges.given, 0, "let go")
        for (side, given) in [(300, 0), (Metrics.sideMax, 0), (Metrics.sideMax + 7, 7), (Metrics.sideMin, 0), (Metrics.sideMin - 4, -4)] as [(CGFloat, CGFloat)] {
            edges.side = side
            XCTAssertEqual(edges.given, given, "\(side)")
        }
    }

    /// Pulled by its own edge: one tap as each limit is reached, none while
    /// it is held past it or going away again, and the width kept is the
    /// limit's, at once. The page is let go of only once the edge is back.
    func testAPullPastTheLimitsTapsOnceAndKeepsTheLimit() async throws {
        let browser = Browser(record: WindowRecord())
        browser.welcoming = false
        let prefs = browser.prefs
        let was = (prefs.defaultSidebar, prefs.sideIcons, prefs.sidePosition, prefs.narrowed, prefs.narrowsToIcons, prefs.sideWidth)
        let reduced = Motion.testReduceMotion
        Motion.testReduceMotion = false
        defer {
            (prefs.defaultSidebar, prefs.sideIcons, prefs.sidePosition, prefs.narrowed, prefs.narrowsToIcons, prefs.sideWidth) = was
            Motion.testReduceMotion = reduced
            Touch.listener = nil
            browser.closeAll()
        }
        (prefs.defaultSidebar, prefs.sideIcons, prefs.sidePosition, prefs.narrowed, prefs.narrowsToIcons, prefs.sideWidth)
            = (true, false, .left, false, false, 300)
        var told: [CGFloat?] = []
        let host = NSHostingView(rootView: SideBar(browser: browser, prefs: prefs, onDrag: { told.append($0) })
            .frame(width: 500, height: 360, alignment: .leading))
        host.frame = CGRect(x: 0, y: 0, width: 500, height: 360)
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 500, height: 360),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        windows.append(window)
        try await Task.sleep(for: .milliseconds(200))

        func edge() throws -> EdgeHandle.Edge {
            func find(_ view: NSView) -> EdgeHandle.Edge? {
                (view as? EdgeHandle.Edge) ?? view.subviews.lazy.compactMap(find).first
            }
            return try XCTUnwrap(find(host), "the column has its edge")
        }
        /// Where the column's edge is drawn.
        func stands() throws -> CGFloat {
            host.layoutSubtreeIfNeeded()
            let grip = try edge()
            return grip.convert(grip.bounds, to: host).maxX
        }
        var taps: [Touch] = []
        Touch.listener = { taps.append($0) }
        func pull(_ wanted: CGFloat, _ expected: [Touch]) async throws {
            taps = []
            try edge().handle?.pulled(wanted - 300)
            try await Task.sleep(for: .milliseconds(20))
            XCTAssertEqual(taps, expected, "at \(wanted)")
            let width = SideBar.held(wanted, narrows: false).width ?? 0
            // To the pixel, which is the screen's to say.
            XCTAssertEqual(try XCTUnwrap(told.last ?? nil), width + SideBar.give(wanted, narrows: false, reduced: false),
                           accuracy: 0.5, "at \(wanted)")
        }

        for (wanted, expected) in [(430, []), (446, [.notch]), (500, []), (441, []), (436, []), (440, [.notch]),
                                   (130, []), (118, [.notch]), (60, []), (122, []), (500, [.notch])] as [(CGFloat, [Touch])] {
            try await pull(wanted, expected)
        }
        XCTAssertEqual(try stands(), Metrics.sideMax + 11, accuracy: 0.5, "the column goes on past its widest")
        XCTAssertEqual(prefs.sideWidth, 300, "and nothing is kept while it is held")

        taps = []
        try edge().handle?.ended()
        XCTAssertEqual(prefs.sideWidth, Metrics.sideMax, "the limit is what is kept")
        XCTAssertNotNil(told.last ?? nil, "the page waits for the edge to be back")
        try await Task.sleep(for: .milliseconds(900))
        XCTAssertNil(told.last ?? nil, "and is let go of then")
        XCTAssertEqual(try stands(), Metrics.sideMax, accuracy: 0.5)
        XCTAssertEqual(taps, [], "coming back taps nobody")

        // Under Reduce Motion the edge stops where it did, and is let go at once.
        Motion.testReduceMotion = true
        try edge().handle?.pulled(60)
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(told.last ?? nil, Metrics.sideMax)
        XCTAssertEqual(try stands(), Metrics.sideMax, accuracy: 0.5)
        try edge().handle?.ended()
        XCTAssertNil(told.last ?? nil)
    }

    /// Taken again on its way back, the edge is the hand's: what waited for
    /// it to be back does not let go of the page under the hand.
    func testTheEdgeCaughtOnItsWayBackStaysHeld() async throws {
        let browser = Browser(record: WindowRecord())
        browser.welcoming = false
        let prefs = browser.prefs
        let was = (prefs.defaultSidebar, prefs.sideIcons, prefs.sidePosition, prefs.narrowsToIcons, prefs.sideWidth)
        let reduced = Motion.testReduceMotion
        Motion.testReduceMotion = false
        defer {
            (prefs.defaultSidebar, prefs.sideIcons, prefs.sidePosition, prefs.narrowsToIcons, prefs.sideWidth) = was
            Motion.testReduceMotion = reduced
            browser.closeAll()
        }
        (prefs.defaultSidebar, prefs.sideIcons, prefs.sidePosition, prefs.narrowsToIcons, prefs.sideWidth)
            = (true, false, .right, false, Metrics.sideMax)
        var told: [CGFloat?] = []
        let host = NSHostingView(rootView: SideBar(browser: browser, prefs: prefs, onDrag: { told.append($0) })
            .frame(width: 500, height: 360, alignment: .trailing))
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 500, height: 360),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        windows.append(window)
        try await Task.sleep(for: .milliseconds(200))
        func find(_ view: NSView) -> EdgeHandle.Edge? {
            (view as? EdgeHandle.Edge) ?? view.subviews.lazy.compactMap(find).first
        }
        // On the right, wider is to the left.
        try XCTUnwrap(find(host)).handle?.pulled(-60)
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(try XCTUnwrap(told.last ?? nil), Metrics.sideMax + 11, accuracy: 0.5)
        try XCTUnwrap(find(host)).handle?.ended()
        try await Task.sleep(for: .milliseconds(60))
        try XCTUnwrap(find(host)).handle?.pulled(-20)
        try await Task.sleep(for: .milliseconds(900))
        XCTAssertEqual(try XCTUnwrap(told.last ?? nil, "still held"), Metrics.sideMax + 7, accuracy: 0.5)
        try XCTUnwrap(find(host)).handle?.ended()
        try await Task.sleep(for: .milliseconds(900))
        XCTAssertNil(told.last ?? nil)
        XCTAssertEqual(prefs.sideWidth, Metrics.sideMax)
    }
}
