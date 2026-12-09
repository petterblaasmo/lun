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

Now the page is held at the larger of its two sizes while the column slides
(Browser.holdPage): laid out once as the slide starts going away, once as it
ends coming back, and still meanwhile, the card alone moving. The page here
does 40 ms of work on every resize and has a fixed header as wide as the
page: its far end is at or past the card's at every frame, the page is laid
out at no more than its two sizes a press, and the column moves on every
display frame.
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
                "<script>addEventListener('resize',()=>{const t=performance.now();while(performance.now()-t<40){}})</script>"
                "<body style='margin:0;font:16px -apple-system'>"
                "<header style='position:fixed;top:0;left:0;right:0;height:56px;background:#246'></header>"
                "<main style='max-width:600px;margin:70px auto 0'>" + rows + "</main>").encode()
        self.send_response(200); self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)

    def log_message(self, *a): pass


server = ThreadingHTTPServer(("127.0.0.1", 0), Busy)
threading.Thread(target=server.serve_forever, daemon=True).start()
BUSY = f"http://127.0.0.1:{server.server_port}/busy"
t = sv.T()

try:
    sv.setup(sidebar=True)
    subprocess.run(["defaults", "write", sv.SUITE, "layout.cards", "-bool", "true"])
    os.makedirs(sv.SUPPORT, exist_ok=True)
    json.dump({"tabs": [{"url": BUSY, "title": "busy"}], "active": 0}, open(f"{sv.SUPPORT}/session.json", "w"))
    sv.launch()
    sv.cmd({"do": "resize", "width": 1200, "height": 760, "steps": 1})
    time.sleep(2.5)
    sv.cmd({"do": "foldframes", "times": 2, "rest": 1.0})  # staged, warmed up
    a = sv.cmd({"do": "foldframes", "times": 2, "track": True, "span": 1.0, "rest": 1.2})
    t.ok("staged off every screen", a["frame"][0] <= -10000, a["frame"])
    for p in a["presses"]:
        name = "away" if not p["was"] else "back"
        tr = [f for f in p["track"] if "slot" in f and f.get("bars")]
        t.ok(f"{name}: the header found at every frame", len(tr) >= 60, len(tr))
        seen = []
        for f in tr:
            header = min(f["bars"], key=lambda b: abs(b[3] - 56))
            far = round(header[0] + header[2] - (f["slot"][0] + f["slot"][2]), 1)
            seen.append((f["t"], far, header[2], f.get("pinned", 0)))
        # Past the card's far edge, where the card cuts it, is as good as at it.
        off = [s for s in seen if s[1] < -1.5]
        t.ok(f"{name}: the header's far end stays at the card's", not off, off[:6])
        sizes = {f["pageSize"][0] for f in p["track"] if "pageSize" in f}
        t.ok(f"{name}: laid out at its two sizes alone, not at every frame", len(sizes) <= 2, sorted(sizes))
        t.ok(f"{name}: the page's width settles once", len(p["pageWidths"]) <= 2, p["pageWidths"])
        frame = 1000 / (a["hz"] or 60)
        t.ok(f"{name}: the column moves on every frame", p["p95"] <= frame + 1, (p["p95"], frame))
        t.ok(f"{name}: in its place once drawn", seen[-1][3] == 0, seen[-1])
finally:
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
