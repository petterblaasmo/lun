#!/usr/bin/env python3
"""A video's full screen kept on the desktop it was asked from (issue 240).

Build first (`./build.sh`), then `python3 Tests/fullscreen_in_place.py`.
A hidden probe in a world of its own (split_view.py's harness), and the
only one that goes into WebKit's own full screen for real: with Settings ›
Video › Full screen stays on this desktop on, WebKit's window is never
sent to a Space, so nothing leaves the hidden app and nothing is seen. The
browser's window is staged off every screen first (Bench "fullscreen",
FoldFrames.stage): WebKit refuses the screen to a page nobody could see.

A local page stands in for a player: a box that asks for the screen on a
click, a button inside it that leaves, and the same player in a frame from
another origin. The clicks are the bench's `tap`, real mouse events. What
is checked: the page goes in (`:fullscreen`, the promise, the viewport),
WebKit's window is not in macOS full screen and has no title bar, the menu
bar and Dock are asked away and given back, every window of the app's
stays where it was, Escape, the page's own button, ⌃Tab and ⌘W leave,
Space and the arrows reach the page, a page that asks without a click is
refused, a framed player goes in and out, and a tab closed, a page sent
elsewhere or the app quit while in it leave nothing behind.

With the switch off nothing is run here: that is WebKit's own full screen,
which takes a Space on the screen in front of you (FullScreenInPlaceTests
holds that nothing of this runs then). How it looks, on YouTube and beside
a camera housing, is an eye's.
"""
import http.server
import json
import subprocess
import sys
import threading
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("fullscreen-in-place")
t = sv.T()

PLAYER = """<!doctype html><title>%s</title>
<style>html,body{margin:0;height:100%%} #box{width:320px;height:180px;background:#246}
#box:fullscreen{background:#000} #out{margin:20px}</style>
<div id=box><button id=out>Leave</button></div>
<script>
window.log = []; window.asked = 'never';
function ask() {
  box.requestFullscreen().then(() => { asked = 'in' }, e => { asked = 'refused'; parent !== window && parent.postMessage('refused: ' + e, '*'); });
}
box.addEventListener('click', e => { if (e.target === box) ask(); });
out.addEventListener('click', () => document.exitFullscreen());
document.addEventListener('keydown', e => log.push(e.key), true);
document.addEventListener('fullscreenchange', () => parent !== window && parent.postMessage(!!document.fullscreenElement, '*'));
if (location.search === '?unasked') setTimeout(ask, 300);
if (parent !== window) parent.postMessage('loaded', '*');
</script>"""

OUTER = """<!doctype html><title>outer</title>
<style>html,body{margin:0} iframe{display:block;border:0;width:320px;height:180px}</style>
<iframe id=f allowfullscreen src="http://127.0.0.1:%d/player"></iframe>
<script>window.heard = []; addEventListener('message', e => heard.push(e.data));</script>"""


class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        path = self.path.split("?")[0]
        body = (OUTER % self.server.server_port if path == "/outer" else PLAYER % path.strip("/")).encode()
        self.send_response(200); self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)

    def log_message(self, *a): pass


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
threading.Thread(target=server.serve_forever, daemon=True).start()
BASE = f"http://localhost:{server.server_port}"

IN, OUT = 2, 0


def full(tab): return sv.cmd({"do": "fullscreen", "id": tab})


def until(tab, state, within=6):
    """The page's full screen as WebKit has it, once it is `state`."""
    end = time.time() + within
    while time.time() < end:
        now = full(tab)
        if now["state"] == state: return now
        time.sleep(0.05)
    return full(tab)


def page(tab, js): return json.loads(sv.ev(tab, f"JSON.stringify({js})"))


def opened(path):
    """A tab in front, its window off every screen and its page seen as far
    as WebKit knows: a page nobody could see is refused the screen."""
    tab = sv.sp("open", url=f"{BASE}/{path}")["resultID"]; time.sleep(0.6)
    sv.cmd({"do": "select", "id": tab}); sv.cmd({"do": "wait", "id": tab, "seconds": 10})
    end = time.time() + 5
    while time.time() < end:
        sv.cmd({"do": "fullscreen", "id": tab, "stage": True}); time.sleep(0.4)
        if sv.ev(tab, "document.visibilityState") == "visible": break
    return tab


