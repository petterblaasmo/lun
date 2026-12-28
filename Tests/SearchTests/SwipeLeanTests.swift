import AppKit
import WebKit
import XCTest
@testable import Search

/// The page leans with a back or forward swipe and stands up as its disc
/// leaves. How it looks on the way is a probe's to see: here are how far, and
/// what is left behind.
@MainActor
final class SwipeLeanTests: XCTestCase {
    override class func setUp() { TestWorld.enter(); super.setUp() }

    private var motion: Bool?, power: Bool?, swipes: Bool?

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        (motion, power, swipes) = (Motion.testReduceMotion, Motion.testLowPower, Swipe.testing)
        Motion.testReduceMotion = false
        Motion.testLowPower = false
    }

    override func tearDown() {
        (Motion.testReduceMotion, Motion.testLowPower, Swipe.testing) = (motion, power, swipes)
        super.tearDown()
    }

    private func pull(_ travel: CGFloat, back: Bool = true, armed: Bool = false, going: Bool = false, released: Bool = false) -> Pull {
        Pull(back: back, travel: travel, armed: armed, going: going, released: released)
    }

    // MARK: how far it leans

    func testItLeansAtOnceAndNeverFar() {
        XCTAssertEqual(Motion.lean(0), 0)
        XCTAssertEqual(Motion.lean(-20), 0)
        XCTAssertEqual(Motion.lean(70), 8.5, accuracy: 0.05)
        XCTAssertLessThan(Motion.lean(5000), 18.001)
        var last: CGFloat = 0
        for travel in stride(from: CGFloat(10), through: 600, by: 10) {
            XCTAssertGreaterThan(Motion.lean(travel), last, "at \(travel)")
            last = Motion.lean(travel)
        }
    }

    func testRightGoingBackLeftGoingForwardUprightAsTheDiscLeaves() {
        XCTAssertEqual(pull(70).lean, 8.5, accuracy: 0.05)
        XCTAssertEqual(pull(70, back: false).lean, -8.5, accuracy: 0.05)
        XCTAssertEqual(pull(70, armed: true, released: true).lean, 8.5, accuracy: 0.05, "the page is yet to answer")
        XCTAssertEqual(pull(70, armed: true, going: true).lean, 0)
    }

    func testNothingLeansUnderReduceMotion() {
        Motion.testReduceMotion = true
        XCTAssertEqual(Motion.lean(70), 0)
        XCTAssertEqual(pull(70, armed: true).lean, 0, "the disc alone says it")
        XCTAssertNil(Motion.leftover(8.5, of: "position.x", .settle))
    }

    // MARK: the way back

    func testWhatIsLeftRunsDownOnSettlesSpring() throws {
        let way = try XCTUnwrap(Motion.leftover(8.5, of: "position.x", .settle) as? CASpringAnimation)
        XCTAssertTrue(way.isAdditive, "over where it is, not in its place")
        XCTAssertEqual(way.fromValue as? CGFloat, 8.5)
        XCTAssertEqual(way.toValue as? CGFloat, 0)
        // SwiftUI's response and damping, as Core Animation has them.
        XCTAssertEqual(2 * .pi / way.stiffness.squareRoot(), 0.30, accuracy: 0.001)
        XCTAssertEqual(way.damping / (2 * way.stiffness.squareRoot()), 0.86, accuracy: 0.001)
        XCTAssertNil(Motion.leftover(0, of: "position.x", .settle))
    }

    func testShortOfPowerItIsAShortEaseOut() throws {
        Motion.testLowPower = true
        let way = try XCTUnwrap(Motion.leftover(8.5, of: "position.x", .settle))
        XCTAssertFalse(way is CASpringAnimation)
        XCTAssertEqual(way.duration, 0.16, accuracy: 0.001)
        XCTAssertEqual(Motion.lean(70), 8.5, accuracy: 0.05, "under the fingers it leans as ever")
    }

    // MARK: the stage

    private func staged() -> (stage: StageView, page: NSView, window: NSWindow) {
        let stage = StageView(frame: CGRect(x: 0, y: 0, width: 800, height: 500))
        let page = NSView()
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 800, height: 500),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = stage
        stage.wantsLayer = true
        stage.hairline = 1
        stage.show(page)
        stage.layoutSubtreeIfNeeded()
        return (stage, page, window)
    }

    func testThePageMovesUnderItsStageAndNothingIsLaidOut() throws {
        let (stage, page, window) = staged()
        defer { window.close() }
        let (frame, layer) = (page.frame, try XCTUnwrap(stage.layer))
        stage.lean(by: 8)
        XCTAssertEqual(layer.sublayerTransform.m41, 8)
        XCTAssertEqual(page.frame, frame)
        XCTAssertEqual(stage.frame.width, 800)
        // Said where the page is: the cut moves with it (see below).
        XCTAssertEqual(layer.mask?.frame, CGRect(x: 0, y: 0, width: 792, height: 500))
        XCTAssertEqual(layer.borderWidth, 0, "the hairline has gone along")
        stage.lean(by: -12)
        XCTAssertEqual(layer.sublayerTransform.m41, -12)
        XCTAssertEqual(layer.mask?.frame, CGRect(x: 12, y: 0, width: 788, height: 500))
        XCTAssertEqual(page.frame, frame)
    }

    private struct NothingDrawn: Error {}

    /// As it is drawn: the near side comes along by as much as the page,
    /// with what is behind it showing there, and the far side stays put.
    func testTheCutIsWhereThePageIsSeen() throws {
        Motion.testReduceMotion = true
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 400, height: 100),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let around = NSView(frame: CGRect(x: 0, y: 0, width: 400, height: 100))
        around.wantsLayer = true
        window.contentView = around
        let stage = StageView(frame: CGRect(x: 50, y: 0, width: 300, height: 100))
        around.addSubview(stage)
        let page = NSView()
        page.wantsLayer = true
        page.layer?.backgroundColor = CGColor(red: 0, green: 0, blue: 1, alpha: 1)
        stage.show(page)
        around.layoutSubtreeIfNeeded()

        /// The first and last points across that anything is drawn at. A Mac
        /// still making ready to draw gives an empty picture: asked again.
        func seen() throws -> ClosedRange<Int> {
            for _ in 0..<60 {
                let image = try XCTUnwrap(LayerPicture.composited(XCTUnwrap(around.layer), scale: 1))
                let rep = NSBitmapImageRep(cgImage: image)
                let drawn = (0..<400).filter { (rep.colorAt(x: $0, y: 50)?.alphaComponent ?? 0) > 0.5 }
                if let first = drawn.first, let last = drawn.last { return first...last }
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
            }
            throw NothingDrawn()
        }
        XCTAssertEqual(try seen(), 50...349)
        stage.lean(by: 8)
        XCTAssertEqual(try seen(), 58...349, "going back")
        stage.lean(by: -12)
        XCTAssertEqual(try seen(), 50...337, "going forward")
        stage.lean(by: 0)
        XCTAssertEqual(try seen(), 50...349)
    }

    /// AppKit asks for the stage's ground again whenever it likes: it filled
    /// the corners of a card, and the strip a page leans away from.
    func testDrawnAgainTheStageFillsNoCorners() {
        let stage = PaneStage(frame: CGRect(x: 0, y: 0, width: 800, height: 500))
        stage.updateLayer()
        XCTAssertEqual(stage.layer?.backgroundColor?.alpha, 1, "edge to edge")
        stage.corner = 8
        stage.updateLayer()
        XCTAssertEqual(stage.layer?.backgroundColor?.alpha, 0, "as cards")
    }

    /// With nothing to run down, it is as it was at once.
    func testBackInItsPlaceNothingIsLeftBehind() throws {
        let (stage, _, window) = staged()
        defer { window.close() }
        let layer = try XCTUnwrap(stage.layer)
        let layers = layer.sublayers?.count
        var told: [Bool] = []
        stage.onLeans = { [unowned stage] in told.append(stage.leans) }
        Motion.testReduceMotion = true
        stage.lean(by: 8)
        XCTAssertNotNil(layer.mask)
        stage.lean(by: 0)
        XCTAssertFalse(stage.leans)
        XCTAssertEqual(told, [true, false])
        XCTAssertNil(layer.mask)
        XCTAssertTrue(CATransform3DIsIdentity(layer.sublayerTransform))
        XCTAssertEqual(layer.borderWidth, 1)
        XCTAssertNil(layer.backgroundColor)
        XCTAssertEqual(layer.sublayers?.count, layers)
        XCTAssertEqual(layer.animationKeys() ?? [], [])
    }

    /// On its way back, and another tab is chosen: that one stands still.
    func testAnotherPageOnTheStageStandsUpright() throws {
        let (stage, _, window) = staged()
        defer { window.close() }
        let layer = try XCTUnwrap(stage.layer)
        stage.lean(by: 8)
        stage.lean(by: 0)
        XCTAssertTrue(stage.leans, "still on its way")
        stage.show(NSView())
        XCTAssertFalse(stage.leans)
        XCTAssertTrue(CATransform3DIsIdentity(layer.sublayerTransform))
        XCTAssertEqual((layer.animationKeys() ?? []).filter { $0.hasPrefix("lean ") }, [])
        XCTAssertNil(layer.mask)
    }

    /// A Peek's page: its card lies on another page, with no ground of the
    /// window's behind it to show.
    func testAPeeksPageStaysUpright() throws {
        let (stage, _, window) = staged()
        defer { window.close() }
        stage.steady = true
        stage.lean(by: 8)
        XCTAssertEqual(stage.lean, 0)
        XCTAssertFalse(stage.leans)
    }

    // MARK: under the fingers

    private func swiped(_ steps: [Double], lift: Bool, _ then: (PageView, StageView) throws -> Void) throws {
        Swipe.testing = true
        let (stage, _, window) = staged()
        defer { window.close() }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = PageView(frame: .zero, configuration: configuration)
        stage.show(web)
        // Somewhere to go: out of a tab a link opened.
        web.leave = {}
        try SwipeAnswerTests.send(128, to: web)
        try SwipeAnswerTests.send(1, to: web)
        for (index, step) in steps.enumerated() {
            try SwipeAnswerTests.send(2, step, to: web)
            if index == 0 { web.answer(free: true) }
        }
        if lift { try SwipeAnswerTests.send(4, to: web) }
        try then(web, stage)
    }

    func testThePageLeansWithTheFingersAndStandsUpWhenItIsTheirs() throws {
        try swiped([40, 30], lift: false) { web, stage in
            XCTAssertEqual(stage.lean, Motion.lean(70), accuracy: 0.51)
            // The page's own after all: the disc goes, and the page is upright.
            web.answer(free: false)
            XCTAssertEqual(stage.lean, 0)
        }
    }

    func testLetGoTooSoonItStandsUpAtOnce() throws {
        try swiped([20], lift: true) { _, stage in XCTAssertEqual(stage.lean, 0) }
    }

    /// Let go where it counts, it waits with the disc for the page's answer,
    /// and stands up as the disc leaves.
    func testLetGoItStandsUpAsTheDiscLeaves() throws {
        try swiped([40, 40], lift: true) { web, stage in
            XCTAssertEqual(stage.lean, Motion.lean(80), accuracy: 0.51)
            var going = false
            web.onPull = { going = going || $0?.going == true }
            // An empty page answers at once, and one that says nothing is
            // given up after a second.
            let end = Date().addingTimeInterval(5)
            while !going, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            XCTAssertTrue(going)
            XCTAssertEqual(stage.lean, 0)
        }
    }

    /// A page that has yet to answer, and the fingers down again.
    func testANewSwipeFindsThePageUpright() throws {
        try swiped([40, 40], lift: true) { web, stage in
            XCTAssertNotEqual(stage.lean, 0)
            try SwipeAnswerTests.send(128, to: web)
            XCTAssertEqual(stage.lean, 0)
        }
    }

    // MARK: under a bar

    /// Round at the top it left a wedge of the window's ground under the
    /// bar's end; standing up it has the corners it had.
    func testUnderABarItIsSquareAsItLeans() throws {
        Motion.testReduceMotion = true
        let stage = PaneStage(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 800, height: 600),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = stage
        stage.corner = 8
        stage.barsAbove = true
        let tab = Search.Tab()
        stage.show([tab], split: nil, focused: tab.id)
        stage.layoutSubtreeIfNeeded()
        let slot = try XCTUnwrap(stage.subviews.compactMap { $0 as? StageView }.first)
        XCTAssertEqual(slot.layer?.maskedCorners.rawValue, 15)
        slot.lean(by: 8)
        let foot: CACornerMask = slot.isFlipped ? [.layerMinXMaxYCorner, .layerMaxXMaxYCorner] : [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        XCTAssertEqual((slot.layer?.mask).map { $0.maskedCorners }, foot)
        stage.barsAbove = false
        slot.layoutSubtreeIfNeeded()
        XCTAssertEqual((slot.layer?.mask).map { $0.maskedCorners.rawValue }, 15)
        slot.lean(by: 0)
        XCTAssertEqual(slot.layer?.maskedCorners.rawValue, 15)
    }

    /// The fingers go on over a page that has just come in: it is not the
    /// one they were leaning on.
    func testAPageThatArrivesUnderTheFingersStandsStill() throws {
        try swiped([40, 30], lift: false) { web, stage in
            web.standUp()
            XCTAssertEqual(stage.lean, 0)
            try SwipeAnswerTests.send(2, 20, to: web)
            XCTAssertEqual(stage.lean, 0)
        }
    }
}
