#!/usr/bin/env python3
"""Feeds, XML and JSON as Lun draws them (DataPages.swift), in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/data_pages.py [SHOTS_DIR]`.
Made-up files come from a server here, on this Mac, so JSON starts set out.
With a folder named, the feed and the JSON are drawn into it in light and
dark. `python3 Tests/data_pages.py SHOTS_DIR before` takes only those, from a
build without this. What the script makes of every kind of file is
Tests/SearchTests/DataPagesTests.swift's; this is the wiring around it.
"""
import json
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("data-pages")
SHOTS = Path(sys.argv[1]) if len(sys.argv) > 1 else None
BEFORE = sys.argv[2:] == ["before"]

FEED = """<?xml version="1.0" encoding="utf-8"?>
<!-- The harbour café's news -->
<rss version="2.0" xmlns:atom="http://www.w3.org/2005/Atom" xmlns:dc="http://purl.org/dc/elements/1.1/">
<channel><title>Harbour Café</title><link>https://harbourcafe.example/</link><description>What's baking &amp; who's playing</description>
<atom:link href="https://harbourcafe.example/feed.xml" rel="self" type="application/rss+xml"/>
<item><title>Cardamom buns are back</title><link>https://harbourcafe.example/news/cardamom-buns</link><dc:creator>Ida</dc:creator><pubDate>Fri, 18 Dec 2026 07:30:00 GMT</pubDate><description><![CDATA[Out of the oven at <b>eight</b>, gone by ten.]]></description></item>
<item><title>Winter hours</title><link>https://harbourcafe.example/news/winter-hours</link><dc:creator>Jonas</dc:creator><pubDate>Tue, 1 Dec 2026 09:00:00 GMT</pubDate><description>Open nine to four until the light comes back.</description></item>
</channel></rss>""".encode()

ANSWER = """{"id":9007199254740993,"name":"Harbour Café","open":true,"rating":4.80,"site":"https://harbourcafe.example/","place":[59.9075,10.7300],"closed":null,"menu":[{"item":"Cardamom bun","price":42.00,"tags":["baked today","vegetarian"]},{"item":"Filter coffee","price":38.00,"tags":["refill"]}],"note":"<script>document.title='ran'</script>"}""".encode()

LARGE = json.dumps([{"n": n, "name": f"Row {n}"} for n in range(20000)]).encode()

PAGES = {
    "/feed.xml": ("application/rss+xml", FEED),
    "/api/cafe": ("application/json", ANSWER),
    "/api/large": ("application/json", LARGE),
    "/page": ("text/html; charset=utf-8", b"<!doctype html><title>A page</title><p>Words</p>"),
}


class H(BaseHTTPRequestHandler):
    def do_GET(self):
        kind, body = PAGES.get(self.path, ("text/plain", b"Nothing here"))
        self.send_response(200 if self.path in PAGES else 404)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a): pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), H)
threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{srv.server_port}"


def ev(id, js): return sv.cmd({"do": "eval", "id": id, "js": js, "world": "search"}).get("value")


def open_(path):
    id = sv.cmd({"do": "open", "url": BASE + path})["id"]
    sv.cmd({"do": "wait", "id": id})
    for _ in range(100):
        if ev(id, "String(!!(window.__lunData && window.__lunData.busy))") == "false": break
        time.sleep(0.1)
    return id


def ui(**f): sv.cmd({"do": "ui", **f}); time.sleep(0.8)
def shot(id, name): sv.cmd({"do": "shot", "id": id, "path": str(SHOTS / f"{name}.png"), "width": 760})


def pictures():
    SHOTS.mkdir(parents=True, exist_ok=True)
    feed, answer = open_("/feed.xml"), open_("/api/cafe")
    for look in ["light", "dark"]:
        ui(look=look)
        shot(feed, f"feed-{look}")
        shot(answer, f"json-{look}")
    ui(look="light")


TREE = "document.querySelector('.tree').textContent"
SHOWN = "getComputedStyle(document.querySelector('pre')).display + ' ' + document.querySelector('#lun-pretty-print').checked"


def main():
    t = sv.T()
    try:
        sv.setup()
        sv.launch()
        if BEFORE:
            pictures()
            return

        id = open_("/api/cafe")
        text = ev(id, TREE) or ""
        t.ok("JSON from this Mac starts set out", '\n  "id": 9007199254740993,\n' in text and '"rating": 4.80,' in text, text[:200])
        t.ok("its letters are UTF-8 with no character set named", '"Harbour Café"' in text, text[:200])
        t.ok("a script in it is only words", ev(id, "document.title + document.scripts.length") == "0")
        # Find looks in the tab in front, and `open` opens behind.
        sv.sp("select", id=id); time.sleep(0.5)
        found = sv.cmd({"do": "find", "text": "cardamom"})["status"]
        t.ok("Find counts it once, not in the hidden text too", "1" in found and "2" not in found, found)
        sv.cmd({"do": "click", "id": id, "selector": "#lun-pretty-print"})
        t.ok("unticked, the text as it was sent", ev(id, SHOWN) == "block false"
             and ev(id, "document.querySelector('pre').textContent") == ANSWER.decode(), ev(id, SHOWN))
        time.sleep(0.5)
        again = open_("/api/cafe")
        t.ok("and the next starts so", ev(again, SHOWN) == "block false", ev(again, SHOWN))
        sv.cmd({"do": "click", "id": again, "selector": "#lun-pretty-print"})
        time.sleep(0.5)

        feed = open_("/feed.xml")
        text = ev(feed, TREE) or ""
        t.ok("a feed is a tree of its tags", "\n    <title>Harbour Café</title>\n" in text and "<dc:creator>Ida</dc:creator>" in text, text[:300])
        t.ok("its addresses are links", ev(feed, "document.links.length") == 4, ev(feed, "document.links.length"))

        ui(look="dark", dusk=True)
        page = open_("/feed.xml")
        time.sleep(1.5)
        row = next(x for x in sv.cmd({"do": "tabs"})["tabs"] if x["id"] == page)
        ground = ev(page, "getComputedStyle(document.body).backgroundColor")
        t.ok("dark by its own colours, not Dark Pages'", not row["dusked"] and ground == "rgb(28, 28, 28)", (row["dusked"], ground))
        ui(look="light", dusk=False)

        start = time.time()
        large = open_("/api/large")
        took = time.time() - start
        says = ev(large, "(document.querySelector('.bar') || {dataset: {}}).dataset.says")
        t.ok("past the limit it is text, and says so", says == "Too large to pretty-print." and ev(large, "document.querySelectorAll('.tree').length") == 0, says)
        t.ok("and doesn't hang", took < 20, took)

        plain = open_("/page")
        t.ok("an ordinary page is given nothing", ev(plain, "typeof window.__lunData + document.adoptedStyleSheets.length") == "undefined0")

        if SHOTS: pictures()
    finally:
        t.done()
        sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
