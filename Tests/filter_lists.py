#!/usr/bin/env python3
"""EasyList and EasyPrivacy at work in the app (FilterLists.swift), in a
hidden probe.

Build first (`./build.sh`), then `python3 Tests/filter_lists.py`. A world of
its own, local pages only. The lists are compiled on the bench's word (a
probe never does it by itself), then found by the next launch. The rules it
leans on are EasyList's own: `-ad-manager/`, and `/page/bouncy.php?` as a
whole page.

A page that is stopped whole says so, and its site card's Block Ads and
Trackers, turned off, opens it: also from a link in a tab with another
site's page still underneath. What got through is read from the server: a
request that is stopped never asks.
"""
import sys
import threading
import time
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("filter-lists")
asked = []


class Page(BaseHTTPRequestHandler):
    def do_GET(self):
        asked.append(self.path)
        body = (f"<!doctype html><title>{self.path[:20]}</title><p>here"
                "<img src='/x-ad-manager/a.png'><img src='/x-manager/a.png'>").encode()
        self.send_response(200); self.send_header("Content-Type", "text/html"); self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)
    def log_message(self, *a): pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), Page); threading.Thread(target=srv.serve_forever, daemon=True).start()
SITE = f"http://127.0.0.1:{srv.server_port}"
OTHER = f"http://localhost:{srv.server_port}"
STOPPED = "/page/bouncy.php?a=1"


def tab(id): return next(t for t in sv.cmd({"do": "tabs"})["tabs"] if t["id"].startswith(id[:8]))


def until(what, within=8):
    end = time.time() + within
    while not what() and time.time() < end: time.sleep(0.1)
    return what()


def images(id):
    asked.clear()
    sv.cmd({"do": "go", "id": id[:8], "url": f"{SITE}/news"})
    until(lambda: "/x-manager/a.png" in asked); time.sleep(0.3)
    return [p for p in asked if p.endswith(".png")]


t = sv.T()
try:
    sv.setup(shield=True); sv.launch()
    page = sv.sp("open", url=f"{SITE}/first")["resultID"]; time.sleep(0.7)
    state = sv.cmd({"do": "filterlists"})
    t.ok("a new Lun has the short list, and the big ones to compile", len(state["lists"]) == 1 and state["wanted"] and not state["compiled"], state)
    t.ok("which lets EasyList's own rules through", images(page) == ["/x-ad-manager/a.png", "/x-manager/a.png"], asked)
    sv.cmd({"do": "filterlists", "now": True})
    state = sv.cmd({"do": "filterlists"})
    t.ok("compiled, they take its place", state["compiled"] and all("-lists-" in name for name in state["lists"]), state)
    t.ok("…in the page that was open", images(page) == ["/x-manager/a.png"], asked)
    sv.quit(); sv.launch()
    state = sv.cmd({"do": "filterlists"})
    t.ok("the next launch finds them", state["compiled"] and not state["wanted"], state)
    page = sv.sp("open", url=f"{SITE}/first")["resultID"]; time.sleep(0.7)
    t.ok("…and stops what they name", images(page) == ["/x-manager/a.png"], asked)

    for name, site in [("a page stopped whole", SITE), ("a link to one, from another site's page", OTHER)]:
        sv.cmd({"do": "go", "id": page[:8], "url": f"{SITE}/before"}); time.sleep(0.7)
        asked.clear()
        sv.ev(page, f"location.href = '{site}{STOPPED}'; 1")
        until(lambda: tab(page)["failure"])
        t.ok(f"{name} says so", "ad blocker" in tab(page)["failure"], tab(page))
        t.ok("…and was never asked for", STOPPED not in asked, asked)
        sv.cmd({"do": "ui", "siteinfo": True}); time.sleep(0.9)
        sv.cmd({"do": "ui", "cardblocker": False})
        until(lambda: STOPPED in asked and not tab(page)["failure"])
        t.ok("…its card's switch turned off opens it", STOPPED in asked and not tab(page)["failure"] and tab(page)["page"] == site + STOPPED, tab(page))
        sv.cmd({"do": "ui", "cardblocker": True})
        until(lambda: tab(page)["failure"])
        t.ok("…on again, it is stopped again", "ad blocker" in tab(page)["failure"], tab(page))
        # The address let go of: still being edited, the card would be put
        # away as the next page comes, not brought up.
        sv.cmd({"do": "ui", "finishedit": True}); time.sleep(0.5)
finally:
    sv.finish()
t.done()
sys.exit(1 if t.failed else 0)
