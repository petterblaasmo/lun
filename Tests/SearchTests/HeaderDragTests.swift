import AppKit
import JavaScriptCore
import XCTest
@testable import Search

/// The window moved by a site's own header (#1949): whose a press and its
/// drag are, move by move. What a page answers is Tests/drag_by_site_header.py's.
@MainActor
final class HeaderDragTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func drag() throws -> HeaderDrag {
        HeaderDrag(press: try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown, location: NSPoint(x: 500, y: 700), modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
    }

    private let far = NSPoint(x: 520, y: 700)

    func testOnlyAPlainSinglePress() {
        XCTAssertTrue(HeaderDrag.plain(clicks: 1, flags: []))
        XCTAssertTrue(HeaderDrag.plain(clicks: 1, flags: .capsLock))
        XCTAssertFalse(HeaderDrag.plain(clicks: 2, flags: []))
        for key in [NSEvent.ModifierFlags.command, .shift, .option, .control] {
            XCTAssertFalse(HeaderDrag.plain(clicks: 1, flags: key))
        }
    }

    func testOnlyWithNoBarAboveThePage() {
        XCTAssertTrue(HeaderDrag.atTop(gap: 0))
        XCTAssertTrue(HeaderDrag.atTop(gap: Metrics.cardGap), "the gap round the page's card")
        XCTAssertFalse(HeaderDrag.atTop(gap: 36), "a bar")
    }

    func testTheWindowsOnceThePageLeftItAlone() throws {
        let drag = try drag()
        XCTAssertEqual(drag.dragged(to: far, at: 1), .page, "no answer yet")
        drag.landed(onGround: true)
        XCTAssertEqual(drag.dragged(to: NSPoint(x: 503, y: 697), at: 1), .page, "a shaky click")
        XCTAssertEqual(drag.dragged(to: far, at: 1), .ask)
        XCTAssertEqual(drag.dragged(to: far, at: 1.01), .page, "the page's until it has answered")
        drag.settled(unused: true, at: 1.03)
        XCTAssertFalse(drag.taken)
        XCTAssertEqual(drag.dragged(to: far, at: 1.04), .window)
        XCTAssertTrue(drag.taken)
        XCTAssertEqual(drag.dragged(to: far, at: 1.05), .taken, "handed over once")
        XCTAssertNotNil(drag.release())
        XCTAssertNil(drag.release(), "the page is let go of once")
    }

    func testThePagesWhereItIsNoGround() throws {
        let drag = try drag()
        drag.landed(onGround: false)
        drag.landed(onGround: true)
        XCTAssertEqual(drag.dragged(to: far, at: 1), .page)
    }

    func testThePagesWhenItUsedThePress() throws {
        let drag = try drag()
        drag.landed(onGround: true)
        XCTAssertEqual(drag.dragged(to: far, at: 1), .ask)
        drag.settled(unused: false, at: 1.03)
        XCTAssertEqual(drag.dragged(to: far, at: 1.04), .page)
    }

    /// An answer that comes when the hand is far off would have the window jump.
    func testThePagesWhenItAnswersLate() throws {
        let drag = try drag()
        drag.landed(onGround: true)
        XCTAssertEqual(drag.dragged(to: far, at: 1), .ask)
        drag.settled(unused: true, at: 1.01 + HeaderDrag.patience)
        XCTAssertEqual(drag.dragged(to: far, at: 2), .page)
    }

    func testTheScriptsParse() throws {
        let context = try XCTUnwrap(JSContext())
        for script in ["return " + HeaderDrag.watch(x: 10, y: 5), "return (async function () {\(HeaderDrag.verdict)})"] {
            context.exception = nil
            context.setObject(script, forKeyedSubscript: "text" as NSString)
            context.evaluateScript("new Function(text)")
            XCTAssertNil(context.exception, "\(String(describing: context.exception))")
        }
    }
}
