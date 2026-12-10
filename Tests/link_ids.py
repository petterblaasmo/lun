#!/usr/bin/env python3
"""A newsletter's link keeps the name it knows you by, in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/link_ids.py`
(`LUN_APP=` another build). It uses the split suite's harness in a world of
its own (link-ids): started hidden, everything removed afterwards.

WebKit's removal of click IDs (ClickIDs, Privacy.swift) also takes off the
subscriber's: Marketo's mkt_tok, Mailchimp's mc_eid, MailerLite's, Drip's,
Vero's. An unsubscribe link came to its site without it, and answered with
an error. A private tab still takes them off, as Safari's does.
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
sv.use("link-ids")
t = sv.T()

NAMES = ["mkt_tok", "mc_eid", "ml_subscriber_hash", "__s", "vero_id", "oly_enc_id"]
asked = []


class Site(BaseHTTPRequestHandler):
    def do_GET(self):
        asked.append(self.path)
        if self.path.startswith("/hop"):
            # A newsletter's own counter, which sends you on.
            self.send_response(302); self.send_header("Location", "/hopped?mkt_tok=abc123&id=5")
            self.send_header("Content-Length", "0"); self.end_headers()
            return
        body = (b'<!doctype html><title>mail</title><a id=go target=_blank href="/clicked?mkt_tok=abc123&id=5" '
                b'style="display:block;font-size:60px;line-height:120px">unsubscribe</a>')
        self.send_response(200); self.send_header("Content-Type", "text/html"); self.send_header("Content-Length", str(len(body)))
        self.end_headers(); self.wfile.write(body)

    def log_message(self, *a): pass


site = ThreadingHTTPServer(("127.0.0.1", 0), Site)
threading.Thread(target=site.serve_forever, daemon=True).start()
WEB = f"http://127.0.0.1:{site.server_port}"


def sent(start, seconds=6):
    for _ in range(seconds * 10):
        found = next((p for p in asked if p.startswith(start)), None)
        if found: return found
        time.sleep(0.1)
    return None
def link(path): sv.cmd({"do": "windows", "action": "link", "url": WEB + path, "sender": "Mail", "app": "com.apple.mail"})


if __name__ == "__main__":
    try:
        sv.setup(**{"links.little": True}); sv.launch()

        print("from another app, in Little Lun")
        for name in NAMES:
            path = f"/from-{name}?{name}=abc123&id=5"
            link(path)
            got = sent(f"/from-{name}?")
            t.ok(f"{name} reaches the site", got == path, got)
        link("/hop")
        t.ok("after a redirect too", sent("/hopped") == "/hopped?mkt_tok=abc123&id=5", sent("/hopped"))

        print("in a tab, from webmail")
        page = sv.cmd({"do": "open", "url": WEB + "/mail"})["id"]
        sv.cmd({"do": "select", "id": page}); time.sleep(1.5)
        sv.cmd({"do": "tap", "id": page, "selector": "#go"})
        t.ok("a link clicked on a page", sent("/clicked") == "/clicked?mkt_tok=abc123&id=5", sent("/clicked"))

        print("in a private tab")
        sv.cmd({"do": "open", "url": WEB + "/private?mkt_tok=abc123&id=5", "private": True})
        t.ok("it is still taken off", sent("/private") == "/private?id=5", sent("/private"))
        t.done()
    finally:
        sv.finish()
    sys.exit(1 if t.failed else 0)
