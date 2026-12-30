#!/usr/bin/env python3
"""The empty part of a site's own header moves the window, in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/drag_by_site_header.py`.
With no bar of Lun's above the page, a drag that starts on the empty part of
a header pinned along its top moves the window (HeaderDrag, #1949). There is
no switch for it, so most of this is what must stay the page's: whatever is
in the header, a header that isn't pinned, and a page that drags something of
its own from there, in each of the ways pages do it.

Each made-up page is pressed 45 points down, under the 32 AppKit takes as
title bar, and dragged 60 points to the side, 20 ms a step. The events go to
the page's own view: nothing is shown and the real mouse is left alone. On a
test run the window is put where the drag got to, as the system's own window
drag follows the real pointer.
"""
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("site-header")

BAR = "left:0;width:100%;height:60px;background:#dde"
FIXED = f"position:fixed;top:0;{BAR}"
AT = "position:absolute;left:560px;top:20px;width:80px;height:40px"


def header(inside="", style=FIXED, more="", attrs=""):
    return f"<header id=h {attrs} style='{style}'>{inside}</header>{more}<div style='height:4000px'></div>"


def script(js):
    return f"<script>{js}</script>"


# A page's own drag: something follows the pointer while the button is down.
DRAG = "var on = false; document.addEventListener('mousedown', function () { on = true; });" \
       "document.addEventListener('mouseup', function () { on = false; });"
BOX = "<div id=box style='position:absolute;top:300px;width:40px;height:40px;background:red'></div>"

