import AppKit
import WebKit

// Two fingers sideways means back, or forward.
//
// WebKit has a swipe of its own, and it drags the whole page across the window
// with a picture of the last one behind it. This is the other kind: a disc
// comes in from the edge you are pulling from, and past a certain point it is
// armed. Let go then, and the page simply goes back. Let go before, and it
// slips out again. Nothing slides, nothing is kept in memory to slide: the
// page only leans a few points under the hand, and stands up as the disc goes.
//
// The one hard question is whether a sideways swipe belongs to the page — a
// carousel, a wide table, a map, a canvas — or is free to mean something. The
// page is asked, on every sideways wheel event, whether anything under the
// pointer could scroll that way, or whether the page took the event for
// itself. The answer arrives a frame or two after the gesture starts, which
// is before there is anything to show. It is asked only then: a page that
// listens to the wheel pays for every scroll, so it listens from the first
// event that leans sideways and stops soon after the last (Swipe.watch).

enum Swipe {
    /// Whether a sideways scroll may mean back or forward: the Mac's own
    /// Swipe between pages, in System Settings › Trackpad and › Mouse, the
    /// one Safari follows. Search draws its own swipe, with WebKit's turned
    /// off, so it has to ask: a one-finger Magic Mouse scroll swiped with the
    /// setting off, taking a Google Sheet's sideways scroll for a way back
    /// (#464). The Mac answers for the device of the event being handled —
    /// the Mouse's switch for a mouse, the Trackpad's for a trackpad — so it
    /// is asked in scrollWheel, for that event, and never ahead of time or
    /// kept. A test run stands in for the setting (`ui swipepages`), since
    /// the Mac's own is the person's, not a test's.
    @MainActor static var followsTheMac: Bool {
        testing ?? NSEvent.isSwipeTrackingFromScrollEventsEnabled
    }
    /// Set only by a test run (see Bench), never by the browser people use.
    @MainActor static var testing: Bool?

    /// No rubber-banding. Pulling past the top of a page showed a band of
    /// blank ground above it, and nobody who came from Chrome read that as
    /// anything but a fault. WebKit lets a view turn off the bounce along
    /// chosen edges natively through `_setRubberBandingEnabled:`. Top and
    /// bottom never bounce. The sides bounce only on a page pinched in, where
    /// panning on to its edge needs them; at its own size a swipe back is a
    /// pull past the left edge, and the stretch it left behind kept the page
    /// shifted 60 to 120 points to the side (#810, #815). Asked again as each
    /// gesture starts, since a pinch changes the answer (PageView.scrollWheel).
    ///
    /// Turning this off via CSS `overscroll-behavior-y: none` on `html, body`
    /// broke mouse-wheel scrolling entirely on any page that had a non-passive
    /// wheel event listener (WebKit bug rdar://137757208). Native edge
    /// configuration avoids touching the page's styling and prevents the bug.
    /// Top and bottom bounce after all, when asked for in Settings (Prefs.bounces).
    static var bounces = false

