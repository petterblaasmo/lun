import AppKit
import WebKit

// The window moved by a site's own header (#1949), where no bar of Lun's lies
// above the page: YouTube's stays at the top as the page scrolls, and its
// empty part looks like a title bar.
//
// It is on for everybody, so the page comes first. A press goes to it at
// once, and so do the moves after it; nothing is held back and nothing is
// asked as the pointer merely moves. Whether a page drags something itself
// can't be read off it (its listeners can't be seen from outside), so the
// press is watched instead: a page that took it, or did anything at all with
// it or the moves after it, keeps the drag. Only when a few points of travel
// have gone by and nothing in the page stirred is the drag the window's.

/// One press on a page that may yet move the window, until it is let go.
@MainActor
final class HeaderDrag {
    /// What to do with a move of the pointer, the button held.
    enum Move {
        /// The page's, and nothing else.
        case page
        /// The page's, and time to ask what it did with the press.
        case ask
        /// The window's, from here on.
        case window
        /// The window has it already.
        case taken
    }

    private enum Answer { case waiting, page, ground, asked, window, taken }

    /// How far down a page, in CSS pixels, a header may reach: YouTube's is
    /// 56, GitHub's 64. A taller one is more page than header.
    nonisolated static let tallest: CGFloat = 120
    /// How near words, to either side, a press is still for picking them.
    nonisolated static let beside: CGFloat = 16
    /// How far the pointer goes before the page is asked. Further than the
    /// strip's 3: the page has the first moves, to show what it does with them.
    nonisolated static let travel: CGFloat = 4
    /// A page that takes longer to answer keeps the drag: by then the hand is
    /// far off, and the window would jump after it.
    nonisolated static let patience: TimeInterval = 0.4

    let press: NSEvent
    private var answer = Answer.waiting
    private var askedAt: TimeInterval = 0
    private var released = false

    init(press: NSEvent) { self.press = press }

    var taken: Bool { answer == .taken }

    /// Only a plain single press: a double one picks a word, and one with a
    /// key held means something to the page.
    nonisolated static func plain(clicks: Int, flags: NSEvent.ModifierFlags) -> Bool {
        clicks == 1 && flags.isDisjoint(with: [.command, .shift, .option, .control])
    }

    /// Whether a page whose top is `gap` points under the window's has
    /// nothing of Lun's above it: at most the gap round its card.
    nonisolated static func atTop(gap: CGFloat) -> Bool { gap <= Metrics.cardGap + 1 }

    /// The page has said whether the press landed on a header's empty ground.
    func landed(onGround: Bool) {
        guard answer == .waiting else { return }
        answer = onGround ? .ground : .page
    }

    /// The page has said whether it left the press and the moves alone.
    func settled(unused: Bool, at time: TimeInterval) {
        guard answer == .asked else { return }
        answer = unused && time - askedAt <= Self.patience ? .window : .page
    }

    func dragged(to point: NSPoint, at time: TimeInterval) -> Move {
        switch answer {
        case .waiting, .page, .asked: return .page
        case .ground:
            let from = press.locationInWindow
            guard abs(point.x - from.x) >= Self.travel || abs(point.y - from.y) >= Self.travel else { return .page }
            answer = .asked
            askedAt = time
            return .ask
        case .window:
            answer = .taken
            return .window
        case .taken: return .taken
        }
    }

    /// The button let go for the page, once, far outside it: the page isn't
    /// left with a button held down, nor given a click on its header.
    func release() -> NSEvent? {
        guard !released else { return nil }
        released = true
        return NSEvent.mouseEvent(with: .leftMouseUp, location: NSPoint(x: -10_000, y: -10_000), modifierFlags: [],
                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: press.windowNumber,
                           context: nil, eventNumber: press.eventNumber, clickCount: 1, pressure: 0)
    }

    /// The system's own window drag, as the strip's, so it snaps and tiles as
    /// any window's. That one follows the real pointer, so on a test run the
    /// window is put where the drag has got to instead.
    func carry(_ window: NSWindow, to point: NSPoint) {
        guard !Store.testing else {
            let from = press.locationInWindow, origin = window.frame.origin
            window.setFrameOrigin(NSPoint(x: origin.x + point.x - from.x, y: origin.y + point.y - from.y))
            return
        }
        window.isMovable = true
        window.performDrag(with: press)
        window.isMovable = DragStrip.Strip.movable(window)
    }

