import JavaScriptCore
import XCTest
@testable import Search

/// The page's word on a sideways swipe (Swipe.watch): "taken" when the page
/// keeps it, "free" when it may go back or forward. Here, when it listens at
/// all, what overscroll-behavior says about it, a page's own wheel handler,
/// and boxes inside web components.
@MainActor
final class SwipeWatchTests: XCTestCase {
    /// What every page here has for a window: who listens to what, and the
    /// timers the watch sets, run when a test says. The app's own word before
    /// a swipe, `__officeSwipeArm`, is what has the wheel listened to.
    private static let window = """
        var heard = [], listeners = {}, timers = [], now = 10000;
        var window = this;
        window.innerWidth = 800;
        window.scrollX = 0;
        window.addEventListener = function (name, listener) { (listeners[name] = listeners[name] || []).push(listener); };
        window.removeEventListener = function (name, listener) { listeners[name] = (listeners[name] || []).filter(function (l) { return l !== listener; }); };
        window.webkit = { messageHandlers: { officeScroll: { postMessage: function (message) { heard.push(message.side); } } } };
        Date.now = function () { return now; };
        function setTimeout(run, ms) { timers.push({ run: run, at: now + (ms || 0) }); }
        // On by this many milliseconds, each timer run when it is due.
        function later(ms) {
          var end = now + ms;
          for (;;) {
            var due = timers.filter(function (t) { return t.at <= end; }).sort(function (a, b) { return a.at - b.at; })[0];
            if (!due) break;
            timers.splice(timers.indexOf(due), 1);
            now = Math.max(now, due.at);
            due.run();
          }
          now = end;
        }
        // One sideways event over `target`, the page's own handler after the
        // watch's, and what the watch said of it.
        function swipe(target, deltaX, prevented) {
          heard = [];
          window.__officeSwipeArm(2000);
          var event = { deltaX: deltaX, deltaY: 0, target: target, defaultPrevented: false };
          listeners.wheel.forEach(function (listener) { listener(event); });
          event.defaultPrevented = !!prevented;
          later(200);
          return heard.join();
        }
        """

    private func page(_ script: String) throws -> JSContext {
        let context = try XCTUnwrap(JSContext())
        context.exceptionHandler = { _, error in XCTFail(error?.toString() ?? "a script threw") }
        context.evaluateScript(Self.window)
        context.evaluateScript(script)
        context.evaluateScript(Swipe.watch)
        return context
    }

    /// Every page pays for a wheel listener at every scroll, up and down
    /// too: there is none until the app has seen a gesture lean sideways,
    /// and none two seconds after the last sideways event.
    func testThePageListensToTheWheelOnlyAroundASidewaysGesture() throws {
        let context = try page("""
        var root = { nodeType: 1, parentElement: null, scrollWidth: 800, clientWidth: 800, scrollLeft: 0 };
        var document = { documentElement: root, body: null };
        function getComputedStyle() { return { overflowX: 'visible', overscrollBehaviorX: 'auto', overscrollBehaviorY: 'auto' }; }
        function wheel(x, y) { listeners.wheel.forEach(function (listener) { listener({ deltaX: x, deltaY: y, target: root }); }); }
        """)
        func number(_ script: String) -> Int32 { context.evaluateScript(script)?.toInt32() ?? -1 }
        XCTAssertEqual(number("(listeners.wheel || []).length"), 0, "a page nobody has swiped listens to nothing")
        XCTAssertEqual(number("__officeSwipeArm.on ? 1 : 0"), 0)

        XCTAssertEqual(number("__officeSwipeArm(2000); listeners.wheel.length"), 1)
        XCTAssertEqual(number("__officeSwipeArm(2000); listeners.wheel.length"), 1, "told twice, it listens once")
        XCTAssertEqual(number("later(1500); wheel(-10, 0); later(1500); listeners.wheel.length"), 1, "still swiping")
        XCTAssertEqual(number("wheel(0, 40); later(600); listeners.wheel.length"), 0, "scrolling up and down doesn't hold on to it")
        XCTAssertEqual(number("__officeSwipeArm.on ? 1 : 0"), 0)
        XCTAssertEqual(number("__officeSwipeArm.times"), 1)
        XCTAssertEqual(number("__officeSwipeArm(2000); listeners.wheel.length"), 1, "and the next swipe is heard")
    }

