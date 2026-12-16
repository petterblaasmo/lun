import JavaScriptCore
import XCTest
@testable import Search

/// The page's word on a sideways swipe (Swipe.watch): "taken" when the page
/// keeps it, "free" when it may go back or forward. Here, what the root's
/// overscroll-behavior says about it, and a page's own wheel handler.
@MainActor
final class SwipeWatchTests: XCTestCase {
    /// A page that scrolls nowhere sideways, with the root's
    /// overscroll-behavior as given, swiped once: what the watch said.
    /// `pagePansItself` is a handler of the page's calling preventDefault.
    private func said(overscrollX: String, overscrollY: String, pagePansItself: Bool = false) throws -> [String] {
        let context = try XCTUnwrap(JSContext())
        var trouble: String?
        context.exceptionHandler = { _, error in trouble = error?.toString() }
        context.evaluateScript("""
        var heard = [], listeners = {}, timers = [];
        var root = { nodeType: 1, parentElement: null, scrollWidth: 800, clientWidth: 800, scrollLeft: 0 };
        var style = { overflowX: 'visible', overscrollBehaviorX: '\(overscrollX)', overscrollBehaviorY: '\(overscrollY)' };
        var document = { documentElement: root, body: null };
        var window = this;
        window.innerWidth = 800;
        window.scrollX = 0;
        window.addEventListener = function (name, listener) { (listeners[name] = listeners[name] || []).push(listener); };
        window.webkit = { messageHandlers: { officeScroll: { postMessage: function (message) { heard.push(message.side); } } } };
        function getComputedStyle() { return style; }
        function setTimeout(run) { timers.push(run); }
        """)
        context.evaluateScript(Swipe.watch)
        context.evaluateScript("""
        var swipe = { deltaX: 40, deltaY: 0, target: root, defaultPrevented: false };
        listeners.wheel.forEach(function (listener) { listener(swipe); });
        // The page's own handler runs after the watch's, which is first.
        swipe.defaultPrevented = \(pagePansItself);
        timers.forEach(function (run) { run(); });
        """)
        XCTAssertNil(trouble)
        return try XCTUnwrap(context.evaluateScript("heard")?.toArray() as? [String])
    }

    func testAnOrdinaryPageLeavesTheSwipeFree() throws {
        XCTAssertEqual(try said(overscrollX: "auto", overscrollY: "auto"), ["free"])
    }

    /// A whiteboard or a map pans under two fingers with a wheel handler
    /// of its own and nothing that scrolls: its preventDefault is its claim.
    func testAPageThatTakesTheWheelItselfKeepsTheSwipe() throws {
        XCTAssertEqual(try said(overscrollX: "auto", overscrollY: "auto", pagePansItself: true), ["taken"])
    }

    /// A spreadsheet's word: sideways held, up and down left alone.
    func testARootHoldingSidewaysOnlyKeepsTheSwipe() throws {
        XCTAssertEqual(try said(overscrollX: "none", overscrollY: "auto"), ["taken"])
        XCTAssertEqual(try said(overscrollX: "contain", overscrollY: "auto"), ["taken"])
    }

    /// `html { overscroll-behavior: none }` is a page that doesn't want to
    /// bounce: it still swipes back, as it does in Safari.
    func testARootThatOnlyWantsNoBounceLeavesTheSwipeFree() throws {
        XCTAssertEqual(try said(overscrollX: "none", overscrollY: "none"), ["free"])
        XCTAssertEqual(try said(overscrollX: "contain", overscrollY: "contain"), ["free"])
        XCTAssertEqual(try said(overscrollX: "none", overscrollY: "contain"), ["free"])
    }

