import AppKit
import WebKit

// ⌘ and a mouse wheel's notch zoom the page, a step a notch, as ⌘+ and ⌘− do
// — unless the page wants them. A map, a drawing and an editor zoom what they
// show with the same two, and a zoom of Lun's on top of theirs is why this
// was turned down once (#1532). So the page is asked first, as Chrome asks it.
//
// WebKit has a word of its own for a wheel event nothing used
// (_webView:didNotHandleWheelEvent:), but a page that scrolls has used it: it
// would come only at the foot of a page. What tells is a listener that sits
// last in line and sees whether anything before it called preventDefault. One
// that stayed in every page would make each scroll wait for the page (see
// Swipe.watch), so it is put there by the first ⌘ notch, taken out by the
// first notch without ⌘, and goes by itself a moment after the last.
//
// WebKit tells its scrolling side who listens with the page's next frame, so
// that first notch is held back until then, about 15 ms: handed over at once,
// it scrolled the page and was never heard.

@MainActor
final class WheelZoom {
    /// What ⌘+ goes by (view.zoomIn).
    nonisolated static let step: CGFloat = 1.1
    /// How long the page listens after the last ⌘ notch, and how long it is
    /// counted on to: less, so that no notch goes to a page that has let go.
    nonisolated static let listens: TimeInterval = 1.5
    nonisolated static let counted: TimeInterval = 1

    weak var tab: Tab?
    private weak var view: PageView?
    private enum Page { case quiet, asked, listening }
    private var page = Page.quiet
    /// Which time of asking this is: an answer to an earlier one, or one from
    /// the page before, says nothing.
    private var asks = 0
    /// The notches that wait for the page to listen.
    private var held: [NSEvent] = []
    /// When the page was last known to listen.
    private var heard: TimeInterval = 0
    private var pace = Pace()

    init(_ view: PageView) {
        self.view = view
    }

    /// A wheel that steps, turned with ⌘ and no other key. A trackpad and a
    /// mouse that scrolls in points pinch to zoom, or have no notch to count;
    /// ⌃ is the Mac's own zoom, and ⇧ turns the wheel sideways.
    static func wants(_ event: NSEvent) -> Bool {
        !event.hasPreciseScrollingDeltas && event.phase == [] && event.momentumPhase == [] && event.scrollingDeltaY != 0
            && event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command
    }

    /// Holds a notch back, or says no and leaves the event to go on to the
    /// page: one that isn't for this, or one the page is ready to hear.
    func take(_ event: NSEvent) -> Bool {
        guard Self.wants(event) else {
            letGo()
            return false
        }
        guard let view else { return false }
        // What is left of a plain notch isn't scrolled under the zoom.
        view.glider.stop()
        // A PDF WebKit draws itself has nothing in it to ask.
        if view.showsPDF {
            zoom(closer: event.scrollingDeltaY > 0)
            return true
        }
        if page == .listening, now - heard < Self.counted { return false }
        held.append(event)
        if page != .asked { ask(view) }
        return true
    }

    private func ask(_ view: PageView) {
        page = .asked
        asks += 1
        let ask = asks
        view.inEveryFrame(Self.listen) { [weak self, weak view] listening in
            guard let self, asks == ask, page == .asked else { return }
            guard listening, let view else {
                // A page that can't run a line of ours, one whose process has
                // gone say, takes no notch either: zoomed at once.
                let notches = held
                forget()
                for notch in notches { zoom(closer: notch.scrollingDeltaY > 0) }
                return
            }
            view.afterNextPresentation { [weak self] in self?.handOver(ask, to: .listening) }
        }
        // A busy page is waited for, since it may be a map; for a second, and
        // then the notches are its own, as they came.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.handOver(ask, to: .quiet) }
    }

    private func handOver(_ ask: Int, to state: Page) {
        guard asks == ask, page == .asked else { return }
        page = state
        heard = now
        let notches = held
        held = []
        for notch in notches { view?.glide(notch) }
    }

    /// The page heard a notch and nothing in it wanted it.
    func unwanted(closer: Bool) {
        guard page == .listening else { return }
        heard = now
        zoom(closer: closer)
    }

    private func zoom(closer: Bool) {
        guard pace.steps(at: now) else { return }
        tab?.magnify(by: closer ? Self.step : 1 / Self.step)
    }

    /// Scrolled some other way: the page stops listening.
    private func letGo() {
        guard page != .quiet else { return }
        forget()
        view?.inEveryFrame("window.__officeZoom && window.__officeZoom(false); 0")
    }

    /// Another page has come, which has been asked nothing.
    func forget() {
        page = .quiet
        held = []
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// How fast a wheel can zoom. Turned by hand each notch counts, a few of
    /// them as quick as they come; a wheel spinning free sends dozens, and is
    /// held to six steps a second, so one push doesn't go from the smallest
    /// size to the largest.
    struct Pace {
        static let atOnce = 4.0
        static let perSecond = 6.0
        private var left = Pace.atOnce
        private var last: TimeInterval = 0

        mutating func steps(at now: TimeInterval) -> Bool {
            left = min(Self.atOnce, left + max(0, now - last) * Self.perSecond)
            last = now
            guard left >= 1 else { return false }
            left -= 1
            return true
        }
    }

    /// Has the page listen, `__officeZoom(false)` let go. Added again each
    /// time, to stand behind whatever the page has added since.
    static let listen = """
    (function () {
      if (!window.__officeZoom) {
        var last = 0, timer = 0;
        var heard = function (e) {
          if (!e.metaKey) return zoom(false);
          last = Date.now();
          // Kept by the page: its map has moved.
          if (e.defaultPrevented || !e.deltaY) return;
          e.preventDefault();
          window.webkit.messageHandlers.\(ScrollRelay.name).postMessage({ zoom: e.deltaY < 0 ? 1 : -1 });
        };
        var rest = function () {
          var left = last + \(Int(listens * 1000)) - Date.now();
          if (left > 0) timer = setTimeout(rest, left); else zoom(false);
        };
        var zoom = window.__officeZoom = function (listens) {
          clearTimeout(timer);
          window.removeEventListener('wheel', heard);
          zoom.on = listens;
          if (!listens) return;
          window.addEventListener('wheel', heard, { passive: false });
          last = Date.now();
          rest();
        };
      }
      window.__officeZoom(true);
      return true;
    })()
    """
}

extension PageView {
    /// Whether the page is a PDF that WebKit draws itself, its bar over it.
    var showsPDF: Bool {
        responds(to: NSSelectorFromString("_isDisplayingPDF")) && (value(forKey: "_isDisplayingPDF") as? Bool) == true
    }

    /// `js` run in the page and in every frame that has said it is there
    /// (`met`), in Lun's own world, before an event handed over right after.
    /// `then` once each has run it, with whether the page did.
    func inEveryFrame(_ js: String, then: ((Bool) -> Void)? = nil) {
        final class Said { var ran = false }
        let said = Said(), all = DispatchGroup()
        all.enter()
        evaluateJavaScript(js, in: nil, in: Web.world) { result in
            if case .success = result { said.ran = true }
            all.leave()
        }
        for (info, _) in frames {
            all.enter()
            evaluateJavaScript(js, in: info, in: Web.world) { _ in all.leave() }
        }
        guard let then else { return }
        all.notify(queue: .main) { MainActor.assumeIsolated { then(said.ran) } }
    }
}
