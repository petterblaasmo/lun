#!/usr/bin/env python3
"""A link reaches its site as it was written, in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/links_as_written.py`
(`LUN_APP=` another build). It uses the split suite's harness in a world of
its own (links-as-written): started hidden, everything removed afterwards.

A | or a [ in a link from another app, or one middle-clicked on a page, had
the %40 beside it sent as %2540: the site didn't know the address or the
token, and answered with an error.
"""
import os
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

if os.environ.get("LUN_APP"): sv.APP = os.environ["LUN_APP"]
sv.use("links-as-written")
t = sv.T()

CLICKED = "/clicked?t=a|b&e=x%40y.no"
asked = []


class Site(BaseHTTPRequestHandler):
    def do_GET(self):
        asked.append(self.path)
        body = (f'<!doctype html><title>links</title><a id=go href="{CLICKED}" '
                'style="display:block;font-size:60px;line-height:120px">link</a>').encode()
        self.send_response(200); self.send_header("Content-Type", "text/html"); self.send_header("Content-Length", str(len(body)))
        self.end_headers(); self.wfile.write(body)

    def log_message(self, *a): pass


site = ThreadingHTTPServer(("127.0.0.1", 0), Site)
threading.Thread(target=site.serve_forever, daemon=True).start()
WEB = f"http://127.0.0.1:{site.server_port}"


def sent(start, seconds=6):
    """The first request whose path begins with `start`, with `|` and the
    brackets read as the same whether escaped or not."""
    for _ in range(seconds * 10):
        found = next((p for p in asked if p.startswith(start)), None)
        if found: return found.replace("%7C", "|").replace("%5B", "[").replace("%5D", "]")
        time.sleep(0.1)
    return None


if __name__ == "__main__":
    try:
        sv.setup(**{"links.little": True}); sv.launch()

        print("from another app, in Little Lun")
        for path in ["/plain?e=x%40y.no&t=a%2Bb==", "/bar?t=a|b&e=x%40y.no", "/brackets?t=[a]&e=x%40y.no", "/slash%2Fin|path?e=x%40y.no"]:
            sv.cmd({"do": "windows", "action": "link", "url": WEB + path, "sender": "Mail", "app": "com.apple.mail"})
            got = sent(path[:6])
            t.ok(f"{path} is asked for as written", got == path, got)
        sv.cmd({"do": "windows", "action": "link", "url": WEB + "/space?e=x%40y.no "})
        t.ok("a space after it is left out", sent("/space") == "/space?e=x%40y.no", sent("/space"))

        print("on a page")
        page = sv.cmd({"do": "open", "url": WEB + "/links"})["id"]
        sv.cmd({"do": "select", "id": page}); time.sleep(1.5)
        sv.cmd({"do": "tap", "id": page, "selector": "#go", "button": "middle"})
        got = sent("/clicked")
        t.ok("a middle-clicked link is asked for as written", got == CLICKED, got)
        t.done()
    finally:
        sv.finish()
    sys.exit(1 if t.failed else 0)
