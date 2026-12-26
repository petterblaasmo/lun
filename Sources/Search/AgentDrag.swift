import AppKit
import WebKit

// Dragging, and a page as a PDF, for an agent's own tab.
//
// drag: from one element of an agent's reads to another (or by dx, dy).
// A pointer's drag — mouse down at the first's middle, moves along the
// way, up at the end — as sliders, sortable lists and canvases take it.
// An element that drags the HTML way (draggable, or a link or a picture)
// can't be dragged by made-up mouse events in WebKit — its drag would need
// the system's own — so it gets the page's drag events instead, dragstart
// to drop, with a DataTransfer of its own, and the answer says which.
//
// pdf: the whole page as one PDF, as WebKit draws it (createPDF), or the
// PDF itself where the tab has one open (Browser.shownPDF).

extension PageScripts {
    /// Both ends of a drag, in the view's CSS pixels, the first scrolled
    /// into view and checked as a click's is; and whether it drags the
    /// HTML way.
    static func dragEnds(key: String, snap: Int, from: Int, toSnap: Int, to: Int, dx: Double, dy: Double) -> String {
        call(dragBody, [key, snap, from, toSnap, to, dx, dy])
    }

    /// The page's own drag events, dragstart to dragend, from one end to
    /// the other.
    static func htmlDrag(key: String, snap: Int, from: Int, toSnap: Int, to: Int, dx: Double, dy: Double) -> String {
        call(htmlDragBody, [key, snap, from, toSnap, to, dx, dy])
    }

    private static let dragBody = #"""
    (function (key, snap, i, toSnap, j, dx, dy) {
      function no(code, message) { return JSON.stringify({ error: code, message: message }); }
      var kept = keptRead(key, snap);
      var goal = j >= 0 ? keptRead(key, toSnap) : null;
      if (!kept || (j >= 0 && !goal)) return no('stale_element', 'The page has changed since that read_page');
      var from = kept.els[i], to = goal ? goal.els[j] : null;
      if (!from || !from.isConnected || (j >= 0 && (!to || !to.isConnected))) return no('detached', 'That element is no longer in the page');
      var other = turned(kept, i) || (to ? turned(goal, j) : null);
      if (other) return no('changed_element', other);
      from.scrollIntoView({ block: 'center', inline: 'center' });
      var a = from.getBoundingClientRect();
      if (!a.width || !a.height || !visible(from)) return no('not_visible', 'The element to drag is hidden');
      var x0 = a.left + a.width / 2, y0 = a.top + a.height / 2, x1, y1;
      if (to) {
        var b = to.getBoundingClientRect();
        if (!b.width || !b.height) return no('not_visible', 'The element to drop on is hidden');
        x1 = b.left + b.width / 2; y1 = b.top + b.height / 2;
      } else { x1 = x0 + dx; y1 = y0 + dy; }
      var hit = document.elementFromPoint(x0, y0);
      if (!hit || !(hit === from || from.contains(hit))) return no('obscured', 'Covered by ' + (hit ? described(hit) : 'nothing at its middle'));
      var html = false;
      for (var n = hit; n; n = n.parentElement) {
        if (n.getAttribute && n.getAttribute('draggable') === 'true') { html = true; break; }
        if (n.getAttribute && n.getAttribute('draggable') === 'false') break;
        if ((n.tagName === 'A' && n.hasAttribute('href')) || n.tagName === 'IMG') { html = true; break; }
        if (n === from) break;
      }
      return JSON.stringify({ from: [x0, y0], to: [x1, y1], html: html, inView: x1 >= 0 && y1 >= 0 && x1 < innerWidth && y1 < innerHeight });
    })
    """#

    private static let htmlDragBody = #"""
    (function (key, snap, i, toSnap, j, dx, dy) {
      var kept = keptRead(key, snap), from = kept && kept.els[i];
      if (!from) return JSON.stringify({ error: 'detached', message: 'That element is no longer in the page' });
      var a = from.getBoundingClientRect(), x0 = a.left + a.width / 2, y0 = a.top + a.height / 2, x1, y1, to;
      if (j >= 0) { to = keptRead(key, toSnap).els[j]; var b = to.getBoundingClientRect(); x1 = b.left + b.width / 2; y1 = b.top + b.height / 2; }
      else { x1 = x0 + dx; y1 = y0 + dy; to = document.elementFromPoint(x1, y1) || document.body; }
      var data = new DataTransfer();
      function fire(el, type, x, y) {
        return el.dispatchEvent(new DragEvent(type, { bubbles: true, cancelable: true, composed: true, clientX: x, clientY: y, dataTransfer: data }));
      }
      if (!fire(from, 'dragstart', x0, y0)) return JSON.stringify({ dropped: false, cancelled: 'dragstart' });
      fire(from, 'drag', x0, y0);
      fire(to, 'dragenter', x1, y1);
      var over = fire(to, 'dragover', x1, y1);
      // A drop target says so by cancelling dragover.
      var dropped = !over;
      if (dropped) fire(to, 'drop', x1, y1); else fire(to, 'dragleave', x1, y1);
      fire(from, 'dragend', x1, y1);
      return JSON.stringify({ dropped: dropped });
    })
    """#
}

extension PageHands {
    /// A pointer's drag in the view: down at `from`, moved there in steps,
    /// up at `to`; points in the page's CSS pixels from the top left.
    static func drag(_ view: WKWebView, from: [Double], to: [Double], steps: Int = 12) -> Bool {
        guard from.count == 2, to.count == 2, let window = view.window else { return false }
        let zoom = view.pageZoom > 0 ? Double(view.pageZoom) : 1
        func spot(_ x: Double, _ y: Double) -> NSPoint {
            let local = NSPoint(x: x * zoom, y: view.isFlipped ? y * zoom : view.bounds.height - y * zoom)
            return view.convert(local, to: nil)
        }
        func event(_ type: NSEvent.EventType, _ at: NSPoint) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                               pressure: type == .leftMouseUp ? 0 : 1)
        }
        guard let down = event(.leftMouseDown, spot(from[0], from[1])) else { return false }
        view.mouseDown(with: down)
        for step in 1...max(steps, 1) {
            let share = Double(step) / Double(max(steps, 1))
            if let moved = event(.leftMouseDragged, spot(from[0] + (to[0] - from[0]) * share, from[1] + (to[1] - from[1]) * share)) {
                view.mouseDragged(with: moved)
            }
        }
        if let up = event(.leftMouseUp, spot(to[0], to[1])) { view.mouseUp(with: up) }
        return true
    }
}
