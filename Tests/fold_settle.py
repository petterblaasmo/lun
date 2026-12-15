#!/usr/bin/env python3
"""⌘S with a site's header going with the card, its ends where they belong.

Build first (`./build.sh`), then `python3 Tests/fold_settle.py`. A hidden
probe in a world of its own (split_view.py's harness); Bench "foldframes"
stages its window far off every screen and records, at every display frame
of two presses (away, then back), where the page's card is and where WebKit
has its layers.

Before: ⌘S laid the page out once, at its new size, and carried it in the
card's middle. What was in the page's middle slid with the card, but a
header as wide as the page had its ends, a logo and its links, off the
card while the column slid, 128 points each side, and snapped into place
as it stopped: a whole slide late coming back, on every site.

Then the page was laid out again at every frame, WebKit a frame or two
behind with its last drawing kept against the card's far edge
(PinnedDrawing). On a heavy page WebKit fell 10 to 20 frames behind: the
column skipped frames and the page was cut on one side and snapped.

Then the page was held at the larger of its two sizes and only the card
moved: smooth, but the page took no part in the slide.

Now the page goes with the column (PageRide). One that draws in time is laid
out again and again on the way; one that doesn't is carried along at the
size it has, and laid out once. The page here does 120 ms of work on every
resize, or none, and has a fixed header as wide as the page. Either way the
column moves on every display frame and the page's near edge stays with it,
and on the quick page the header's far end stays at the card's.
"""
import os, sys, time, json, threading
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402
import subprocess
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler

sv.use("fold-settle")


class Busy(BaseHTTPRequestHandler):
    def do_GET(self):
        rows = "".join(f"<p style='margin:0;padding:8px'>Line {i}</p>" for i in range(150))
        body = ("<!doctype html><meta charset=utf-8><title>busy</title>"
                "<script>addEventListener('resize',()=>{const t=performance.now();while(performance.now()-t<WORK){}})</script>"
                "<body style='margin:0;font:16px -apple-system'>"
                "<header style='position:fixed;top:0;left:0;right:0;height:56px;background:#246'></header>"
                "<main style='max-width:600px;margin:70px auto 0'>" + rows + "</main>")
        body = body.replace("WORK", "120" if self.path == "/busy" else "0").encode()
        self.send_response(200); self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)

    def log_message(self, *a): pass


server = ThreadingHTTPServer(("127.0.0.1", 0), Busy)
threading.Thread(target=server.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{server.server_port}"
t = sv.T()


def run(page):
    busy = page == "busy"
    sv.setup(sidebar=True)
    subprocess.run(["defaults", "write", sv.SUITE, "layout.cards", "-bool", "true"])
    os.makedirs(sv.SUPPORT, exist_ok=True)
    json.dump({"tabs": [{"url": f"{BASE}/{page}", "title": page}], "active": 0}, open(f"{sv.SUPPORT}/session.json", "w"))
    sv.launch()
    sv.cmd({"do": "resize", "width": 1200, "height": 760, "steps": 1})
    time.sleep(2.5)
    sv.cmd({"do": "foldframes", "times": 2, "rest": 1.0})  # staged, warmed up
    a = sv.cmd({"do": "foldframes", "times": 2, "track": True, "span": 1.0, "rest": 1.2})
    t.ok(f"{page}: staged off every screen", a["frame"][0] <= -10000, a["frame"])
    for p in a["presses"]:
        name = f"{page}, " + ("away" if not p["was"] else "back")
        tr = [f for f in p["track"] if "slot" in f and f.get("bars")]
        t.ok(f"{name}: the header found at every frame", len(tr) >= 60, len(tr))
        seen = []
        for f in tr:
            header = min(f["bars"], key=lambda b: abs(b[3] - 56))
            near = round(header[0] - f["slot"][0], 1)
            far = round(header[0] + header[2] - (f["slot"][0] + f["slot"][2]), 1)
            seen.append((f["t"], near, far, header[2]))
        # Growing, a page that keeps up is asked for a size ahead, the rest
        # of it under the column (PageRide.lead): 60 to 100 points at most,
        # where one held still is the column's whole width under it.
        # Narrowing, a late one trails by up to 94 (PageRide.trail).
        off = [s for s in seen if abs(s[1]) > (95 if p["was"] else 70 if busy else 110)]
        t.ok(f"{name}: the page moves with the column", not off, off[:6])
        if not busy:
            off = [s for s in seen if abs(s[2]) > 3]
            t.ok(f"{name}: the header's far end stays at the card's", len(off) <= 2, off[:6])
            short = [s for s in seen if s[2] < -3]
            t.ok(f"{name}: nothing bare at the card's far edge", not short, short[:6])
        sizes = p["pageWidths"]
        t.ok(f"{name}: " + ("laid out once or twice, not at every frame" if busy else "laid out as the column goes"),
             len(sizes) <= 3 if busy else len(sizes) >= 8, sizes)
        frame = 1000 / (a["hz"] or 60)
        t.ok(f"{name}: the column moves on every frame", p["p95"] <= frame + 1 and p["tickP95"] <= frame + 1,
             (p["p95"], p["tickP95"], frame))
        t.ok(f"{name}: in its place once drawn", abs(seen[-1][1]) < 1 and abs(seen[-1][2]) < 1, seen[-1])


try:
    run("quick")
    sv.quit()
    run("busy")
finally:
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
