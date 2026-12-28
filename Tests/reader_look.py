#!/usr/bin/env python3
"""What an article wears in Reading Mode, in a hidden probe of the real app.

Build first (`./build.sh debug`), then `python3 Tests/reader_look.py`. Uses
the split suite's harness: started hidden, no window made or shown,
everything removed afterwards.

- the site card's row says Reading Mode, and Leave Reading Mode once it is on;
- the size, the letters and the ground change the article on screen without
  loading it again and without losing the place in it;
- the next article, and one in the next launch, wear the same;
- a page with no article says so, and stays as it was.

LUN_PICTURES=<folder> keeps the site card with its row, off and on, and the
choices the corner's button opens, in a light and a dark window.
"""
import os
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("reader-look")
t = sv.T()
hits = []
PICTURES = os.environ.get("LUN_PICTURES")
TEXT = "".join(f"<p id=p{i}>Paragraph {i}. " + "The fjord was still that morning, and the ferry came in late. " * 8 + "</p>" for i in range(40))


class Page(BaseHTTPRequestHandler):
    def do_GET(self):
        hits.append(self.path)
        inside = f"<article><h1>Seven fjords by ferry</h1>{TEXT}</article>" if self.path.startswith("/article") else "<h1>Sign in</h1><input>"
        body = f"<!doctype html><title>Ferries</title><nav id=nav>menu</nav>{inside}".encode()
        self.send_response(404 if self.path.endswith(".md") else 200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)

    def log_message(self, *a): pass


server = ThreadingHTTPServer(("127.0.0.1", 0), Page)
threading.Thread(target=server.serve_forever, daemon=True).start()
SITE = f"http://127.0.0.1:{server.server_port}"


def reader(**f): return sv.cmd({"do": "reader", **f})


def until(what, seconds=8):
    for _ in range(int(seconds / 0.1)):
        if what(): return True
        time.sleep(0.1)
    return False


def go(id, path):
    sv.ev(id, f"location.href = '{SITE}{path}'; true")
    until(lambda: sv.ev(id, "location.pathname + document.readyState") == f"{path}complete")


def worn(id):
    return sv.ev(id, "(function () { var h = document.documentElement, p = document.getElementById('p3');"
                     " return p ? [h.getAttribute('data-office-look'), h.getAttribute('data-office-face'), getComputedStyle(p).fontSize].join(' ') : 'no article'; })()")


def read(id):
    reader(toggle=True)
    return until(lambda: reader()["reader"] and sv.ev(id, "String(!!document.getElementById('office-reader'))") == "true")


def picture(name, **f):
    if not PICTURES: return
    os.makedirs(PICTURES, exist_ok=True)
    for look in ("light", "dark"):
        sv.cmd({"do": "ui", "look": look}); time.sleep(0.4)
        sv.cmd({**f, "path": os.path.join(PICTURES, f"{name}-{look}.png")})
    sv.cmd({"do": "ui", "look": "light"})


try:
    sv.setup(); sv.launch()
    a = sv.page("first"); sv.sp("select", id=a); time.sleep(0.5)
    go(a, "/article")
    t.ok("the site card's row offers it", reader()["row"] == "Reading Mode", reader())
    picture("site-card-off", do="site")
    t.ok("an article is read", read(a), reader())
    t.ok("…and the row says how to leave", reader()["row"] == "Leave Reading Mode", reader())
    t.ok("in the letters it always had", worn(a).endswith("18px"), worn(a))
    picture("site-card-on", do="site")

    before = len(hits)
    sv.ev(a, "window.__mark = 7; document.getElementById('p20').scrollIntoView(); window.scrollBy(0, 60); true")
    reader(ground="paper"); reader(face="sans"); reader(size=28)
    t.ok("paper, sans and larger, on the article already up", until(lambda: worn(a) == "paper sans 28px"), worn(a))
    top = "document.caretRangeFromPoint(document.getElementById('p20').getBoundingClientRect().left + 3, 6).startContainer.parentElement.id"
    t.ok("the same paragraph at the top of the window", until(lambda: sv.ev(a, top) == "p20"), sv.ev(a, top))
    t.ok("nothing was loaded again", sv.ev(a, "String(window.__mark)") == "7" and len(hits) == before, hits[before:])
    picture("reader-choices", do="reader")

    b = sv.page("second"); sv.sp("select", id=b); time.sleep(0.5)
    go(b, "/article2")
    t.ok("another article wears the same", read(b) and until(lambda: worn(b) == "paper sans 28px"), worn(b))
    reader(size=18)
    t.ok("the usual size again, on the one in front", until(lambda: worn(b) == "paper sans 18px"), worn(b))
    sv.sp("select", id=a)
    t.ok("…and the one behind has it as it comes back to the front", until(lambda: worn(a) == "paper sans 18px"), worn(a))

    reader(toggle=True)
    t.ok("leaving brings the page back", until(lambda: sv.ev(a, "String(!!document.getElementById('nav'))") == "true"), reader())

    go(a, "/form")
    reader(toggle=True)
    t.ok("a page with no article says so", until(lambda: reader()["said"] == "Nothing to read on this page"), reader())
    t.ok("…and stays as it was", sv.ev(a, "String(!!document.getElementById('nav'))") == "true" and not reader()["reader"], reader())

    sv.quit(); sv.launch()
    c = sv.page("third"); sv.sp("select", id=c); time.sleep(0.5)
    go(c, "/article3")
    t.ok("the next launch wears it too", read(c) and until(lambda: worn(c) == "paper sans 18px"), worn(c))
finally:
    t.done()
    sv.finish()
sys.exit(1 if t.failed else 0)
