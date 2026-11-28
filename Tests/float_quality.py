#!/usr/bin/env python3
"""A floating video's player sees a box as large as it had in its tab.

Build first (`./build.sh`), then `python3 Tests/float_quality.py`. A player
that fits its stream to its box (hls.js's capLevelToPlayerSize, and others
like it) measures its video and takes the smallest picture that fills it.
A page that can't keep its tab's size in the little window (Float.kept) was
laid out at the window's own, 440 by 247: the player measured that, and
half a minute on had gone down to the smallest picture it had.

A local page plays a video in a player sized by its own script, and reads
what such a player reads, four times a second. Floated and landed with the
bench's `film float|land` in a hidden probe (both windows off every screen),
once as a page that keeps its size and once as one that can't (`fit`), the
second must measure what the first does, and pick the picture it had in its
tab; the window must show the picture whole, at its own size and resized,
with the page laid out no more than once; and back in its tab the page must
be as it was.

`python3 Tests/float_quality.py stream [SECONDS]` holds the same against a
public adaptive stream, played by hls.js capped to its box, in device pixels
and in the page's: floated as a page that can't keep its size for SECONDS
(75), it must stay on the picture it had. That part needs the network.
"""
import functools
import json
import shutil
import sys
import tempfile
import threading
import time
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402
import float_kept as kept  # noqa: E402

sv.use("float-quality")

# The picture says where it is, as float_kept.py's does. The player is as
# wide as the page lets it be, sized at once on a resize, and `pick` is the
# picture a player capped to its box would take: the smallest that fills
# the video as it measures it, in device pixels.
PAGE = """<!doctype html><meta charset=utf-8><title>quality</title>
<style>body{margin:0;background:#fff}#player{background:#000;margin:16px}
video{width:100%;height:100%;display:block}</style>
<div id=player><video muted playsinline></video></div>
<canvas width=320 height=180 style="display:none"></canvas>
<script>
var c=document.querySelector('canvas'),g=c.getContext('2d'),n=0;
setInterval(function(){
  g.fillStyle='#e00';g.fillRect(0,0,160,90);g.fillStyle='#0c0';g.fillRect(160,0,160,90);
  g.fillStyle='#00e';g.fillRect(0,90,160,90);g.fillStyle='#ee0';g.fillRect(160,90,160,90);
  g.fillStyle='#fff';g.fillRect((n++*3)%300,80,20,20);
},40);
var v=document.querySelector('video'); v.srcObject=c.captureStream(25);
v.muted=false; v.play().then(function(){setTimeout(function(){v.muted=true},400);});
var p=document.getElementById('player'), resizes=0;
function fit(){var w=Math.round(Math.min(innerWidth-32,1280));p.style.width=w+'px';p.style.height=Math.round(w*9/16)+'px';}
fit(); addEventListener('resize',function(){resizes++;fit();});
var LEVELS=[[416,234],[640,360],[960,540],[1280,720],[1920,1080]];
function pick(){
  var r=v.getBoundingClientRect(),w=r.width*devicePixelRatio,h=r.height*devicePixelRatio;
  for(var i=0;i<LEVELS.length;i++) if(LEVELS[i][0]>=w||LEVELS[i][1]>=h) return LEVELS[i][1];
  return LEVELS[LEVELS.length-1][1];
}
var least=pick(), frames=0, ticks=0, fps=0, timers=0;
setInterval(function(){least=Math.min(least,pick());},250);
(function f(){frames++;requestAnimationFrame(f)})();
setInterval(function(){ticks++},50);
setInterval(function(){fps=frames;timers=ticks;frames=0;ticks=0;},1000);
window.__again=function(){least=pick();return least};
window.__sees=function(){
  var r=v.getBoundingClientRect(),q=p.getBoundingClientRect();
  return JSON.stringify({inner:[innerWidth,innerHeight],dpr:devicePixelRatio,
    video:[r.left,r.top,r.width,r.height],box:[q.left,q.top,q.width,q.height],
    pick:pick(),least:least,resizes:resizes,fps:fps,timers:timers,
    seen:document.visibilityState,playing:!v.paused,scroll:[scrollX,scrollY],
    floating:document.documentElement.className,marked:!!document.querySelector('[data-office-float]'),
    sheet:(document.getElementById('office-float')||{}).textContent||'',
    hidden:getComputedStyle(document.body).overflow});
};
</script>"""

