import AppKit
import XCTest
@testable import Search

/// The page's old drawing over the new one while the column comes out beside
/// it (PageGhost): the same layers, holding the same surfaces.
@MainActor
final class PageGhostTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() {
        Motion.testReduceMotion = nil
        super.tearDown()
    }

    private func page() -> CALayer {
        let page = CALayer()
        page.frame = CGRect(x: 40, y: 10, width: 400, height: 300)
        page.masksToBounds = true
        page.isGeometryFlipped = true
        let tile = CALayer()
        tile.frame = CGRect(x: 0, y: 0, width: 400, height: 100)
        tile.contents = NSImage(size: NSSize(width: 4, height: 4), flipped: false) { _ in true }
        tile.contentsScale = 2
        let round = CAShapeLayer()
        round.path = CGPath(ellipseIn: CGRect(x: 0, y: 0, width: 50, height: 50), transform: nil)
        tile.mask = round
        page.addSublayer(tile)
        return page
    }

    /// A page's tiles meet, and WebKit leaves their edges hard: smoothed in
    /// the copy, each was a line down the page as it got smaller.
    func testItsTilesMeetWithNoSeam() throws {
        let page = CALayer(), tile = CALayer()
        page.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        tile.frame = CGRect(x: 0, y: 0, width: 50, height: 100)
        tile.edgeAntialiasingMask = []
        page.addSublayer(tile)
        let ghost = try XCTUnwrap(PageGhost.make(of: page, drawn: page.bounds.size, laid: 100))
        let copied = try XCTUnwrap(ghost.layer?.sublayers?.first?.sublayers?.first)
        XCTAssertEqual(copied.frame, tile.frame)
        XCTAssertEqual(copied.edgeAntialiasingMask, [])
    }

    func testItHoldsWhatThePageShows() throws {
        let page = page()
        let ghost = try XCTUnwrap(PageGhost.make(of: page, drawn: page.bounds.size, laid: 400))
        let copy = try XCTUnwrap(ghost.layer?.sublayers?.first)
        XCTAssertEqual(copy.bounds, page.bounds)
        XCTAssertEqual(copy.position, .zero, "at its own corner, wherever the page was")
        XCTAssertTrue(copy.masksToBounds && copy.isGeometryFlipped)
        let (was, tile) = try (XCTUnwrap(page.sublayers?.first), XCTUnwrap(copy.sublayers?.first))
        XCTAssertFalse(was === tile)
        XCTAssertEqual(tile.frame, was.frame)
        XCTAssertEqual(tile.contentsScale, 2)
        XCTAssertTrue(tile.contents as AnyObject === was.contents as AnyObject, "the same surface, not a picture of it")
        XCTAssertEqual((tile.mask as? CAShapeLayer)?.path, (was.mask as? CAShapeLayer)?.path)
        XCTAssertNil(ghost.hitTest(.zero), "a click goes to the page")
    }

    /// Too many layers to copy within a frame: none of them.
    func testAPageOfTooManyLayersHasNone() {
        let page = page()
        for _ in 0...PageGhost.most { page.addSublayer(CALayer()) }
        XCTAssertNil(PageGhost.make(of: page, drawn: page.bounds.size, laid: 400))
    }

    func testItLiesOverThePageAtItsWidthFromTheTop() throws {
        let stage = NSView(frame: CGRect(x: 0, y: 0, width: 320, height: 310))
        let ghost = try XCTUnwrap(PageGhost.make(of: page(), drawn: CGSize(width: 400, height: 300), laid: 400))
        stage.addSubview(ghost)
        ghost.lie(over: stage, stretch: 0.75, width: 320)
        XCTAssertEqual(ghost.frame, CGRect(x: 0, y: 10, width: 300, height: 300))
        XCTAssertEqual(ghost.layer?.sublayers?.first?.transform.m11, 0.75)
    }

    /// A page wider than its window isn't stretched, and is cut at the card.
    func testItIsCutAtTheCard() throws {
        let stage = NSView(frame: CGRect(x: 0, y: 0, width: 320, height: 310))
        let ghost = try XCTUnwrap(PageGhost.make(of: page(), drawn: CGSize(width: 400, height: 300), laid: 900))
        stage.addSubview(ghost)
        ghost.lie(over: stage, stretch: 1, width: 320)
        XCTAssertEqual(ghost.frame.width, 320)
        XCTAssertEqual(ghost.layer?.masksToBounds, true)
        XCTAssertEqual(ghost.layer?.sublayers?.first?.transform.m11, 1)
    }

    /// Gone once it has faded; faded in again by a slide turned back, it stays.
    func testItGoesOnceItHasFaded() async throws {
        Motion.testReduceMotion = false
        let window = NSWindow(contentRect: CGRect(x: -20_000, y: -20_000, width: 400, height: 300),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let stage = try XCTUnwrap(window.contentView)
        window.orderFrontRegardless()
        let ghost = try XCTUnwrap(PageGhost.make(of: page(), drawn: CGSize(width: 400, height: 300), laid: 400))
        stage.addSubview(ghost)
        let copy = try XCTUnwrap(ghost.layer?.sublayers?.first)
        // Turned back at once: a moment later, and a busy Mac may already
        // have faded it out and let it go. The first fade still tells that
        // it is over, cut short by the second.
        ghost.fade(out: true)
        XCTAssertTrue(ghost.goingAway)
        ghost.fade(out: false)
        XCTAssertNotNil(copy.animation(forKey: "fade"))
        await eventually("the fade back in to be over") { copy.animation(forKey: "fade") == nil }
        await whatWasPutOff()
        XCTAssertTrue(ghost.superview === stage, "turned back")
        ghost.fade(out: true)
        await eventually("it to go once it has faded") { ghost.superview == nil }
    }
}
