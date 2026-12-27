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
// embed, not YouTube Music), the script starts that video again at the
// page's own `t` as soon as the player has it, and once more if it is still
// black 2.5 seconds later. A video opened inside the page afterwards (a
// result, a related video, a home tile, the next in a playlist, a Short) is
// held the same way, so once the page is its own and the player has it, one
// whose answer lost its pre-roll and still isn't playing a second later is
// started again; if the player throws, once more within the same 15 seconds,
// unless the person paused it or left. A playlist's video is started again
// through playVideoAt, which keeps the list; with a `t` in its address it is
// left alone, as that would be lost. A video that plays, one the person
// paused, a live stream and a page whose data had no ads are left alone, and
// a video started again isn't again for a minute.
//
// Better not to be held at all. The hold isn't in what the player is told:
// an answer issued with a pre-roll carries a stream set up to wait for it
// (its videoPlaybackUstreamerConfig), and taking the schedule out changes
// nothing there. So the player's request for a video goes out asking for one
// without a pre-roll: the page's visibility in it (contentPlaybackContext's
// `vis`) says 3, what YouTube's own player writes in a tab behind another,
// where YouTube schedules none. Only /youtubei/v1/player and get_watch (a
// click, a playlist's next), only the website's own clients (WEB and MWEB),
// only that one number; the rest goes as it came, packed as it came. An
// answer that isn't OK (HTTP or playability) is replaced by the same request
// sent as it came, and an HTTP 4xx also stops asking this way for the page.
// This is the part most likely to need changing when YouTube changes: the
// hidden setting shield.youtubeAsk = false turns it off alone (`asks`),
// leaving the strip and the restart above. Upstream asks with a value in the
// request's params instead (#2028); by 27 December 2026 YouTube answered that
// with a pre-roll every time, and refused a Short asked for that way.
//
// Written for Search from YouTube's page structure as it is publicly
// documented; no code is taken from another blocker.
//
// What the page-world script can reach, for Security: only the page's own
// JSON.parse, JSON.stringify, Response.prototype.json, fetch,
// XMLHttpRequest's open and send, navigator.sendBeacon and three window
// properties (ytInitialPlayerResponse, ytInitialData, and ytcfg, whose set()
// it wraps to turn one experiment flag off), all of which the page itself can
// already rewrite, and the player's own getVideoData, getPlaylist,
// getPlaylistIndex, loadVideoById and playVideoAt, which the page calls
// itself whenever a video is opened. The player's own request for a video is
// read and sent on with one number in it changed, to the address on YouTube's
// hosts it was going to (or sent once more as it came, see above), with the
// browser's own Request, Response, Blob and (De)CompressionStream; it makes
// no other request, and sends nothing anywhere else (the requests it answers
// are the ones Shield would have blocked). It listens for the page's own
// yt-navigate-finish and popstate, and reads nothing from them. It carries no
// handler, no message, no Search name or global, and runs nothing it is given
// (no eval, no Function). A WKUserScript is injected by WebKit, so a page's
// CSP doesn't apply to it and needs no exception. Its source is visible
// through toString(), as LiveRate's and the passkeys patch are: never hidden.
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
// nothing: ad_status.js, one line setting a flag, is let through in YouTube's
// own frames, a watch page or a player on another site; the ad id and ad
// reports that Shield blocks are answered in the page with an empty 200
// before they leave, so nothing is sent and nothing fails. The player can
// also be told, by an experiment flag, to count a stream that has a pre-roll
// the player's data doesn't mention: that flag is turned off in YouTube's own
// config, so the check is skipped, not failed. A fourth test is an answer of
// YouTube's own making, with an ad schedule, that the page writes out and
// reads back, and fetches from a data: address: it comes back whole, as only
// an answer from YouTube's servers is cut. And an answer that carries the
// wall dormant (auxiliaryUi.messageRenderers.bkaEnforcementMessageViewModel)
// keeps its playabilityStatus and videoDetails when the wall is written over
// them: the wall's fields are signed, so taking it out or changing it gives
// "Something went wrong" instead.
//
// Both go into a tab only while Shield is on and not paused for the site the
// tab is on (Settings' "Block on youtube.com" turns them off there). WebKit
// is told YouTube's hosts and puts them in no other frame (Armed.script's
// `on`), and each looks at its host itself as well.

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
            Armed.script(page(hosts: hosts), .atDocumentStart, mainFrameOnly: false, in: .page, on: hosts),
            Armed.script(skipper(hosts: hosts), .atDocumentStart, mainFrameOnly: false, in: Web.world, on: hosts),
        ]
    }

    static func hostList(_ hosts: [String]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: hosts)) ?? Data("[]".utf8)
        return String(data: data, encoding: .utf8) ?? "[]"
    }

    /// Whether the player's requests ask for a video without a pre-roll (see
    /// `ask` in the page script). On unless the hidden setting
    /// `shield.youtubeAsk` says false: that turns this part off on its own,
    /// should YouTube start refusing it, and leaves the rest as it was.
    static var asks: Bool {
        Store.settings.object(forKey: "shield.youtubeAsk") as? Bool ?? true
    }

    /// In the page's own world, before any of its scripts.
    static func page(hosts: [String], asks: Bool = YouTubeAds.asks) -> String {
        """
        (function () {
          'use strict';
          if (\(hostList(hosts)).indexOf(location.hostname) < 0) return;
          // Taken now, before the page runs: what the page puts in their
          // place later is never what this calls.
          var apply = Reflect.apply, owns = Object.prototype.hasOwnProperty,
              define = Object.defineProperty, isArray = Array.isArray,
              rawParse = JSON.parse, rawStringify = JSON.stringify, assign = Object.assign;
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
          // The player's own request for a video, asked for as a tab behind
          // another asks for it: `vis` 3 (see the top of this file). Read
          // and written with the JSON functions as they were before this
          // script's own, so nothing in it is cut or counts as an answer
          // the page wrote.
          var ask = \(asks), background = 3;
          var RawRequest = window.Request, RawResponse = window.Response, RawBlob = window.Blob;
          var Unzip = window.DecompressionStream, Zip = window.CompressionStream;
          var Encoder = window.TextEncoder, Decoder = window.TextDecoder;
          var requested = RawRequest && (Object.getOwnPropertyDescriptor(RawRequest.prototype, 'url') || {}).get;
          // By the address a request really has: one of YouTube's tests for
          // a blocker is a data: request that says it is the player's.
          function playerRequest(input) {
            try {
              var u = RawRequest && input instanceof RawRequest ? apply(requested, input, []) : input;
              var url = new URL(u, location.href);
              return (url.pathname === '/youtubei/v1/player' || url.pathname === '/youtubei/v1/get_watch')
                && \(hostList(hosts)).indexOf(url.hostname) >= 0;
            } catch (e) { return false; }
          }
          // The request's text as it should go, or null to send it as it
          // is: a video asked for by YouTube's website (never Music, an
          // embed or a TV). get_watch carries the player's request inside
          // its own.
          function rephrase(text) {
            var o = apply(rawParse, JSON, [text]);
            var client = plain(o) && plain(o.context) && o.context.client;
            if (!plain(client) || (client.clientName !== 'WEB' && client.clientName !== 'MWEB')) return null;
            var video = plain(o.playerRequest) ? o.playerRequest : o;
            var content = plain(video.playbackContext) && video.playbackContext.contentPlaybackContext;
            if (typeof video.videoId !== 'string' || !plain(content) || content.vis === background) return null;
            content.vis = background;
            return apply(rawStringify, JSON, [o]);
          }
          // A request's body, or null for one that isn't text or bytes.
          function bodyOf(input, init) {
            var body = init && init.body;
            if (typeof body === 'string' || body instanceof ArrayBuffer || ArrayBuffer.isView(body)) return Promise.resolve(body);
            if (body == null && RawRequest && input instanceof RawRequest && input.method === 'POST') return input.clone().arrayBuffer();
            return null;
          }
          // The same body asking without a pre-roll, gzip if it came as
          // gzip (the player's does); null to send it as it is.
          function rephrased(body) {
            if (typeof body === 'string') return rephrase(body);
            var bytes = ArrayBuffer.isView(body) ? new Uint8Array(body.buffer, body.byteOffset, body.byteLength) : new Uint8Array(body);
            if (bytes[0] !== 0x1f || bytes[1] !== 0x8b) {
              var plainly = rephrase(new Decoder().decode(bytes));
              return plainly === null ? null : new Encoder().encode(plainly);
            }
            return new RawResponse(new RawBlob([bytes]).stream().pipeThrough(new Unzip('gzip'))).text().then(function (text) {
              var again = rephrase(text);
              return again === null ? null
                : new RawResponse(new RawBlob([again]).stream().pipeThrough(new Zip('gzip'))).arrayBuffer();
            });
          }
          // Whether an answer is one to keep: HTTP OK, and a playability
          // status of OK. Only as much of it is read as it takes to see
          // that: get_watch sends the player's part first and the page's
          // half a second later, and the player starts on the first. One
          // that says nothing about it is kept.
          var verdict = /"playabilityStatus"\\s*:\\s*\\{[^{}]*?"status"\\s*:\\s*"(\\w+)"/;
          function playable(response) {
            if (response.status >= 400 && response.status < 500) { ask = false; return false; }
            if (!response.ok) return true;
            var reader = response.clone().body.getReader(), decoder = new Decoder(), seen = '';
            return reader.read().then(function more(part) {
              if (part.done) return true;
              seen += decoder.decode(part.value, { stream: true });
              var found = verdict.exec(seen);
              if (!found) return reader.read().then(more);
              reader.cancel().then(null, function () {});
              return found[1] === 'OK';
            });
          }
          function keep() { return true; }
          function nothing() { return null; }
          try {
            var fetch = window.fetch;
            if (typeof fetch === 'function') {
              window.fetch = ({ fetch(input, init) {
                var u = typeof input === 'string' || input instanceof URL ? input : input && input.url;
                if (u && answered(u)) return Promise.resolve(new Response('', { status: 200, statusText: 'OK' }));
                var self = this, args = arguments, body = null;
                if (ask && playerRequest(input)) {
                  try { body = bodyOf(input, init); } catch (e) {}
                }
                if (!body) return apply(fetch, self, args);
                return body.then(rephrased).then(function (again) {
                  if (again === null) return null;
                  var changed = assign({}, init, { body: again });
                  return RawRequest && input instanceof RawRequest ? [new RawRequest(input, changed)] : [input, changed];
                }).then(null, nothing).then(function (asked) {
                  if (!asked) return apply(fetch, self, args);
                  return apply(fetch, self, asked).then(function (response) {
                    return Promise.resolve(response).then(playable).then(null, keep).then(function (kept) {
                      return kept ? response : apply(fetch, self, args);
                    });
                  });
                });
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
          // YouTube's player can be told, by an experiment flag, to count a
          // stream with a pre-roll its data doesn't mention as a blocker's
          // doing, which is what taking the schedule out leaves. The flag is
          // turned off where YouTube's own config holds it, so the player
          // skips that check rather than failing it; the rest of the config
          // is left as it is.
          var enforced = 'html5_enable_t1_enf_on_sabr';
          function quiet(d) {
            var players = plain(d) && d.WEB_PLAYER_CONTEXT_CONFIGS;
            for (var k in plain(players) ? players : {}) {
              var c = players[k];
              if (plain(c) && typeof c.serializedExperimentFlags === 'string' && c.serializedExperimentFlags.indexOf(enforced + '=true') >= 0) {
                c.serializedExperimentFlags = c.serializedExperimentFlags.split(enforced + '=true').join(enforced + '=false');
              }
            }
            var flags = plain(d) && d.EXPERIMENT_FLAGS;
            if (plain(flags) && flags[enforced] === true) flags[enforced] = false;
          }
          // The page's `var ytcfg = {d, get, set}` goes through this setter;
          // its set() is wrapped, so each value is looked at once it is in.
          try {
            if (!apply(owns, window, ['ytcfg'])) {
              var config;
              define(window, 'ytcfg', {
                get: function () { return config; },
                set: function (value) {
                  config = value;
                  try {
                    if (!plain(value) || typeof value.set !== 'function' || typeof value.d !== 'function') return;
                    var put = value.set, d = value.d;
                    value.set = ({ set() {
                      var result = apply(put, this, arguments);
                      try { quiet(apply(d, value, [])); } catch (e) {}
                      return result;
                    } }).set;
                  } catch (e) {}
                },
                enumerable: true, configurable: true
              });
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
          function currentShortsId() {
            try {
              var m = /^\\/shorts\\/([^\\/?]+)/.exec(location.pathname);
              return m ? m[1] : null;
            } catch (e) { return null; }
          }
          // loadVideoById drops a playlist's queue; playVideoAt opens the
          // same place in it again and keeps it. -1 when the player's list
          // isn't at this video.
          function placeInList(player, id) {
            if (typeof player.getPlaylist !== 'function' || typeof player.getPlaylistIndex !== 'function') return -1;
            var list = player.getPlaylist(), at = player.getPlaylistIndex();
            return isArray(list) && typeof at === 'number' && list[at] === id ? at : -1;
          }
          try {
            document.addEventListener('DOMContentLoaded', function () {
              try {
                if (location.pathname !== '/watch' || location.hostname.indexOf('music.') === 0) return;
                var query = new URLSearchParams(location.search), id = query.get('v');
                if (!id || (!cutFirst && !stripped[id])) return;
                var at = seconds(query.get('t') || query.get('start')), href = location.href;
                // playVideoAt takes no time to start at.
                var listed = !!query.get('list'), place = -1;
                if (listed && at) return;
                var until = Date.now() + 10000, retried = false, kickAt = 0;
                function kick(player) {
                  kicked[id] = Date.now();
                  try { if (listed) player.playVideoAt(place); else player.loadVideoById(id, at); } catch (e) {}
                }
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
                    if (listed) {
                      place = placeInList(player, id);
                      if (place < 0) { setTimeout(look, 100); return; }
                    }
                    if (!kickAt) {
                      if (kickedLately(id)) return;
                      kickAt = Date.now();
                      kick(player);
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
                      kick(player);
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
              var id = currentWatchId() || currentShortsId();
              if (id && stripped[id]) later(id);
            } catch (e) {}
          }
          try { document.addEventListener('yt-navigate-finish', checkNav); } catch (e) {}
          try { window.addEventListener('popstate', checkNav); } catch (e) {}
          // The videos opened inside the page after the first: a video
          // clicked in the results, beside a video or on the home page, the
          // next in a playlist, a Short (whose player is another, and whose
          // address has neither `t` nor list). Its pre-roll taken out of the
          // answer, the stream still holds the video for the ad's length, 5
          // seconds to well past 20, black with a spinner (idea 1487), when
          // the answer came with one all the same. Once the page is that
          // video's own and the player has it, a video still not playing is
          // started again the same way. Within 15 seconds of the answer, and
          // a video started again isn't for a minute: the player's own second
          // answer for it is left alone.
          function later(id) {
            if (kickedLately(id) || watching[id]) return;
            // Never drop the video the user actually navigated to because
            // prefetched thumbnails filled the watch cap: evict the oldest
            // non-current entry instead (#2028).
            var keys = Object.keys(watching);
            if (keys.length >= 3) {
              var active = currentWatchId() || currentShortsId(), drop = null;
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
                var short = currentShortsId() === id;
                var here = short || currentWatchId() === id;
                if (retrying && !here) { delete watching[id]; return; }
                var player = document.getElementById(short ? 'shorts-player' : 'movie_player');
                var data = player && typeof player.getVideoData === 'function' ? player.getVideoData() : null;
                if (here && data && data.video_id === id && typeof player.loadVideoById === 'function') {
                  var t = short ? null : query.get('t') || query.get('start');
                  var listed = !short && !!query.get('list');
                  if ((listed && (t || typeof player.playVideoAt !== 'function')) || location.hostname.indexOf('music.') === 0) {
                    delete watching[id];
                    return;
                  }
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
                    var place = listed ? placeInList(player, id) : -1;
                    if (listed && place < 0) { setTimeout(look, 100); return; }
                    kicked[id] = Date.now();
                    try {
                      if (listed) player.playVideoAt(place);
                      else if (t) player.loadVideoById(id, seconds(t));
                      else player.loadVideoById({ videoId: id });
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
        // google_ad_status: let through in YouTube's own frames, a player
        // on another site's page too, whose test failed while this went by
        // the page's site (if-domain). The host alone, with only a port
        // after it: no user name before it (https://youtube.com:x@other.example/).
        let frames = ["youtube", "youtube-nocookie"].map { "^https?://([^/:@?#]+\\.)?\($0)\\.com(:[0-9]+)?/" }
        rules.append([
            "trigger": ["url-filter": "^https?://static\\.doubleclick\\.net/instream/ad_status\\.js", "if-frame-url": frames],
            "action": ["type": "ignore-previous-rules"],
        ])
        rules.append([
            "trigger": ["url-filter": ".*", "if-domain": youtube],
            "action": ["type": "css-display-none", "selector": slots.joined(separator: ", ")],
        ])
        return rules
    }
}
