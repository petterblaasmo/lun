import AppKit
import WebKit
import XCTest
@testable import Search

/// Two fingers tapped twice (SmartZoom.swift): the page moves to the column
/// and back under a picture of itself, and nothing is left over the page.
@MainActor
final class SmartZoomTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private var motion: (Bool, Bool?, Bool?) = (false, nil, nil)

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        motion = (Motion.instant, Motion.testReduceMotion, Motion.testLowPower)
        (Motion.instant, Motion.testReduceMotion, Motion.testLowPower) = (false, false, false)
    }

    override func tearDown() {
        (Motion.instant, Motion.testReduceMotion, Motion.testLowPower) = motion
        super.tearDown()
    }

    private let tap = CGPoint(x: 300, y: 160)

    /// A column 476 wide, which with its two margins of 12 fits at exactly
    /// 2×, on a page scrolled 1000 down.
    private func withPage(zoom: CGFloat = 1, _ check: (PageView) async throws -> Void) async throws {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let page = PageView(frame: CGRect(x: 0, y: 0, width: 1000, height: 640), configuration: config)
        page.allowsMagnification = true
        Web.occlusionDetection(page, enabled: false)
        PageRoom.headless.made().contentView?.addSubview(page)
        defer { page.removeFromSuperview() }
        page.pageZoom = zoom
        page.loadHTMLString("""
            <!doctype html><style>body{margin:0} main{margin-left:162px;width:476px;height:4000px;background:teal}</style>
            <main></main><script>scrollTo(0, 1000)</script>
            """, baseURL: nil)
        for _ in 0..<500 {
            if try await place(page) == [0, 1000] { return try await check(page) }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("the test column did not load")
    }

    private func place(_ page: PageView) async throws -> [Int]? {
        try? await page.evaluateJavaScript("[Math.round(scrollX), Math.round(scrollY)]") as? [Int]
    }

    private func sheet(_ page: PageView) -> CALayer? { page.smartZoom.cover?.sublayers?.first }

    private func moving(_ page: PageView) async throws -> CABasicAnimation {
        for _ in 0..<1000 {
            if let move = sheet(page)?.animation(forKey: "smartZoom") as? CABasicAnimation { return move }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("the page never moved")
        throw CancellationError()
    }

    private func until(_ what: String, _ check: () -> Bool) async throws {
        for _ in 0..<1000 {
            if check() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("never: \(what)")
    }

    /// Which part of the wide view, in its own points, a transform fills the page with.
    private func part(_ value: Any?, of page: PageView) throws -> CGRect {
        let at = try XCTUnwrap(value as? NSValue).caTransform3DValue
        return CGRect(x: -at.m41 / at.m11, y: -at.m42 / at.m22, width: page.bounds.width / at.m11, height: page.bounds.height / at.m22)
    }

    private func assertPart(_ value: Any?, is wanted: CGRect, of page: PageView, line: UInt = #line) throws {
        let found = try part(value, of: page)
        for (a, b) in [(found.minX, wanted.minX), (found.minY, wanted.minY), (found.width, wanted.width), (found.height, wanted.height)] {
            XCTAssertEqual(a, b, accuracy: 0.6, "\(found), not \(wanted)", line: line)
        }
    }

    func testTheColumnInAndOutAgain() async throws {
        try await withPage { page in
            let all = page.bounds, column = CGRect(x: 150, y: 80, width: 500, height: 320)
            page.smartZoom.tap(at: tap)
            var move = try await moving(page)
            try assertPart(move.fromValue, is: all, of: page)
            try assertPart(move.toValue, is: column, of: page)
            XCTAssertEqual(move.duration, Motion.smartZoom)
            // The line under the fingers is 160 down all the way.
            XCTAssertEqual((160 - column.minY) * 2, 160)
            XCTAssertEqual(page.magnification, 2, accuracy: 0.001)
            var at = try await place(page)
            XCTAssertEqual(at, [150, 1080])

            // Tapped again before the first move is over.
            page.smartZoom.tap(at: tap)
            move = try await moving(page)
            try assertPart(move.fromValue, is: column, of: page)
            try assertPart(move.toValue, is: all, of: page)
            // The page as it was, at its full sharpness, on its place in it.
            let sharp = try XCTUnwrap(sheet(page)?.sublayers?.first)
            XCTAssertEqual(sharp.frame.minX, column.minX, accuracy: 0.6)
            XCTAssertEqual(sharp.frame.width, column.width, accuracy: 0.6)
            XCTAssertNotNil(sharp.contents)
            XCTAssertEqual(page.magnification, 1, accuracy: 0.001)
            at = try await place(page)
            XCTAssertEqual(at, [0, 1000])
            try await until("the picture goes by itself") { page.smartZoom.cover == nil }
            XCTAssertNil(page.layer?.sublayers?.first { $0.zPosition == 1 })
        }
    }

    /// A page at 125 % is laid out in other points than the view's.
    func testAPageWithAZoomOfItsOwn() async throws {
        try await withPage(zoom: 1.25) { page in
            page.smartZoom.tap(at: tap)
            let move = try await moving(page)
            try assertPart(move.toValue, is: CGRect(x: 187.5, y: 60, width: 625, height: 400), of: page)
            XCTAssertEqual(page.magnification, 1.6, accuracy: 0.001)
            XCTAssertEqual(page.pageZoom, 1.25)
        }
    }

    /// Whatever comes next finds the page, not its picture: a scroll, a
    /// press, a key, another size, and a page taken off show.
    func testWhateverComesNextFindsThePage() async throws {
        func scroll(_ phase: Int64, _ dy: Double) throws -> NSEvent {
            let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(dy), wheel2: 0, wheel3: 0))
            cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            return try XCTUnwrap(NSEvent(cgEvent: cg))
        }
        try await withPage { page in
            page.smartZoom.tap(at: tap)
            _ = try await moving(page)
            // The two fingers that tapped, still down, or lifting.
            page.scrollWheel(with: try scroll(128, 0))
            page.scrollWheel(with: try scroll(8, 0))
            XCTAssertNotNil(page.smartZoom.cover, "fingers at rest are no scroll")
            page.scrollWheel(with: try scroll(2, -12))
            XCTAssertNil(page.smartZoom.cover, "a scroll")

            page.smartZoom.tap(at: tap)
            _ = try await moving(page)
            page.setFrameSize(NSSize(width: 900, height: 640))
            XCTAssertNil(page.smartZoom.cover, "another size")
            page.setFrameSize(NSSize(width: 1000, height: 640))

            page.smartZoom.tap(at: tap)
            _ = try await moving(page)
            page.removeFromSuperview()
            XCTAssertNil(page.smartZoom.cover, "off show")
            XCTAssertNil(page.layer?.sublayers?.first { $0.zPosition == 1 })
        }
    }

    func testNothingMovesWhereNothingShouldAndLessShortOfPower() async throws {
        Motion.testLowPower = true
        XCTAssertEqual(Motion.smartZoom, 0.16)
        Motion.testLowPower = false
        try await withPage { page in
            for scale in [CGFloat(2), 1] {
                Motion.instant = scale == 2
                Motion.testReduceMotion = !Motion.instant
                XCTAssertEqual(Motion.smartZoom, 0)
                page.smartZoom.tap(at: tap)
                try await until("the page is at \(scale)") {
                    XCTAssertNil(page.smartZoom.cover)
                    return abs(page.magnification - scale) < 0.001
                }
                let wanted = scale == 2 ? [150, 1080] : [0, 1000]
                var at: [Int]? = nil
                for _ in 0..<200 where at != wanted {
                    try await Task.sleep(for: .milliseconds(10))
                    at = try await place(page)
                }
                XCTAssertEqual(at, wanted)
            }
        }
    }
}