    /// A box that keeps its overscroll to itself keeps the swipe at its edge.
    /// A wrapper that only wants no bounce, and has nothing to scroll
    /// sideways, doesn't; nor does a word on an element that scrolls nothing.
    func testABoxHoldingItsOverscrollKeepsTheSwipe() throws {
        func said(_ overflow: String, _ x: String, _ y: String, wide: Bool) throws -> String {
            let context = try page("""
            var root = { nodeType: 1, parentElement: null, scrollWidth: 800, clientWidth: 800, scrollLeft: 0 };
            var box = { nodeType: 1, parentElement: root, scrollWidth: \(wide ? 1600 : 800), clientWidth: 800, scrollLeft: 0 };
            var document = { documentElement: root, body: null };
            function getComputedStyle(el) {
              return el === box ? { overflowX: '\(overflow)', overscrollBehaviorX: '\(x)', overscrollBehaviorY: '\(y)' }
                : { overflowX: 'visible', overscrollBehaviorX: 'auto', overscrollBehaviorY: 'auto' };
            }
            """)
            return context.evaluateScript("swipe(box, -40)")?.toString() ?? ""
        }
        XCTAssertEqual(try said("auto", "auto", "auto", wide: true), "free", "at rest at its edge")
        XCTAssertEqual(try said("auto", "contain", "auto", wide: true), "taken")
        XCTAssertEqual(try said("auto", "none", "none", wide: true), "taken")
        XCTAssertEqual(try said("hidden", "contain", "auto", wide: false), "taken", "a grid that moves itself")
        XCTAssertEqual(try said("auto", "none", "none", wide: false), "free", "a page's wrapper")
        XCTAssertEqual(try said("visible", "contain", "auto", wide: false), "free")
    }

    /// A page with a box inside a web component's open shadow root: the page
    /// sees only the component.
    private func component(left: Int) throws -> JSContext {
        try page("""
        var root = { nodeType: 1, parentElement: null, scrollWidth: 800, clientWidth: 800, scrollLeft: 0 };
        var inside = [];
        var host = { nodeType: 1, parentElement: root, scrollWidth: 800, clientWidth: 800, scrollLeft: 0 };
        // As in a page: a listener added again is the one already there.
        var shadow = { host: host, addEventListener: function (name, listener) { if (name === 'scroll' && inside.indexOf(listener) < 0) inside.push(listener); } };
        host.shadowRoot = shadow;
        var box = { nodeType: 1, parentElement: null, scrollWidth: 1600, clientWidth: 800, scrollLeft: \(left), getRootNode: function () { return shadow; } };
        shadow.elementFromPoint = function () { return box; };
        var document = { documentElement: root, body: null, elementFromPoint: function () { return host; } };
        root.getRootNode = function () { return document; };
        function getComputedStyle(el) { return { overflowX: el === box ? 'auto' : 'visible', overscrollBehaviorX: 'auto', overscrollBehaviorY: 'auto' }; }
        function swipeInside(deltaX) {
          heard = [];
          listeners.wheel[0]({ deltaX: deltaX, deltaY: 0, target: host, composedPath: function () { return [box, shadow, host, root]; } });
          later(200);
          return heard.join();
        }
        """)
    }

    func testABoxInsideAWebComponentKeepsASwipeItCanScroll() throws {
        let middle = try component(left: 300)
        XCTAssertEqual(middle.evaluateScript("__officeSwipeArm(2000, 400, 300); swipeInside(-40)")?.toString(), "taken")
        let edge = try component(left: 0)
        XCTAssertEqual(edge.evaluateScript("__officeSwipeArm(2000, 400, 300); swipeInside(-40)")?.toString(), "free")
    }

