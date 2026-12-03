#!/usr/bin/env python3
"""A video's full screen from a window in macOS full screen (#708).

Build first (`./build.sh`), then `python3 Tests/fullscreen_in_window.py`.
A hidden probe, as Tests/fullscreen_in_place.py: its window can't go into
macOS full screen, so the bench says it is ("beside", FullScreenInPlace.
besideForTests) and WebKit's own full screen is gone into for real, with
Settings › Video › Full screen stays on this desktop off. What is checked:
a box, then a playing <video>, goes in and WebKit's window is not sent to a Space of its own,
may join the full-screen window's Space (fullScreenAuxiliary, still so once
WebKit has shown it), leaves the menu bar and the Dock alone, and Escape
brings the page home. Never out of the hidden app: with the switch off
and no window in full screen, WebKit would take a Space on the screen.
Whether macOS shows it in that Space is an eye's.
"""
import http.server
import sys
import threading
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import split_view as sv  # noqa: E402

sv.use("fullscreen-in-window")
t = sv.T()

PLAYER = open(HERE / "fullscreen_in_place.py").read().split('PLAYER = """', 1)[1].split('"""', 1)[0]
# A playing <video>, fed from a canvas so nothing is fetched, made full
# screen by a click on it, as a site's own player does.
VIDEO = """<!doctype html><title>video</title>
<style>html,body{margin:0}</style>
<video id=box width=320 height=180 muted autoplay playsinline></video><canvas id=c width=320 height=180 hidden></canvas>
<script>
const g = c.getContext('2d'); let n = 0;
setInterval(() => { g.fillStyle = `hsl(${n++ % 360} 60% 40%)`; g.fillRect(0, 0, 320, 180) }, 40);
box.srcObject = c.captureStream(25); box.play();
box.addEventListener('click', () => box.requestFullscreen());
</script>"""


class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        path = self.path.split("?")[0].strip("/")
        body = (VIDEO if path == "video" else PLAYER % path).encode()
        self.send_response(200); self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)

    def log_message(self, *a): pass


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
threading.Thread(target=server.serve_forever, daemon=True).start()
BASE = f"http://localhost:{server.server_port}"
IN, OUT = 2, 0


def full(tab, **more): return sv.cmd({"do": "fullscreen", "id": tab, **more})


def until(tab, state, within=6):
    end = time.time() + within
    while time.time() < end:
        now = full(tab)
        if now["state"] == state: return now
        time.sleep(0.05)
    return full(tab)


def through(path, element):
    """In and out of full screen on `path`, whose `element` takes it.
    False when it was not kept in place, so nothing more is tried."""
    tab = sv.sp("open", url=f"{BASE}/{path}")["resultID"]; time.sleep(0.6)
    sv.cmd({"do": "select", "id": tab}); sv.cmd({"do": "wait", "id": tab, "seconds": 10})
    end = time.time() + 5
    while time.time() < end:
        full(tab, stage=True); time.sleep(0.4)
        if sv.ev(tab, "document.visibilityState") == "visible": break
    before = full(tab, beside=True)
    t.ok(f"{path}: at rest in the browser's window", before["state"] == OUT and not before["lent"], before)

    time.sleep(0.3)
    sv.cmd({"do": "tap", "id": tab, "selector": "#box"})
    now = until(tab, IN)
    time.sleep(0.5)
    now = full(tab)
    kept = now["state"] == IN and now["inPlace"] and not now["macFullScreen"]
    t.ok("…in, the switch off: kept in place, never a Space of its own", kept, now)
    t.ok("…WebKit's window may join the full-screen window's Space", now["lent"] and now["auxiliary"], now)
    t.ok("…bare, as wide as the screen", now["bare"] and now["width"] == now["screenWidth"], now)
    t.ok("…the menu bar and the Dock left alone", not now["barsAway"], now)
    t.ok(f"…the page says its {element} is in",
         sv.ev(tab, "document.fullscreenElement && document.fullscreenElement.tagName") == element)

    sv.cmd({"do": "key", "id": tab, "text": "\x1b", "code": 53}); time.sleep(0.3)
    now = until(tab, OUT)
    t.ok("Escape: the page is back in the browser's window", now["state"] == OUT and not now["lent"] and not now["inPlace"], now)
    full(tab, beside=False)
    return kept


def run():
    sv.setup()
    sv.launch()
    if through("player", "DIV"):
        through("video", "VIDEO")


if __name__ == "__main__":
    try:
        run()
    finally:
        sv.finish()
        t.done()
    sys.exit(1 if t.failed else 0)
