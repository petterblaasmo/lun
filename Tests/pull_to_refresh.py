#!/usr/bin/env python3
"""A page pulled down past its top is loaded again (PullToRefresh.swift), on
macOS 27, whose own control does the pulling. On an older Mac there is none,
and this only checks that a pull there does nothing.

    long     pulled far: loaded again, once, and the spinner stops with it
    slow     while the page is still on its way the spinner turns
    short    pulled a little: nothing
    down     from the middle of the page, up to the top and no further: nothing
    sideways nothing
    own      a page that keeps its overscroll, and one whose list under the
             pointer scrolls: theirs, so nothing

Build first (`./build.sh debug`), then `python3 Tests/pull_to_refresh.py`. Same
harness as Tests/split_view.py: started hidden, in a world of its own, driven
through the bench's socket, everything removed afterwards.

On an older Mac, GitHub's have macOS 27
(`gh workflow run probes.yml --ref <branch> -f mac=xcode-27 -f probes=pull_to_refresh`).
"""
import platform
import sys
import threading
import time
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("pull-to-refresh")
NEW = int(platform.mac_ver()[0].split(".")[0]) >= 27
TALL = "<script>low = 0; addEventListener('scroll', function () { low = Math.min(low, scrollY) })</script><div style='height:5000px;background:linear-gradient(#fff,#88a)'>tall</div>"
PAGES = {
    "/plain": TALL,
    "/slow": TALL,
    "/kept": "<style>html{overscroll-behavior-y:contain}</style>" + TALL,
    "/list": "<style>body{margin:0}#l{height:100vh;overflow-y:auto}</style><div id=l>" + TALL + "</div>",
}
asked = []


class Server(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path not in PAGES: self.send_response(404); self.end_headers(); return
        asked.append(self.path)
        # Slow only the second time, as it is loaded again.
        if self.path == "/slow" and asked.count("/slow") > 1: time.sleep(3)
        body = ("<!doctype html><meta charset=utf-8><title>page</title>" + PAGES[self.path]).encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_): pass


def pull(id, dy=0, dx=0, steps=24, ms=500): return sv.cmd({"do": "wheel", "id": id, "dy": dy, "dx": dx, "steps": steps, "ms": ms})
# The Mac asks for a reload once the page is some 110 points down (measured on
# macOS 27.0.1). 5000 points of fingers take it 215 down; 600 take it 45 the
# first time and 113 from the second on, in a page view without Lun too.
FAR, SHORT = 5000, 150
def still(id): return pull(id, 0, 0, 2, 1)
def until(check, within=8):
    end = time.time() + within
    while time.time() < end:
        if check(): return True
        time.sleep(0.05)
    return check()


def main():
    server = ThreadingHTTPServer(("127.0.0.1", 0), Server)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    base = f"http://127.0.0.1:{server.server_address[1]}"
    def page(path):
        id = sv.sp("open", url=base + path)["resultID"]
        sv.loaded(id); time.sleep(1)
        return id
    t = sv.T()
    try:
        # Pages stretch past their top for everyone, but in a test run only
        # when asked to (RetiredSettings.applies).
        sv.setup(**{"pages.bounce": True}); sv.launch()
        id = page("/plain")
        said = still(id)
        t.ok("the page has the Mac's control" if NEW else "before macOS 27 there is none", said["refresh"] == NEW, said)

        def little(when):
            was = asked.count("/plain"); sv.ev(id, "low = 0; 1")
            pull(id, SHORT); time.sleep(1.5)
            down = -(sv.ev(id, "low") or 0)
            t.ok(f"{when}, pulled a little: it comes down a little", 1 < down < 100, down)
            t.ok("and is not loaded again", asked.count("/plain") == was, asked)
        little("before")
        was = asked.count("/plain")
        said = pull(id, FAR)
        if NEW:
            t.ok("pulled far, it is loaded again", until(lambda: asked.count("/plain") == was + 1), (asked, said))
            t.ok("and its spinner stops", until(lambda: not still(id)["refreshing"]), still(id))
            time.sleep(1.5)
            t.ok("once", asked.count("/plain") == was + 1, asked)
        else:
            time.sleep(1.5)
            down = -(sv.ev(id, "low") or 0)
            t.ok("pulled far, it comes down", down > 100, down)
            t.ok("and nothing is loaded", asked.count("/plain") == was, asked)

        until(lambda: sv.ev(id, "scrollY") == 0)
        little("after")
        if NEW:
            was = asked.count("/plain")
            pull(id, FAR, ms=2500); time.sleep(1.5)
            t.ok("fingers that go on pulling once it is there: loaded once", asked.count("/plain") == was + 1, asked)
            t.ok("and its spinner stops as they let go", not still(id)["refreshing"], asked)
        was = asked.count("/plain")
        sv.ev(id, "scrollTo(0, 2000)"); time.sleep(0.3)
        pull(id, 1500); time.sleep(1.5)
        t.ok("scrolled up, not to the top: nothing", asked.count("/plain") == was and sv.ev(id, "scrollY") > 0, (asked, sv.ev(id, "scrollY")))
        sv.ev(id, "scrollTo(0, 0)"); time.sleep(0.3)
        pull(id, 0, FAR); time.sleep(1.5)
        t.ok("sideways: nothing", asked.count("/plain") == was, asked)

        id = page("/slow")
        pull(id, FAR)
        if NEW:
            t.ok("while the page is on its way the spinner turns", still(id)["refreshing"], asked)
            t.ok("and stops when it is there", until(lambda: not still(id)["refreshing"]), asked)

        for path, why in (("/kept", "a page that keeps its overscroll"), ("/list", "a list under the pointer")):
            id = page(path); was = asked.count(path)
            pull(id, FAR); time.sleep(1.5)
            t.ok(f"{why}: nothing, and no spinner left turning", asked.count(path) == was and not still(id)["refreshing"], (asked, still(id)))
    finally:
        sv.finish()
        server.shutdown()
    t.done()
    return 1 if t.failed else 0


if __name__ == "__main__": sys.exit(main())
