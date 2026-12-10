#!/usr/bin/env python3
"""A link in Little Lun shows its page, or says why it can't (Little.swift),
in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/little_pages.py`. It uses the
split suite's harness in a world of its own (little-pages): started hidden,
its small windows drawn off every screen, everything removed afterwards.

Each thing that left a small window white, with nothing said, where a tab
shows the page: its process ended, a link
that turns out to be a file, and the browser's window closed behind it.
"""
import os
import signal
import socket
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

if os.environ.get("LUN_APP"): sv.APP = os.environ["LUN_APP"]
sv.use("little-pages")
t = sv.T()


visits = []


class Site(BaseHTTPRequestHandler):
    def do_GET(self):
        path = self.path
        visits.append(path)
        # A site's way out, or a file kept for its own pages: only from them.
        if path == "/members" and "/links" not in (self.headers.get("Referer") or ""):
            self.send_response(403); self.send_header("Content-Length", "0"); self.end_headers()
            return
        if path.startswith("/hop"):
            self.send_response(302); self.send_header("Location", "/page-hopped"); self.send_header("Content-Length", "0"); self.end_headers()
            return
        if path == "/auth" and not self.headers.get("Authorization"):
            self.send_response(401); self.send_header("WWW-Authenticate", 'Basic realm="staging"')
            self.send_header("Content-Length", "0"); self.end_headers()
            return
        body, kind, more = f"<!doctype html><title>{path[1:]}</title><p id=said>{path[1:]}".encode(), "text/html", []
        if path == "/file":
            body, kind, more = b"a,b\n1,2\n", "text/csv", [("Content-Disposition", 'attachment; filename="little-pages.csv"')]
        elif path == "/alert":
            body = b"<!doctype html><title>alert</title><script>alert('hello')</script><p id=said>alert"
        elif path == "/app":
            body = b"<!doctype html><title>app</title><p id=said>app</p><script>location = 'lun-probe-nothing://x'</script>"
        elif path == "/links":
            body = (b"<!doctype html><title>links</title><a id=members target=_blank href=/members>members</a>"
                    b"<a id=file target=_blank href=/file>file</a><p id=said>links")
        elif path == "/first-app":
            self.send_response(302); self.send_header("Location", "lun-probe-nothing://x"); self.send_header("Content-Length", "0"); self.end_headers()
            return
        elif path == "/place":
            body = (b"<!doctype html><title>place</title><p id=said>place</p><script>"
                    b"navigator.geolocation.getCurrentPosition(() => {}, () => {})</script>")
        elif path == "/pops":
            body = b"<!doctype html><title>pops</title><p id=said>pops</p><script>window.open('/page')</script>"
        elif path == "/camera":
            body = (b"<!doctype html><title>camera</title><p id=said>camera</p><script>"
                    b"navigator.mediaDevices.getUserMedia({video: true}).then(() => document.title = 'seen', e => document.title = e.name)</script>")
        self.send_response(200); self.send_header("Content-Type", kind); self.send_header("Content-Length", str(len(body)))
        for k, v in more: self.send_header(k, v)
        self.end_headers(); self.wfile.write(body)

    def log_message(self, *a): pass


site = ThreadingHTTPServer(("127.0.0.1", 0), Site)
threading.Thread(target=site.serve_forever, daemon=True).start()
WEB = f"http://127.0.0.1:{site.server_port}"
# A port nobody answers on.
with socket.socket() as spare:
    spare.bind(("127.0.0.1", 0)); refused = spare.getsockname()[1]


def little(what, **f): return sv.cmd({"do": "little", "what": what, **f})
def js(code):
    # Never of a page with no process: it doesn't answer, and nor does the
    # bench until it has.
    try: return little("js", js=code).get("value")
    except RuntimeError: return None
def says(): return js("document.getElementById('said') ? document.getElementById('said').textContent : ''")
def until(check, seconds=8):
    for _ in range(int(seconds * 10)):
        if check(): return True
        time.sleep(0.1)
    return False
def put_away():
    for _ in range(20):
        if not little("state")["littles"]: return
        little("close"); time.sleep(0.2)
    raise RuntimeError("a small window won't close")
def shown(path): little(path); little("stage")


