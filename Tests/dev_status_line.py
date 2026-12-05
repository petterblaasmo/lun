#!/usr/bin/env python3
"""Developer Mode's status line under a dev server's page, in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/dev_status_line.py
[PICTURES]`. A world of its own with Developer Mode on for sites on this Mac,
and coding agents off. No window is shown; with PICTURES, the window is
pictured in light and dark from its own drawing, never the screen.

Checked: a page on 127.0.0.1 is in Developer Mode and recorded from its first
load without any agent (DevTabRecorder); its line counts the console's error
and the failed request; the page is the line's height shorter, so nothing of
it is under the line; the panel opens over the line and takes its room from
the page too, and gives it back closed; a device picked lays the page out
at its width, dark and light are what the page sees, a slow network holds
its requests back and offline lets none through, and all of it goes back; turned off for the site, the line goes, the page has
its whole height back and nothing is recorded; turned on again, it records
from the next load once its inspector answers again.
"""

import sys
import time
from http.server import BaseHTTPRequestHandler
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("dev-status")
PICTURES = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else None
LINE = 28
PANEL = 180

APP = """<!doctype html><meta charset=utf-8><title>Dev app</title>
<style>:root{color-scheme:light dark}body{font:16px system-ui;margin:0;padding:32px}
footer{position:fixed;bottom:0;left:0;right:0;padding:10px 32px;background:#2563eb;color:#fff}</style>
<h1>Dev app</h1><p>Served from this Mac.</p><footer>A footer fixed to the page's foot</footer>
<script>
  console.error('chat config missing');
  fetch('/api/chat-config');
</script>"""


class H(BaseHTTPRequestHandler):
    def do_GET(self):
        body, status = (APP, 200) if self.path == "/app" else ("missing", 404)
        data = body.encode()
        self.send_response(status)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *a):
        pass


sv.srv.RequestHandlerClass = H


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


def picture(name):
    if PICTURES is None:
        return
    PICTURES.mkdir(parents=True, exist_ok=True)
    for look in ("light", "dark"):
        sv.cmd({"do": "ui", "look": look})
        time.sleep(0.8)
        sv.cmd({"do": "pages", "on": True})
        try:
            time.sleep(0.5)
            sv.cmd({"do": "picture", "path": str(PICTURES / f"{name}-{look}.png")})
        finally:
            sv.cmd({"do": "pages", "on": False})
    sv.cmd({"do": "ui", "look": "light"})


def main():
    t = sv.T()
    try:
        sv.setup(**{"developer.local": True})
        sv.launch()
        page = sv.page("app")
        st = devmode(page)
        t.ok("a site on this Mac is in Developer Mode by itself", st["on"] is True, st)
        t.ok("recorded from its first load, with no agent", st["recording"] is True, st)
        counted = until(lambda: (lambda s: s if s["tally"].get("errors", 0) >= 1 and s["tally"].get("failed", 0) >= 1 else None)(devmode(page)))
        # WebKit logs the failed request as an error of its own, too.
        t.ok("the line counts its console errors and its failed request", counted is not None
             and counted["tally"]["errors"] >= 1 and counted["tally"]["failed"] == 1, counted or devmode(page))
        shorter = sv.ev(page, "innerHeight")
        picture("dev-status-line")

        # The panel, as the line's Console opens it.
        st = devmode(page, panel="problems")
        t.ok("the panel opens for the tab", st["panel"] == "problems", st)
        under = until(lambda: (lambda h: h if h and h < shorter else None)(sv.ev(page, "innerHeight")))
        t.ok(f"the page makes room for the panel too ({shorter} → {under})", under == shorter - PANEL, (shorter, under))
        time.sleep(1.5)
        picture("dev-panel")
        st = devmode(page, panel="")
        t.ok("and closes", st["panel"] == "", st)
        t.ok("giving the room back", until(lambda: sv.ev(page, "innerHeight") == shorter) is not None, sv.ev(page, "innerHeight"))

        # What it emulates, as the line's pickers set it.
        wide = sv.ev(page, "innerWidth")
        st = devmode(page, device="iPhone")
        t.ok("a device picked", st["device"] == "iPhone", st)
        t.ok("the page is laid out at its width", until(lambda: sv.ev(page, "innerWidth") == 393) is not None,
             sv.ev(page, "innerWidth"))
        devmode(page, scheme="dark")
        t.ok("dark, as the page sees it",
             until(lambda: sv.ev(page, "matchMedia('(prefers-color-scheme: dark)').matches") is True) is not None)
        time.sleep(1)
        picture("dev-device")
        devmode(page, scheme="light")
        t.ok("and light", until(lambda: sv.ev(page, "matchMedia('(prefers-color-scheme: light)').matches") is True) is not None)

        def timed():
            sv.ev(page, "window.took = null; window.t0 = performance.now(); "
                        "fetch('/api/ping?' + Math.random()).then(() => window.took = performance.now() - t0, "
                        "() => window.took = -1); true")
            return until(lambda: sv.ev(page, "window.took"), within=10)
        quick = timed()
        devmode(page, network="slow")
        slow = until(lambda: (lambda took: took if took and took > 350 else None)(timed()), within=15)
        t.ok(f"a slow network holds requests back ({quick and round(quick)} → {slow and round(slow)} ms)", slow is not None, slow)
        devmode(page, network="offline")
        t.ok("offline, requests fail", until(lambda: timed() == -1, within=15) is not None)
        st = devmode(page, device="", scheme="", network="normal")
        t.ok("all back as it was", st["device"] == "" and st["scheme"] == "" and st["network"] == "normal", st)
        t.ok("the page fills the stage again", until(lambda: sv.ev(page, "innerWidth") == wide) is not None,
             sv.ev(page, "innerWidth"))
        t.ok("and its requests go through", (lambda took: took is not None and took >= 0)(timed()))

        st = devmode(page, set=False)
        t.ok("turned off for the site", st["on"] is False, st)
        taller = until(lambda: (lambda h: h if h and h > shorter else None)(sv.ev(page, "innerHeight")))
        t.ok(f"the page has the line's room back ({shorter} → {taller})", taller == shorter + LINE, (shorter, taller))
        t.ok("and is no longer recorded", until(lambda: devmode(page)["recording"] is False) is not None, devmode(page))
        picture("dev-status-off")

        # WebKit makes the inspector's page afresh, a few seconds on — and
        # only for an app that isn't hidden, as a probe's is: its pages
        # painting, off every screen, for the wait.
        sv.cmd({"do": "pages", "on": True})
        try:
            st = devmode(page, set=True)
            t.ok("on again", st["on"] is True, st)
            ready = until(lambda: devmode(page)["tally"] != {}, within=20)
            if ready is None:
                # Given up on (AgentInspector's patience): the next load
                # starts a new one.
                devmode(page, reload=True)
                ready = until(lambda: devmode(page)["tally"] != {}, within=20)
            t.ok("its inspector answers again", ready is not None, devmode(page))
            again = None
            for _ in range(3):
                devmode(page, reload=True)
                again = until(lambda: (lambda s: s if s["tally"].get("failed", 0) >= 1 else None)(devmode(page)), within=6)
                if again:
                    break
            t.ok("recorded again from a next load", again is not None, devmode(page))
        finally:
            sv.cmd({"do": "pages", "on": False})
        back = until(lambda: (lambda h: h if h == shorter else None)(sv.ev(page, "innerHeight")))
        t.ok("and the page makes room for the line again", back == shorter, sv.ev(page, "innerHeight"))
    finally:
        t.done()
        sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
