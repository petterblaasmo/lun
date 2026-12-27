#!/usr/bin/env python3
"""YouTube's ads taken out of the player's data (YouTubeAds.swift), on a
local stand-in for YouTube, in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/youtube_ads.py`. It runs in
a world of its own (bld-yt-<checkout>) with split_view.py's harness: started
hidden, everything removed afterwards. The test settings make 127.0.0.1 one
of YouTube's hosts for the run (`test.youtubeHosts`); localhost, the same
server under another name, is "another site".

The stand-in page does what YouTube's does: its player data arrives as an
inline `var ytInitialPlayerResponse = {…}`, then from /youtubei/v1/player
through fetch, read with json() and with text() + JSON.parse. Each carries
adPlacements, playerAds, adSlots and adBreakHeartbeatParams beside the
video's own data. Its #movie_player stand-in records each loadVideoById,
the restart a held first video gets once its pre-roll is taken out.

A second page asks for videos as YouTube's player does (a POST Request, its
JSON packed with gzip), and the server keeps what it was sent: the request
must arrive asking for a video without a pre-roll and otherwise as the page
made it, one the server refuses must come again exactly as it was made, and
an answer that arrives in parts must be handed on with the first.

It also runs YouTube's own test for a blocker: an answer the page makes up
itself, with an ad schedule, written out and read back, fetched from a
data: address and read from a Response of its own, must come back whole.
"""
import gzip
import json
import subprocess
import sys
import threading
import time
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("bld-yt")

PLAYER = {
    "responseContext": {"serviceTrackingParams": []},
    "playabilityStatus": {"status": "OK"},
    "streamingData": {"formats": [{"itag": 18, "url": "https://example.invalid/v"}]},
    "videoDetails": {"videoId": "fixture", "lengthSeconds": "212"},
    "adPlacements": [{"adPlacementRenderer": {"config": {}}}],
    "playerAds": [{"playerLegacyDesktopWatchAdsRenderer": {}}],
    "adSlots": [{"adSlotRenderer": {}}],
    "adBreakHeartbeatParams": "Q0FB",
}
ADS = ["adPlacements", "playerAds", "adSlots", "adBreakHeartbeatParams"]

# What the page reports: the keys of each of its three answers.
REPORT = """
<script>
function keys(o) { return Object.keys(o).sort().join(','); }
window.__yt = { inline: keys(window.ytInitialPlayerResponse) };
fetch('/youtubei/v1/player', { method: 'POST', body: '{}' }).then(function (r) { return r.json(); })
  .then(function (o) { window.__yt.json = keys(o); window.__yt.itag = o.streamingData.formats[0].itag; });
fetch('/youtubei/v1/player', { method: 'POST', body: '{}' }).then(function (r) { return r.text(); })
  .then(function (t) { window.__yt.text = keys(JSON.parse(t)); });
// Somebody else's JSON with the same key names stays as it is.
window.__yt.own = keys(JSON.parse('{"adSlots":[1],"mine":true}'));
// YouTube's test for a blocker: an answer of the page's own making.
var made = JSON.stringify(DECOY);
window.__yt.made = keys(JSON.parse(made));
var asked = new Request('data:application/json;base64,' + btoa(made));
Object.defineProperty(asked, 'url', { get: function () { return location.origin + '/youtubei/v1/player'; } });
fetch(asked).then(function (r) { return r.json(); }).then(function (o) { window.__yt.madeFetched = keys(o); });
new Response(made, { status: 200 }).json().then(function (o) { window.__yt.madeResponse = keys(o); });
// The player's own way to open a video, recorded.
var player = document.createElement('div'); player.id = 'movie_player';
player.loadVideoById = function (id, at) { (window.__yt.loads = window.__yt.loads || []).push([id.videoId || id, at]); };
player.getVideoData = function () { return { video_id: (/[?&]v=([a-z]+)/.exec(location.search) || /shorts.([a-z]+)/.exec(location.pathname) || [])[1] }; };
if (location.search.indexOf('list=') > 0) {
  player.getPlaylist = function () { return ['before', 'fixture']; }; player.getPlaylistIndex = function () { return 1; };
  player.playVideoAt = function (at) { (window.__yt.places = window.__yt.places || []).push(at); };
}
if (location.pathname.indexOf('/shorts/') === 0) player.id = 'shorts-player';
document.documentElement.appendChild(player);
if (parent !== window) setTimeout(function () { parent.postMessage(window.__yt, '*'); }, 800);
</script>""".replace("DECOY", json.dumps(dict(PLAYER, videoDetails={"videoId": "made-up"})))


