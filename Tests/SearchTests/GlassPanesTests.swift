import AppKit
import SwiftUI
import WebKit
import XCTest
@testable import Search

/// The window's glass is blurred round a hole under each page, never under
/// what shows it: the hole well inside an opaque page at rest, and the blur
/// whole again as soon as anything moves (GlassPanes).
@MainActor
final class GlassPanesTests: XCTestCase {
    private var browsers: [Browser] = []
    private var windows: [NSWindow] = []
    private var restore: (() -> Void)?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.closeAll() }
        windows.removeAll()
        browsers.removeAll()
        restore?()
        restore = nil
        try await super.tearDown()
    }

    // MARK: - where the holes go

    func testAHoleIsWellInsideAPageBesideTheGlass() {
        let window = CGRect(x: 0, y: 0, width: 1180, height: 780)
        XCTAssertEqual(GlassPanes.holes(for: [CGRect(x: 232, y: 8, width: 940, height: 764)], in: window),
                       [CGRect(x: 296, y: 72, width: 812, height: 636)], "a card, glass on every side of it")
        XCTAssertEqual(GlassPanes.holes(for: [CGRect(x: 232, y: 0, width: 948, height: 780)], in: window),
                       [CGRect(x: 296, y: 16, width: 868, height: 748)], "edge to edge, glass beside the column alone")
        XCTAssertEqual(GlassPanes.holes(for: [window], in: window),
                       [CGRect(x: 16, y: 16, width: 1148, height: 748)], "the whole window, no glass to be seen")
        XCTAssertEqual(GlassPanes.holes(for: [CGRect(x: 232.5, y: 8.5, width: 939.5, height: 763.5)], in: window),
                       [CGRect(x: 297, y: 73, width: 811, height: 635)], "on whole points, rounded into the page")
    }

    func testEachPageHasAHoleAndThePanesFillTheRestOnce() {
        let window = CGRect(x: 0, y: 0, width: 1600, height: 900)
        for count in 0...TabSplit.most {
            let width = (1600 - 240 - 8 - CGFloat(max(0, count - 1)) * 7) / CGFloat(max(1, count))
            // The far page first, and one of them shorter, as over a dev
            // site's status line.
            let pages = (0..<count).map { CGRect(x: 240 + CGFloat($0) * (width + 7), y: 8, width: width, height: $0 == 1 ? 850 : 884) }
            let holes = GlassPanes.holes(for: pages.reversed(), in: window)
            XCTAssertEqual(holes.count, count)
            for (hole, page) in zip(holes, pages) {
                XCTAssertTrue(page.insetBy(dx: GlassPanes.reach, dy: GlassPanes.reach).contains(hole), "\(count) pages: \(hole) in \(page)")
            }
            let panes = GlassPanes.around(holes, in: window)
            XCTAssertLessThanOrEqual(panes.count, TabSplit.most + 3)
            for (index, pane) in panes.enumerated() {
                XCTAssertTrue(window.contains(pane), "\(count) pages: \(pane)")
                for other in holes + panes.dropFirst(index + 1) {
                    let both = pane.intersection(other)
                    XCTAssertTrue(both.isNull || both.isEmpty, "\(count) pages: \(pane) over \(other)")
                }
            }
            let laid = (holes + panes).reduce(0) { $0 + $1.width * $1.height }
            XCTAssertEqual(laid, window.width * window.height, accuracy: 0.001, "\(count) pages: nothing left clear")
        }
    }

    func testNoHoleWhereOneCannotBe() {
        let window = CGRect(x: 0, y: 0, width: 1000, height: 700)
        XCTAssertEqual(GlassPanes.holes(for: [], in: window), [])
        XCTAssertEqual(GlassPanes.holes(for: [CGRect(x: 240, y: 8, width: 160, height: 684)], in: window), [], "too narrow")
        XCTAssertEqual(GlassPanes.holes(for: [CGRect(x: 240, y: 8, width: 60, height: 60)], in: window), [], "smaller than what is kept of it")
        XCTAssertEqual(GlassPanes.holes(for: [CGRect(x: 2000, y: 8, width: 700, height: 684)], in: window), [], "outside the window")
        XCTAssertEqual(GlassPanes.holes(for: [CGRect(x: 0, y: 0, width: 900, height: 700), CGRect(x: 100, y: 0, width: 900, height: 700)],
                                        in: window), [], "one over the other, on the way")
        XCTAssertEqual(GlassPanes.around([], in: window), [window])
    }

    // MARK: - whole at once

    /// Upstream #2081: born with no size, the window had no blur until the
    /// holes were cut, at launch and out of full screen.
    func testTheWholeBlurTakesTheSizeAtOnce() throws {
        let window = hosting(NSView(), width: 1000, height: 700)
        let glass = GlassPanes(frame: .zero)
        try XCTUnwrap(window.contentView).addSubview(glass)
        glass.setFrameSize(NSSize(width: 800, height: 600))
        XCTAssertEqual(shown(glass), [CGRect(x: 0, y: 0, width: 800, height: 600)])
        glass.setFrameSize(NSSize(width: 1000, height: 700))
        XCTAssertEqual(shown(glass), [CGRect(x: 0, y: 0, width: 1000, height: 700)])
    }

    /// Upstream #2661: folded, the page is the whole window and so is its
    /// hole, nearly. The column came out over that hole, with no blur of its
    /// own, until the page's card had settled.
    func testTheColumnComesOutOntoAWholeBlur() async throws {
        let (browser, window) = try await laidOut(folded: true)
        let glass = try XCTUnwrap(glassPanes(in: window))
        try await until("the folded page has its hole") { glass.holes.count == 1 }
        browser.moveColumn(out: true) {}
        XCTAssertEqual(glass.holes, [])
        XCTAssertEqual(shown(glass), [glass.bounds])
    }

    // MARK: - in Lun's window

    func testEveryLayoutHasItsHoleInsideThePageOnly() async throws {
        let layouts: [(TabsLayout, Bool, Bool)] = [(.left, true, false), (.left, false, false), (.left, true, true), (.left, false, true),
                                                   (.right, true, false), (.right, false, false), (.icons, true, false),
                                                   (.top, true, false), (.top, false, false)]
        for (tabs, cards, folded) in layouts {
            let what = "\(tabs), \(cards ? "a card" : "edge to edge")\(folded ? ", folded" : "")"
            let (browser, window) = try await laidOut(tabs, cards: cards, folded: folded)
            try await assertHoles(in: window, 1, what)
            close(browser, window)
        }
    }

    func testTwoPagesHaveAHoleEach() async throws {
        for cards in [true, false] {
            let (browser, window) = try await laidOut(cards: cards, pages: 2)
            try await assertHoles(in: window, 2, "two pages, \(cards ? "cards" : "edge to edge")")
            close(browser, window)
        }
    }

    /// Whatever the glass, or the window's own ground, can be seen through
    /// keeps the blur under it.
    func testNoHoleUnderWhatIsNotAPage() async throws {
        let (browser, window) = try await laidOut()
        let glass = try XCTUnwrap(glassPanes(in: window))
        let page = try XCTUnwrap(browser.active)
        try await until("the page has its hole") { glass.holes.count == 1 }

        _ = browser.show(InternalPage(.settings))
        try await assertWhole(glass, "Settings")
        browser.select(page)
        try await until("back on the page") { self.drawn(browser); return glass.holes.count == 1 }

        browser.newTab()
        try await assertWhole(glass, "a blank tab")
        browser.select(page)
        try await until("back on the page") { self.drawn(browser); return glass.holes.count == 1 }

        // A page beside one of the app's own has its own hole and no more.
        let settings = browser.show(InternalPage(.settings))
        browser.pair(settings, with: page, onLeft: false)
        try await until("a page beside Settings") {
            self.drawn(browser)
            guard let web = page.built, web.window === window, web.frame.width < 600 else { return false }
            return glass.holes.count == 1 && web.convert(web.bounds, to: glass).contains(glass.holes[0])
        }
    }

    func testAPageThatFadesOrIsClearHasNoHole() async throws {
        let (browser, window) = try await laidOut()
        let glass = try XCTUnwrap(glassPanes(in: window))
        let web = try XCTUnwrap(browser.active?.built)
        let slot = try XCTUnwrap(web.superview as? StageView)
        let stage = try XCTUnwrap(slot.superview as? PaneStage)
        let mask = CALayer()
        mask.frame = CGRect(x: 0, y: 0, width: 200, height: 200)
        let fade = CABasicAnimation(keyPath: "opacity")
        (fade.fromValue, fade.toValue, fade.duration) = (0, 1, 60)
        let ways: [(String, () -> Void, () -> Void)] = [
            ("no ground of its own", { web.setValue(false, forKey: "drawsBackground") }, { web.setValue(true, forKey: "drawsBackground") }),
            ("not drawn yet", { web.alphaValue = 0 }, { web.alphaValue = 1 }),
            ("the page fading", { web.layer?.add(fade, forKey: "test") }, { web.layer?.removeAnimation(forKey: "test") }),
            ("a space's page fading into the next", { stage.layer?.add(fade, forKey: "space") }, { stage.layer?.removeAnimation(forKey: "space") }),
            ("what it lies in faded", { stage.superview?.layer?.opacity = 0.5 }, { stage.superview?.layer?.opacity = 1 }),
            ("cut to the card", { slot.layer?.mask = mask }, { slot.layer?.mask = nil }),
        ]
        for (what, on, off) in ways {
            try await until("\(what): the hole first") { glass.holes.count == 1 }
            on()
            GlassPanes.look(window)
            XCTAssertEqual(glass.holes, [], what)
            XCTAssertEqual(shown(glass), [glass.bounds], what)
            off()
        }
    }

    func testAWindowResizedHasAWholeBlurInThatFrame() async throws {
        let (_, window) = try await laidOut()
        let glass = try XCTUnwrap(glassPanes(in: window))
        try await until("the page has its hole") { glass.holes.count == 1 }
        window.setContentSize(NSSize(width: 1100, height: 640))
        window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(glass.bounds.size, CGSize(width: 1100, height: 640))
        XCTAssertEqual(glass.holes, [])
        XCTAssertEqual(shown(glass), [glass.bounds])
        try await assertHoles(in: window, 1, "still again")
    }

    /// Each pane of Liquid Glass bends the light at its edges.
    func testLiquidGlassStaysOnePane() async throws {
        guard GlassStyle.liquidAvailable else { throw XCTSkip("no Liquid Glass before macOS 26") }
        let (_, window) = try await laidOut(style: .liquid)
        XCTAssertNil(glassPanes(in: window))
    }

    // MARK: - the window

    private func laidOut(_ tabs: TabsLayout = .left, cards: Bool = true, folded: Bool = false, pages: Int = 1,
                         style: GlassStyle = .frosted) async throws -> (Browser, NSWindow) {
        _ = NSApplication.shared
        let prefs = Shared.prefs
        if restore == nil {
            let was = (prefs.glass, prefs.glassStyle, prefs.cards, prefs.tabsLayout, prefs.sideHides, prefs.addressLine, prefs.splitView)
            let policy = NSApp.activationPolicy()
            restore = {
                (prefs.glass, prefs.glassStyle, prefs.cards, prefs.tabsLayout, prefs.sideHides, prefs.addressLine, prefs.splitView) = was
                NSApp.setActivationPolicy(policy)
            }
        }
        NSApp.setActivationPolicy(.prohibited)
        prefs.glass = true
        prefs.glassStyle = style
        prefs.cards = cards
        prefs.tabsLayout = tabs
        prefs.sideHides = false
        prefs.addressLine = false
        prefs.splitView = true
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.folded = folded
        // The welcome would lie over the whole window.
        browser.welcoming = false
        browser.tabs.last?.restore(url: URL(string: "about:blank#one")!, title: "one")
        if pages == 2 {
            browser.newTab()
            browser.tabs.last?.restore(url: URL(string: "about:blank#two")!, title: "two")
            browser.pair(browser.tabs[1], with: browser.tabs[0], onLeft: false)
        }
        // A tab brought back has no page until it is woken.
        for tab in browser.tabs { tab.wake() }
        let window = hosting(NSHostingView(rootView: ContentView(browser: browser)), width: 1000, height: 600)
        browser.window = window
        window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        drawn(browser)
        return (browser, window)
    }

    /// The pages as if WebKit had drawn them: a blank one in a window on no
    /// screen may never say so, and stays unseen until it has.
    private func drawn(_ browser: Browser) {
        for tab in browser.tabs { tab.built?.alphaValue = 1 }
    }

    private func hosting(_ view: NSView, width: CGFloat, height: CGFloat) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: width, height: height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFrontRegardless()
        windows.append(window)
        return window
    }

    private func close(_ browser: Browser, _ window: NSWindow) {
        window.contentView = nil
        window.close()
        windows.removeAll { $0 === window }
        browser.closeAll()
        browsers.removeAll { $0 === browser }
    }

    private func all<V: NSView>(_ kind: V.Type, in view: NSView?) -> [V] {
        guard let view else { return [] }
        return ((view as? V).map { [$0] } ?? []) + view.subviews.flatMap { all(kind, in: $0) }
    }

    private func glassPanes(in window: NSWindow) -> GlassPanes? { all(GlassPanes.self, in: window.contentView).first }

    /// The panes with a size.
    private func shown(_ glass: GlassPanes) -> [CGRect] { glass.subviews.map(\.frame).filter { !$0.isEmpty } }

    /// `count` pages, each with a hole as far inside it as it should be, and
    /// blur everywhere else.
    private func assertHoles(in window: NSWindow, _ count: Int, _ what: String) async throws {
        let glass = try XCTUnwrap(glassPanes(in: window), what)
        try await until("\(what): \(count) hole(s)") { glass.holes.count == count }
        let pages = all(StageView.self, in: window.contentView).filter { !$0.isHiddenOrHasHiddenAncestor && $0.frame.width > 0 }
            .map { $0.convert($0.bounds, to: glass) }.sorted { $0.minX < $1.minX }
        XCTAssertEqual(pages.count, count, what)
        for (hole, page) in zip(glass.holes, pages) {
            for (gap, inside) in [(page.minX - glass.bounds.minX, hole.minX - page.minX), (glass.bounds.maxX - page.maxX, page.maxX - hole.maxX),
                                  (page.minY - glass.bounds.minY, hole.minY - page.minY), (glass.bounds.maxY - page.maxY, page.maxY - hole.maxY)] {
                XCTAssertEqual(inside, gap < 1 ? GlassPanes.flush : GlassPanes.reach, accuracy: 1, "\(what): \(hole) in \(page)")
            }
        }
        let laid = (glass.holes + shown(glass)).reduce(0) { $0 + $1.width * $1.height }
        XCTAssertEqual(laid, glass.bounds.width * glass.bounds.height, accuracy: 0.5, "\(what): nothing left clear")
    }

    /// Whole, and still so once the holes would have been cut.
    private func assertWhole(_ glass: GlassPanes, _ what: String) async throws {
        try await until("\(what): whole") { glass.holes.isEmpty }
        try await Task.sleep(for: .seconds(GlassPanes.calm + 0.3))
        XCTAssertEqual(glass.holes, [], what)
        XCTAssertEqual(shown(glass), [glass.bounds], what)
    }

    private func until(_ what: String, _ met: () -> Bool) async throws {
        for _ in 0..<100 {
            if met() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("never: \(what)")
    }
}