    /// A site that swaps its views without loading a page: the box a swipe
    /// was over goes with its view, not at the next swipe. Twenty pages,
    /// since the collector may take an address left on the stack for a box
    /// still in use: the odd one may stay, not all of them.
    func testABoxSwipedAtItsEdgeIsNotHeldAfterwards() throws {
        let context = try XCTUnwrap(JSContext())
        var trouble: String?
        context.exceptionHandler = { _, error in trouble = error?.toString() }
        context.evaluateScript("""
        var heard = [], listeners = {}, timers = [], boxes = [];
        var root = { nodeType: 1, parentElement: null, scrollWidth: 800, clientWidth: 800, scrollLeft: 0 };
        var document = { documentElement: root, body: null };
        var window = this;
        window.innerWidth = 800;
        window.scrollX = 0;
        window.addEventListener = function (name, listener) { (listeners[name] = listeners[name] || []).push(listener); };
        window.webkit = { messageHandlers: { officeScroll: { postMessage: function (message) { heard.push(message.side); } } } };
        function getComputedStyle(el) { return { overflowX: el === root ? 'visible' : 'auto', overscrollBehaviorX: 'auto', overscrollBehaviorY: 'auto' }; }
        function setTimeout(run) { timers.push(run); }
        function swiped() {
          var box = { nodeType: 1, parentElement: root, scrollWidth: 1600, clientWidth: 800, scrollLeft: 0 };
          boxes.push(new WeakRef(box));
          listeners.wheel[listeners.wheel.length - 1]({ deltaX: -40, deltaY: 0, target: box, defaultPrevented: false });
          timers.forEach(function (run) { run(); });
          timers = [];
        }
        """)
        for _ in 0..<20 {
            context.evaluateScript("window.__officeSwipe = false")
            context.evaluateScript(Swipe.watch)
            context.evaluateScript("swiped()")
        }
        XCTAssertEqual(context.evaluateScript("heard.join()")?.toString(), Array(repeating: "free", count: 20).joined(separator: ","))
        // Enough garbage for a collection: JSGarbageCollect is only a hint.
        for _ in 0..<5 {
            context.evaluateScript("(function () { for (var i = 0, last; i < 1000000; i++) last = { i: i, more: [i] }; })()")
        }
        let held = context.evaluateScript("boxes.filter(function (box) { return box.deref(); }).length")?.toInt32() ?? -1
        XCTAssertTrue((0..<5).contains(held), "\(held) of 20 boxes still held")
        XCTAssertNil(trouble)
    }

    /// What the watch asks of the page as it scrolls. The visual viewport's
    /// place and the page's width make WebKit lay the page out before it
    /// answers; `window.scrollX` at the left edge does not. Up and down at
    /// the left edge, as nearly every scroll is, asks neither. What a swipe
    /// is told is as it was: a page that has just moved sideways, or been
    /// panned while pinched in, still keeps the swipe that follows.
    func testScrollingUpAndDownAtTheLeftEdgeAsksNothingThatLaysThePageOut() throws {
        let context = try XCTUnwrap(JSContext())
        var trouble: String?
        context.exceptionHandler = { _, error in trouble = error?.toString() }
        context.evaluateScript("""
        var heard = [], listeners = {}, panned = [], timers = [], asked = 0, now = 10000, left = 0;
        var root = { nodeType: 1, parentElement: null, clientWidth: 800, scrollLeft: 0 };
        Object.defineProperty(root, 'scrollWidth', { get: function () { asked++; return 1600; } });
        var style = { overflowX: 'visible', overscrollBehaviorX: 'auto', overscrollBehaviorY: 'auto' };
        var document = { documentElement: root, body: null };
        var window = this;
        window.innerWidth = 800;
        window.scrollX = 0;
        window.visualViewport = { scale: 1, width: 800, addEventListener: function (name, listener) { panned.push(listener); } };
        Object.defineProperty(window.visualViewport, 'pageLeft', { get: function () { asked++; return left; } });
        window.addEventListener = function (name, listener) { (listeners[name] = listeners[name] || []).push(listener); };
        window.webkit = { messageHandlers: { officeScroll: { postMessage: function (message) { heard.push(message.side); } } } };
        Date.now = function () { return now; };
        function getComputedStyle() { return style; }
        function setTimeout(run) { timers.push(run); }
        function scrolled() { listeners.scroll.forEach(function (listener) { listener({ target: document }); }); }
        // A swipe back at the left edge, and what the watch said of it.
        function swiped() {
          heard = []; timers = [];
          var swipe = { deltaX: -40, deltaY: 0, target: root, defaultPrevented: false };
          listeners.wheel.forEach(function (listener) { listener(swipe); });
          timers.forEach(function (run) { run(); });
          now += 1000;
          return heard[0];
        }
        """)
        context.evaluateScript(Swipe.watch)
        func number(_ script: String) -> Int32 { context.evaluateScript(script)?.toInt32() ?? -1 }
        func word(_ script: String) -> String { context.evaluateScript(script)?.toString() ?? "" }

        // The first scroll places the page; the hundred after it ask nothing.
        XCTAssertGreaterThan(number("scrolled(); asked"), 0)
        XCTAssertEqual(number("asked = 0; for (var i = 0; i < 100; i++) scrolled(); asked"), 0)
        XCTAssertEqual(word("now += 1000; asked = 0; swiped()"), "free", "at rest at its edge, the swipe goes back")

        // Sideways and back to the edge, just now: it was moving, and keeps the swipe.
        XCTAssertEqual(word("left = 300; window.scrollX = 300; scrolled(); left = 0; window.scrollX = 0; scrolled(); swiped()"), "taken")
        XCTAssertEqual(word("swiped()"), "free", "and once it rests, lets it go")

        // Pinched in, panned across and back: the page itself never left
        // its left edge, and the viewport's own scroll says so.
        XCTAssertEqual(word("""
            now += 1000; left = 200; panned.forEach(function (listener) { listener({}); });
            left = 0; panned.forEach(function (listener) { listener({}); }); swiped()
            """), "taken")
        XCTAssertNil(trouble)
    }
}