# hls.js capped to its player's size on a public stream of five pictures,
# 234 to 1080 lines; `css` caps in the page's pixels and not the screen's.
STREAM = """<!doctype html><meta charset=utf-8><title>stream</title>
<style>body{margin:0;background:#fff}#player{background:#000;margin:16px}
video{width:100%;height:100%;display:block}</style>
<div id=player><video playsinline></video></div>
<script src="https://cdn.jsdelivr.net/npm/hls.js@1.5.17/dist/hls.min.js"></script>
<script>
var v=document.querySelector('video'),p=document.getElementById('player'),began=performance.now(),turns=[];
function fit(){var w=Math.round(Math.min(innerWidth-32,1280));p.style.width=w+'px';p.style.height=Math.round(w*9/16)+'px';}
fit(); addEventListener('resize',fit);
var hls=new Hls({capLevelToPlayerSize:true,ignoreDevicePixelRatio:location.search.indexOf('css')>=0});
hls.loadSource('https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8'); hls.attachMedia(v);
hls.on(Hls.Events.LEVEL_SWITCHED,function(e,d){turns.push([Math.round((performance.now()-began)/1000),hls.levels[d.level].height]);});
v.volume=0.01; v.muted=false;
window.__start=function(){v.play().then(function(){window.__started='playing';setTimeout(function(){v.muted=true},600);},function(e){window.__started='refused '+e.name});};
window.__sees=function(){
  var r=v.getBoundingClientRect();
  return JSON.stringify({now:Math.round((performance.now()-began)/1000),picture:v.videoHeight,inner:[innerWidth,innerHeight],
    video:[Math.round(r.width),Math.round(r.height)],playing:!v.paused,turns:turns,
    cap:hls.autoLevelCapping>=0?hls.levels[hls.autoLevelCapping].height:null,
    on:hls.currentLevel>=0?hls.levels[hls.currentLevel].height:null});
};
</script>"""


def sees(tab):
    return json.loads(sv.ev(tab, "window.__sees()"))


def film(action, path, seconds, fit=False):
    sv.cmd({"do": "film", "action": action, "path": path, "seconds": seconds, "via": "key", "fit": fit})
    return json.loads(Path(path + ".json").read_text())


def near(a, b, part=0.03):
    return len(a) == len(b) and all(abs(x - y) <= part * max(abs(x), abs(y), 1) for x, y in zip(a, b))


def as_left(now, was):
    """The page as it was before its video went out: where everything is,
    and nothing of the float left on it."""
    return (now["inner"] == was["inner"] and kept.close(now["video"], was["video"], 0.5)
            and kept.close(now["box"], was["box"], 0.5) and now["scroll"] == was["scroll"]
            and now["floating"] == was["floating"] and not now["marked"] and now["sheet"] == ""
            and now["hidden"] == was["hidden"])


def local(t, out, base):
    tab = sv.sp("open", url=f"{base}/quality.html")["resultID"]
    sv.cmd({"do": "select", "id": tab}); time.sleep(3)
    home = sees(tab)
    t.ok("in its tab: the video plays, and its player takes a picture", home["playing"] and home["pick"] >= 360, home)
    out_there = {}
    for fit in (False, True):
        name = "a page that can't keep its size" if fit else "a page that keeps its size"
        sv.ev(tab, "window.__again()")
        film("float", f"{out}/float{int(fit)}", 1.5, fit)
        shows = sv.cmd({"do": "float", "action": "shows"})
        t.ok(f"{name}: goes out that way", shows.get("kept") is (not fit), shows)
        time.sleep(3)
        there = out_there[fit] = sees(tab)
        t.ok(f"{name}: seen, drawn and its clocks running", there["seen"] == "visible" and there["playing"]
             and there["fps"] >= 20 and there["timers"] >= 15, there)
        t.ok(f"{name}: its player takes the picture it had in its tab, all the way",
             there["least"] == home["pick"], {"least": there["least"], "in its tab": home["pick"], "video": there["video"][2:]})
        kept.shown(t, f"{name}, out", out, tab)
        for wide in (700, 300):
            sv.cmd({"do": "float", "action": "size", "args": [wide]})
            kept.shown(t, f"{name}, made {wide} wide", out, tab)
        sized = sees(tab)
        t.ok(f"{name}: the page is not laid out again as the window is resized",
             sized["inner"] == there["inner"] and sized["resizes"] == there["resizes"]
             and sized["least"] == home["pick"], {"inner": sized["inner"], "was": there["inner"], "resizes": sized["resizes"]})
        came = film("land", f"{out}/land{int(fit)}", 2.5, fit)
        back = sees(tab)
        t.ok(f"{name}: back in its tab the page is as it was", as_left(back, home), {"back": back, "was": home})
        t.ok(f"{name}: and the video plays on", bool(came["frames"]) and all(f["playing"] for f in came["frames"][-10:]),
             came["frames"][-1:])
        time.sleep(2)
    usual, fallback = out_there[False], out_there[True]
    t.ok("a page that can't keep its size has a video as large as one that can, a pixel as fine",
         near(fallback["video"][2:], usual["video"][2:]) and fallback["dpr"] == usual["dpr"],
         {"can't": fallback["video"][2:], "can": usual["video"][2:]})
    t.ok("and is laid out once going out, once coming back",
         fallback["resizes"] - usual["resizes"] <= 1 and sees(tab)["resizes"] - fallback["resizes"] <= 1,
         {"out": fallback["resizes"] - usual["resizes"], "back": sees(tab)["resizes"] - fallback["resizes"]})
    sv.sp("close", id=tab)


