#!/usr/bin/env python3
"""The page's title beside the site in the address field at rest (#1635),
in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/address_title.py
[folder]`. The app starts hidden in a world of its own (bld-addrtitle-
<checkout>, see split_view.use), is driven through ./bench's socket, and is
quit; its world is removed afterwards. Nothing here makes, shows or brings
forward a window: the column is pictured off screen (bench column) into the
folder given as the first argument, if any, at the column's own width and
pulled narrow, light and dark, at rest and with the field open.

What the field says beside the site is read from the bench's tab list
(`fieldTitle`): the page's title, less the site's own name at either end,
and nothing when the title says no more than the site does. `LUN_APP`
points the probe at another build (the one before, for its pictures).
"""
import os
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

if os.environ.get("LUN_APP"):
    sv.APP = os.environ["LUN_APP"]
sv.use("bld-addrtitle")
SHOTS = sys.argv[1] if len(sys.argv) > 1 else None

LONG = "Release notes for the spring update, with every change to tabs, spaces and the address field"
TITLES = {
    "/short": "Docs",
    "/long": LONG,
    "/same": "localhost",
    "/site": "Release notes — Lun",
    "/rtl": "ملاحظات الإصدار الجديدة للتحديث",
    "/none": None,
    "/spoof": "Docs\u202Emoc.elgoog",
}


class Pages(BaseHTTPRequestHandler):
    def do_GET(self):
        title = TITLES.get(self.path.split("?")[0], "Page")
        head = f"<title>{title}</title>" if title is not None else ""
        body = f"<!doctype html><meta charset=utf-8>{head}<p>{self.path}".encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass


class ThisMacOnly(ThreadingHTTPServer):
    def verify_request(self, request, address):
        return address[0] in ("127.0.0.1", "::1")


server = ThreadingHTTPServer(("127.0.0.1", 0), Pages)
threading.Thread(target=server.serve_forever, daemon=True).start()
PORT = server.server_port
# For the pictures, the same pages on port 80 where the Mac lets it be had
# (bound on every interface, as only that is allowed without root, and
# answering this Mac alone): a port after the site takes the room a name
# from the web would, and leaves the title little.
try:
    plain = ThisMacOnly(("", 80), Pages)
    threading.Thread(target=plain.serve_forever, daemon=True).start()
    HERE = "http://localhost"
except OSError:
    plain = None
    HERE = f"http://localhost:{PORT}"


def tabs():
    return {t["id"]: t for t in sv.cmd({"do": "tabs"})["tabs"]}


def go(id, url):
    sv.cmd({"do": "go", "id": id, "url": url})
    until = time.time() + 8
    while time.time() < until:
        t = tabs()[id]
        if t.get("url", "").startswith(url) and not t.get("loading"):
            break
        time.sleep(0.2)
    time.sleep(0.6)
    return tabs()[id]


def picture(tag, **f):
    """Pictured light and dark into SHOTS (or a scratch folder, to read what
    the field offered); answers whether it offered the title."""
    folder = SHOTS or tempfile.mkdtemp()
    titled = None
    for look in ["light", "dark"]:
        sv.cmd({"do": "ui", "look": look})
        time.sleep(0.4)
        r = sv.cmd({"do": "column", "path": f"{folder}/{tag}-{look}.png", "height": 180, **f})
        titled = r.get("titled")
    sv.cmd({"do": "ui", "look": "light"})
    return titled


def width(w):
    sv.cmd({"do": "edgetime", "from": w, "to": w, "steps": 1, "held": False})
    time.sleep(0.6)


def main():
    t = sv.T()
    try:
        sv.setup(sidebar=True)
        sv.launch()
        tab = next(iter(tabs()))
        said = lambda: tabs()[tab].get("fieldTitle")  # noqa: E731

        site = f"http://lun.localhost:{PORT}"
        go(tab, f"{site}/short")
        new = "fieldTitle" in tabs()[tab]
        print(f"  build {'says' if new else 'has no'} fieldTitle")
        if new:
            t.ok("short title: said beside the site", said() == "Docs", said())
            go(tab, f"{site}/long")
            t.ok("long title: all of it, cut only as drawn", said() == LONG, said())
            go(tab, f"http://localhost:{PORT}/same")
            t.ok("title that is the site: nothing beside it", said() == "", said())
            go(tab, f"{site}/site")
            t.ok("the site's own name at the end is left off", said() == "Release notes", said())
            go(tab, f"{site}/none")
            t.ok("no title: nothing beside it (not the address again)", said() == "", said())
            go(tab, f"http://127.0.0.1:{PORT}/short")
            t.ok("an IP address keeps its title", said() == "Docs", said())
            go(tab, f"{site}/rtl")
            t.ok("a right-to-left title is kept whole", said() == TITLES["/rtl"], said())
            go(tab, f"{site}/spoof")
            t.ok("direction marks are taken out of a title", "\u202E" not in said(), repr(said()))

        # Pictures: at rest at the column's own width, then pulled narrow;
        # the field open, with the whole address in it.
        here = HERE
        go(tab, f"{here}/long")
        picture("rest")
        picture("hover", hovering=True)
        go(tab, f"{here}/short")
        picture("short")
        go(tab, f"{here}/rtl")
        picture("rtl")
        go(tab, f"{here}/same")
        picture("same")
        # Pulled narrow: a field of about 150 points at a 166-point column.
        go(tab, f"{here}/long")
        offered = {}
        for w in [200, 166, 150]:
            width(w)
            offered[w] = picture(f"column-{w}")
        if new:
            t.ok("site whole at a 166-point column: the title beside it", offered[166] is True, offered)
            t.ok("site cut at a 150-point column: said alone", offered[150] is False, offered)
        # A boosted site keeps its controls at rest: the title stops short.
        width(200)
        sv.cmd({"do": "boost", "host": "localhost", "colour": {"hue": 250}})
        time.sleep(0.6)
        picture("boosted-200")
        width(248)
        picture("boosted")
        sv.cmd({"do": "boost", "host": "localhost", "reset": True})
        time.sleep(0.4)
        width(248)
        sv.cmd({"do": "ui", "inline": True})
        time.sleep(0.6)
        picture("focused", width=420)
    finally:
        sv.finish()
        server.shutdown()
        if plain:
            plain.shutdown()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
