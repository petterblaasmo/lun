import Foundation

// When an agent's page has finished with what was just done to it. A click,
// a key or a load used to be answered after a wait of a fixed length: over
// half a second when the page had answered in ten milliseconds, and too
// early when it was still fetching. The page is watched instead: what
// changes in it, what it fetches (its inspector knows), what is still
// moving; and the agent is answered once all of that has stopped, or the
// longest worth waiting has passed.

/// What the page says of itself while it is watched (PageScripts.watched).
struct PageQuiet: Equatable {
    /// The document came after the watching began: the one asked for, not
    /// the one being left.
    var arrived = false
    /// Nothing asked for has come yet: WebKit's own empty page.
    var blank = false
    /// Its HTML is all here (DOMContentLoaded).
    var parsed = false
    /// Changes seen since the watching began.
    var changes = 0
    /// Seconds since the last one, or since the watching began.
    var quiet: TimeInterval = 0
    /// An animation or a transition that ends is still running.
    var moving = false

    init(arrived: Bool = false, blank: Bool = false, parsed: Bool = false, changes: Int = 0,
         quiet: TimeInterval = 0, moving: Bool = false) {
        self.arrived = arrived
        self.blank = blank
        self.parsed = parsed
        self.changes = changes
        self.quiet = quiet
        self.moving = moving
    }

    init(_ said: [String: Any]) {
        arrived = said["arrived"] as? Bool ?? false
        blank = said["blank"] as? Bool ?? false
        parsed = said["parsed"] as? Bool ?? false
        changes = said["changes"] as? Int ?? 0
        quiet = (said["quiet"] as? Double ?? 0) / 1000
        moving = said["moving"] as? Bool ?? false
    }

    /// What the wait is after: something done in the page, or a load.
    enum After { case act, load }

    /// The page has to have been still this long.
    static let still: TimeInterval = 0.1
    /// A page that hasn't changed at all after something was done in it may
    /// be about to: given this long to begin.
    static let begin: TimeInterval = 0.3
    /// Longer than this, a page that never settles isn't waited for: one
    /// that only keeps changing, and one that is still fetching.
    static let most: TimeInterval = 0.8
    static let mostFetching: TimeInterval = 1.5
    /// A page that doesn't answer is given what every page used to be.
    static let mute: TimeInterval = 0.55

    /// Whether the agent can have its answer. `loading`: WebKit still loads
    /// the page; `pending`: how many requests that matter are under way, or
    /// nil when nothing records them; `waited`: since the act, or since the
    /// load was over.
    static func over(_ page: PageQuiet?, after: After, loading: Bool, pending: Int?, waited: TimeInterval) -> Bool {
        if loading {
            // Usable before it is done: one slow picture or advert held the
            // answer for as long as it took.
            guard let page, page.arrived, !page.blank, page.parsed else { return false }
            guard let pending else { return page.quiet >= 1 }
            return page.quiet >= (pending == 0 ? 0.5 : 3)
        }
        guard waited < ((pending ?? 0) > 0 ? mostFetching : most) else { return true }
        guard let page else { return waited >= mute }
        guard (pending ?? 0) == 0, !page.moving, page.quiet >= still else { return false }
        return after == .load || page.changes > 0 || waited >= begin
    }
}

extension PageScripts {
    /// The page watched from here on, for `watched`: started just before
    /// something is done in it, so a document that comes after it is told
    /// from this one. `notes` what is on it as well, for `changes`.
    static func watch(key: String, notes: Bool = false) -> String {
        call(watching + noting + """
            (function (key, notes) { var w = start(key, false); if (notes) w.before = note(); w.last = performance.now(); return '{}'; })
            """, [key, notes])
    }

    /// What the watching has seen: PageQuiet's fields. A document nobody was
    /// watching arrived since, and is watched from now.
    static func watched(key: String) -> String {
        call(watching + #"""
        (function (key) {
          var w = globalThis[key + 'Watch'] || start(key, true);
          var moving = !!document.getAnimations && document.getAnimations().some(function (a) {
            if (a.playState !== 'running' || !a.effect) return false;
            var end = a.effect.getComputedTiming().endTime;
            // One that runs for ever, or by the scroll, is never waited for.
            return Number.isFinite(end) && Number.isFinite(a.currentTime) && end - a.currentTime < 1500;
          });
          return JSON.stringify({ arrived: w.arrived, blank: location.href === 'about:blank',
            parsed: document.readyState !== 'loading', changes: w.changes, quiet: performance.now() - w.last, moving: moving });
        })
        """#, [key])
    }

    private static let watching = #"""
    function start(key, arrived) {
      var name = key + 'Watch', old = globalThis[name];
      if (old) old.seen.disconnect();
      var w = globalThis[name] = { arrived: arrived, changes: 0, last: performance.now() };
      w.seen = new MutationObserver(function (all) { w.changes += all.length; w.last = performance.now(); });
      w.seen.observe(document, { subtree: true, childList: true, attributes: true, characterData: true });
      return w;
    }

    """#
}
