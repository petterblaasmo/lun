import Foundation
import WebKit

// YouTube's ads, part of Shield.
//
// Shield's rule list can't stop them on its own: YouTube doesn't fetch its
// ads from someone else's server, it announces them in the player's own data
// (the page's ytInitialPlayerResponse, then each /youtubei/v1/player answer)
// and plays them from the same servers as the video. So on YouTube's own
// hosts, and only there, a small script in the page's world takes the ad
// schedule out of that data before the player reads it: the keys
// adPlacements, adSlots, playerAds and adBreakHeartbeatParams, at the top of
// an answer that looks like YouTube's (it has responseContext,
// playabilityStatus, streamingData or videoDetails), or of the playerResponse
// such an answer carries. Nothing else is touched; an answer of any other
// shape is handed on as it came, so a change at YouTube leaves the video
// playing, with its ads, rather than broken.
//
// On a return visit YouTube may answer a watch page whose pre-roll was taken
// out by holding the video at 0:00, 5 to 30 seconds, before it plays. The
// same video started again through the player's own loadVideoById plays at
// once, which is what public filter lists do for this hold. So when the
// first page's data had an ad schedule taken out, on a /watch page (not an
// embed, not a playlist, not YouTube Music), the script starts that video
// again at the page's own `t` as soon as the player has it, and once more
// if it is still black 2.5 seconds later. A video opened inside the page
// afterwards (a result, a related video, a home tile) is held the same way,
// so once the page is its watch page and the player has it, one whose answer
// lost its pre-roll and still isn't playing a second later is started again;
// if the player throws, once more within the same 15 seconds, unless the
// person paused it or left. A video that plays, one the person paused, a
// live stream, Shorts and a page whose data had no ads are left alone, and a
// video started again isn't again for a minute.
//
// Written for Search from YouTube's page structure as it is publicly
// documented; no code is taken from another blocker.
//
// What the page-world script can reach, for Security: only the page's own
// JSON.parse, JSON.stringify, Response.prototype.json, fetch,
// XMLHttpRequest's open and send, navigator.sendBeacon and two window
// properties
// (ytInitialPlayerResponse, ytInitialData), all of which the page itself can
// already rewrite, and the player's own getVideoData and loadVideoById,
// which the page calls itself whenever a video is opened. It listens for
// the page's own yt-navigate-finish and popstate, and reads nothing from
// them. It carries no handler, no message, no
// Search name or global, sends nothing anywhere (the requests it answers are
// the ones Shield would have blocked) and runs nothing it is given (no eval,
// no Function). A WKUserScript is injected by WebKit, so a page's CSP doesn't
// apply to it and needs no exception. Its source is visible through
// toString(), as LiveRate's and the passkeys patch are: never hidden.
//
// A second script, in Search's own world (pages can't see it), is the
// fallback when an ad plays all the same: while YouTube's player says
// `ad-showing`, the video is muted, and its sound is put back the moment the
// ad is over. It isn't sped up: the player times each ad, and one over in
// less than 40% of its length counts as a blocker's doing, which at 16× every
// one was. Nor is Skip pressed for the person: the button asks whether the
// click was a real one, and one that wasn't skips nothing and counts the same
// way (both read in YouTube's player e03ac44d, December 2026). It never seeks
// either: an ad stitched into the video itself would make a jump to "the end"
// the end of the video.
//
// YouTube also tests, on every watch page, whether a blocker is there: did
// static.doubleclick.net's ad_status.js run (it sets google_ad_status), did
// the ad id request and the ad reports go through. Shield's list blocks all
// three, and for an account YouTube enforces on, a failed test writes its
// wall ("Ad blockers violate YouTube's Terms of Service") over a player
// answer that said OK (#1320). So the tests are passed where it costs
// nothing: ad_status.js, one line setting a flag, is let through on
// YouTube's pages; the ad id and ad reports that Shield blocks are answered
// in the page with an empty 200 before they leave, so nothing is sent and
// nothing fails. A fourth test is an answer of YouTube's own making, with an
// ad schedule, that the page writes out and reads back, and fetches from a
// data: address: it comes back whole, as only an answer from YouTube's
// servers is cut. And an answer that carries the wall dormant
// (auxiliaryUi.messageRenderers.bkaEnforcementMessageViewModel) keeps its
// playabilityStatus and videoDetails when the wall is written over them:
// the wall's fields are signed, so taking it out or changing it gives
// "Something went wrong" instead.
//
// Both go into a tab only while Shield is on and not paused for the site the
// tab is on (Settings' "Block on youtube.com" turns them off there), and each
// does nothing in a frame that isn't one of YouTube's hosts.

