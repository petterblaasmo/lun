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
// A held player given its next source (the next song of a playlist in a tab
// behind) is let go of then, before it plays: started muted and unmuted a
// moment later, WebKit pauses it, as nobody clicked, and the list stood still
// until the person came back. With its sound it can have the keys again, so
// one that hasn't played ten seconds later is held as before.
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
// long as it likes: its timer runs out and nothing is muted. It hands them
// back once Search has been in the background for ten seconds. A tab paused
// before another one was gives them up as before.
//
// Ten seconds there too, not at once: a glance at another app muted the
// video, coming back didn't undo it, and the Play key then opened Music with
// Search in front (#1731). Back within them, nothing has happened. Unmuting
// on coming back instead could take the keys from a music app started in the
// meantime. What it costs: gone to Spotify, the Play key is still the tab's
// for those ten seconds, unless Spotify plays something first.
//
// One timer, started only when Search is left with a tab still to hand the
// keys back, and gone once it has run, Search is in front again, that tab
// plays, closes or sleeps, or another one is paused, whose own ten seconds
// end later. The rule lives in Keeper, apart from the tabs, for the unit
// tests.

/// What hands the media keys back: a tab.
@MainActor
protocol HandsKeysBack: AnyObject {
    func handBack()
}

/// Which quiet tab keeps the media keys while Search is in front: the one
/// paused last, once its ten seconds are up, until Search has been in the
/// background for ten seconds or another tab is paused.
@MainActor
final class MediaKeysKeeper {
    static let shared = MediaKeysKeeper()

    /// Whether Search is the active app.
    var active: () -> Bool = { NSApp?.isActive ?? false }
    /// Whether the paused tab keeps the media keys even in the background
    /// (Settings › Browsing › Video, found by the find field, #822).
    var keepsInBackground: () -> Bool = { Shared.prefs.keepsMediaKeys }
    /// The tab paused last, until it plays, goes, or has handed the keys back.
    private weak var last: HandsKeysBack?
    /// Its ten seconds ran out with Search in front, or only just left: it
    /// kept the keys.
    private(set) var keeping = false
    /// Counting down since Search went to the background (#1731).
    private(set) var grace: Timer?
    private var watched: [NSObjectProtocol] = []

    init(watching: Bool = true) {
        guard watching else { return }
        let center = NotificationCenter.default
        watched = [
            center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.left() }
            },
            center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.cameBack() }
            },
        ]
    }

    /// A tab's sound stopped. The tab that kept the keys before, if
    /// another, is handed back to give them up now.
    func paused(_ tab: HandsKeysBack) -> HandsKeysBack? {
        let before = keeping && last !== tab ? last : nil
        last = tab
        keeping = false
        endGrace()
        return before
    }

    /// A tab's sound started again, or its page is gone: whatever it kept,
    /// there is nothing left to hand back.
    func forget(_ tab: HandsKeysBack) {
        if last === tab { drop() }
    }

    /// A tab's ten seconds ran out: true to hand the keys back now, false
    /// when it is the one paused last and Search is in front or was a moment
    /// ago, or when keeping the media keys on a paused tab is turned on (#822).
    func handsBack(_ tab: HandsKeysBack) -> Bool {
        guard last === tab else { return true }
        guard active() || grace != nil || keepsInBackground() else {
            drop()
            return true
        }
        keeping = true
        return false
    }

    /// Search went to the background: the tab paused last has ten seconds
    /// more. Left alone while keeping media keys on a paused tab is turned on.
    func left() {
        endGrace()
        guard last != nil, !keepsInBackground() else { return }
        grace = Timer.scheduledTimer(withTimeInterval: MediaKeys.wait, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.giveUp() }
        }
    }

    /// Search is in front again: what was kept stays kept.
    func cameBack() { endGrace() }

    /// Called when Keep media keys on a paused tab (Settings › Browsing ›
    /// Video) is turned off: with Search in the background, the tab that
    /// kept the keys hands them back.
    func settingChanged() {
        guard !active(), keeping else { return }
        giveUp()
    }

    /// The tab that kept the keys hands them back now. One that kept none by
    /// the time `grace` runs out went to another page before its ten seconds
    /// were up, and is let go of, or each leaving would start a timer for it.
    private func giveUp() {
        endGrace()
        guard !keepsInBackground() else { return }
        let tab = keeping ? last : nil
        drop()
        tab?.handBack()
    }

    private func drop() {
        last = nil
        keeping = false
        endGrace()
    }

    private func endGrace() {
        grace?.invalidate()
        grace = nil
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
      function release(el) {
        if (held.has(el)) { held.delete(el); set(el, false); }
      }
      function plays(e) {
        // Only the element's own play counts: a page's synthetic 'play'
        // event neither marks it as played nor unmutes what Search holds.
        if (!e.isTrusted) return;
        played.add(e.target);
        settled(e.target);
        release(e.target);
      }
      // Its next source, before that plays: see the top of this file. Counted
      // from the newest one, and no more once it plays: a pause after that is
      // the tab's to count, as any is.
      var moved = new WeakMap();
      function settled(el) { clearTimeout(moved.get(el)); moved.delete(el); }
      function moves(e) {
        var el = e.target;
        if (!e.isTrusted || !(held.has(el) || moved.has(el))) return;
        settled(el);
        release(el);
        moved.set(el, setTimeout(function () { settled(el); hold(el); }, \(Int(wait * 1000))));
      }
      function changed(e) {
        // Unmuted by the page, or its controls, while held: theirs wins.
        if (held.has(e.target) && !e.target.muted) held.delete(e.target);
      }
      function hold(el) {
        if (!el.paused || el.muted || held.has(el) || !played.has(el)) return;
        held.add(el);
        // Its own ears too: taken out of the page, or the page's listeners
        // wiped by document.open(), it still hears its play.
        if (!watched.has(el)) {
          watched.add(el);
          el.addEventListener('play', plays, true);
          el.addEventListener('emptied', moves, true);
          el.addEventListener('loadstart', moves, true);
          el.addEventListener('volumechange', changed, true);
        }
        set(el, true);
      }
      window.__officeMedia = function () {
        document.querySelectorAll('audio, video').forEach(hold);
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
      document.addEventListener('emptied', moves, true);
      document.addEventListener('loadstart', moves, true);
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
            // Its video scrolled out of sight, or back (see ScrolledPast.swift).
            let past = (message.body as? [String: Any])?["past"] as? Bool
            let playing = message.body as? String == "playing"
            MainActor.assumeIsolated {
                guard let tab, let web = tab.built, web === message.webView else { return }
                if let past { return ScrolledPast.told(tab, past: past) }
                tab.playingVideo = playing
                if playing { ScrolledPast.start(tab) }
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