# An answer YouTube sends an account it enforces on: OK, with the wall
# dormant beside it. The page then writes the wall over it, as YouTube's
# own code does once one of its blocker tests fails.
WALLED = dict(PLAYER, auxiliaryUi={"messageRenderers": {"bkaEnforcementMessageViewModel": {"signed": "x"}}})
WALL_REPORT = """
<script>
var p = window.ytInitialPlayerResponse;
p.playabilityStatus = { status: 'ERROR', errorScreen: { enforcementMessageViewModel: {} } };
p.videoDetails = undefined;
window.__wall = { status: p.playabilityStatus.status, video: p.videoDetails && p.videoDetails.videoId };
// Another status is still taken as written.
var q = JSON.parse(JSON.stringify(window.ytInitialPlayerResponse === p ? %s : {}));
q.playabilityStatus = { status: 'LOGIN_REQUIRED' };
window.__wall.other = q.playabilityStatus.status;
// YouTube's blocker tests: the ad id and an ad report, answered in the page.
fetch('https://www.youtube.com/ptracking?cpn=fixture').then(function (r) { return r.text().then(function (t) { window.__wall.fetch = r.status + ':' + t.length; }); },
  function () { window.__wall.fetch = 'failed'; });
var x = new XMLHttpRequest();
x.onload = function () { window.__wall.xhr = x.status + ':' + x.responseText.length; };
x.onerror = function () { window.__wall.xhr = 'failed'; };
x.open('GET', 'https://googleads.g.doubleclick.net/pagead/id'); x.send();
window.__wall.beacon = navigator.sendBeacon('https://www.youtube.com/api/stats/ads?ad=1', '');
</script>""" % json.dumps(WALLED)


# The player asking for videos, as YouTube's does. Each is recorded by the
# server under its video id; the page keeps when each answer was handed to it
# and what it read.
ASK = """<!doctype html><title>ask</title><script>
window.__ask = {};
function wants(id, client) {
  return { context: { client: { clientName: client || 'WEB', clientVersion: '2.2' } }, videoId: id, params: '8gEDYWJj',
           playbackContext: { contentPlaybackContext: { referer: location.href, vis: 0, lactMilliseconds: '-1' } }, name: 'bl\u00e5b\u00e6r' };
}
async function ask(key, body, packed, path) {
  var text = JSON.stringify(body), headers = { 'Content-Type': 'application/json', 'X-Mine': 'kept' };
  if (packed) headers['Content-Encoding'] = 'gzip';
  var bytes = packed ? await new Response(new Blob([text]).stream().pipeThrough(new CompressionStream('gzip'))).arrayBuffer() : text;
  var from = performance.now();
  var answer = await fetch(new Request((path || '/youtubei/v1/player') + '?prettyPrint=false', { method: 'POST', headers: headers, body: bytes }));
  var got = { status: answer.status, after: Math.round(performance.now() - from), sent: text };
  try { var o = await answer.json(); got.keys = Object.keys([].concat(o)[0].playerResponse || o).sort().join(','); got.parts = [].concat(o).length; } catch (e) { got.keys = String(e); }
  got.whole = Math.round(performance.now() - from);
  window.__ask[key] = got;
}
(async function () {
  await ask('packed', wants('packed'), true);
  await ask('plain', wants('plain'), false);
  var inner = wants('parts'), outer = { context: inner.context, playerRequest: inner }; delete inner.context;
  await ask('parts', outer, true, '/youtubei/v1/get_watch');
  await ask('embed', wants('embed', 'WEB_EMBEDDED_PLAYER'), true);
  await ask('gated', wants('gated'), true);
  await ask('next', wants('next'), true);
  await ask('bad', wants('bad'), true);
  await ask('after', wants('after'), true);
  window.__ask.done = true;
})();
</script>"""
# What the server was sent, in order: (video id, the page's visibility in it,
# its JSON as text, packed or not, the page's own header).
SENT = []