def go_in(tab, name, selector="#box"):
    # A page just come home is hidden for an instant, as WebKit brings it
    # back, and a hidden page is refused the screen (0.1 s later it isn't).
    time.sleep(0.3)
    sv.cmd({"do": "tap", "id": tab, "selector": selector})
    now = until(tab, IN)
    t.ok(f"{name}: in, on this desktop", now["state"] == IN and now["inPlace"] and not now["macFullScreen"], now)
    return now


def windows():
    """The app's own windows on screen, WebKit's full-screen ones aside."""
    return sorted((w["kind"], w["frame"]) for w in sv.cmd({"do": "probe"})["windows"]
                  if w["visible"] and "FullScreen" not in w["kind"])


def gone(name, tab=None):
    """Nothing left of a full screen: the bars back, no window over the screen."""
    now = full(tab) if tab else sv.cmd({"do": "fullscreen"})
    t.ok(f"{name}: no window is left over the screen", not now["inPlace"], now)
    t.ok(f"{name}: the menu bar and Dock are given back", not now["barsAway"], now)
    return now


def press(code, chars, mods):
    sv.cmd({"do": "press", "code": code, "chars": chars, "mods": mods, "window": "page", "letgo": True}); time.sleep(0.6)


def key(tab, code, text=""):
    sv.cmd({"do": "key", "id": tab, "text": text, "code": code}); time.sleep(0.3)


