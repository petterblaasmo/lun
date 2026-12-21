import WebKit

// A paused tab gives the media keys back (#512).
//
// As soon as a page plays sound, WebKit makes the app the Mac's Now Playing
// app: the play/pause keys, and a tap on AirPods, come here. It keeps that
// after the video is paused, for good, so a tab paused and forgotten took the
// keys from Spotify or Music until they played something again. WebKit has no
// setting for it, and muting the page as a whole doesn't change it (measured
// with the bench's `nowplaying`): what it goes by is the element's own
// `muted`. A muted element is never the Now Playing one, and with none left
// the Mac hands the keys back to the app before.
//
// So once a tab that played sound has been quiet for ten seconds, a script in
// Search's world mutes the media there that is paused, remembers which, and
// unmutes those when one of them plays again. Ten seconds, so the play/pause
// key pressed twice still resumes the video. The page reads the real value,
// but the volumechange of Search's mute and unmute is kept from it, caught on
// the window before any of the page's own listeners: told, a site took the
// mute for the person's. csgoskins.gg copies a player's mute to all its
// others and saves it for the next visit, so every preview there played
// without a sound (#1645); Plyr saves it too. A page that muted something
// itself is never touched, and one that unmutes what Search muted keeps its
// answer, Search forgetting that element. While something plays, the keys are
// WebKit's to give, and stay here.
//
// Only what has played is muted: a player that never made a sound, or one on
// a page the tab has moved on to, was never the Now Playing one. Out of reach
// are a player kept inside a shadow root and one never put in the page (new
// Audio()): those keep the keys as before.
//
// What it costs: a page that mutes what Search already holds can't be told
// from no change at all, so Search unmutes it when it plays. A player taken
// out of the page while held is past the window, so its page hears that
// unmute. And WebKit's own controls aren't told either: held, their speaker
// still shows the sound on, as the person left it.
//
// One timer a tab, started when its sound stops and gone once it has run, the
// sound starts again, or the page goes (see Tab.heard).
//
// Search in front keeps them (idea 1350). Ten seconds after a YouTube pause,
// the Play key opened Music while Search was the app being used. So while
// Search is the active app, the tab paused last keeps the media keys for as
// long as it likes: its timer runs out and nothing is muted. The moment
// Search goes to the background, it hands them back as before (at once, its
// ten seconds being up), and so does a tab paused before another one was.
// The rule lives in Keeper, apart from the tabs, for the unit tests.

/// What hands the media keys back: a tab.
@MainActor
protocol HandsKeysBack: AnyObject {
    func handBack()
}

/// Which quiet tab keeps the media keys while Search is in front: the one
/// paused last, once its ten seconds are up, until Search goes to the
/// background or another tab is paused.
@MainActor
final class MediaKeysKeeper {
    static let shared = MediaKeysKeeper()

    /// Whether Search is the active app.
    var active: () -> Bool = { NSApp?.isActive ?? false }
    /// Whether the paused tab keeps the media keys even in the background
    /// (Settings › Browsing › Video, found by the find field, #822).
    var keepsInBackground: () -> Bool = { Shared.prefs.keepsMediaKeys }
    /// The tab paused last.
    private weak var last: HandsKeysBack?
    /// Its ten seconds ran out with Search in front: it kept the keys.
    private(set) var keeping = false
    private var leaving: NSObjectProtocol?

    init(watching: Bool = true) {
        guard watching else { return }
        leaving = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification,
                                                         object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.left()?.handBack() }
        }
    }

    /// A tab's sound stopped. The tab that kept the keys before, if
    /// another, is handed back to give them up now.
    func paused(_ tab: HandsKeysBack) -> HandsKeysBack? {
        let before = keeping && last !== tab ? last : nil
        last = tab
        keeping = false
        return before
    }

    /// A tab's sound started again: whatever it kept, it plays now.
    func played(_ tab: HandsKeysBack) {
        if last === tab { keeping = false }
    }

    /// A tab's ten seconds ran out: true to hand the keys back now, false
    /// when it is the one paused last and Search is in front, or when keeping
    /// the media keys on a paused tab is turned on (#822).
    func handsBack(_ tab: HandsKeysBack) -> Bool {
        guard last === tab, active() || keepsInBackground() else { return true }
        keeping = true
        return false
    }

    /// Search went to the background: the tab that kept the keys, if any.
    /// Left alone while keeping media keys on a paused tab is turned on.
    func left() -> HandsKeysBack? {
        guard !keepsInBackground() else { return nil }
        defer { keeping = false }
        return keeping ? last : nil
    }

    /// Called when Keep media keys on a paused tab (Settings › Browsing ›
    /// Video) is turned off: with Search in the background, the tab that
    /// kept the keys hands them back.
    func settingChanged() {
        guard !active() else { return }
        left()?.handBack()
    }
}

final class MediaKeys: NSObject, WKScriptMessageHandler {
    static let name = "officeMedia"

