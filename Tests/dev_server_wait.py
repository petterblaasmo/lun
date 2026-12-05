#!/usr/bin/env python3
"""A dev server's page waiting for its server, in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/dev_server_wait.py
[PICTURES]`. A world of its own with Developer Mode on for sites on this Mac.
No window is shown; with PICTURES, the window is pictured in light and dark
from its own drawing, never the screen.

Checked: a page on 127.0.0.1 whose server stops says it waits for it rather
than that the connection was refused, asks the server while it waits, and
loads by itself once the server is back on the same port; with Developer
Mode off for the site, the same stop is the refused connection as ever, and
nothing loads by itself.
"""

import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("dev-wait")
PICTURES = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else None
WAITING = "Waiting for the dev server to answer…"

APP = """<!doctype html><meta charset=utf-8><title>Dev app</title>
<style>body{font:16px system-ui;margin:0;padding:32px}</style>
<h1>Dev app</h1><p>Served from this Mac.</p>"""


class H(BaseHTTPRequestHandler):
    hits = 0

    def answer(self, body):
        H.hits += 1
        data = APP.encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        if body:
            self.wfile.write(data)

    def do_GET(self):
        self.answer(True)

    def do_HEAD(self):
        self.answer(False)

    def log_message(self, *a):
        pass


class Server:
    """The dev server, on a port of its own that it keeps across stops."""

    def __init__(self):
        self.srv = None
        self.port = 0
        self.start()

    def start(self):
        self.srv = ThreadingHTTPServer(("127.0.0.1", self.port), H)
        self.port = self.srv.server_port
        threading.Thread(target=self.srv.serve_forever, daemon=True).start()

    def stop(self):
        self.srv.shutdown()
        self.srv.server_close()


def tab(page):
    return next(x for x in sv.cmd({"do": "tabs"})["tabs"] if x["id"] == page)


def devmode(page, **f):
    return sv.cmd({"do": "devmode", "id": page, **f})


def until(check, within=10):
    end = time.time() + within
    while time.time() < end:
        got = check()
        if got:
            return got
        time.sleep(0.2)
    return None


def picture(name, page=True):
    if PICTURES is None:
        return
    PICTURES.mkdir(parents=True, exist_ok=True)
    for look in ("light", "dark"):
        sv.cmd({"do": "ui", "look": look})
        time.sleep(0.8)
        sv.cmd({"do": "pages", "on": True})
        try:
            time.sleep(0.5)
            sv.cmd({"do": "picture", "path": str(PICTURES / f"{name}-{look}.png"), "page": page})
        finally:
            sv.cmd({"do": "pages", "on": False})
    sv.cmd({"do": "ui", "look": "light"})


def main():
    t = sv.T()
    server = Server()
    try:
        sv.setup(**{"developer.local": True})
        sv.launch()
        page = sv.sp("open", url=f"http://127.0.0.1:{server.port}/app")["resultID"]
        t.ok("the page loads", until(lambda: tab(page)["title"] == "Dev app") is not None, tab(page))
        t.ok("in Developer Mode by itself", devmode(page)["on"] is True)

        # The server stops, and the page is reloaded as you would.
        server.stop()
        devmode(page, reload=True)
        st = until(lambda: (lambda x: x if x["failure"] else None)(tab(page)))
        t.ok("it waits for its server", st is not None and st["failure"] == WAITING, st)
        t.ok("asking it while it waits", until(lambda: tab(page)["devAsks"] >= 2, within=6) is not None, tab(page))
        t.ok("and still waits", tab(page)["devWaiting"] is True, tab(page))
        # The window as drawn: the waiting page is over the page view, which
        # the picture would otherwise paste WebKit's own picture of on top.
        picture("dev-wait", page=False)

        before = H.hits
        server.start()
        back = until(lambda: (lambda x: x if not x["failure"] and x["title"] == "Dev app" else None)(tab(page)), within=6)
        t.ok("back by itself once the server answers", back is not None, tab(page))
        t.ok("having asked it, then loaded the page", H.hits >= before + 2, H.hits - before)
        t.ok("no longer waiting", tab(page)["devWaiting"] is False, tab(page))

        # Developer Mode off for the site: refused, as ever.
        devmode(page, set=False)
        server.stop()
        devmode(page, reload=True)
        st = until(lambda: (lambda x: x if x["failure"] else None)(tab(page)))
        t.ok("off for the site, the refused connection as ever",
             st is not None and st["failure"] == "The site refused the connection.", st)
        picture("dev-refused", page=False)
        server.start()
        time.sleep(3)
        t.ok("and nothing loads by itself", tab(page)["failure"] != "" and tab(page)["devWaiting"] is False, tab(page))
    finally:
        try:
            server.stop()
        except Exception:
            pass
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
