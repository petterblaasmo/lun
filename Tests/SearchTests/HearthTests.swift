import AppKit
import SwiftUI
import XCTest
@testable import Search

/// When a page with nothing to show yet has its glow (HearthWait): the
/// clock is handed in, so nothing here waits.
final class HearthWaitTests: XCTestCase {
    private var wait = HearthWait()
    private var page = HearthWait.Page(loading: true, staged: true)

    override func setUp() {
        super.setUp()
        wait = HearthWait()
        page = HearthWait.Page(loading: true, staged: true)
    }

    /// The step at `now`, having looked at 10 when the page came.
    private func lit(at now: TimeInterval = 10.25) {
        _ = wait.look(at: page, now: now - Motion.hearthAfter)
        XCTAssertEqual(wait.look(at: page, now: now), .glow)
    }

    private func left(_ step: HearthWait.Step) -> TimeInterval? {
        if case .wait(let left) = step { return left }
        return nil
    }

    func testItComesAQuarterOfASecondIn() throws {
        XCTAssertEqual(try XCTUnwrap(left(wait.look(at: page, now: 10))), 0.25, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(left(wait.look(at: page, now: 10.2))), 0.05, accuracy: 1e-9)
        XCTAssertFalse(wait.lit)
        XCTAssertEqual(wait.look(at: page, now: 10.25), .glow)
        XCTAssertTrue(wait.lit)
    }

    func testAQuickPageNeverHasIt() {
        _ = wait.look(at: page, now: 10)
        page.drawing = .drawn
        XCTAssertEqual(wait.look(at: page, now: 10.2), .none)
        XCTAssertEqual(wait.look(at: page, now: 11), .none)
        XCTAssertFalse(wait.lit)
    }

    /// Laid out and not in the window yet: a glow begun now would be a
    /// flicker, and one taken away now would leave the page bare.
    func testAPageOnItsWayInNeitherStartsNorStopsIt() {
        _ = wait.look(at: page, now: 10)
        page.drawing = .arriving
        XCTAssertEqual(wait.look(at: page, now: 10.3), .none)

        page.drawing = .nothing
        lit(at: 12)
        page.drawing = .arriving
        XCTAssertEqual(wait.look(at: page, now: 12.1), .glow)
        // WebKit may be done with the load before the page is in the window.
        page.loading = false
        XCTAssertEqual(wait.look(at: page, now: 12.2), .glow)
        page.drawing = .drawn
        XCTAssertEqual(wait.look(at: page, now: 12.3), .none)
    }

    func testOnlyWhileSomethingIsComing() {
        page.loading = false
        XCTAssertEqual(wait.look(at: page, now: 10), .none)
        XCTAssertEqual(wait.look(at: page, now: 20), .none)
        page.loading = true
        lit(at: 30)
        // Escape: stopped, with nothing drawn.
        page.loading = false
        XCTAssertEqual(wait.look(at: page, now: 31), .none)
        XCTAssertFalse(wait.lit)
        // Asked for again, it is a page of its own to wait for.
        page.loading = true
        XCTAssertNotNil(left(wait.look(at: page, now: 32)))
    }

    func testNotOverWhatIsAlreadyThere() {
        page.failed = true
        XCTAssertEqual(wait.look(at: page, now: 10), .none)
        XCTAssertEqual(wait.look(at: page, now: 11), .none)
        page.failed = false
        page.pictured = true
        XCTAssertEqual(wait.look(at: page, now: 12), .none)
        XCTAssertEqual(wait.look(at: page, now: 13), .none)
        // The picture gone and still no page: bare from now.
        page.pictured = false
        XCTAssertEqual(try XCTUnwrap(left(wait.look(at: page, now: 14))), 0.25, accuracy: 1e-9)
        XCTAssertEqual(wait.look(at: page, now: 14.25), .glow)
        page.failed = true
        XCTAssertEqual(wait.look(at: page, now: 15), .none)
    }