def stream(t, out, base, hold):
    for mode in ("", "css"):
        name = "capped in the page's pixels" if mode else "capped in device pixels"
        tab = sv.sp("open", url=f"{base}/stream.html?{mode}")["resultID"]
        sv.cmd({"do": "select", "id": tab}); time.sleep(3)
        sv.ev(tab, "window.__start(); 1"); time.sleep(1)
        started = sv.ev(tab, "window.__started")
        # Up to the best picture its box allows, which is where it stays.
        home = sees(tab)
        until = time.time() + 40
        while time.time() < until and (home["cap"] is None or home["picture"] != home["cap"]):
            time.sleep(1); home = sees(tab)
        t.ok(f"{name}: in its tab the stream plays the best picture its box allows",
             started == "playing" and home["playing"] and home["picture"] and home["picture"] == home["cap"], {"start": started, **home})
        film("float", f"{out}/stream{mode}", 1.5, True)
        shows = sv.cmd({"do": "float", "action": "shows"})
        t.ok(f"{name}: goes out as a page that can't keep its size", shows.get("kept") is False, shows)
        time.sleep(hold)
        there = sees(tab)
        since = [turn for turn in there["turns"] if turn[0] > home["now"]]
        t.ok(f"{name}: {hold:g} s on, it is on the picture it had",
             there["playing"] and there["picture"] == home["picture"] and there["cap"] == home["cap"]
             and all(lines >= home["picture"] for _, lines in since),
             {"picture": there["picture"], "was": home["picture"], "cap": there["cap"], "turns since": since, "video": there["video"]})
        print(f"  --   {name}: {home['picture']} lines in its tab, {there['picture']} after {hold:g} s out; "
              f"the video measures {there['video'][0]} by {there['video'][1]} there, changes since {since}")
        film("land", f"{out}/stream{mode}-land", 2.5, True)
        sv.sp("close", id=tab); time.sleep(1)


def main():
    streamed = len(sys.argv) > 1 and sys.argv[1] == "stream"
    hold = float(sys.argv[2]) if len(sys.argv) > 2 else 75
    pages = tempfile.mkdtemp(prefix="search-float-quality-")
    Path(pages, "quality.html").write_text(PAGE)
    Path(pages, "stream.html").write_text(STREAM)
    Path(pages, "other.html").write_text("<!doctype html><meta charset=utf-8><title>other</title><p>another page")

    class Quiet(SimpleHTTPRequestHandler):
        def log_message(self, *args):
            pass
    server = ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(Quiet, directory=pages))
    threading.Thread(target=server.serve_forever, daemon=True).start()
    out = tempfile.mkdtemp(prefix="search-float-quality-film-")
    t = sv.T()
    try:
        sv.setup(); sv.launch()
        sv.cmd({"do": "window"}); time.sleep(1)
        base = f"http://127.0.0.1:{server.server_port}"
        sv.sp("open", url=f"{base}/other.html")
        if streamed:
            stream(t, out, base, hold)
        else:
            local(t, out, base)
    finally:
        t.done(); sv.finish()
        server.shutdown()
        shutil.rmtree(pages, ignore_errors=True); shutil.rmtree(out, ignore_errors=True)
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
