#!/usr/bin/env python3
"""⌘S without the page's content jumping as it is laid out again.

Build first (`./build.sh`), then `python3 Tests/fold_settle.py`. A hidden
probe in a world of its own (split_view.py's harness); Bench "foldframes"
stages its window far off every screen and records, at every display frame
of two presses (away, then back), where the page's card is and where WebKit
has its layers.

⌘S lays the page out once at its new size and carries it so that its
middle stays in the card's. WebKit takes a frame or more to draw it at that
size, and until then shows what it drew at the old size from the page's top
corner. Before: that corner moved at once by half the change, so the old
drawing stood 128 points to one side — a fixed header cut off at both ends
while the rest slid, then the page's middle out to the right and snapping
back once WebKit caught up. On every site for a frame or two, on a page
busy at a resize for as long as it took.

The page here does 150 ms of work on every resize, and has a fixed header
as wide as the page. Its middle, wherever WebKit last drew it, is the
card's middle at every frame.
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
                "<script>addEventListener('resize',()=>{const t=performance.now();while(performance.now()-t<150){}})</script>"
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
        off = []
        for f in tr:
            header = min(f["bars"], key=lambda b: abs(b[3] - 56))
            off.append((f["t"], round(header[0] + header[2] / 2 - (f["slot"][0] + f["slot"][2] / 2), 1),
                        header[2], f.get("held", 0)))
        worst = max(off, key=lambda o: abs(o[1]))
        t.ok(f"{name}: the header's middle stays in the card's middle", abs(worst[1]) <= 1.5,
             [o for o in off if abs(o[1]) > 1.5][:6])
        drawn = {o[2] for o in off}
        t.ok(f"{name}: WebKit drew it at both sizes", len(drawn) >= 2, drawn)
        t.ok(f"{name}: let go once drawn", off[-1][3] == 0, off[-1])
finally:
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
