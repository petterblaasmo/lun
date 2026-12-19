#!/usr/bin/env python3
"""Shield in the website side panel (#1686), in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/site_panel_shield.py`. It
runs in a world of its own with split_view.py's harness: started hidden,
everything removed afterwards. Nothing is shown on any screen.

A page with an ad slot Shield's list hides (`.adsbygoogle`) loses it in a
tab, and now in the side panel too: the panel's page has the list, from its
first load and after a link followed in it.
"""
import sys
import threading
import time
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402


class Ads(BaseHTTPRequestHandler):
    """A page with an ad slot, under any path."""
    def do_GET(self):
        name = self.path.strip("/") or "ads"
        body = (f"<!doctype html><title>{name}</title>"
                "<div id=marker class=adsbygoogle>ad</div><p>text</p>").encode()
        self.send_response(200); self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)

    def log_message(self, *a): pass


ads = ThreadingHTTPServer(("127.0.0.1", 0), Ads)
threading.Thread(target=ads.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{ads.server_port}"
MARKER = "getComputedStyle(document.getElementById('marker')).display"

sv.use("site-panel-shield")


def panel(action="state", **f): return sv.cmd({"do": "sidepanel", "action": action, **f})


def peval(js): return panel("eval", js=js).get("value")


def wait(cond, within=8):
    until = time.time() + within
    while time.time() < until:
        if cond(): return True
        time.sleep(0.2)
    return cond()


def main():
    t = sv.T()
    try:
        sv.setup(sidebar=True, **{"panel.sites": True, "shield": True})
        sv.launch()
        tab = sv.sp("open", url=f"{BASE}/tab")["resultID"]
        wait(lambda: sv.ev(tab, "document.title") == "tab")
        shown = sv.ev(tab, MARKER)
        t.ok(f"in a tab the ad slot is hidden ({shown})", shown == "none", shown)

        panel("site", url=f"{BASE}/first")
        wait(lambda: panel()["title"] == "first")
        shown = peval(MARKER)
        t.ok(f"in the panel, from its first page, too ({shown})", shown == "none", shown)

        peval(f"location.href = '{BASE}/next'; 1")
        wait(lambda: panel()["title"] == "next")
        shown = peval(MARKER)
        t.ok(f"and after a link followed in it ({shown})", shown == "none", shown)
    finally:
        sv.finish()
        ads.shutdown()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
