#!/usr/bin/env python3
"""A playlist in a tab behind another goes on to the next track by itself
(#487), in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/background_playlist.py`.
WebKit slows a hidden page's timers to one a second even while it plays,
and lets its process be suspended once the sound stops between two tracks:
a YouTube playlist behind another tab never started the next video until
the tab was shown. Run with SEARCH_MEASURE, so hidden pages are slowed as in
the shipped browser. The sound is digitally silent: nothing is heard.
Nothing is shown.
"""
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("background-playlist")
t = sv.T()

# Three seconds of digital silence as <audio id=a>, playing (an eval is a
# user gesture, so it may). Between tracks, as a player does: a hundred
# timer hops, a request for the next one, then it plays. Three tracks.
PLAYER = r"""(function () {
  function track(sec) {
    var r = 8000, n = r * sec, b = new ArrayBuffer(44 + n * 2), d = new DataView(b);
    function s(o, t) { for (var i = 0; i < t.length; i++) d.setUint8(o + i, t.charCodeAt(i)) }
    s(0, 'RIFF'); d.setUint32(4, 36 + n * 2, true); s(8, 'WAVEfmt '); d.setUint32(16, 16, true);
    d.setUint16(20, 1, true); d.setUint16(22, 1, true); d.setUint32(24, r, true); d.setUint32(28, r * 2, true);
    d.setUint16(32, 2, true); d.setUint16(34, 16, true); s(36, 'data'); d.setUint32(40, n * 2, true);
    return URL.createObjectURL(new Blob([b], { type: 'audio/wav' }));
  }
  var a = document.createElement('audio'); a.id = 'a'; document.body.appendChild(a);
  window.tracks = 1; window.gaps = [];
  a.addEventListener('ended', function () {
    if (tracks >= 3) return;
    var from = Date.now(), left = 100;
    (function hop() {
      if (--left > 0) return setTimeout(hop, 0);
      fetch('/next?' + tracks).then(function (r) { return r.text(); }).then(function () {
        gaps.push(Date.now() - from); tracks++; a.src = track(3); a.play();
      });
    })();
  });
  a.src = track(3); a.play(); return 1;
})()"""
# How many zero-delay timer hops the page makes in four seconds.
HOPS = ("window.hops = 0; window.until = Date.now() + 4000;"
        "(function hop() { setTimeout(function () { hops++; if (Date.now() < until) hop(); }, 0); })(); 1")


def ev(id, js): return sv.cmd({"do": "eval", "id": id, "js": js}).get("value")
def np(id): return sv.cmd({"do": "nowplaying", "id": id})
def hops(id):
    ev(id, HOPS); time.sleep(4.5); return ev(id, "hops")


try:
    sv.setup(splitView=False)
    sv.launch(measure=True)
    music = sv.page("music"); sv.cmd({"do": "select", "id": music}); time.sleep(1)
    ev(music, PLAYER); time.sleep(1)
    quiet = sv.page("quiet")
    front = sv.page("front"); sv.cmd({"do": "select", "id": front}); time.sleep(1.5)

    t.ok("playing behind another tab: kept at full pace", np(music).get("pacing") is True, np(music))
    n = hops(music)
    t.ok("playing behind another tab: its timers run at full pace", n > 200, n)
    n = hops(quiet)
    t.ok("a quiet tab behind: slowed as before", n < 40, n)
    # Two gaps between tracks, each a hundred hops and a request.
    time.sleep(6)
    t.ok("went on to the next tracks by itself", (ev(music, "tracks") or 0) >= 3, ev(music, "tracks"))
    gaps = ev(music, "JSON.stringify(gaps)")
    t.ok("each gap between tracks took under two seconds", gaps not in (None, "[]") and max(eval(gaps)) < 2000, gaps)
    # Done playing: still at full pace for a while, slowed again after.
    time.sleep(4)
    t.ok("a moment after the last track: still at full pace", np(music).get("pacing") is True, np(music))
    time.sleep(30)
    t.ok("quiet for thirty seconds: slowed again", np(music).get("pacing") is False, np(music))
    n = hops(music)
    t.ok("quiet for thirty seconds: its timers slowed as before", n < 40, n)
finally:
    sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)