    static func calm(_ web: WKWebView) {
        let set = NSSelectorFromString("_setRubberBandingEnabled:")
        guard web.responds(to: set) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, UInt) -> Void
        // _WKRectEdge: one bit per CGRectEdge (_WKRectEdge.h) — the edges
        // that keep their bounce. Left and right, and only pinched in.
        let left: UInt = 1 << 0, right: UInt = 1 << 2   // CGRectMinXEdge, CGRectMaxXEdge
        let top: UInt = 1 << 1, bottom: UInt = 1 << 3   // CGRectMinYEdge, CGRectMaxYEdge
        let sides: UInt = web.magnification > 1 ? left | right : 0
        unsafeBitCast(web.method(for: set), to: Setter.self)(web, set, sides | (bounces ? top | bottom : 0))
    }

    /// Whether a sideways swipe here would scroll something. Said once per
    /// change of mind, and at most ten times a second, so the page is never
    /// made to shout.
    ///
    /// A box at its edge is free only when it was resting there. WebKit
    /// scrolls a sideways box before the page hears of the wheel event, so
    /// a swipe that carried a box to its edge found it there already, and
    /// went back (#1219): the box's own scroll events say it was moving.
    static let watch = """
    (function () {
      if (window.__officeSwipe) return;
      window.__officeSwipe = true;

      var was = null, said = 0;
      // When each box, and the page itself, last moved sideways. Only
      // sideways: a page scrolled down a moment ago can still be swiped,
      // and so can one pinched in whose side bounces under the swipe
      // without its place changing.
      var moved = new WeakMap(), at = new WeakMap(), slid = 0;
      function mark(el, panned) {
        var root = el === document.documentElement, vv = window.visualViewport;
        // The page scrolled up or down while at its left edge, as nearly
        // every scroll is: settled without asking anything that makes
        // WebKit lay the page out. window.scrollX answers 0 without laying
        // out; the visual viewport and the widths below lay out first, so a
        // page that had changed since its last frame was laid out for every
        // scroll event, then again to be painted. pageLeft is scrollX plus
        // where the visual viewport sits in the page, which only moves
        // pinched in and says so with its own scroll event (`panned`,
        // below): that one never takes this way out.
        if (root && !panned && at.get(el) === 0 && window.scrollX === 0) return;
        var x = root ? (vv ? vv.pageLeft : window.scrollX) : el.scrollLeft;
        // A side bouncing past its edge is not moving along: held to it.
        var max = root ? document.documentElement.scrollWidth - (vv ? vv.width : window.innerWidth) : el.scrollWidth - el.clientWidth;
        x = Math.max(0, Math.min(Math.max(0, max), x));
        if (at.has(el) && Math.abs(at.get(el) - x) < 1) return;
        at.set(el, x);
        moved.set(el, Date.now());
        if (max > 1) slid = Date.now();
      }
      function onScroll(e) {
        var t = e.target;
        mark(t === document || t === document.body ? document.documentElement : t);
      }
      window.addEventListener('scroll', onScroll, { passive: true, capture: true });
      // A box inside a web component says it scrolled only inside it: each
      // open shadow root met on the way out from the pointer is listened to
      // as well.
      var roots = new WeakSet();
      function watchRoot(r) {
        if (!r.addEventListener || roots.has(r)) return;
        roots.add(r);
        r.addEventListener('scroll', onScroll, { passive: true, capture: true });
      }
      if (window.visualViewport) {
        window.visualViewport.addEventListener('scroll', function () { mark(document.documentElement, true); }, { passive: true });
      }

      function rootCanScroll() {
        var html = getComputedStyle(document.documentElement).overflowX;
        var body = document.body ? getComputedStyle(document.body).overflowX : 'visible';
        var effective = html === 'visible' ? body : html;
        return effective !== 'hidden' && effective !== 'clip';
      }

      function held(b) { return b === 'none' || b === 'contain'; }

      // Out of a web component too, into the page that holds it.
      function parentOf(el) {
        if (el.parentElement) return el.parentElement;
        var r = el.getRootNode && el.getRootNode();
        if (!r || !r.host) return null;
        watchRoot(r);
        return r.host;
      }

      // `edges` is given the boxes under the pointer that scroll that way and
      // are at their edge: free only if they were resting there.
      function taken(el, deltaX, edges) {
        if (el && el.nodeType !== 1) el = parentOf(el);
        while (el) {
          var root = el === document.documentElement || el === document.body;
          var can, left, max;
          var vv = window.visualViewport;
          if (root && vv && vv.scale > 1.01) {
            // Pinched in: what is on screen pans across the page even where
            // the page itself can't scroll sideways (overflow-x: hidden), so
            // that is taken until the edge, as in Safari.
            can = true;
            left = vv.pageLeft;
            max = (rootCanScroll() ? document.documentElement.scrollWidth : document.documentElement.clientWidth) - vv.width;
          } else if (root) {
            can = rootCanScroll();
            left = window.scrollX || 0;
            max = document.documentElement.scrollWidth - window.innerWidth;
          } else {
            var style = getComputedStyle(el), ox = style.overflowX;
            can = ox === 'auto' || ox === 'scroll';
            left = el.scrollLeft;
            max = el.scrollWidth - el.clientWidth;
            // A box that keeps its overscroll to itself keeps the swipe at
            // its edge too, as in Safari and Chrome: a row of cards, or a
            // grid that moves itself and says so sideways only. A whole
            // page's wrapper that wants no bounce either way, with nothing
            // in it to scroll sideways, keeps none (see rootHolds).
            if (held(style.overscrollBehaviorX) && ox !== 'visible' && ox !== 'clip'
                && (can && max > 1 || !held(style.overscrollBehaviorY))) return true;
          }
          if (can && max > 1) {
            if (deltaX > 0 ? left < max - 1 : left > 1) return true;
            edges.push(root ? document.documentElement : el);
          }
          el = parentOf(el);
        }
        return false;
      }

      function resting(edges) {
        var now = Date.now();
        return edges.every(function (el) { return now - (moved.get(el) || 0) > 400; });
      }

      function say(t) {
        var now = Date.now();
        if (t === was && now - said < 100) return;
        was = t; said = now;
        window.webkit.messageHandlers.officeScroll.postMessage({ side: t ? 'taken' : 'free' });
      }

      // A page that sets overscroll-behavior-x to none or contain on its
      // root has said a sideways scroll past its edge goes nowhere, Back
      // included, as Chrome reads it. Google Sheets does: its grid scrolls
      // in its own frames and doesn't always take the wheel event, so a
      // swipe at column A, or one its handler let through, went back (idea 990).
      // Sideways only, though. The same word both ways, as in
      // `html, body { overscroll-behavior: none }`, is a page that doesn't
      // want to bounce, not one keeping its swipes: Safari goes back there,
      // and here no swipe ever did.
      function rootHolds() {
        var style = getComputedStyle(document.documentElement);
        return held(style.overscrollBehaviorX) && !held(style.overscrollBehaviorY);
      }

      // What is under a point of the view, through the web components there.
      // Pinched in, the point is of what is on screen, which is a part of
      // what elementFromPoint measures in.
      function under(x, y) {
        var vv = window.visualViewport, root = document, el = null;
        if (vv && vv.scale > 1.01) { x = vv.offsetLeft + x / vv.scale; y = vv.offsetTop + y / vv.scale; }
        while (root && root.elementFromPoint) {
          var hit = root.elementFromPoint(x, y);
          if (!hit || hit === el) break;
          el = hit;
          root = el.shadowRoot;
        }
        return el;
      }

      // The same question with no wheel event to go by, asked as the fingers
      // lift from a page that never said (PageView.heard).
      window.__officeSwipeCheck = function (x, y, deltaX) {
        if (rootHolds()) return true;
        var edges = [];
        return taken(under(x, y), deltaX, edges) || !resting(edges);
      };

      // The frame under the fingers has the last word of a swipe over it
      // (PageView.heard): whether one is there, asked of the page, and
      // whether anything in it has moved sideways since, asked of the frame.
      // A quick flick can be over before a frame has heard a single event,
      // and what it scrolled by then was no swipe back.
      window.__officeSwipeOver = function (x, y) {
        return /^I?FRAME$/.test((under(x, y) || {}).nodeName || '');
      };
      window.__officeSwipeSlid = function (since) { return slid >= since; };

      // Listened for only while a swipe may be going on: armed by the app
      // ahead of the first event that leans sideways (PageView.armSwipe), and
      // let go `keep` ms after the last one. A wheel listener, even a passive
      // one, has WebKit hand every wheel event to the page's own thread, find
      // what is under it there, and keep a map of the listeners up to date as
      // the page scrolls: more than half of what a long Wikipedia article
      // spent on being scrolled up and down, which is what nearly all
      // scrolling is. A page of plain lines hardly noticed.
      //
      // WebKit may keep the first event or two of the gesture to itself all
      // the same: which parts of a page listen is told to its scrolling
      // thread with the page's next frame. A page with a handler of its own
      // there hears them all, and so does the watch. A box that scrolls by
      // itself says so with its scroll events; one in a web component only
      // to that component, so the ones under the fingers are listened to
      // from here, before they move.
      var last = 0, wait = 0;
      function letGo() {
        var left = last + wait - Date.now();
        if (left > 0) { setTimeout(letGo, left); return; }
        arm.on = false;
        window.removeEventListener('wheel', onWheel, { passive: true, capture: true });
      }
      function arm(keep, x, y) {
        last = Date.now(); wait = keep;
        if (x !== undefined) for (var el = under(x, y); el; el = parentOf(el)) {}
        if (arm.on) return;
        arm.on = true; arm.times++;
        window.addEventListener('wheel', onWheel, { passive: true, capture: true });
        setTimeout(letGo, keep);
      }
      // A frame says it is there, and its name for this document of it, for
      // the app to arm it with the page and not find it first: that took
      // three trips, and a flick is quicker (PageView.met). Once more when
      // it comes back from WebKit's back/forward cache.
      if (window.parent && window.parent !== window) {
        arm.id = Math.random();
        var here = function () { window.webkit.messageHandlers.officeScroll.postMessage({ side: 'here', id: arm.id }); };
        window.addEventListener('pageshow', function (e) { if (e.persisted) here(); });
        here();
      }
      // Whether it listens now, and how many times it has begun to: read by
      // the tests, which hold that scrolling up and down never does.
      arm.on = false; arm.times = 0;
      window.__officeSwipeArm = arm;

      function onWheel(e) {
        if (Math.abs(e.deltaX) <= Math.abs(e.deltaY)) return;
        last = Date.now();
        if (rootHolds()) return say(true);
        // The element itself: a web component stands in for what is in it.
        var target = (e.composedPath && e.composedPath()[0]) || e.target;
        // Only for this event's own check below: kept until the next swipe,
        // they kept a view the site had since taken off the page.
        var edges = [];
        if (taken(target, e.deltaX, edges)) return say(true);
        // A whiteboard or a map pans with its own wheel handler and nothing
        // under it has overflow to scroll. Its preventDefault is its claim,
        // as Safari and Chrome read it; it can only be seen once every
        // handler has run, and this one runs first. A box's scroll event
        // comes with the next frame, so that is waited for too.
        //
        // A handler that is passive can't make that claim, and React's
        // onWheel always is: panning Claude Design's canvas brought the disc
        // out over it. What it can't say, it does: what is under the
        // fingers moves sideways with them. Moves within the page, that is:
        // pinched in, the page's side bounces under a swipe back and takes
        // everything on it along.
        var moves = target && target.nodeType !== 1 ? target.parentElement : target;
        function within() {
          return moves.getBoundingClientRect().left - document.documentElement.getBoundingClientRect().left;
        }
        var from = moves && moves.getBoundingClientRect && moves !== document.documentElement ? within() : null;
        setTimeout(function () {
          var panned = from !== null && moves.isConnected && Math.abs(within() - from) > 0.5;
          var takes = e.defaultPrevented || panned || !resting(edges);
          // Over a frame the frame answers for itself. This page can't see
          // what moves in there, and it hears of the swipe a little before
          // the frame does: its "free" had the disc out for a moment over a
          // board being panned. A frame that says nothing is asked about as
          // a silent page is (PageView.tell, release).
          if (takes || !/^I?FRAME$/.test(target && target.nodeName || '')) say(takes);
        }, 50);
      }
    })();
    """

    /// Asked as the fingers lift (PageView.heard): settled once every wheel
    /// event before it has been answered, which the 50 ms above allows for.
    /// Taken when the swipe is the page's after all. `check`: it never said,
    /// so what is under the fingers is looked at instead. Over a frame, that
    /// is for the frame to say (`slid`).
    static let heard = """
    if (waits) await new Promise(function (done) { setTimeout(done, 80); });
    return { taken: !!(check && window.__officeSwipeCheck && window.__officeSwipeCheck(x, y, dx)),
             frame: !!(window.__officeSwipeOver && window.__officeSwipeOver(x, y)) };
    """

    /// Asked of each frame at the same time: whether anything in it has moved
    /// sideways `since` the swipe began.
    static let slid = """
    if (waits) await new Promise(function (done) { setTimeout(done, 80); });
    return !!(window.__officeSwipeSlid && window.__officeSwipeSlid(since));
    """
}