    /// Its scroll events never leave the component, and the page may hear
    /// its first wheel event with the box at its edge already: it is
    /// listened to from the moment the app says a swipe may be coming.
    func testABoxInsideAWebComponentThatJustReachedItsEdgeKeepsTheSwipe() throws {
        let context = try component(left: 60)
        XCTAssertEqual(context.evaluateScript("__officeSwipeArm(2000, 400, 300); inside.length")?.toInt32(), 1)
        XCTAssertEqual(context.evaluateScript("__officeSwipeArm(2000, 400, 300); inside.length")?.toInt32(), 1, "once is enough")
        XCTAssertEqual(context.evaluateScript("box.scrollLeft = 0; inside[0]({ target: box }); swipeInside(-40)")?.toString(), "taken")
        XCTAssertEqual(context.evaluateScript("later(1000); __officeSwipeArm(2000, 400, 300); swipeInside(-40)")?.toString(), "free", "at rest")
    }

    /// A flick can be over before the page has heard any of it: as the
    /// fingers lift, what was under them is looked at.
    func testAPageThatHeardNothingIsAskedWhatIsUnderTheFingers() throws {
        let middle = try component(left: 300)
        XCTAssertEqual(middle.evaluateScript("__officeSwipeCheck(400, 300, -1)")?.toBool(), true)
        let edge = try component(left: 0)
        XCTAssertEqual(edge.evaluateScript("__officeSwipeCheck(400, 300, -1)")?.toBool(), false, "at rest at its left edge: back")
        XCTAssertEqual(edge.evaluateScript("__officeSwipeCheck(400, 300, 1)")?.toBool(), true, "and it can go the other way")
        XCTAssertEqual(edge.evaluateScript("__officeSwipeArm(2000, 400, 300); inside[0]({ target: box }); __officeSwipeCheck(400, 300, -1)")?.toBool(), true)
    }