if __name__ == "__main__":
    try:
        sv.setup(**{"links.little": True}); sv.launch()

        print("what works")
        for path, want in [("/page", "page"), ("/hop", "page-hopped"), ("/alert", "alert"), ("/app", "app")]:
            shown(WEB + path)
            t.ok(f"{path} comes in", until(lambda: says() == want), (says(), little("state")["failures"]))
            t.ok(f"{path} runs as a page on screen", js("document.visibilityState") == "visible", js("document.visibilityState"))
            put_away()

        print("its process ended")
        shown(WEB + "/page"); until(lambda: says() == "page")
        before = len(visits)
        os.kill(little("state")["processes"][-1], signal.SIGKILL); time.sleep(2)
        # Off every screen it is out of sight: it loads again once looked at,
        # as the same link clicked again brings it forward.
        little("come"); little("come")
        back = until(lambda: len(visits) > before, 5)
        if not back: print("   ", little("state"))
        t.ok("the page is loaded again", back and until(lambda: says() == "page"), little("state")["failures"])
        put_away()

        print("a link that is a file")
        shown(WEB + "/file")
        t.ok("it says so, with the file's name",
             until(lambda: little("state").get("files") == ["little-pages.csv saved"]), little("state").get("files"))
        before = len(visits)
        little("come"); little("come"); time.sleep(1.5)
        t.ok("and doesn't download it again when looked at", len(visits) == before, visits[before:])
        put_away()

        print("a link that is another app's")
        shown(WEB + "/first-app")
        t.ok("with no app for it, it says so",
             until(lambda: little("state")["failures"] == ["No app on this Mac opens this link."], 5), little("state")["failures"])
        put_away()
        little("mailto:someone@example.com"); time.sleep(0.5)
        t.ok("handed over, its empty window goes", until(lambda: not little("state")["littles"], 4), little("state")["littles"])
        put_away()

        print("a link inside it that asks for a new tab")
        shown(WEB + "/links"); until(lambda: says() == "links")
        sv.cmd({"do": "tap", "selector": "#members", "little": True})
        t.ok("the site hears which page it came from", until(lambda: says() == "members"), js("location.href"))
        put_away()
        shown(WEB + "/links"); until(lambda: says() == "links")
        sv.cmd({"do": "tap", "selector": "#file", "little": True}); time.sleep(1.5)
        t.ok("a file leaves the page it was on, at its own address",
             says() == "links" and little("state")["littles"] == [WEB + "/links"], little("state")["littles"])
        put_away()

        print("what a page asks for")
        little(WEB + "/place"); little("stage")
        t.ok("a place is asked about over it", until(lambda: little("state").get("asks") == ["127.0.0.1 location"], 5), little("state").get("asks"))
        time.sleep(0.7)
        got = sv.cmd({"do": "answer", "with": "once"})
        t.ok("and the answer reaches the page", got["locationAnswered"] == "granted", got)
        put_away()
        little(WEB + "/place"); little("stage"); until(lambda: little("state").get("asks") == ["127.0.0.1 location"], 5)
        put_away()
        t.ok("closed unanswered, the question goes with it", sv.cmd({"do": "answer", "with": "no"})["asking"] == "")
        little(WEB + "/camera"); little("stage")
        t.ok("the camera too", until(lambda: little("state").get("asks") == ["127.0.0.1 camera"], 5), little("state").get("asks"))
        put_away()
        little(WEB + "/pops"); little("stage")
        t.ok("a window refused to the page is said", until(lambda: little("state").get("blocked") == [1], 5), little("state").get("blocked"))
        put_away()

        print("the browser's window closed behind it")
        for left, name in [(1, "another window left"), (0, "no window left")]:
            # Opened as another app's link is: for the window in front.
            sv.cmd({"do": "windows", "action": "new"}); time.sleep(1)
            last = len(sv.cmd({"do": "windows"})["windows"])
            sv.cmd({"do": "windows", "action": "front", "n": last}); time.sleep(0.5)
            sv.cmd({"do": "windows", "action": "link", "url": WEB + "/page"}); time.sleep(0.5)
            little("stage"); until(lambda: says() == "page")
            for k in range(last, left, -1):
                sv.cmd({"do": "windows", "action": "close", "n": k}); time.sleep(0.5)
            time.sleep(1)
            st = little("state")
            t.ok(f"{name}: its page is still answered for", st["answered"] == [True], st["answered"])
            little("go", url=f"http://127.0.0.1:{refused}/")
            t.ok(f"{name}: a link that fails says so",
                 until(lambda: little("state")["failures"] == ["The site refused the connection."], 4), little("state")["failures"])
            put_away()
    finally:
        t.done(); sv.finish()
    sys.exit(1 if t.failed else 0)