/// Where a sideways swipe has got to, for the disc that shows it.
struct Pull: Equatable {
    /// Pulling from the left edge, to go back; otherwise from the right.
    var back: Bool
    /// How far the fingers have come, in points, before any damping.
    var travel: CGFloat
    /// Far enough that letting go will do it.
    var armed: Bool
    /// Let go while armed: the page is on its way, and the disc leaves.
    var going: Bool
    /// Let go, and counted: the page is being asked whether the swipe was
    /// its own (PageView.release), which can take a busy one a second. The
    /// hand is answered meanwhile.
    var released = false
    /// Held once armed: the pages that way, top to bottom, in place of the
    /// disc, and the one letting go would open (see PageView.openList).
    var stops: [Stop]? = nil
    var picked = 0
    /// Going back from the first page, where back means leaving: the small
    /// window closes rather than the page changing (see PageView.leave).
    var leaves = false
    /// ⌘ held: letting go opens the page in a new tab (#722).
    var newTab = false

    /// How far round the disc's ring is while the fingers are short of
    /// where letting go counts: never quite closed, however near.
    var wound: CGFloat { min(0.92, travel / PageView.arm) }
    /// How far round it is: closed the moment the swipe is armed, with the
    /// tap, and open again when it no longer is. By how far the fingers had
    /// come alone, over 110 points where 70 is enough, it stood at 64 % as
    /// the trackpad tapped, and people pulled on for the rest.
    var grown: CGFloat { armed ? 1 : wound }
    /// How far the page leans from its place: right going back, left going
    /// forward, and upright again as the disc leaves. Let go, with the page
    /// yet to say whose the swipe was, the two wait where they are.
    var lean: CGFloat { going ? 0 : (back ? 1 : -1) * Motion.lean(travel) }
}

/// A page in the list a held swipe shows.
struct Stop: Equatable {
    var title: String
    var url: URL
}
