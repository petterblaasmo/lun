#!/usr/bin/env python3
"""A force click on a link opens it in a peek (Peek.swift, ForcePeek), in a
hidden probe.

Build first (`./build.sh debug`), then `python3 Tests/force_click_peek.py`. It
uses the split suite's harness in a world of its own (force-peek): started
hidden, everything removed afterwards.

Bench `peek` with "force" presses the mouse on an element, tells WebKit what
AppKit's recognizer tells it while a finger presses harder, goes on 60 points
and lets go (BenchSeams.force). WebKit's hit test, the page's own say
(webkitmouseforcewillbegin), what is played and what the page makes of the
mouse after it are real. The recognizer feeling a finger, the trackpad's
click and the Mac's Force Click setting are not in it: those take a hand.

A link: a peek at its address, out of the link; the page stays, hears no
click, drags nothing and selects nothing. Text, a picture, a mail link and a
page that takes the press itself: as macOS has them. Before (0.7.0), and where
no peek can open, a link played macOS's link preview.
"""
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("force-peek")
t = sv.T()

PAGE = """<!doctype html><title>reading</title>
<style>body{font:18px/1.6 -apple-system;margin:40px}p,div{margin:0 0 24px}</style>
<p><span id=text>Plain words to look up, and nothing else on this line.</span></p>
<p><a id=link href="/linked?a=1#part">A link worth a look before going there</a></p>
<p><a id=blank target=_blank href="/blank">One for a new window</a></p>
<p><a id=framed href="/pictured"><img id=inlink width=120 height=60 src="/dot.svg"></a></p>
<p><img id=picture width=120 height=60 src="/dot.svg"></p>
<p><a id=mail href="mailto:ada@post.example">Write to Ada</a></p>
<div id=own><a id=taken href="/taken">The page does something else with force</a></div>
<iframe id=frame src="/inner" width=500 height=80 style="border:0"></iframe>
<script>
heard = [];
for (const kind of ['mousedown', 'mouseup', 'click', 'dragstart'])
  addEventListener(kind, e => heard.push(kind), true);
own.addEventListener('webkitmouseforcewillbegin', e => { e.preventDefault(); heard.push('own'); });
</script>"""
asked = []


class Site(BaseHTTPRequestHandler):
    def do_GET(self):
        asked.append(self.path)
        kind = "text/html"
        if self.path == "/": body = PAGE
        elif self.path == "/dot.svg":
            body, kind = "<svg xmlns='http://www.w3.org/2000/svg' width='120' height='60'><rect width='120' height='60' fill='#468'/></svg>", "image/svg+xml"
        elif self.path == "/inner": body = "<!doctype html><body style='margin:0'><a href='/framed' style='display:block;height:80px'>In a frame</a>"
        else: body = f"<!doctype html><title>{self.path}</title><p><a id=on href='/further'>Further on</a>"
        body = body.encode()
        self.send_response(200); self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)

    def log_message(self, *a): pass


site = ThreadingHTTPServer(("127.0.0.1", 0), Site)
threading.Thread(target=site.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{site.server_port}"


def probe(): return sv.cmd({"do": "probe"})


def until(check, seconds=5):
    for _ in range(int(seconds * 10)):
        if check(): return True
        time.sleep(0.1)
    return False


def force(selector):
    """The force click, what it played, and the page and the peek after it."""
    sv.ev(tab, "heard = []; getSelection().removeAllRanges(); 1")
    did = sv.cmd({"do": "peek", "force": selector})
    time.sleep(0.6)
    did["heard"] = sv.ev(tab, "heard.join(' ')")
    did["selected"] = sv.ev(tab, "String(getSelection())")
    did["page"] = sv.ev(tab, "location.pathname + location.hash")
    did["peek"] = probe()["peek"]
    return did


def near(a, b): return len(a) == len(b) == 2 and all(abs(x - y) <= 1 for x, y in zip(a, b))
def ours(did): return did["plays"].endswith("ForcePeek")


try:
    sv.setup(); sv.launch()
    tab = sv.sp("open", url=f"{BASE}/")["resultID"]
    t.ok("the page is up", until(lambda: sv.ev(tab, "document.title + document.readyState") == "readingcomplete", 15))
    tabs = len(sv.cmd({"do": "tabs"})["tabs"])

    for name, selector, path in [("a link", "#link", "/linked?a=1#part"), ("a link for a new window", "#blank", "/blank"),
                                 ("a linked picture", "#inlink", "/pictured"), ("a link in a frame", "#frame", "/framed")]:
        did = force(selector)
        t.ok(f"{name}: a peek at it", ours(did) and did["peek"] == BASE + path, did)
        t.ok(f"{name}: out of the link", near(did["origin"], did["at"]), did)
        t.ok(f"{name}: not followed as well", did["page"] == "/" and "click" not in did["heard"], did)
        t.ok(f"{name}: nothing dragged or selected", "dragstart" not in did["heard"] and did["selected"] == "", did)
        t.ok(f"{name}: no tab for it", len(sv.cmd({"do": "tabs"})["tabs"]) == tabs)
        wanted = path.split("#")[0]
        t.ok(f"{name}: fetched once", until(lambda: wanted in asked) and asked.count(wanted) == 1, asked)
        if selector != "#link":
            sv.cmd({"do": "peek", "url": "close"}); time.sleep(0.4)
            continue
        # Within a peek a Shift-click opens none, and this neither: what any
        # link played in 0.7.0.
        until(lambda: sv.cmd({"do": "peek", "js": "document.links.length"}).get("value") == 1)
        did = sv.cmd({"do": "peek", "force": "#on", "inside": True}); time.sleep(0.6)
        t.ok("within a peek: macOS's link preview", did["plays"] == "QLPreviewMenuItem", did)
        t.ok("within a peek: the same peek", probe()["peek"] == BASE + path, probe()["peek"])
        # Beside its panel, on the page underneath: put away, no other opened.
        did = force("#blank")
        t.ok("beside a peek: put away, and no other", did["plays"] == "" and did["peek"] == "", did)

    for name, selector in [("text", "#text"), ("a picture", "#picture"), ("a mail link", "#mail"), ("a page's own", "#taken")]:
        did = force(selector)
        t.ok(f"{name}: no peek", not ours(did) and did["peek"] == "", did)
        t.ok(f"{name}: the page stays", did["page"] == "/", did)
        if selector == "#taken": t.ok("a page's own: the page was asked", "own" in did["heard"], did)
        if selector == "#text": t.ok("text: macOS has something to play", did["plays"] != "", did)

    # Pressed as usual, right after: the link goes, so the above says something.
    sv.cmd({"do": "tap", "id": tab, "selector": "#link"})
    t.ok("a plain click still follows the link", until(lambda: sv.ev(tab, "location.pathname") == "/linked"), sv.ev(tab, "location.href"))
finally:
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
