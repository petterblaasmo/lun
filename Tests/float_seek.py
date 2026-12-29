#!/usr/bin/env python3
"""The floating video's line, clicked and dragged to seek, in a hidden probe (#1801).

Build first (`./build.sh`), then `python3 Tests/float_seek.py`. Needs ffmpeg
for its forty seconds of video. They are lifted into the little window off
every screen, and the line there is pressed, taken along and let go through
the bench, as the window's own mouse events do it.

- a click goes there; a drag takes the video along, a place at a time, says
  the time, and ends where it is let go;
- playing it plays on after, and paused it stays paused;
- the window neither moves nor changes for it; higher up it still moves, and
  its corner still sizes it;
- the same at the smallest size, where the time is clear of the buttons;
- by VoiceOver's steps;
- a song shown as its cover has a line that works, a live stream has none,
  and nor has a window tucked small;
- closed with the line in hand, the video plays on in its tab.
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("float-seek")
t = sv.T()

# Whole in the page: the little server here answers no ranges, and WebKit
# wants them to seek. `went` is every place the video is sent to, `most` how
# many of those were ever under way at once.
PAGE = """<!doctype html><meta charset=utf-8><title>%(name)s</title>
<style>body { margin: 0 } video { width: 640px; height: 360px; display: block }</style>
<div><video muted loop playsinline></video>%(more)s</div>
<canvas width=320 height=180 style="display:none"></canvas>
<script>
var v = document.querySelector('video'), went = [], log = [];
v.addEventListener('seeking', function () { went.push(Math.round(v.currentTime * 10) / 10); });
['play', 'pause', 'ended'].forEach(function (n) { v.addEventListener(n, function () { log.push(n); }); });
if (%(live)s) {
  var c = document.querySelector('canvas'), g = c.getContext('2d'), n = 0;
  setInterval(function () { g.fillStyle = 'hsl(' + (n++ * 7 %% 360) + ',70%%,50%%)'; g.fillRect(0, 0, 320, 180); }, 40);
  v.srcObject = c.captureStream(25); v.play();
} else fetch('/%(file)s').then(r => r.blob()).then(b => { v.src = URL.createObjectURL(b); v.play(); });
</script>"""
PAGES = {
    "film": dict(name="film", file="film.mp4", live="false", more=""),
    "song": dict(name="song", file="song.mp4", live="false", more='<img src="/cover.svg" style="width:300px;height:300px;display:block">'),
    "live": dict(name="live", file="", live="true", more=""),
}
COVER = b'<svg xmlns="http://www.w3.org/2000/svg" width="600" height="600"><rect width="600" height="600" fill="#c4502f"/></svg>'
files = {"cover.svg": ("image/svg+xml", COVER)}


class H(BaseHTTPRequestHandler):
    def do_GET(self):
        name = self.path.strip("/")
        kind, body = files.get(name) or ("text/html", (PAGE % PAGES[name] if name in PAGES else "<!doctype html><title>x</title>").encode())
        self.send_response(200)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass


def until(cond, within=8):
    end = time.time() + within
    while time.time() < end:
        if cond():
            return True
        time.sleep(0.2)
    return cond()


def line(**f):
    return sv.cmd({"do": "float", "action": "line", **f})


def now(id):
    return json.loads(sv.ev(id, "JSON.stringify({at: v.currentTime, paused: v.paused, went: went, log: log})"))


def fresh(id):
    sv.ev(id, "went = []; log = []; 1")


def near(at, want):
    return want - 0.6 <= at <= want + 3


def lift(name):
    id = sv.sp("open", url=f"{sv.BASE}/{name}")["resultID"]
    until(lambda: sv.ev(id, "!!window.v && !v.paused && v.readyState > 2") is True, 15)
    out = sv.cmd({"do": "float", "action": "lift", "wait": 1.5})
    t.ok(f"{name}: it floats", out["showing"] and out["floating"] == id, out)
    return id


def main():
    ffmpeg = shutil.which("ffmpeg") or "/opt/homebrew/bin/ffmpeg"
    if not os.path.exists(ffmpeg):
        sys.exit("Tests/float_seek.py needs ffmpeg to make its test video")
    with tempfile.TemporaryDirectory(prefix="float-seek-") as made:
        for name, source in (("film", ["-f", "lavfi", "-i", "testsrc=size=320x180:rate=10", "-c:v", "libx264", "-pix_fmt", "yuv420p"]),
                             ("song", ["-f", "lavfi", "-i", "sine=frequency=330", "-c:a", "aac"])):
            subprocess.run([ffmpeg, "-loglevel", "error", "-y", *source[:4], "-t", "40", *source[4:], "-movflags", "+faststart",
                            f"{made}/{name}.mp4"], check=True)
            files[f"{name}.mp4"] = ("video/mp4", Path(made, f"{name}.mp4").read_bytes())
    srv = ThreadingHTTPServer(("127.0.0.1", 0), H)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    sv.BASE = f"http://127.0.0.1:{srv.server_port}"
    sv.setup(splitView=False)
    sv.launch()
    sv.cmd({"do": "window"})
    time.sleep(1)
    sv.cmd({"do": "layershot", "stage": True, "frames": 1, "path": f"{sv.SUPPORT}/stage.png"})

    film = lift("film")
    was = line(near=True)
    if "strip" not in was:
        t.ok("the window has a line to take hold of", False, was)
        return
    x, y, wide, tall = was["strip"]
    mid = y + tall / 2
    box = ["x", "y", "width", "height"]
    t.ok("the pointer over it: the line, and how long the video is", was["line"] and round(was["length"]) == 40, was)
    t.ok("no time until it is dragged", was["time"] == "", was)

    fresh(film)
    line(at=[x + wide * 0.75, mid])
    time.sleep(0.5)
    s = now(film)
    t.ok("a click goes there, in one move", near(s["at"], 30) and s["went"] == [30], s)
    t.ok("and stops nothing", not s["paused"] and s["log"] == [], s)

    fresh(film)
    out = line(at=[x + wide * 0.75, mid], by=[-wide / 2, 60], steps=40, ms=10, hold=True)
    time.sleep(0.6)
    s = now(film)
    t.ok("dragged, wandering off the line: the time is said", out["time"] == "0:10" and out["lit"], out)
    t.ok("the picture is there before it is let go, and stands still", abs(s["at"] - 10) < 0.3 and s["paused"], s)
    t.ok("the places it was sent to were passed in order", s["went"] == sorted(s["went"], reverse=True) and len(s["went"]) > 2, s)
    out = line(release=True)
    s = now(film)
    t.ok("let go: it plays on from there", near(s["at"], 10) and not s["paused"] and s["log"] == ["pause", "play"], s)
    t.ok("and the time goes", out["time"] == "", out)

    line(at=[x + wide / 2, mid], by=[-wide * 3, 0])
    time.sleep(0.5)
    t.ok("past the window's side: the start", near(now(film)["at"], 0), now(film))
    fresh(film)
    line(at=[x + wide / 2, mid], by=[wide * 3, 0], hold=True)
    time.sleep(0.8)
    s = now(film)
    t.ok("past the other: just short of the end, and not ended", abs(s["at"] - 39.5) < 0.3 and "ended" not in s["log"], s)
    line(release=True)

    sv.ev(film, "v.pause(); 1")
    time.sleep(0.3)
    line(at=[x + wide / 4, mid], by=[wide / 4, 0])
    time.sleep(0.6)
    s = now(film)
    t.ok("paused, it goes there and stays paused", abs(s["at"] - 20) < 0.3 and s["paused"], s)
    sv.ev(film, "v.play(); 1")

    out = line()
    t.ok("the window neither moved nor changed", all(out[k] == was[k] for k in box), (was, out))
    fresh(film)
    out = line(at=[x + wide / 2, y + tall + 12], by=[30, 10])["after"]
    t.ok("a little higher, a drag moves the window", out["x"] == was["x"] + 30 and out["y"] == was["y"] + 10, (was, out))
    before = out
    out = line(at=[6, 6], by=[-40, -20])["after"]
    t.ok("its corner sizes it", out["width"] > before["width"] and now(film)["went"] == [], (before, out))

    small = sv.cmd({"do": "float", "action": "size", "args": [260]})
    at = line()["strip"]
    out = line(at=[at[0] + at[2] - 1, at[1] + 1], by=[-at[2] * 0.25, 0], hold=True)
    time.sleep(0.5)
    t.ok("at its smallest it seeks too", small["width"] == 260 and near(now(film)["at"], 30), (small, now(film)))
    left, low, broad, high = out["timeAt"]
    t.ok("the time inside the window and under the buttons",
         left >= 0 and left + broad <= 260 and low >= at[1] + at[3] and low + high < small["height"] / 2 - 25, out)
    line(release=True)

    sv.ev(film, "v.pause(); v.currentTime = 10; 1")
    time.sleep(0.4)
    line(near=True)
    time.sleep(0.4)
    says = line(step="up")["says"]
    t.ok("VoiceOver steps along it", abs(now(film)["at"] - 25) < 0.3 and says == "0:25 of 0:40", (says, now(film)))
    line(step="down")
    t.ok("and back", abs(now(film)["at"] - 10) < 0.3, now(film))
    sv.ev(film, "v.play(); 1")

    sv.cmd({"do": "float", "action": "size", "args": [440]})
    sv.cmd({"do": "float", "action": "minimize"})
    t.ok("tucked small, there is no line", line()["line"] is False, line())
    sv.cmd({"do": "float", "action": "minimize"})
    t.ok("back out, there is", until(lambda: line()["line"] is True, 3), line())

    line(at=[x + wide / 4, mid], by=[wide / 4, 0], hold=True)
    held = now(film)
    out = sv.cmd({"do": "float", "action": "lift"})
    t.ok("closed with the line in hand: it plays on in its tab",
         held["paused"] and not out["showing"] and until(lambda: not now(film)["paused"]), (held, out, now(film)))
    sv.sp("close", id=film)

    song = lift("song")
    was = line(near=True)
    line(at=[x + wide / 4, mid], by=[wide / 2, 0])
    time.sleep(0.5)
    t.ok("a song shown as its cover: the line works", was["line"] and near(now(song)["at"], 30) and not now(song)["paused"], (was, now(song)))
    sv.sp("close", id=song)

    live = lift("live")
    was = line(near=True)
    out = line(at=[x + wide / 2, mid], by=[25, 0])["after"]
    t.ok("a live stream: no line, and there the window moves", not was["line"] and out["x"] == was["x"] + 25 and now(live)["went"] == [], (was, out))
    sv.sp("close", id=live)


if __name__ == "__main__":
    try:
        main()
    finally:
        t.done()
        sv.finish()
    sys.exit(1 if t.failed else 0)