    /// A tab that loads behind: from when it is looked at, not from when it
    /// was asked for.
    func testCountedFromWhenItIsSeen() {
        page.staged = false
        XCTAssertEqual(wait.look(at: page, now: 10), .none)
        page.staged = true
        XCTAssertNotNil(left(wait.look(at: page, now: 20)))
        // Gone again before it came: begun afresh.
        page.staged = false
        XCTAssertEqual(wait.look(at: page, now: 20.1), .none)
        page.staged = true
        XCTAssertNotNil(left(wait.look(at: page, now: 20.3)))
        XCTAssertEqual(wait.look(at: page, now: 20.55), .glow)
    }

    /// Once it has had it, it has it at once on the next stage: a peek kept
    /// as a tab, a tab come back to.
    func testAPageThatHadItTakesItAlong() {
        lit(at: 10)
        page.staged = false
        XCTAssertEqual(wait.look(at: page, now: 11), .none)
        XCTAssertTrue(wait.lit)
        page.staged = true
        XCTAssertEqual(wait.look(at: page, now: 11.01), .glow)
    }
}

/// The glow itself: where it lies, in what colour, that it is under the
/// page, and that it rests as the one under a new tab's field does.
@MainActor
final class HearthTests: XCTestCase {
    private var windows: [NSWindow] = []
    private var tabs: [Search.Tab] = []
    private var server: LocalPageServer?
    private var looked = Breath.looked

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        looked = Breath.looked
        // Whatever the Mac running the tests has chosen.
        Motion.testReduceMotion = false
    }

    override func tearDown() async throws {
        tabs.forEach { $0.close() }
        tabs.removeAll()
        server?.stop()
        server = nil
        Breath.looked = looked
        Motion.testReduceMotion = nil
        Motion.breaths = 3
        for window in windows { window.contentView = nil; window.close() }
        windows.removeAll()
        try await super.tearDown()
    }

    private func window(_ view: NSView) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: view.frame.size),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFrontRegardless()
        windows.append(window)
        return window
    }

    private func light(_ hearth: Hearth) throws -> CAGradientLayer {
        try XCTUnwrap(hearth.layer?.sublayers?.first as? CAGradientLayer)
    }

    private func colours(_ hearth: Hearth) throws -> [NSColor] {
        try (try light(hearth).colors as? [CGColor] ?? []).map { try XCTUnwrap(NSColor(cgColor: $0)?.usingColorSpace(.sRGB)) }
    }

    func testItLiesAlongTheFootWiderThanThePage() throws {
        let hearth = Hearth()
        hearth.frame = NSRect(x: 0, y: 0, width: 1000, height: 600)
        _ = window(hearth)
        hearth.layoutSubtreeIfNeeded()
        let light = try light(hearth)
        XCTAssertEqual(light.type, .radial)
        XCTAssertEqual(light.bounds.width, 1200, accuracy: 0.01)
        XCTAssertEqual(light.position, CGPoint(x: 500, y: 0), "Its middle on the page's foot")
        XCTAssertLessThan(light.bounds.height / 2, 300, "Low: under half the page")
        XCTAssertTrue(hearth.clipsToBounds)
        XCTAssertNil(hearth.hitTest(NSPoint(x: 500, y: 10)), "Never in the way of a click")
    }

    func testItWearsTheSpacesColourOrInk() throws {
        for (dark, most) in [(false, 0.10), (true, 0.14)] {
            let hearth = Hearth()
            hearth.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            hearth.frame = NSRect(x: 0, y: 0, width: 1000, height: 600)
            _ = window(hearth)
            hearth.layoutSubtreeIfNeeded()
            // No colour: ink a step back, as Palette.accent has it.
            let ink = try colours(hearth)
            XCTAssertEqual(try XCTUnwrap(ink.first).alphaComponent, 0.75 * most, accuracy: 0.002)
            XCTAssertEqual(try XCTUnwrap(ink.first).redComponent, dark ? 0.93 : 0.09, accuracy: 0.01)

            hearth.tint = Color(.sRGB, red: 0.96, green: 0.62, blue: 0.20)
            let orange = try colours(hearth)
            XCTAssertEqual(try XCTUnwrap(orange.first).alphaComponent, most, accuracy: 0.002)
            XCTAssertEqual(try XCTUnwrap(orange.first).redComponent, 0.96, accuracy: 0.01)
            XCTAssertEqual(try XCTUnwrap(orange.last).alphaComponent, 0, accuracy: 0.001, "It ends in nothing")
            for (one, next) in zip(orange, orange.dropFirst()) { XCTAssertGreaterThan(one.alphaComponent, next.alphaComponent) }
        }
    }

    /// Three breaths and then still, and none where nobody looks, or where
    /// nothing should move: the new tab's own rest (EndlessAnimationTests).
    func testItBreathesAndRestsAsTheNewTabsDoes() async throws {
        Motion.breaths = 0
        var seen = false
        Breath.looked = { _ in seen }
        let hearth = Hearth()
        hearth.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        _ = window(hearth)
        hearth.layoutSubtreeIfNeeded()
        let light = try light(hearth)
        XCTAssertNil(light.animation(forKey: "breath"), "Not looked at, it holds still")
        seen = true
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        XCTAssertEqual(try XCTUnwrap(light.animation(forKey: "breath")).preferredFrameRateRange.maximum, 30)
        try await Task.sleep(for: .milliseconds(2_800))
        XCTAssertNil(light.animation(forKey: "breath"), "Its breaths taken, it rests")
        XCTAssertEqual(light.opacity, 1, accuracy: 0.01)

        Motion.testReduceMotion = true
        let still = Hearth()
        still.frame = hearth.frame
        _ = window(still)
        still.layoutSubtreeIfNeeded()
        XCTAssertNil(try self.light(still).animation(forKey: "breath"))
    }

    // MARK: - on a stage

    /// A tab whose page is asked for and never answers, on a stage.
    private func waiting() throws -> (StageView, Search.Tab) {
        let server = try LocalPageServer(["/late": .init(type: "text/html", body: "late", breaksOff: 0, holds: 20)])
        self.server = server
        let stage = StageView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        stage.tint = Spaces.colours[3]
        _ = window(stage)
        let tab = Search.Tab(configuration: Web.configuration())
        tabs.append(tab)
        tab.go(to: server.url("/late"))
        stage.show(tab.web)
        return (stage, tab)
    }

    private func hearth(on stage: StageView) -> Hearth? { stage.subviews.first { $0 is Hearth } as? Hearth }

    private func until(_ what: String, within limit: TimeInterval = 5, _ done: () -> Bool) async throws {
        let end = Date().addingTimeInterval(limit)
        while !done() {
            guard Date() < end else { return XCTFail("waited for: \(what)") }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    func testAPageThatShowsNothingHasItUnderIt() async throws {
        let (stage, tab) = try waiting()
        XCTAssertNil(hearth(on: stage), "Not from the first")
        try await until("the glow") { hearth(on: stage) != nil }
        let glow = try XCTUnwrap(hearth(on: stage))
        XCTAssertEqual(tab.web.alphaValue, 0, "Nothing drawn")
        XCTAssertEqual(glow.frame, stage.bounds)
        XCTAssertEqual(glow.tint, Spaces.colours[3])
        XCTAssertLessThan(try XCTUnwrap(stage.subviews.firstIndex(of: glow)), try XCTUnwrap(stage.subviews.firstIndex(of: tab.web)))
        // Laid out again, larger, it is the same one and fills the stage.
        windows.last?.setContentSize(NSSize(width: 1000, height: 700))
        stage.needsLayout = true
        stage.layoutSubtreeIfNeeded()
        XCTAssertTrue(hearth(on: stage) === glow)
        XCTAssertEqual(glow.frame, stage.bounds)
    }

    /// The page comes in over it, and only then is it gone.
    func testThePageComesInOverIt() async throws {
        let (stage, tab) = try waiting()
        try await until("the glow") { hearth(on: stage) != nil }
        // Read as the fade begins, not a while later: it is short.
        var during: [Bool] = []
        let first = tab.web.onFirstFrame
        tab.web.onFirstFrame = { [weak stage] in
            first?()
            DispatchQueue.main.async {
                guard let stage else { return }
                during.append(stage.subviews.contains { $0 is Hearth })
                stage.needsLayout = true
                stage.layoutSubtreeIfNeeded()
                during.append(stage.subviews.contains { $0 is Hearth })
            }
        }
        tab.web.showFirstFrame()
        try await until("the page") { during.count == 2 }
        XCTAssertEqual(during, [true, true], "There while the page fades in, and a layout doesn't take it")
        try await until("the glow gone") { hearth(on: stage) == nil }
        XCTAssertEqual(tab.web.alphaValue, 1)
        XCTAssertNil(tab.web.hearth, "Nothing is kept for a page that has drawn")
    }

    /// Nothing fades: the page is there and the glow is gone in one step.
    func testWithReducedAnimationsItGoesAtOnce() async throws {
        let instant = Motion.instant
        defer { Motion.instant = instant }
        Motion.instant = true
        let (stage, tab) = try waiting()
        try await until("the glow") { hearth(on: stage) != nil }
        XCTAssertEqual(hearth(on: stage)?.alphaValue, 1)
        var together: Bool?
        let first = tab.web.onFirstFrame
        tab.web.onFirstFrame = { [weak stage] in
            first?()
            DispatchQueue.main.async { together = tab.web.alphaValue == 1 && stage?.subviews.contains { $0 is Hearth } == false }
        }
        tab.web.showFirstFrame()
        try await until("the page") { together != nil }
        XCTAssertEqual(together, true)
    }

    func testStoppedOrFailedItGoes() async throws {
        let (stage, tab) = try waiting()
        try await until("the glow") { hearth(on: stage) != nil }
        tab.failure = "This page didn’t answer."
        try await until("the glow gone") { hearth(on: stage) == nil }
        tab.failure = nil
        try await until("the glow again") { hearth(on: stage) != nil }
        tab.stop()
        try await until("the glow gone, stopped") { hearth(on: stage) == nil }
    }

    /// Another page on the stage: this one's glow goes with it, in the same
    /// step, and comes back with it as it was.
    func testItGoesAndComesWithItsPage() async throws {
        let (stage, tab) = try waiting()
        try await until("the glow") { hearth(on: stage) != nil }
        let glow = try XCTUnwrap(hearth(on: stage))
        try await until("all of it") { glow.alphaValue == 1 }
        let other = Search.Tab(configuration: Web.configuration())
        tabs.append(other)
        stage.show(other.web)
        XCTAssertNil(hearth(on: stage))
        XCTAssertNil(tab.web.superview)
        stage.show(tab.web)
        XCTAssertTrue(hearth(on: stage) === glow)
        XCTAssertEqual(glow.alphaValue, 1)
    }

    // MARK: - in a peek

    private final class Host: NSHostingView<PeekPanel> {
        var layouts = 0

        override func layout() {
            layouts += 1
            super.layout()
        }
    }

    /// A peek waits as a tab does, and its breath, Core Animation's, has the
    /// window laid out for none of its frames.
    func testAPeekWaitsWithTheSameGlow() async throws {
        Breath.looked = { _ in true }
        let server = try LocalPageServer(["/late": .init(type: "text/html", body: "late", breaksOff: 0, holds: 20)])
        self.server = server
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        let tab = Search.Tab(configuration: Web.configuration())
        tabs.append(tab)
        tab.go(to: server.url("/late"))
        let room = CGRect(x: 0, y: 0, width: 1000, height: 700)
        let host = Host(rootView: PeekPanel(browser: browser, tab: tab, corner: 10, squareTop: false, room: room))
        host.frame = room
        _ = window(host)
        try await until("the glow") { (tab.web.superview as? StageView).flatMap(hearth(on:)) != nil }
        let stage = try XCTUnwrap(tab.web.superview as? StageView)
        let glow = try XCTUnwrap(hearth(on: stage))
        XCTAssertEqual(glow.bounds.size, PeekPanel.rest(in: room.size).size)
        XCTAssertEqual(glow.tint, browser.washSpace.tint)
        XCTAssertNotNil(try light(glow).animation(forKey: "breath"))
        let before = host.layouts
        try await Task.sleep(for: .seconds(2))
        XCTAssertLessThan(host.layouts - before, 10)
    }
}