# name: (page, whether the window moves, what is done to the page first)
PAGES = {
    "pinned header": (header(), True),
    "words beside the ground and under the header": (
        header("<span style='position:absolute;left:400px;top:20px'>Words</span><span style='position:absolute;left:760px;top:20px'>More</span>",
               more="<p style='margin-top:70px'>" + "Words to select. " * 200), True),
    "YouTube's, pinned by a holder with no height": (
        "<div style='position:fixed;top:0;width:100%;height:0'><div id=h style='height:56px;background:#dde'>"
        "<div style='display:flex;justify-content:space-between;height:56px'><button>Menu</button><input><button>You</button></div>"
        "</div></div><div style='height:4000px'></div>", True),
    "sticky header at the top": (header(style=f"position:sticky;top:0;{BAR}"), True),
    "sticky header, stuck": ("<div style='height:300px'></div>" + header(style=f"position:sticky;top:0;{BAR}"), True, "scrollTo(0, 900)"),
    "a clock ticking elsewhere in the page": (
        header(more="<p id=clock>0</p>" + script("setInterval(function () { clock.textContent = Date.now(); clock.className = 't' + Date.now(); }, 5)")), True),
    "a page that only listens": (header(more=script(DRAG + "var n = 0; document.addEventListener('mousemove', function () { n++; });")), True),

    "sticky header, not stuck yet": ("<div style='height:30px'></div>" + header(style=f"position:sticky;top:0;{BAR}"), False),
    "sticky header, only stuck above the edge": (header(style=f"position:sticky;top:-40px;{BAR}"), False),
    "header that scrolls away": (header(style=f"position:absolute;top:0;{BAR}"), False),
    "a panel, too tall for a header": (header(style="position:fixed;top:0;left:0;width:100%;height:400px"), False),
    "a card, too narrow for a header": (header(style="position:fixed;top:0;right:0;width:70%;height:60px"), False),
    "a pinned list that scrolls": (
        "<div style='position:fixed;inset:0;overflow-y:auto'><div style='height:60px;background:#dde'></div><div style='height:4000px'></div></div>", False),

    "search field": (header(f"<input style='{AT}'>"), False),
    "button": (header(f"<button style='{AT}'></button>"), False),
    "link": (header(f"<a href='#' style='{AT}'></a>"), False),
    "text": (header(f"<span style='{AT}'>Some words here</span>"), False),
    "just before the words": (header("<span style='position:absolute;left:600px;top:35px'>Some words here</span>"), False),
    "well before the words": (header("<span style='position:absolute;left:640px;top:35px'>Some words here</span>"), True),
    "text that can't be selected": (header(f"<span style='{AT};-webkit-user-select:none'>Some words here</span>"), False),
    "a hand for a pointer": (header(f"<div style='{AT};cursor:pointer'></div>"), False),
    "a grabbing hand": (header(f"<div style='{AT};cursor:grab'></div>"), False),
    "picture": (header(f"<img style='{AT}' src='data:image/gif;base64,R0lGODlhAQABAAAAACw='>"), False),
    "slider": (header(f"<div role=slider style='{AT}'></div>"), False),
    "tab strip": (header(f"<div role=tablist style='{AT}'></div>"), False),
    "something the keyboard reaches": (header(f"<div tabindex=0 style='{AT}'></div>"), False),
    "something draggable": (header(f"<div draggable=true style='{AT}'></div>"), False),
    "touch-action none": (header(f"<div style='{AT};touch-action:none'></div>"), False),
    "canvas in the header": (header(f"<canvas style='{AT}'></canvas>"), False),
    "map under the header": ("<canvas style='position:fixed;inset:0;width:100%;height:100%'></canvas>" + header(style=FIXED + "8"), False),
    "frame": (header(f"<iframe style='{AT}'></iframe>"), False),
    "a row that scrolls sideways": (header("<div style='overflow-x:auto;height:60px'><div style='width:4000px;height:50px'></div></div>"), False),
    "editable page": (header(attrs="contenteditable"), False),
    "a button in a shadow root": (
        header(more=script("h.attachShadow({mode:'open'}).innerHTML = \"<button style='position:absolute;left:560px;top:20px;width:80px;height:40px'></button>\"")), False),

    "mousedown prevented": (header(more=script("document.addEventListener('mousedown', function (e) { e.preventDefault(); })")), False),
    "pointerdown prevented": (header(more=script("document.addEventListener('pointerdown', function (e) { e.preventDefault(); })")), False),
    "press stopped on its way": (header(more=script("h.addEventListener('mousedown', function (e) { e.stopPropagation(); })")), False),
    "moves prevented": (header(more=script("window.addEventListener('mousemove', function (e) { e.preventDefault(); })")), False),
    "pointer captured": (header(more=script("h.addEventListener('pointerdown', function (e) { h.setPointerCapture(e.pointerId); })")), False),
    "own drag, listened for on the document": (
        header(more=BOX + script(DRAG + "document.addEventListener('mousemove', function (e) { if (on) box.style.left = e.clientX + 'px'; })")), False),
    "own drag, listeners put on at the press": (
        header(more=BOX + script("document.addEventListener('mousedown', function () { window.addEventListener('mousemove', function (e) { box.style.left = e.clientX + 'px'; }); })")), False),
    "own drag of the header, in the next frame": (
        header(more=script(DRAG + "document.addEventListener('mousemove', function (e) { if (on) requestAnimationFrame(function () { h.style.left = e.clientX - 600 + 'px'; }); })")), False),
    "own drag, a rubber band put in the page later": (
        header(more=script(DRAG + "document.addEventListener('mousemove', function () { if (on) setTimeout(function () { document.body.append(document.createElement('i')); }, 0); })")), False),
    "own drag, scrolling something": (
        header(more="<div id=row style='overflow:hidden;width:300px'><div style='width:4000px;height:40px'></div></div>"
               + script(DRAG + "document.addEventListener('mousemove', function (e) { if (on) row.scrollLeft = e.clientX - 500; })")), False),
}

HEARD = script("var heard = []; ['pointerdown','mousedown','pointerup','mouseup','click'].forEach(function (n) {"
               "addEventListener(n, function (e) { heard.push(n === 'click' ? n + ' ' + (e.target.id || e.target.localName) : n); if (n === 'mousedown') window.late = performance.now() - e.timeStamp; }, true); })")


# Where the window stands: hidden, or far off every screen once staged.
HOME = [60, 80]


def stage():
    """The window drawn as if seen, far off every screen: a hidden page draws no frames."""
    sv.cmd({"do": "fullscreen", "stage": True})
    HOME[:] = [-20000, -22000]


class Site(BaseHTTPRequestHandler):
    def do_GET(self):
        n = self.path.strip("/")
        page = list(PAGES.values())[int(n)][0] if n.isdigit() else ""
        body = f"<!doctype html><title>{n}</title><style>body{{margin:0}}</style>{HEARD}{page}".encode()
        self.send_response(200); self.send_header("Content-Type", "text/html"); self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)

    def log_message(self, *a): pass


def origin(place=False):
    act = {"action": "frame", "n": 1, "frame": [*HOME, 1200, 800]} if place else {}
    return sv.cmd({"do": "windows", **act})["windows"][0]["frame"]


def drag(x, y=45, by=60, clicks=1):
    """Whether the window went along with a drag from (x, y)."""
    before = origin(place=True)
    steps = [[x + by * i / 15, y] for i in range(16)]
    sv.sp("mouse", points=[*steps, steps[-1]], to="view", clicks=clicks)
    return origin() != before


