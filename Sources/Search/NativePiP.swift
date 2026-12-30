import WebKit

/// The floating video as macOS's own picture in picture, for whoever picks
/// it in Settings › General › The floating video (idea 376). Search's own
/// window (Float.swift) stays the default: it floats without a click and
/// keeps the page alive in it. This hands the playing video to WebKit's
/// picture in picture instead, the window Safari uses, with the system's
/// controls, its corners and its place across spaces.
///
/// WebKit wants a user gesture for it. A script the app runs in a page
/// counts as one (WKWebView's evaluateJavaScript is run with the gesture
/// forced), so ⇧⌘P and leaving the tab or the app can ask; a page that
/// refuses anyway says so through `answer`.
enum FloatStyle: String, CaseIterable, Identifiable {
    case search, system

    var id: String { rawValue }

    var title: String {
        switch self {
        case .search: return "Lun's window"
        case .system: return "Picture in picture"
        }
    }
}

enum NativePiP {
    /// Whether picture in picture is the choice (Prefs.floatStyle).
    static var chosen: Bool { Store.settings.string(forKey: "float.style") == FloatStyle.system.rawValue }

    /// WebKit lets a page into picture in picture on macOS only with a
    /// preference outside the public framework, off by default there (Safari
    /// turns it on). On only while picture in picture is the choice, so with
    /// Search's window nothing changes for any page; asked for first, as
    /// Web.inspector asks, and a WebKit without it answers "refused".
    static func allow(_ preferences: WKPreferences, on: Bool = chosen) {
        let set = NSSelectorFromString("_setAllowsPictureInPictureMediaPlayback:")
        guard preferences.responds(to: set) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
        unsafeBitCast(preferences.method(for: set), to: Setter.self)(preferences, set, on)
    }

    /// The pages with a video in picture in picture now, as WebKit says
    /// (Browser), sent there by Lun or by the page's own button.
    @MainActor static let out = NSHashTable<WKWebView>.weakObjects()

    /// Every page there is, after the choice changed.
    @MainActor static func allowEverywhere() {
        for web in Web.pages.allObjects { allow(web.configuration.preferences) }
    }

    /// Every video in the document, those inside open shadow roots too: a
    /// player built as a web component keeps its video in one, where
    /// querySelectorAll doesn't reach, and nothing was found (#1193).
    /// Defines `videosIn(root)` for the script after it.
    static let videosIn = """
    function videosIn(root) {
      var found = Array.prototype.slice.call(root.querySelectorAll('video'));
      var all = root.querySelectorAll('*');
      for (var i = 0; i < all.length; i++) {
        if (all[i].shadowRoot) found = found.concat(videosIn(all[i].shadowRoot));
      }
      return found;
    }
    """

    /// The largest video playing that has a picture, into picture in
    /// picture. `toggle`: one already there comes back instead. Answers
    /// "in", "out", "none" (no video playing) or "refused". Run in the
    /// page and, finding none there, in each frame below it that played
    /// (Browser.picture): an embedded player from another site.
    /// `playingOnly`: ⇧⌘P with Lun's window chosen, which floats only a
    /// video playing, finding none Lun's window can take (Browser.lifted).
    /// `onCall`: the page is on a call, and never shows your own picture
    /// unless asked by hand.
    static func script(toggle: Bool, playingOnly: Bool = false, onCall: Bool = false) -> String {
        // Leaving a tab or the app, only a video somebody watches (see
        // Isolate.real). ⇧⌘P takes any.
        (toggle ? "" : Isolate.asking(onCall ? .other : nil) + Isolate.real) + """
        (function () {
          \(videosIn)
          var toggle = \(toggle ? "true" : "false");
          var videos = videosIn(document);
          for (var i = 0; i < videos.length; i++) {
            var v = videos[i];
            if (v.webkitPresentationMode === 'picture-in-picture') {
              if (!toggle) return 'in';
              try { v.webkitSetPresentationMode('inline'); return 'out'; } catch (e) { return 'refused'; }
            }
          }
          // Paused by WebKit as the page went out of sight counts as
          // playing (see Isolate.watch). One with no picture of its own is
          // sound alone: YouTube Music plays a song that has only a cover
          // through a video nought by nought, and picture in picture had
          // an empty black window for it. Lun's own window shows the cover
          // (Isolate.on); the system's has nothing to show, and isn't asked.
          var unseen = window.__officeFloatUnseen || function () { return false; };
          var only = toggle ? null : window.__officeFloatOnly;
          window.__officeFloatOnly = null;
          var best = null, area = 0;
          for (var j = 0; j < videos.length; j++) {
            var w = videos[j];
            if ((w.paused && !unseen(w)) || w.ended || w.readyState < 2) continue;
            if (only && !only(w)) continue;
            if (!w.videoWidth || !w.videoHeight) continue;
            var box = w.getBoundingClientRect();
            if (box.width * box.height >= area) { area = box.width * box.height; best = w; }
          }
          // By hand, a paused video can go too, as in Safari: the largest
          // one with a picture.
          if (!best && toggle && !\(playingOnly ? "true" : "false")) {
            for (var k = 0; k < videos.length; k++) {
              var u = videos[k];
              if (u.readyState < 2 || !u.videoWidth || !u.videoHeight) continue;
              var b = u.getBoundingClientRect();
              if (b.width * b.height >= area) { area = b.width * b.height; best = u; }
            }
          }
          if (!best) return 'none';
          if (!best.webkitSupportsPresentationMode || !best.webkitSupportsPresentationMode('picture-in-picture')) return 'refused';
          try { best.webkitSetPresentationMode('picture-in-picture'); return 'in'; } catch (e) { return 'refused'; }
        })();
        """
    }

    /// Back into the page, whatever is in picture in picture there.
    static let off = """
    (function () {
      \(videosIn)
      var videos = videosIn(document), out = false;
      for (var i = 0; i < videos.length; i++) {
        if (videos[i].webkitPresentationMode === 'picture-in-picture') {
          try { videos[i].webkitSetPresentationMode('inline'); out = true; } catch (e) {}
        }
      }
      return out ? 'out' : 'none';
    })();
    """
}