    // MARK: what the page is asked

    /// Run before the page hears of the press at (x, y), in CSS pixels, in
    /// Lun's own world: whether that is the empty ground of a header, and if
    /// so, from here on, whether the page makes anything of the press.
    ///
    /// A header is an element the page's width at its very top, and it or what
    /// holds it is fixed there, or sticky and at its place. Ground is where
    /// neither PageUnder nor what lies between the point and the header has
    /// anything a press could be for.
    ///
    /// What the page makes of it: the press or a move prevented, stopped on
    /// its way or captured, a drag or a scroll begun, a selection changed.
    /// And anything in the document changed while the event was being handed
    /// round, which is the page answering it, wherever that is (React and
    /// the rest listen on the document). What changes later is counted only
    /// round the header and on the page as a whole: a video's clock ticks on
    /// by itself.
    nonisolated static func watch(x: CGFloat, y: CGFloat) -> String {
        """
        (function (x, y) {
          if (window.lunHeader) window.lunHeader.end();
          if (\(PageUnder.script(x: x, y: y)) !== null) return false;
          if (document.fullscreenElement || document.webkitFullscreenElement || document.pointerLockElement || document.designMode === 'on') return false;
          var e = document.elementFromPoint(x, y);
          while (e && e.shadowRoot) {
            var deeper = e.shadowRoot.elementFromPoint(x, y);
            if (!deeper || deeper === e) break;
            e = deeper;
          }
          if (!e) return false;
          function up(n) { return n.assignedSlot || n.parentElement || (n.getRootNode() || {}).host || null; }
          var takes = 'a,button,input,textarea,select,option,label,summary,iframe,embed,object,video,audio,canvas,img,picture,svg,svg *,' +
            'dialog,[contenteditable]:not([contenteditable="false"]),[draggable="true"],[tabindex],[onclick],[onmousedown],[onpointerdown]';
          // Roles that only name a part of the page; any other is something to use.
          var plain = /^(banner|navigation|presentation|none|region|group|generic|main|document|complementary)$/;
          function used(n) {
            var role = n.getAttribute('role');
            return n.matches(takes) || (role && !plain.test(role.trim()));
          }
          // Words that can't be selected are still something to aim at.
          for (var t = e.firstChild; t; t = t.nextSibling) {
            if (t.nodeType !== 3 || !/\\S/.test(t.data)) continue;
            var words = document.createRange();
            words.selectNodeContents(t);
            var rects = words.getClientRects();
            for (var i = 0; i < rects.length; i++) {
              if (x >= rects[i].left - 1 && x <= rects[i].right + 1 && y >= rects[i].top - 1 && y <= rects[i].bottom + 1) return false;
            }
          }
          // Nor just beside words: somebody picking them starts a little off
          // them as often as on them.
          for (var off = -\(beside); off <= \(beside); off += 8) {
            var caret = document.caretRangeFromPoint(x + off, y), word = caret && caret.startContainer;
            if (!word || word.nodeType !== 3 || !/\\S/.test(word.data) || !word.parentElement || getComputedStyle(word.parentElement).webkitUserSelect === 'none') continue;
            var line = document.createRange();
            line.selectNodeContents(word);
            var lines = line.getClientRects();
            for (var k = 0; k < lines.length; k++) {
              if (x + off >= lines[k].left && x + off <= lines[k].right && y >= lines[k].top - 1 && y <= lines[k].bottom + 1) return false;
            }
          }
          // Up from there to what is pinned; above that, only what would take a press.
          var wide = document.documentElement.clientWidth * 0.9, bar = null, pin = null, path = [];
          for (var n = e; n; n = up(n)) {
            var s = getComputedStyle(n);
            if (s.touchAction === 'none' || (n !== document.body && n !== document.documentElement && used(n))) return false;
            if (pin) continue;
            if (n === document.body || n === document.documentElement) return false;
            path.push(n);
            var r = n.getBoundingClientRect();
            if (/auto|scroll/.test(s.overflowX) && n.scrollWidth > n.clientWidth + 1) return false;
            if (r.top >= -1 && r.top <= 1 && r.bottom > y && r.bottom <= \(tallest) && r.width >= wide) bar = bar || n;
            else if (bar && /auto|scroll/.test(s.overflowY) && n.scrollHeight > n.clientHeight + 1) return false;
            if (bar && (s.position === 'fixed' || (s.position === 'sticky' && Math.abs(parseFloat(s.top)) <= 1))) pin = n;
          }
          if (!pin) return false;
          var under = document.elementsFromPoint(x, y).concat(e.getRootNode().elementsFromPoint(x, y));
          for (var j = 0; j < under.length; j++) {
            // A canvas under the header too: a map or a drawing listens to
            // the whole window as often as not.
            if (under[j].localName === 'canvas' || (pin.contains(under[j]) && used(under[j]))) return false;
          }

          var own = false, handing = false, heard = {}, moved = false, picked = null;
          function selection() {
            var g = getSelection();
            return g ? [g.anchorNode, g.anchorOffset, g.focusNode, g.focusOffset] : [];
          }
          function near(record) {
            var at = record.target;
            if (record.type === 'characterData') return false;
            return at === document.documentElement || at === document.body || pin.contains(at) || at.contains(pin) || path.indexOf(at) >= 0;
          }
          function changed(records) {
            if (handing ? records.length : moved && records.some(near)) own = true;
          }
          var eyes = new MutationObserver(changed);
          var whole = { subtree: true, childList: true, attributes: true, characterData: true };
          eyes.observe(document, whole);
          path.forEach(function (n) { var root = n.getRootNode(); if (root !== document) eyes.observe(root, whole); });

          var presses = ['pointerdown', 'mousedown'], moves = ['pointermove', 'mousemove'];
          function first(event) {
            if (!event.isTrusted) return;
            // The last one was stopped before it came round.
            if (handing) own = true;
            changed(eyes.takeRecords());
            if (moves.indexOf(event.type) >= 0 && heard.mousedown && !moved) { moved = true; picked = selection(); }
            handing = true;
            // Put last again each time, after any the page has added since.
            window.removeEventListener(event.type, last);
            window.addEventListener(event.type, last);
          }
          function last(event) {
            if (!event.isTrusted) return;
            changed(eyes.takeRecords());
            handing = false;
            heard[event.type] = true;
            if (event.defaultPrevented) own = true;
          }
          function took(event) { if (event.isTrusted) own = true; }
          function scrolled(event) { if (moved && event.target !== document) own = true; }
          var taking = ['gotpointercapture', 'pointercancel', 'dragstart', 'contextmenu'], over = ['pointerup', 'mouseup'];
          function let_go(event) { if (event.isTrusted) end(); }
          presses.concat(moves).forEach(function (n) { window.addEventListener(n, first, true); });
          taking.forEach(function (n) { window.addEventListener(n, took, true); });
          over.forEach(function (n) { window.addEventListener(n, let_go, true); });
          window.addEventListener('scroll', scrolled, true);
          function end() {
            eyes.disconnect();
            presses.concat(moves).forEach(function (n) { window.removeEventListener(n, first, true); window.removeEventListener(n, last); });
            taking.forEach(function (n) { window.removeEventListener(n, took, true); });
            over.forEach(function (n) { window.removeEventListener(n, let_go, true); });
            window.removeEventListener('scroll', scrolled, true);
            delete window.lunHeader;
          }
          window.lunHeader = {
            end: end,
            unused: function () {
              changed(eyes.takeRecords());
              var now = selection();
              var same = picked && now.every(function (v, i) { return v === picked[i]; });
              end();
              return !own && !handing && !!heard.pointerdown && !!heard.mousedown && !!heard.mousemove && !!same;
            }
          };
          return true;
        })(\(x), \(y))
        """
    }

    /// Asked once the pointer has gone a little way: whether the page left
    /// the press alone. Two frames later, as many pages answer a move in the
    /// next frame; the timer is for a page that draws none.
    nonisolated static let verdict = """
        if (!window.lunHeader) return false;
        await new Promise(function (done) {
          var late = setTimeout(done, 60);
          requestAnimationFrame(function () { requestAnimationFrame(function () { clearTimeout(late); done(); }); });
        });
        return window.lunHeader ? window.lunHeader.unused() : false;
        """

    /// The press's place in the page, in CSS pixels, if a header could be there.
    static func spot(_ web: WKWebView, _ point: NSPoint) -> CGPoint? {
        let scale = max(0.01, web.magnification * web.pageZoom)
        let at = web.convert(point, from: nil)
        guard at.y >= 0, at.y / scale <= tallest else { return nil }
        return CGPoint(x: at.x / scale, y: at.y / scale)
    }
}