def visibility(o):
    return ((o.get("playerRequest") or o).get("playbackContext") or {}).get("contentPlaybackContext", {}).get("vis")


class H(BaseHTTPRequestHandler):
    def reply(self, body, kind="text/html"):
        body = body.encode()
        self.send_response(200); self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)

    def do_GET(self):
        port = self.server.server_port
        if self.path.split("?")[0] == "/watch" or self.path.startswith("/shorts/"):
            # ?noads: a first answer with no ad schedule in it.
            first = {k: v for k, v in PLAYER.items() if k not in ADS} if "noads" in self.path else PLAYER
            self.reply(f"<!doctype html><title>watch</title><script>var ytInitialPlayerResponse = {json.dumps(first)};</script>{REPORT}")
        elif self.path == "/ask":
            self.reply(ASK)
        elif self.path == "/walled":
            self.reply(f"<!doctype html><title>walled</title><script>var ytInitialPlayerResponse = {json.dumps(WALLED)};</script>{WALL_REPORT}")
        elif self.path == "/embedder":
            # Another site framing YouTube's player, as an embed does.
            self.reply(f"""<!doctype html><title>embedder</title>
<script>addEventListener('message', function (e) {{ window.__frame = e.data; }});</script>
<iframe src="http://127.0.0.1:{port}/watch"></iframe>""")
        else:
            self.send_response(404); self.end_headers()

    def do_POST(self):
        raw = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        packed = raw[:2] == b"\x1f\x8b"
        text = (gzip.decompress(raw) if packed else raw).decode()
        asked = json.loads(text)
        id = (asked.get("playerRequest") or asked).get("videoId")
        if not id:
            return self.reply(json.dumps(PLAYER), "application/json")
        SENT.append((id, visibility(asked), text, packed, self.headers.get("X-Mine")))
        without = visibility(asked) == 3
        if id == "bad" and without:
            self.send_response(400); self.send_header("Content-Length", "0"); self.end_headers()
        elif id == "gated" and without:
            self.reply(json.dumps(dict(PLAYER, playabilityStatus={"status": "LOGIN_REQUIRED"})), "application/json")
        elif id == "parts":
            # get_watch: the player's part now, the page's a second later.
            self.send_response(200); self.send_header("Content-Type", "application/json"); self.end_headers()
            self.wfile.write(("[" + json.dumps({"playerResponse": PLAYER}) + "," + " " * 4096).encode()); self.wfile.flush()
            time.sleep(1)
            self.wfile.write(json.dumps({"watchNextResponse": {}}).encode() + b"]")
        else:
            self.reply(json.dumps(PLAYER), "application/json")

    def log_message(self, *a): pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), H)
threading.Thread(target=srv.serve_forever, daemon=True).start()
PORT = srv.server_port
FULL = ",".join(sorted(PLAYER))
CLEAN = ",".join(sorted(k for k in PLAYER if k not in ADS))


def start(shield=True, paused=None, asks=None):
    sv.setup(shield=shield)
    if asks is not None:
        subprocess.run(["defaults", "write", sv.SUITE, "shield.youtubeAsk", "-bool", "YES" if asks else "NO"], check=True)
    subprocess.run(["defaults", "write", sv.SUITE, "test.youtubeHosts", "-array", "127.0.0.1"], check=True)
    if paused:
        subprocess.run(["defaults", "write", sv.SUITE, "shield.paused", "-array", paused], check=True)
    sv.launch()


