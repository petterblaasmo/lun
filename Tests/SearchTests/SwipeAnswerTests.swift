import AppKit
import WebKit
import XCTest
@testable import Search

/// What a back or forward swipe's disc says: its ring closes where letting
/// go counts, and letting go is answered before the page is.
@MainActor
final class SwipeAnswerTests: XCTestCase {
    override class func setUp() { TestWorld.enter(); super.setUp() }

    private var swipes: Bool?

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        swipes = Swipe.testing
        Swipe.testing = true
    }

    override func tearDown() {
        Swipe.testing = swipes
        super.tearDown()
    }

    private func pull(_ travel: CGFloat, armed: Bool = false, released: Bool = false) -> Pull {
        Pull(back: true, travel: travel, armed: armed, going: false, released: released)
    }

    func testTheRingClosesWhereLettingGoCounts() {
        XCTAssertEqual(PageView.arm, 70)
        XCTAssertEqual(pull(0).grown, 0)
        XCTAssertEqual(pull(35).grown, 0.5, accuracy: 0.001)
        // A point short of it, all but closed.
        XCTAssertEqual(pull(69).grown, 0.92)
        XCTAssertEqual(pull(70, armed: true).grown, 1)
        XCTAssertEqual(pull(200, armed: true).grown, 1)
        // Drawn back: letting go goes nowhere, and it is open again, however
        // far out the fingers still are.
        XCTAssertEqual(pull(120).grown, 0.92)
        XCTAssertEqual(pull(49).grown, 0.7, accuracy: 0.001)
        // A flick is let go of with the ring half round.
        XCTAssertEqual(pull(30, released: true).grown, 30 / 70, accuracy: 0.001)
    }

    // MARK: letting go

    /// Two fingers over the page, as the trackpad sends them.
    static func send(_ phase: Int64, _ dx: Double = 0, to web: PageView) throws {
        let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0,
                                       wheel2: Int32(dx), wheel3: 0))
        cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        cg.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: dx)
        web.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: cg)))
    }

    /// A page swiped back over, with somewhere to go: out of a tab a link
    /// opened. What its disc was told, step by step.
    private func swiped(_ steps: [Double], _ then: (PageView, () -> [Pull?]) throws -> Void) throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = PageView(frame: CGRect(x: 0, y: 0, width: 800, height: 500), configuration: configuration)
        web.leave = {}
        var pulls: [Pull?] = []
        web.onPull = { pulls.append($0) }
        try Self.send(128, to: web)
        try Self.send(1, to: web)
        for (index, step) in steps.enumerated() {
            try Self.send(2, step, to: web)
            if index == 0 { web.answer(free: true) }
        }
        try Self.send(4, to: web)
        try then(web) { pulls }
    }

    /// In the turn the fingers lift, with the page yet to say a word.
    func testLettingGoIsAnsweredBeforeThePageIs() throws {
        try swiped([40, 40]) { _, pulls in
            let last: Pull = try XCTUnwrap(pulls().last.flatMap { $0 })
            XCTAssertTrue(last.released && last.armed && !last.going)
            XCTAssertEqual(last.grown, 1)
        }
    }

    /// A page that never answered, and the fingers back on the trackpad: the
    /// disc is gone, not left there dark.
    func testANewSwipeTakesAnUnansweredOneAway() throws {
        try swiped([40, 40]) { web, pulls in
            XCTAssertEqual(pulls().last.flatMap({ $0 })?.released, true)
            try Self.send(128, to: web)
            XCTAssertNil(pulls().last.flatMap { $0 })
        }
    }

    /// Not far enough: nothing is answered, and the disc slips out again.
    func testLetGoTooSoonItGoesHome() throws {
        try swiped([20]) { _, pulls in
            XCTAssertNil(pulls().last.flatMap { $0 })
            XCTAssertFalse(pulls().contains { $0?.released == true })
        }
    }
}