enum YouTubeAds {
    /// Where the scripts work. Exact hosts: accounts.youtube.com and the
    /// like are YouTube's but have no player.
    static let hosts = [
        "youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com",
        "youtube-nocookie.com", "www.youtube-nocookie.com",
    ]

    /// The hosts for this run: test runs can add a local stand-in for
    /// YouTube (`test.youtubeHosts` in the test settings), so a fixture page
    /// can be checked without YouTube.
    static var hostsThisRun: [String] {
        guard Store.testing else { return hosts }
        return hosts + (Store.settings.stringArray(forKey: "test.youtubeHosts") ?? [])
    }

    /// The scripts for the next document of a tab on `site` (its main
    /// frame's host, without www): none while Shield is off or paused there.
    @MainActor
    static func scripts(for site: String?) -> [WKUserScript] {
        guard Shield.shared.enabled, !Shield.shared.isPaused(on: site) else { return [] }
        let hosts = hostsThisRun
        return [
            Armed.script(page(hosts: hosts), .atDocumentStart, mainFrameOnly: false, in: .page),
            Armed.script(skipper(hosts: hosts), .atDocumentStart, mainFrameOnly: false, in: Web.world),
        ]
    }

    static func hostList(_ hosts: [String]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: hosts)) ?? Data("[]".utf8)
        return String(data: data, encoding: .utf8) ?? "[]"
    }

    /// In the page's own world, before any of its scripts.
    static func page(hosts: [String]) -> String {
        """
        (function () {
          'use strict';
          if (\(hostList(hosts)).indexOf(location.hostname) < 0) return;
          // Taken now, before the page runs: what the page puts in their
          // place later is never what this calls.
          var apply = Reflect.apply, owns = Object.prototype.hasOwnProperty,
              define = Object.defineProperty, isArray = Array.isArray;
          var ads = ['adPlacements', 'adSlots', 'playerAds', 'adBreakHeartbeatParams'];
          var marks = ['responseContext', 'playabilityStatus', 'streamingData', 'videoDetails'];
          function plain(o) { return o !== null && typeof o === 'object' && !isArray(o); }
          function youtubes(o) {
            for (var i = 0; i < marks.length; i++) if (apply(owns, o, [marks[i]])) return true;
            return false;
          }
          // Whether it has an ad schedule at its top.
          function scheduled(o) {
            if (!plain(o) || !youtubes(o)) return false;
            for (var i = 0; i < ads.length; i++) if (apply(owns, o, [ads[i]])) return true;
            return false;
          }
          // Whether it took anything out.
          function strip(o) {
            if (!scheduled(o)) return false;
            for (var i = 0; i < ads.length; i++) delete o[ads[i]];
            return true;
          }
          // The wall, written over an answer that said OK: the answer keeps
          // its status and its video. Any other status is taken as written.
          var wall = 'bkaEnforcementMessageViewModel';
          function walled(v) {
            return plain(v) && plain(v.errorScreen) && apply(owns, v.errorScreen, ['enforcementMessageViewModel']);
          }
          function hold(o) {
            var aux = o.auxiliaryUi, shown = plain(aux) && plain(aux.messageRenderers) && aux.messageRenderers;
            if (!shown || !apply(owns, shown, [wall]) || !apply(owns, o, ['playabilityStatus'])) return;
            var status = o.playabilityStatus, details = o.videoDetails, refused = false;
            define(o, 'playabilityStatus', {
              get: function () { return status; },
              set: function (v) { if (walled(v)) refused = true; else status = v; },
              enumerable: true, configurable: true
            });
            define(o, 'videoDetails', {
              get: function () { return details; },
              set: function (v) { if (v !== undefined || !refused) details = v; },
              enumerable: true, configurable: true
            });
          }
          // The video an answer is for, if it says; never a live one, whose
          // start a reload would move.
          function videoOf(o) {
            var d = plain(o) && o.videoDetails;
            if (!plain(d) || d.isLive === true || d.isLiveContent === true) return null;
            return typeof d.videoId === 'string' ? d.videoId : null;
          }
          function one(o) {
            if (!plain(o)) return false;
            var cut = strip(o), id = videoOf(o);
            if (youtubes(o)) hold(o);
            if (apply(owns, o, ['playerResponse']) && plain(o.playerResponse)) {
              if (strip(o.playerResponse)) cut = true;
              id = id || videoOf(o.playerResponse);
              if (youtubes(o.playerResponse)) hold(o.playerResponse);
            }
            if (cut && id) {
              rememberStripped(id);
              later(id);
            }
            return cut;
          }
          // Whatever happens in here, the page gets back what it asked for.
          function prune(value) {
            try {
              if (isArray(value)) {
                for (var i = 0; i < value.length && i < 8; i++) one(value[i]);
              } else {
                one(value);
              }
            } catch (e) {}
            return value;
          }
          // One of YouTube's tests for a blocker is an answer of its own
          // making, ad schedule and all: written out with JSON.stringify,
          // read back with JSON.parse or fetched from a data: address, and
          // compared with what it wrote. Cut, it counts as a blocker's
          // doing. So the last few answers the page wrote out itself are
          // handed back as written, and json() cuts only what was fetched
          // over http: neither test's answer came from YouTube's servers.
          var own = [], next = 0;
          function written(text) {
            for (var i = 0; i < own.length; i++) if (own[i] === text) return true;
            return false;
          }
          try {
            var stringify = JSON.stringify;
            if (typeof stringify === 'function') {
              define(JSON, 'stringify', {
                value: ({ stringify(value, replacer, space) {
                  var text = apply(stringify, JSON, arguments);
                  try {
                    if (typeof text === 'string' && (scheduled(value) || (plain(value) && scheduled(value.playerResponse)))) {
                      own[next++ % 4] = text;
                    }
                  } catch (e) {}
                  return text;
                } }).stringify,
                writable: true, enumerable: false, configurable: true
              });
            }
          } catch (e) {}
          try {
            var parse = JSON.parse;
            if (typeof parse === 'function') {
              define(JSON, 'parse', {
                value: ({ parse(text, reviver) {
                  var value = apply(parse, JSON, arguments);
                  return written(text) ? value : prune(value);
                } }).parse,
                writable: true, enumerable: false, configurable: true
              });
            }
          } catch (e) {}
          try {
            var json = typeof Response === 'function' && Response.prototype.json;
            var then = Promise.prototype.then;
            var address = (Object.getOwnPropertyDescriptor(Response.prototype, 'url') || {}).get;
            if (typeof json === 'function' && typeof address === 'function') {
              define(Response.prototype, 'json', {
                value: ({ json() {
                  var answer = apply(json, this, []), fetched = false;
                  try { fetched = /^https?:/i.test(apply(address, this, [])); } catch (e) {}
                  return fetched ? apply(then, answer, [prune]) : answer;
                } }).json,
                writable: true, enumerable: true, configurable: true
              });
            }
          } catch (e) {}
          // The ad id and the ad reports Shield blocks, answered here with
          // an empty 200 instead of failing: YouTube counts a failure as a
          // blocker. Nothing is sent.
          var tested = \(standInPattern);
          function answered(u) {
            try { return tested.test(String(new URL(u, location.href))); } catch (e) { return false; }
          }
          try {
            var fetch = window.fetch;
            if (typeof fetch === 'function') {
              window.fetch = ({ fetch(input, init) {
                var u = typeof input === 'string' || input instanceof URL ? input : input && input.url;
                if (u && answered(u)) return Promise.resolve(new Response('', { status: 200, statusText: 'OK' }));
                return apply(fetch, this, arguments);
              } }).fetch;
            }
          } catch (e) {}
          try {
            var X = XMLHttpRequest.prototype, open = X.open, send = X.send, asked = new WeakMap();
            X.open = ({ open(method, u) {
              if (answered(u)) asked.set(this, String(new URL(u, location.href))); else asked.delete(this);
              return apply(open, this, arguments);
            } }).open;
            X.send = ({ send() {
              var u = asked.get(this);
              if (!u) return apply(send, this, arguments);
              var request = this;
              define(request, 'readyState', { value: 4 });
              define(request, 'status', { value: 200 });
              define(request, 'statusText', { value: 'OK' });
              define(request, 'responseText', { value: '' });
              define(request, 'response', { value: '' });
              define(request, 'responseURL', { value: u });
              setTimeout(function () {
                request.dispatchEvent(new Event('readystatechange'));
                request.dispatchEvent(new ProgressEvent('load'));
                request.dispatchEvent(new ProgressEvent('loadend'));
              }, 0);
            } }).send;
          } catch (e) {}
          try {
            var beacon = navigator.sendBeacon;
            if (typeof beacon === 'function') {
              navigator.sendBeacon = ({ sendBeacon(u) {
                return answered(u) ? true : apply(beacon, this, arguments);
              } }).sendBeacon;
            }
          } catch (e) {}
          // The first page's data is a script's `var ytInitial… = {…}`: a
          // setter already there is what that assignment goes through.
          // Stripped once inside prune() so later(id) and stripped[id] always
          // record it even if ytInitialPlayerResponse arrives after
          // DOMContentLoaded (#2028).
          var cutFirst = false;
          ['ytInitialPlayerResponse', 'ytInitialData'].forEach(function (name) {
            try {
              if (apply(owns, window, [name])) return;
              var held;
              define(window, name, {
                get: function () { return held; },
                set: function (value) {
                  if (name === 'ytInitialPlayerResponse') {
                    try { if (one(value)) cutFirst = true; } catch (e) {}
                    held = value;
                  } else {
                    held = prune(value);
                  }
                },
                enumerable: true, configurable: true
              });
            } catch (e) {}
          });
          // A watch page's video, held at 0:00 for its missing pre-roll,
          // started again by the player itself: once per video, and not
          // again for a minute (when, and which video, it last was).
          var kicked = Object.create(null), watching = Object.create(null);
          var stripped = Object.create(null), strippedOrder = [];
          function rememberStripped(id) {
            if (!stripped[id]) {
              strippedOrder.push(id);
              if (strippedOrder.length > 64) {
                var oldest = strippedOrder.shift();
                if (oldest) delete stripped[oldest];
              }
            }
            stripped[id] = Date.now();
          }
          function kickedLately(id) { return kicked[id] && Date.now() - kicked[id] < 60000; }
          function seconds(t) {
            if (!t) return 0;
            if (/^\\d+$/.test(t)) return +t;
            var m = /^(?:(\\d+)h)?(?:(\\d+)m)?(?:(\\d+)s)?$/.exec(t);
            return m ? (+(m[1] || 0)) * 3600 + (+(m[2] || 0)) * 60 + (+(m[3] || 0)) : 0;
          }
          function videoPlaying(video) {
            return !!(video && !video.paused && video.readyState >= 2 && video.currentTime > 0
                      && (video.videoWidth === undefined || video.videoWidth > 0));
          }
          function currentWatchId() {
            try {
              if (location.pathname !== '/watch') return null;
              return new URLSearchParams(location.search).get('v');
            } catch (e) { return null; }
          }
          try {
            document.addEventListener('DOMContentLoaded', function () {
              try {
                if (location.pathname !== '/watch' || location.hostname.indexOf('music.') === 0) return;
                var query = new URLSearchParams(location.search), id = query.get('v');
                if (!id || query.get('list')) return;
                if (!cutFirst && !stripped[id]) return;
                var at = seconds(query.get('t') || query.get('start')), href = location.href;
                var until = Date.now() + 10000, retried = false, kickAt = 0;
                (function look() {
                  if (location.href !== href || Date.now() > until) return;
                  var player = document.getElementById('movie_player');
                  if (player && typeof player.loadVideoById === 'function') {
                    var video = player.querySelector('video');
                    if (videoPlaying(video)) return;
                    var data = typeof player.getVideoData === 'function' ? player.getVideoData() : null;
                    // Wait until the player has bound this video (when it reports one)
                    // so Polymer's own initial setup doesn't immediately overwrite the kick (#2028).
                    if (data && data.video_id && data.video_id !== id) { setTimeout(look, 100); return; }
                    if (!kickAt) {
                      if (kickedLately(id)) return;
                      kicked[id] = Date.now();
                      kickAt = Date.now();
                      try { player.loadVideoById(id, at); } catch (e) {}
                      setTimeout(look, 100);
                      return;
                    }
                    // If the initial full-load kick was swallowed while the player
                    // was still booting and the video is still black 2.5s later, retry once.
                    // Paused by the person meanwhile: theirs, never restarted.
                    // A video held black stays paused === false (#2051 review).
                    if (video && video.paused && video.currentTime > 0) return;
                    if (!retried && Date.now() - kickAt >= 2500) {
                      retried = true;
                      kicked[id] = Date.now();
                      try { player.loadVideoById(id, at); } catch (e) {}
                      return;
                    }
                    if (retried) return;
                  }
                  setTimeout(look, 100);
                })();
              } catch (e) {}
            }, { once: true });
          } catch (e) {}
          // On in-page navigation to a watch page whose player response was
          // prefetched and stripped earlier (e.g. >15s ago on Home or Related),
          // re-arm later(id) immediately (#2028).
          function checkNav() {
            try {
              var id = currentWatchId();
              if (id && stripped[id]) later(id);
            } catch (e) {}
          }
          try { document.addEventListener('yt-navigate-finish', checkNav); } catch (e) {}
          try { window.addEventListener('popstate', checkNav); } catch (e) {}
          // The videos opened inside the page after the first: a video
          // clicked in the results, beside a video or on the home page. The
          // player asks /youtubei/v1/player for it, and its pre-roll taken
          // out of that answer, the stream still holds the video for the
          // ad's length, 5 seconds to well past 20, black with a spinner
          // (idea 1487). Once the page is that video's watch page and the
          // player has it, a video still not playing is started again the
          // same way. Within 15 seconds of the answer, and a video started
          // again isn't for a minute: the player's own second answer for it
          // is left alone.
          function later(id) {
            if (kickedLately(id) || watching[id]) return;
            // Shorts and the next video fetched ahead never get a watch page.
            if (location.pathname.indexOf('/shorts') === 0) return;
            // Never drop the video the user actually navigated to because
            // prefetched thumbnails filled the watch cap: evict the oldest
            // non-current entry instead (#2028).
            var keys = Object.keys(watching);
            if (keys.length >= 3) {
              var active = currentWatchId(), drop = null;
              for (var i = 0; i < keys.length; i++) {
                if (keys[i] !== active) { drop = keys[i]; break; }
              }
              if (!drop) return;
              delete watching[drop];
            }
            var token = {};
            watching[id] = token;
            var until = Date.now() + 15000, since = 0, playingSince = 0, retrying = false;
            (function look() {
              try {
                if (watching[id] !== token) return;
                if (kickedLately(id) || Date.now() > until) { delete watching[id]; return; }
                var query = new URLSearchParams(location.search);
                var here = location.pathname === '/watch' && query.get('v') === id;
                if (retrying && !here) { delete watching[id]; return; }
                var player = document.getElementById('movie_player');
                var data = player && typeof player.getVideoData === 'function' ? player.getVideoData() : null;
                if (here && data && data.video_id === id && typeof player.loadVideoById === 'function') {
                  if (query.get('list') || location.hostname.indexOf('music.') === 0) { delete watching[id]; return; }
                  var video = player.querySelector('video');
                  // Playing this video: require sustained playback (~300ms) so a
                  // reused <video> transiently holding the previous video's
                  // currentTime/readyState on a related click never aborts the watch (#2028).
                  if (videoPlaying(video)) {
                    if (!playingSince) playingSince = Date.now();
                    if (Date.now() - playingSince >= 300) { delete watching[id]; return; }
                    setTimeout(look, 100);
                    return;
                  }
                  // Played, then paused by the person: nothing held, and
                  // never started again from under them (#2051 review).
                  // A pause after a failed restart also cancels its retry.
                  if ((playingSince || retrying) && video && video.paused) { delete watching[id]; return; }
                  if (playingSince) {
                    playingSince = 0;
                    since = 0;
                  }
                  // A video starts within a second of the player having it;
                  // one held stays black for 5 or more. Only one still not
                  // playing a second after the player has it is started again, at
                  // the page's own t if it has one, else where YouTube
                  // would start it.
                  if (!since) since = Date.now();
                  if (Date.now() - since >= 1000) {
                    var t = query.get('t') || query.get('start');
                    kicked[id] = Date.now();
                    try {
                      if (t) player.loadVideoById(id, seconds(t)); else player.loadVideoById({ videoId: id });
                    } catch (e) {
                      // The player may still be starting up. Give it one more
                      // second, and keep the same watch so it can check again.
                      if (!retrying) {
                        retrying = true;
                        delete kicked[id];
                        since = Date.now();
                        setTimeout(look, 100);
                        return;
                      }
                    }
                    delete watching[id];
                    return;
                  }
                }
              } catch (e) {}
              setTimeout(look, 100);
            })();
          }
        })();
        """
    }

    /// In Search's world: an ad that plays all the same goes by muted, at
    /// its own speed, and the video's sound comes back as it was.
    static func skipper(hosts: [String]) -> String {
        """
        (function () {
          'use strict';
          if (\(hostList(hosts)).indexOf(location.hostname) < 0) return;
          var held = new WeakMap();
          function look(event) {
            var video = event.target;
            if (!(video instanceof HTMLVideoElement)) return;
            var player = video.closest('.html5-video-player');
            var ad = !!player && player.classList.contains('ad-showing');
            var was = held.get(video);
            try {
              if (ad) {
                if (!was) {
                  held.set(video, { muted: video.muted });
                  video.muted = true;
                }
              } else if (was) {
                held.delete(video);
                video.muted = was.muted;
              }
            } catch (e) {}
          }
          ['playing', 'timeupdate', 'durationchange', 'emptied'].forEach(function (type) {
            document.addEventListener(type, look, true);
          });
        })();
        """
    }

    /// Shield's rules for YouTube: where its player reports ads and fetches
    /// them, never the video. Each path is anchored on YouTube's own hosts;
    /// Google's ad hosts that are third parties on YouTube are already in
    /// Shield's list (doubleclick.net, googlesyndication.com…).
    static let paths = [
        "/api/stats/ads", "/pagead/", "/ptracking", "/get_midroll_info",
        "/youtubei/v1/player/ad_break", "/pcs/activeview",
    ]

    /// The requests the page script answers itself: Google's ad id, and
    /// the ad reports among `paths` and the qoe rule below. Only what Shield
    /// blocks anyway; the video's own reports go out as before.
    static let standInPattern = #"/^https?:\/\/(?:googleads\.g\.doubleclick\.net\/pagead\/id|(?:[^\/]+\.)?youtube\.com(?:\/api\/stats\/ads|\/pagead\/|\/ptracking|\/api\/stats\/qoe\?.*adformat=))/"#

    /// YouTube's ad slots outside the player: sponsored products and
    /// promoted videos in search results, the home feed's ad tiles, the ad
    /// beside a watch page, its companion and the ads panel. They come in
    /// the page's own data from YouTube's servers, so no request rule stops
    /// them, and taking them out of that data would leave holes the page's
    /// layout code trips over. Each is a renderer YouTube uses for an ad and
    /// nothing else (`ytm-` and the bare `ad-slot-renderer` on m.youtube.com);
    /// hiding them sends nothing and fails nothing YouTube tests for a
    /// blocker. A home tile holding an ad goes whole, or the grid keeps an
    /// empty cell.
    static let slots = [
        "ytd-ad-slot-renderer", "ytd-in-feed-ad-layout-renderer", "ytd-display-ad-renderer",
        "ytd-promoted-sparkles-web-renderer", "ytd-promoted-video-renderer", "ytd-search-pyv-renderer",
        "ytd-statement-banner-renderer", "ytd-companion-slot-renderer", "ytd-action-companion-ad-renderer",
        "ytd-player-legacy-desktop-watch-ads-renderer", "#masthead-ad", "#player-ads",
        "ytd-engagement-panel-section-list-renderer[target-id=\"engagement-panel-ads\"]",
        "ytd-rich-item-renderer:has(ytd-ad-slot-renderer)",
        "ad-slot-renderer", "ytm-promoted-sparkles-web-renderer", "ytm-companion-ad-renderer",
    ]

    static func filter(path: String) -> String {
        "^https?://([^/]+\\.)?youtube\\.com" + path.replacingOccurrences(of: ".", with: "\\.")
    }

    static var rules: [[String: Any]] {
        var rules: [[String: Any]] = paths.map { path in
            ["trigger": ["url-filter": filter(path: path)], "action": ["type": "block"]]
        }
        // The player's quality reports for an ad, never the video's own.
        rules.append([
            "trigger": ["url-filter": "^https?://([^/]+\\.)?youtube\\.com/api/stats/qoe\\?.*adformat="],
            "action": ["type": "block"],
        ])
        // Google's own ad paths and the video ads SDK, only from YouTube's
        // pages: other sites' players may need the SDK to play at all.
        let youtube = ["*youtube.com", "*youtube-nocookie.com"]
        for filter in ["^https?://([^/]+\\.)?google\\.com/pagead/", "^https?://imasdk\\.googleapis\\.com/"] {
            rules.append([
                "trigger": ["url-filter": filter, "if-domain": youtube],
                "action": ["type": "block"],
            ])
        }
        // YouTube's own blocker test, a one-line script that sets
        // google_ad_status: let through on YouTube's pages only.
        rules.append([
            "trigger": ["url-filter": "^https?://static\\.doubleclick\\.net/instream/ad_status\\.js", "if-domain": youtube],
            "action": ["type": "ignore-previous-rules"],
        ])
        rules.append([
            "trigger": ["url-filter": ".*", "if-domain": youtube],
            "action": ["type": "css-display-none", "selector": slots.joined(separator: ", ")],
        ])
        return rules
    }
}