def left_edge():
    for x in range(0, 900, 4):
        if sv.cmd({"do": "hit", "x": x, "y": 300})["view"].startswith("PageView"): return x


def main():
    t = sv.T()
    site = ThreadingHTTPServer(("127.0.0.1", 0), Site)
    threading.Thread(target=site.serve_forever, daemon=True).start()
    base = f"http://127.0.0.1:{site.server_port}"
    try:
        sv.setup(sidebar=True); sv.launch()
        origin(place=True)
        tab = sv.cmd({"do": "split", "action": "open", "url": f"{base}/0"})["resultID"]
        sv.cmd({"do": "select", "id": tab}); sv.cmd({"do": "wait", "id": tab, "seconds": 10})
        stage()
        sv.ev(tab, "window.n = 0; (function f() { n++; requestAnimationFrame(f); })(); 1"); time.sleep(0.5)
        t.ok("the page draws its frames", sv.ev(tab, "n") > 10, sv.ev(tab, "n"))
        left = left_edge()
        t.ok("the page is beside the column, up to the window's top", left is not None, left)
        for n, (name, case) in enumerate(PAGES.items()):
            sv.cmd({"do": "go", "id": tab, "url": f"{base}/{n}"}); sv.cmd({"do": "wait", "id": tab, "seconds": 10})
            time.sleep(0.3)
            if len(case) > 2: sv.ev(tab, case[2] + "; 1"); time.sleep(0.3)
            sv.ev(tab, "heard.length = 0; 1")
            moved = drag(left + 590)
            heard = sv.ev(tab, "heard")
            t.ok(f"{name}: {'the window moves' if case[1] else 'the drag is the page’s'}", moved is case[1], (moved, heard))
            # Taken over or not, the page is left with nothing held down.
            if name != "frame":
                t.ok(f"{name}: the page has its press and its release",
                     heard and heard[0] == "pointerdown" and heard.count("pointerup") == 1
                     and heard.count("mouseup") == heard.count("mousedown"), heard)
            if case[1]:
                picked = sv.ev(tab, "String(getSelection())")
                t.ok(f"{name}: and nothing selected", picked == "", picked)
                # As after any press let go elsewhere, the page as a whole may hear one.
                t.ok(f"{name}: and no click on its header", heard[4:] in ([], ["click html"]), heard)

        sv.cmd({"do": "go", "id": tab, "url": f"{base}/0"}); sv.cmd({"do": "wait", "id": tab, "seconds": 10}); time.sleep(0.3)
        sv.ev(tab, "heard.length = 0; 1")
        t.ok("a shaky click on the ground doesn't move the window", not drag(left + 590, by=2))
        heard = sv.ev(tab, "heard")
        t.ok("a shaky click on the ground is the page's", heard == ["pointerdown", "mousedown", "pointerup", "mouseup", "click h"], heard)
        t.ok("nor does a double-click's drag", not drag(left + 590, clicks=2))
        t.ok("nor one from below the header", not drag(left + 590, y=120))
        t.ok("after them, a drag on it still does", drag(left + 590))
        gone = sv.cmd({"do": "eval", "id": tab, "js": "typeof window.lunHeader", "search": True}).get("value")
        t.ok("nothing of the watch is left in the page", gone == "undefined", gone)

        other = sv.cmd({"do": "split", "action": "open", "url": f"{base}/0"})["resultID"]; time.sleep(0.7)
        sv.sp("pair", id=other, **{"with": tab}, side="right"); time.sleep(0.5)
        t.ok("a pane of a Split View doesn't move the window", not drag(left + 200))
        sv.quit()
        HOME[:] = [60, 80]

        # Lun's own bar above the page: that is what moves the window.
        sv.setup(sidebar=True)
        subprocess.run(["defaults", "write", sv.SUITE, "address.place", "-string", "page"])
        sv.launch()
        origin(place=True)
        tab = sv.cmd({"do": "split", "action": "open", "url": f"{base}/0"})["resultID"]
        sv.cmd({"do": "select", "id": tab}); sv.cmd({"do": "wait", "id": tab, "seconds": 10}); time.sleep(0.3)
        t.ok("Lun's own bar lies above the page", not sv.cmd({"do": "hit", "x": left + 590, "y": 30})["view"].startswith("PageView"))
        t.ok("under Lun's own bar, the header is the page's", not drag(left + 590, y=80))
    finally:
        t.done(); sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