    /// How long a tab that played sound has to be quiet.
    static let wait: TimeInterval = 10

    /// The frames below the page's own that have played something: looked
    /// in too, an embedded player being a player. The newest few.
    private(set) var frames: [WKFrameInfo] = []

    /// Every frame, in Search's world: the page never sees it, and it sees
    /// the page's media and their events as they are.
    static let watch = """
    (function () {
      if (window.__officeMedia) return;
      // Played here at some point: only these were ever the Now Playing one.
      // Held: muted here, to be unmuted when they play.
      var played = new WeakSet(), held = new WeakSet(), watched = new WeakSet(), told = false;
      // What Search set each element's muted to, its volumechange not yet by.
      var own = new WeakMap();
      function set(el, muted) { own.set(el, muted); el.muted = muted; }
      // Search's own change goes no further: the window's capture comes
      // before every listener of the page's, this one added before its
      // scripts run. One whose value the page has changed since is the
      // page's, and goes on.
      window.addEventListener('volumechange', function (e) {
        var el = e.target;
        if (!own.has(el)) return;
        var mine = own.get(el) === el.muted;
        own.delete(el);
        if (mine) e.stopImmediatePropagation();
      }, true);
      function plays(e) {
        // Only the element's own play counts: a page's synthetic 'play'
        // event neither marks it as played nor unmutes what Search holds.
        if (!e.isTrusted) return;
        var el = e.target;
        played.add(el);
        if (held.has(el)) { held.delete(el); set(el, false); }
      }
      function changed(e) {
        // Unmuted by the page, or its controls, while held: theirs wins.
        if (held.has(e.target) && !e.target.muted) held.delete(e.target);
      }
      window.__officeMedia = function () {
        document.querySelectorAll('audio, video').forEach(function (el) {
          if (!el.paused || el.muted || held.has(el) || !played.has(el)) return;
          held.add(el);
          // Its own ears too: taken out of the page, or the page's listeners
          // wiped by document.open(), it still hears its play.
          if (!watched.has(el)) {
            watched.add(el);
            el.addEventListener('play', plays, true);
            el.addEventListener('volumechange', changed, true);
          }
          set(el, true);
        });
      };
      document.addEventListener('play', function (e) {
        if (!e.isTrusted) return;
        plays(e);
        // A frame below the page says once that it plays, to be looked in.
        if (!told && window.top !== window) {
          told = true;
          var relay = window.webkit && webkit.messageHandlers && webkit.messageHandlers.officeMedia;
          if (relay) relay.postMessage('plays');
        }
      }, true);
      document.addEventListener('volumechange', changed, true);
      // The page's own document says whether a video of its own is playing,
      // each time that changes: leaving the tab then reaches for the
      // floating window only when there is something to float (see
      // Browser.lift). A muted video plays without a sound, so the tab's
      // speaker can't tell. The same videos Isolate.on looks through.
      if (window.top !== window) return;
      var playing = false;
      function playback(e) {
        // WebKit pausing a silent video as its page goes out of sight is no
        // stop: it floats all the same (see Isolate.watch), and is read
        // again once the page can be seen.
        if (e && e.type === 'pause' && e.isTrusted && document.visibilityState === 'hidden') return;
        var now = false, videos = document.getElementsByTagName('video');
        for (var i = 0; i < videos.length; i++) {
          if (!videos[i].paused && !videos[i].ended) { now = true; break; }
        }
        if (now === playing) return;
        playing = now;
        var relay = window.webkit && webkit.messageHandlers && webkit.messageHandlers.officeMedia;
        if (relay) relay.postMessage(now ? 'playing' : 'still');
      }
      ['play', 'playing', 'pause', 'ended', 'emptied'].forEach(function (name) {
        document.addEventListener(name, playback, true);
      });
      document.addEventListener('visibilitychange', function () {
        if (document.visibilityState === 'visible') playback();
      }, true);
      // Back from the back-forward cache, the browser has forgotten: said again.
      window.addEventListener('pageshow', function (e) {
        if (!e.persisted) return;
        playing = null;
        playback();
      });
    })();
    """

    /// What the timer runs, in the page and in each frame that played.
    static let hush = "window.__officeMedia && window.__officeMedia(); 0"

    weak var tab: Tab?

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        let frame = message.frameInfo
        guard !frame.isMainFrame else {
            let playing = message.body as? String == "playing"
            MainActor.assumeIsolated {
                guard let tab, let web = tab.built, web === message.webView else { return }
                tab.playingVideo = playing
            }
            return
        }
        MainActor.assumeIsolated {
            // This tab's page only: a controller can be shared.
            guard let web = tab?.built, web === message.webView else { return }
            // Each frame's document says it once.
            frames.append(frame)
            if frames.count > 8 { frames.removeFirst(frames.count - 8) }
        }
    }

    /// The page went: its frames with it.
    func forget() { frames = [] }
}