def visit(url, read="window.__yt", ready=lambda v: v and "json" in v and "text" in v and "madeFetched" in v and "madeResponse" in v):
    id = sv.cmd({"do": "open", "url": url})["id"]
    got = None
    for _ in range(30):
        time.sleep(0.4)
        got = sv.ev(id, read)
        if ready(got): break
    return got or {}


def settled(url):
    """What the page reports two seconds after it loaded: long enough for
    a restart, which waits for the player, to have happened."""
    id = sv.cmd({"do": "open", "url": url})["id"]
    time.sleep(2.5)
    return sv.ev(id, "window.__yt") or {}


def asked(url):
    """The asking page run to its end: what it was handed, and what the
    server was sent for each video."""
    del SENT[:]
    got = visit(url, read="window.__ask", ready=lambda v: v and v.get("done"))
    return got, {id: [s for s in SENT if s[0] == id] for id in {s[0] for s in SENT}}


def without_pre_roll(got, sent):
    """One request, asking for no pre-roll and otherwise the page's own."""
    return len(sent) == 1 and sent[0][1] == 3 and sent[0][2].replace('"vis":3', '"vis":0') == got["sent"] and sent[0][4] == "kept"


def visible_windows():
    """How many of this probe's windows are on a screen: there must never be
    one. Read from the window server, not from the app."""
    pids = sv.pids()
    if not pids: return 0
    js = f"""ObjC.import('CoreGraphics');
var a = ObjC.castRefToObject($.CGWindowListCopyWindowInfo(1, 0)), n = 0, pids = {json.dumps(pids)};
for (var i = 0; i < a.count; i++) {{ var w = a.objectAtIndex(i);
  if (pids.indexOf(String(ObjC.unwrap(w.objectForKey('kCGWindowOwnerPID')))) >= 0) n++; }}
n"""
    r = subprocess.run(["osascript", "-l", "JavaScript", "-e", js], capture_output=True, text=True)
    return int(r.stdout.strip() or -1)