    /// A page that scrolls nowhere sideways, with the root's
    /// overscroll-behavior as given, swiped once: what the watch said.
    /// `pagePansItself` is a handler of the page's calling preventDefault.
    private func said(overscrollX: String, overscrollY: String, pagePansItself: Bool = false) throws -> [String] {
        let context = try page("""
        var root = { nodeType: 1, parentElement: null, scrollWidth: 800, clientWidth: 800, scrollLeft: 0 };
        var style = { overflowX: 'visible', overscrollBehaviorX: '\(overscrollX)', overscrollBehaviorY: '\(overscrollY)' };
        var document = { documentElement: root, body: null };
        function getComputedStyle() { return style; }
        """)
        context.evaluateScript("swipe(root, 40, \(pagePansItself))")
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

    /// The outer page doesn't know what goes on in a frame, and is heard
    /// first: it says nothing for it. What it takes itself, it still does.
    func testAFrameAnswersForItself() throws {
        let context = try page("""
        var root = { nodeType: 1, nodeName: 'HTML', parentElement: null, scrollWidth: 800, clientWidth: 800, scrollLeft: 0 };
        var frame = { nodeType: 1, nodeName: 'IFRAME', parentElement: root, scrollWidth: 800, clientWidth: 800, scrollLeft: 0 };
        var box = { nodeType: 1, nodeName: 'DIV', parentElement: root, scrollWidth: 800, clientWidth: 800, scrollLeft: 0 };
        var document = { documentElement: root, body: null };
        function getComputedStyle() { return { overflowX: 'visible', overscrollBehaviorX: 'auto', overscrollBehaviorY: 'auto' }; }
        """)
        XCTAssertEqual(context.evaluateScript("swipe(frame, -40)")?.toString(), "")
        XCTAssertEqual(context.evaluateScript("swipe(frame, -40, true)")?.toString(), "taken")
        XCTAssertEqual(context.evaluateScript("swipe(box, -40)")?.toString(), "free")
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
        let context = try page("""
        var boxes = [], said = [];
        var root = { nodeType: 1, parentElement: null, scrollWidth: 800, clientWidth: 800, scrollLeft: 0 };
        var document = { documentElement: root, body: null };
        function getComputedStyle(el) { return { overflowX: el === root ? 'visible' : 'auto', overscrollBehaviorX: 'auto', overscrollBehaviorY: 'auto' }; }
        function swiped() {
          var box = { nodeType: 1, parentElement: root, scrollWidth: 1600, clientWidth: 800, scrollLeft: 0 };
          boxes.push(new WeakRef(box));
          said.push(swipe(box, -40));
          later(3000);
        }
        """)
        for _ in 0..<20 {
            context.evaluateScript("window.__officeSwipe = false; listeners = {}")
            context.evaluateScript(Swipe.watch)
            context.evaluateScript("swiped()")
        }
        XCTAssertEqual(context.evaluateScript("said.join()")?.toString(), Array(repeating: "free", count: 20).joined(separator: ","))
        // Enough garbage for a collection: JSGarbageCollect is only a hint.
        for _ in 0..<5 {
            context.evaluateScript("(function () { for (var i = 0, last; i < 1000000; i++) last = { i: i, more: [i] }; })()")
        }
        let held = context.evaluateScript("boxes.filter(function (box) { return box.deref(); }).length")?.toInt32() ?? -1
        XCTAssertTrue((0..<5).contains(held), "\(held) of 20 boxes still held")
    }

    /// A flick over a frame can be done before the frame has heard one event
    /// of it. What moved in there meanwhile is asked for as the fingers lift,
    /// and scrolling up and down is no such thing.
    func testAFrameKnowsWhatHasSlidSinceTheSwipeBegan() throws {
        let context = try page("""
        var root = { nodeType: 1, parentElement: null, scrollWidth: 800, clientWidth: 800, scrollLeft: 0, nodeName: 'HTML' };
        var box = { nodeType: 1, parentElement: root, scrollWidth: 1600, clientWidth: 800, scrollLeft: 60, nodeName: 'DIV' };
        var tall = { nodeType: 1, parentElement: root, scrollWidth: 800, clientWidth: 800, scrollLeft: 0, nodeName: 'DIV' };
        var there = box;
        var document = { documentElement: root, body: null, elementFromPoint: function () { return there; } };
        function getComputedStyle() { return { overflowX: 'visible', overscrollBehaviorX: 'auto', overscrollBehaviorY: 'auto' }; }
        function scrolled(el) { now += 10; listeners.scroll.forEach(function (listener) { listener({ target: el }); }); }
        """)
        func yes(_ script: String) -> Bool { context.evaluateScript(script)?.toBool() ?? false }
        context.evaluateScript("scrolled(box); now += 1000; var began = now; scrolled(tall)")
        XCTAssertFalse(yes("__officeSwipeSlid(began)"), "up and down")
        context.evaluateScript("box.scrollLeft = 0; scrolled(box)")
        XCTAssertTrue(yes("__officeSwipeSlid(began)"), "carried to its edge")
        XCTAssertFalse(yes("__officeSwipeSlid(now + 1)"), "not by the next swipe")

        XCTAssertFalse(yes("__officeSwipeOver(10, 10)"))
        XCTAssertTrue(yes("there = { nodeType: 1, parentElement: root, nodeName: 'IFRAME' }; __officeSwipeOver(10, 10)"))
        XCTAssertTrue(yes("window.__officeSwipeArm.id === undefined"), "the page itself has no need to say it is there")
    }

    /// What the watch asks of the page as it scrolls. The visual viewport's
    /// place and the page's width make WebKit lay the page out before it
    /// answers; `window.scrollX` at the left edge does not. Up and down at
    /// the left edge, as nearly every scroll is, asks neither. What a swipe
    /// is told is as it was: a page that has just moved sideways, or been
    /// panned while pinched in, still keeps the swipe that follows.
    func testScrollingUpAndDownAtTheLeftEdgeAsksNothingThatLaysThePageOut() throws {
        let context = try page("""
        var panned = [], asked = 0, left = 0;
        var root = { nodeType: 1, parentElement: null, clientWidth: 800, scrollLeft: 0 };
        Object.defineProperty(root, 'scrollWidth', { get: function () { asked++; return 1600; } });
        var style = { overflowX: 'visible', overscrollBehaviorX: 'auto', overscrollBehaviorY: 'auto' };
        var document = { documentElement: root, body: null };
        window.visualViewport = { scale: 1, width: 800, addEventListener: function (name, listener) { panned.push(listener); } };
        Object.defineProperty(window.visualViewport, 'pageLeft', { get: function () { asked++; return left; } });
        function getComputedStyle() { return style; }
        function scrolled() { listeners.scroll.forEach(function (listener) { listener({ target: document }); }); }
        // A swipe back at the left edge, and what the watch said of it.
        function swiped() {
          var said = swipe(root, -40);
          later(1000);
          return said;
        }
        """)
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
    }
}