def run():
    sv.setup()
    subprocess.run(["defaults", "write", sv.SUITE, "fullscreen.inPlace", "-bool", "true"])
    sv.launch()
    home = [w["frame"][2:] for w in sv.cmd({"do": "probe"})["windows"] if w["kind"] == "AppKitWindow"]
    opened("other")
    tab = opened("player")
    t.ok("the page counts as seen", sv.ev(tab, "document.visibilityState") == "visible", sv.ev(tab, "document.visibilityState"))
    before = full(tab)
    rest = windows()
    t.ok("at rest: the page is in the browser's window", before["state"] == OUT and not before["lent"] and not before["inPlace"], before)

    # In by a click on the player.
    now = go_in(tab, "a click")
    t.ok("…in a window of WebKit's", now["lent"], now)
    t.ok("…with no title bar, as wide as the screen", now["bare"] and now["fills"] and now["width"] == now["screenWidth"], now)
    t.ok("…the menu bar and Dock asked away", now["barsAway"], now)
    t.ok("…the browser's chrome stepped aside, the keys the page's", now["immersed"] and now["first"], now)
    time.sleep(0.4)
    seen = page(tab, "{el: document.fullscreenElement && document.fullscreenElement.id, css: box.matches(':fullscreen'), "
                     "asked: asked, wide: innerWidth}")
    t.ok("…the page's own word for it: fullscreenElement, :fullscreen, the promise",
         seen["el"] == "box" and seen["css"] and seen["asked"] == "in", seen)
    t.ok("…its viewport the screen's width", seen["wide"] == now["width"], (seen, now))

    # Space and the arrows are the page's.
    sv.ev(tab, "window.log = [], 1")
    key(tab, 49, " "); key(tab, 124, "\uf703"); key(tab, 123, "\uf702")
    keys = page(tab, "log")
    t.ok("Space and ← → reach the page", keys == [" ", "ArrowRight", "ArrowLeft"], keys)
    t.ok("…and it stays in full screen", full(tab)["state"] == IN)

    # Out by Escape: everything as it was.
    key(tab, 53, "\x1b")
    now = until(tab, OUT)
    t.ok("Escape: the page is back in the browser's window", now["state"] == OUT and not now["lent"] and not now["immersed"], now)
    gone("Escape", tab)
    time.sleep(0.6)
    t.ok("…every window where it was", windows() == rest, (windows(), rest))
    seen = page(tab, "{el: document.fullscreenElement, css: box.matches(':fullscreen'), wide: innerWidth}")
    t.ok("…and the page says so", seen["el"] is None and not seen["css"], seen)
    t.ok("…the keys still the page's", full(tab)["first"], full(tab))

    # In again, out by the page's own button.
    go_in(tab, "again")
    sv.cmd({"do": "tap", "id": tab, "selector": "#out"})
    now = until(tab, OUT)
    t.ok("the page's own button leaves", now["state"] == OUT and not now["lent"], now)
    gone("the page's button", tab)

    # ⌃Tab on the video leaves it and goes to the next tab, as it did (#1042).
    go_in(tab, "before ⌃Tab")
    press(48, "\t", ["ctrl"])
    now = until(tab, OUT)
    t.ok("⌃Tab leaves full screen", now["state"] == OUT, now)
    gone("⌃Tab", tab)
    t.ok("…and another tab is in front", not full(tab)["front"], full(tab))
    sv.cmd({"do": "select", "id": tab}); time.sleep(0.6)

    # ⌘W on the video.
    go_in(tab, "before ⌘W")
    press(13, "w", ["cmd"])
    time.sleep(1.0)
    gone("⌘W")
    tabs = [x["id"] for x in sv.cmd({"do": "tabs"})["tabs"]]
    print("     ⌘W on the video:", "closed its tab" if tab not in tabs else "left full screen, the tab kept")
    if tab not in tabs: tab = opened("player")
    else: t.ok("…the page out of full screen", until(tab, OUT)["state"] == OUT)

    # A page that asks with no click behind it is refused, as ever.
    unasked = opened("player?unasked"); time.sleep(1.2)
    seen = page(unasked, "{asked: asked}")
    now = full(unasked)
    t.ok("asked with no click: refused, nothing over the screen", seen["asked"] == "refused" and now["state"] == OUT and not now["inPlace"], (seen, now))

    # A player in a frame from another site.
    outer = opened("outer"); time.sleep(0.6)
    now = go_in(outer, "a framed player", "#f")
    if now["state"] != IN: print("     the frame:", page(outer, "{heard: heard, src: f.src, w: f.offsetWidth}"))
    time.sleep(0.4)
    seen = page(outer, "{el: document.fullscreenElement && document.fullscreenElement.id, css: f.matches(':fullscreen'), heard: heard.filter(x => x === !!x)}")
    t.ok("…the frame is the page's fullscreenElement, and the player heard it", seen["el"] == "f" and seen["css"] and seen["heard"] == [True], seen)
    key(outer, 53, "\x1b")
    now = until(outer, OUT)
    time.sleep(0.4)
    seen = page(outer, "{el: document.fullscreenElement, heard: heard.filter(x => x === !!x)}")
    t.ok("…and out by Escape", now["state"] == OUT and seen["el"] is None and seen["heard"] == [True, False], (now, seen))
    gone("a framed player", outer)

    # The page sent elsewhere while in it.
    sv.cmd({"do": "select", "id": tab}); time.sleep(0.6)
    go_in(tab, "before being sent elsewhere")
    sv.cmd({"do": "go", "id": tab, "url": f"{BASE}/elsewhere"})
    now = until(tab, OUT)
    t.ok("sent elsewhere: out of full screen", now["state"] == OUT and not now["lent"], now)
    gone("sent elsewhere", tab)
    sv.cmd({"do": "go", "id": tab, "url": f"{BASE}/player"}); sv.cmd({"do": "wait", "id": tab, "seconds": 10}); time.sleep(0.8)

    # The tab closed while in it.
    go_in(tab, "before its tab closes")
    sv.sp("close", id=tab); time.sleep(1.0)
    gone("the tab closed")
    t.ok("…every window where it was", windows() == rest, (windows(), rest))

    # The app quit while in it, and opened again: nothing of it is kept.
    tab = opened("player")
    go_in(tab, "before quitting")
    sv.cmd({"do": "quit"})
    end = time.time() + 8
    while sv.pids() and time.time() < end: time.sleep(0.2)
    t.ok("quit while in it: the app goes", not sv.pids(), sv.pids())
    sv.launch()
    again = [w["frame"][2:] for w in sv.cmd({"do": "probe"})["windows"] if w["kind"] == "AppKitWindow"]
    t.ok("…and comes back with its window the size it was", again == home, (again, home))
    gone("quit while in it")

if __name__ == "__main__":
    try:
        run()
    finally:
        sv.finish()
        t.done()
    sys.exit(1 if t.failed else 0)