t = sv.T()
try:
    start()
    yt = visit(f"http://127.0.0.1:{PORT}/watch")
    t.ok("inline ytInitialPlayerResponse: ads out, video data in", yt.get("inline") == CLEAN, yt)
    t.ok("/youtubei/v1/player read with json(): ads out", yt.get("json") == CLEAN, yt)
    t.ok("/youtubei/v1/player read with text() + JSON.parse: ads out", yt.get("text") == CLEAN, yt)
    t.ok("the player's formats are intact", yt.get("itag") == 18, yt)
    t.ok("another shape with the same key names is left alone", yt.get("own") == "adSlots,mine", yt)
    t.ok("an answer the page wrote out itself is read back whole", yt.get("made") == FULL, yt)
    t.ok("…and fetched from a data: address, whatever its request says of itself", yt.get("madeFetched") == FULL, yt)
    t.ok("…and read from a Response the page made", yt.get("madeResponse") == FULL, yt)
    t.ok("no video id: no restart", not yt.get("loads"), yt)
    held = settled(f"http://127.0.0.1:{PORT}/watch?v=fixture&t=1m5s")
    t.ok("pre-roll taken out: the video started again once, at its t", held.get("loads") == [["fixture", 65]], held)
    clean = settled(f"http://127.0.0.1:{PORT}/watch?v=fixture&noads=1")
    t.ok("no ads in the first answer: no restart", not clean.get("loads"), clean)
    listed = settled(f"http://127.0.0.1:{PORT}/watch?v=fixture&list=PL1")
    t.ok("a playlist: started again once at its place in the list", listed.get("places") == [1] and not listed.get("loads"), listed)
    short = settled(f"http://127.0.0.1:{PORT}/shorts/fixture")
    t.ok("a Short: started again once in its own player", short.get("loads") == [["fixture", None]], short)

    got, sent = asked(f"http://127.0.0.1:{PORT}/ask")
    t.ok("the player's request asks for no pre-roll, the rest untouched", got.get("done") and without_pre_roll(got["plain"], sent["plain"]), sent.get("plain"))
    t.ok("…packed with gzip: packed again", got.get("done") and without_pre_roll(got["packed"], sent["packed"]) and sent["packed"][0][3], sent.get("packed"))
    t.ok("…its answer is still read without ads", got.get("packed", {}).get("keys") == CLEAN, got.get("packed"))
    t.ok("…inside get_watch's", got.get("done") and without_pre_roll(got["parts"], sent["parts"]), sent.get("parts"))
    parts = got.get("parts", {})
    t.ok("…whose answer is handed on with its first part, and is whole", parts.get("after", 9999) < 600 and parts.get("whole", 0) >= 900
         and parts.get("parts") == 2 and parts.get("keys") == CLEAN, parts)
    t.ok("an embed's request goes as it came", [s[1] for s in sent.get("embed", [])] == [0], sent.get("embed"))
    gated = sent.get("gated", [])
    t.ok("a refused answer: asked again exactly as it came", [s[1] for s in gated] == [3, 0] and gated[1][2] == got["gated"]["sent"]
         and gated[1][3] and gated[1][4] == "kept" and got["gated"]["keys"] == CLEAN, gated)
    t.ok("…and the next video asked for without a pre-roll all the same", [s[1] for s in sent.get("next", [])] == [3], sent.get("next"))
    t.ok("an HTTP 400: asked again as it came", [s[1] for s in sent.get("bad", [])] == [3, 0] and got["bad"]["status"] == 200, sent.get("bad"))
    t.ok("…and no more on that page", [s[1] for s in sent.get("after", [])] == [0], sent.get("after"))
    other = visit(f"http://localhost:{PORT}/watch")
    t.ok("another site: untouched", other.get("inline") == FULL and other.get("json") == FULL, other)
    framed = visit(f"http://localhost:{PORT}/embedder", read="window.__frame",
                   ready=lambda v: v and "json" in v and "text" in v)
    t.ok("YouTube's player framed in another site: ads out in the frame", framed.get("json") == CLEAN
         and framed.get("inline") == CLEAN, framed)
    wall = visit(f"http://127.0.0.1:{PORT}/walled", read="window.__wall",
                 ready=lambda v: v and "fetch" in v and "xhr" in v)
    t.ok("the wall written over an OK answer: the answer stays OK", wall.get("status") == "OK", wall)
    t.ok("…and keeps its video", wall.get("video") == "fixture", wall)
    t.ok("…any other status is taken as written", wall.get("other") == "LOGIN_REQUIRED", wall)
    t.ok("YouTube's ad report through fetch: answered in the page, empty", wall.get("fetch") == "200:0", wall)
    t.ok("Google's ad id through XMLHttpRequest: answered in the page, empty", wall.get("xhr") == "200:0", wall)
    t.ok("an ad beacon: taken, nothing sent", wall.get("beacon") is True, wall)
    t.ok("no window on a screen", visible_windows() == 0)
    sv.quit()

    start(shield=False)
    off = visit(f"http://127.0.0.1:{PORT}/watch")
    t.ok("Shield off: untouched", off.get("inline") == FULL and off.get("json") == FULL and off.get("text") == FULL, off)
    got, sent = asked(f"http://127.0.0.1:{PORT}/ask")
    t.ok("…and every request as it came", got.get("done") and all(len(s) == 1 and s[0][1] == 0 for s in sent.values()), sent)
    sv.quit()

    start(asks=False)
    got, sent = asked(f"http://127.0.0.1:{PORT}/ask")
    t.ok("the hidden setting off: every request as it came, ads still out", got.get("done") and all(len(s) == 1 and s[0][1] == 0 for s in sent.values())
         and got["packed"]["keys"] == CLEAN, sent)
    sv.quit()

    start(paused="127.0.0.1")
    paused = visit(f"http://127.0.0.1:{PORT}/watch")
    t.ok("Shield paused on the site: untouched", paused.get("inline") == FULL and paused.get("json") == FULL, paused)
    t.ok("no window on a screen", visible_windows() == 0)
finally:
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
