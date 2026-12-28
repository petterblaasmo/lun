import WebKit

/// Sites whose video goes along as you scroll past it: the site card's Float
/// Videos as You Scroll (upstream #2733). Off until a site is chosen, kept by
/// host as Don't Float Videos Here is (Grounded), which wins over it, and
/// forgotten with the other site choices (Browser.forgetCaptureChoices).
///
/// The page says when the video you watch leaves its sight, and when it is
/// back: an IntersectionObserver on that one video, in Lun's world, so nothing
/// runs while nothing changes. It is put into the page once a video plays
/// there (MediaKeys), on a chosen site only: no other page gets any of it.
///
/// It goes into macOS's picture in picture whichever floating video is the
/// choice: Lun's own window takes the whole page along (Float.swift), and
/// the rest of the page is what you scrolled down to read.
enum ScrolledPast {
    static let prefix = "scrollfloat."

    static func holds(_ host: String) -> Bool {
        Store.settings.bool(forKey: prefix + host)
    }

    /// Off keeps nothing, as Grounded's does. The site's pages already open
    /// follow at once.
    @MainActor static func set(_ on: Bool, for host: String) {
        if on {
            Store.settings.set(true, forKey: prefix + host)
        } else {
            Store.settings.removeObject(forKey: prefix + host)
        }
        changed(host)
    }

    /// Whether the page in `tab` is on a chosen site. Never a private tab's,
    /// which remembers nothing, nor a page an agent or a script drives: what
    /// it scrolls past, nobody was watching.
    @MainActor static func applies(to tab: Tab) -> Bool {
        guard !tab.shy, !tab.bench, let host = tab.pageAddress?.host() else { return false }
        return holds(host) && !Grounded.holds(host)
    }

    /// A video plays in the page's own document: it is watched, on a chosen
    /// site. Said for every new document, and again as one comes back from
    /// the back-forward cache with the watch still in it, which then stays.
    @MainActor static func start(_ tab: Tab) {
        guard applies(to: tab) else { return }
        tab.built?.evaluateInSearch(watch)
    }

    /// `host` chosen, let go, or its videos kept in their tab (Grounded).
    @MainActor static func changed(_ host: String) {
        for browser in Browsers.all {
            for tab in browser.tabs + browser.parkedTabs where tab.pageAddress?.host() == host {
                if applies(to: tab) {
                    if tab.playingVideo { start(tab) }
                } else {
                    tab.built?.evaluateInSearch(off)
                    browser.scrolled(tab, past: false)
                }
            }
        }
    }

    /// What the page said (see `watch`), and on a test run a note of it.
    @MainActor static func told(_ tab: Tab, past: Bool) {
        if Store.testing { said.append(past) }
        (tab.delegate as? Browser)?.scrolled(tab, past: past)
    }

    @MainActor static var said: [Bool] = []

    /// Says { past: true } over MediaKeys' handler once less than 55% of the
    /// video is in sight, { past: false } once that much is again. A video
    /// counts once it has been in sight, and is told once each way: closed or
    /// brought back by hand, it stays in its page until it has been seen
    /// there again. The page's own document only: a player in a frame from
    /// elsewhere can't tell where the page has scrolled to.
    ///
    /// A page that takes its video along itself, docked in a corner, is left
    /// to it. Which sites do can't be told beforehand, but a docked player is
    /// the same video held still (position: fixed) by a box it wasn't in
    /// before. Seen within the quarter second, nothing floats; docked later,
    /// the video goes home into it. Either way that video is let be from then
    /// on, or closing the site's player would bring out another.
    static let watch = """
    (function () {
      if (window.__officePast) return;
      \(Isolate.real)
      var real = window.__officeFloatOnly;
      window.__officeFloatOnly = null;
      var video = null, source = '', place = null, timer = null;
      var shown = false, seen = false, moved = false, own = false, said = false;
      var ears = new AbortController();
      var me = window.__officePast = {
        flying: false,
        settle: settle,
        video: function () { return video; },
        off: function () {
          ears.abort();
          eye.disconnect();
          clearTimeout(timer);
          // On its way out still, it looks once more as it lands (see out).
          me.settle = function () {};
          window.__officePast = null;
        }
      };
      function held(v) {
        for (var up = v; up && up !== document.body && up !== document.documentElement; up = up.parentElement) {
          if (getComputedStyle(up).position === 'fixed') return up;
        }
        return null;
      }
      function filling() { return !!(document.fullscreenElement || document.webkitFullscreenElement); }
      function out(v) { return !!v.webkitPresentationMode && v.webkitPresentationMode !== 'inline'; }
      var eye = new IntersectionObserver(function (entries) {
        var last = entries[entries.length - 1];
        // Out in Lun's own window, the page is laid out around the video.
        if (last.target !== video || document.documentElement.classList.contains('office-floating')) return;
        shown = last.isIntersecting && last.intersectionRatio >= 0.55;
        if (shown) seen = true;
        moved = true;
        settle();
      }, { threshold: 0.55 });
      // A moment later: a fling past the video and back is no leaving it.
      function settle() {
        clearTimeout(timer);
        timer = setTimeout(function () {
          // Held in sight for its way out (see inSight).
          if (me.flying) return settle();
          if (!video || filling()) return;
          if (moved && !own) own = held(video) !== place;
          moved = false;
          var past = seen && !shown && !own;
          if (past === said) return;
          if (past) {
            // Asked again here: only as it plays is it known to be a loop.
            if (video.paused || !video.getClientRects().length || !real(video)) return;
            // Sent out by hand, it is theirs, and stays theirs.
            if (out(video)) { said = true; return; }
          }
          said = past;
          webkit.messageHandlers.officeMedia.postMessage({ past: past });
        }, 250);
      }
      // The largest playing video somebody watches. Paused, it is still the
      // one: paused in picture in picture, it comes back all the same. The
      // next film in the same player is another, not seen yet.
      function pick() {
        if (video && out(video)) return;
        var best = null, area = 0;
        document.querySelectorAll('video').forEach(function (v) {
          if (v.paused || v.ended || !real(v)) return;
          var box = v.getBoundingClientRect();
          if (box.width * box.height > area) { area = box.width * box.height; best = v; }
        });
        if (best && (best !== video || best.currentSrc !== source)) {
          eye.disconnect();
          video = best;
          source = best.currentSrc;
          place = held(best);
          shown = seen = moved = own = said = false;
          eye.observe(best);
        }
        settle();
      }
      ['playing', 'volumechange'].forEach(function (name) {
        document.addEventListener(name, pick, { capture: true, signal: ears.signal });
      });
      pick();
    })();
    """

    /// The site let go: the page is as if it had never been watched.
    static let off = "window.__officePast && window.__officePast.off(); 0"

    /// The video watched into picture in picture: "in", or it stays in its
    /// page. Not with another of the page's already out. `standIn`: a test
    /// run's, which sends out only a video dressed up to be sent, so that no
    /// picture in picture ever comes up on anybody's screen.
    static func out(standIn: Bool = Store.testing) -> String {
        """
        (function () {
          var me = window.__officePast, v = me && me.video();
          if (!v || !v.isConnected || v.paused || v.ended || v.readyState < 2 || !v.videoWidth) return 'none';
          if (\(standIn) && !Object.prototype.hasOwnProperty.call(v, 'webkitSetPresentationMode')) return 'none';
          \(NativePiP.videosIn)
          if (videosIn(document).some(function (o) { return o.webkitPresentationMode === 'picture-in-picture'; })) return 'none';
          if (!v.webkitSupportsPresentationMode || !v.webkitSupportsPresentationMode('picture-in-picture')) return 'refused';
          var back = (\(inSight))(v);
          // Each trip lands once: the wait below, left from one before, would
          // have cut this one short.
          var over = false;
          me.flying = true;
          function landed() {
            if (over) return;
            over = true;
            me.flying = false;
            back();
            // The page looks again a moment after the video is where it was,
            // or it could be taken for back in sight.
            me.settle();
          }
          me.land = landed;
          try { v.webkitSetPresentationMode('picture-in-picture'); } catch (e) { landed(); return 'refused'; }
          v.addEventListener('webkitpresentationmodechanged', function () { setTimeout(landed, 0); }, { once: true });
          // When WebKit doesn't say that it went.
          setTimeout(landed, 1500);
          return 'in';
        })();
        """
    }

    /// Moves a video out of sight to just inside the edge of the page it left
    /// by, until it is in picture in picture. macOS flies picture in picture
    /// out from where WebKit says the video is, and from a place nobody can
    /// see it falls back to the screen's corner. Only `translate` moves it:
    /// nothing in the page is laid out again, and a player that clips its
    /// video keeps it out of sight. Answers the way back.
    static let inSight = """
    function (v) {
      var b = v.getBoundingClientRect(), w = window.innerWidth, h = window.innerHeight, dx = 0, dy = 0;
      if (b.left < 0 || b.width > w) dx = -b.left; else if (b.right > w) dx = w - b.right;
      if (b.top < 0 || b.height > h) dy = -b.top; else if (b.bottom > h) dy = h - b.bottom;
      if (!dx && !dy) return function () {};
      var s = v.style, was = {};
      ['translate', 'transition'].forEach(function (p) { was[p] = [s.getPropertyValue(p), s.getPropertyPriority(p)]; });
      s.setProperty('transition', 'none', 'important');
      s.setProperty('translate', dx + 'px ' + dy + 'px', 'important');
      return function () {
        // Put back first, and only then let move by itself again.
        ['translate', 'transition'].forEach(function (p) {
          s.setProperty(p, was[p][0], was[p][1]);
          v.getBoundingClientRect();
        });
      };
    }
    """

    /// The page scrolled to its video, brought back by hand. Where it is in
    /// the page: still on its way out, it is held at the edge (see inSight).
    static let toVideo = """
    (function () {
      var me = window.__officePast, v = me && me.video();
      if (!v || !v.isConnected) return false;
      if (me.land) me.land();
      var still = matchMedia('(prefers-reduced-motion: reduce)').matches;
      v.scrollIntoView({ block: 'center', behavior: still ? 'instant' : 'smooth' });
      return true;
    })();
    """
}
