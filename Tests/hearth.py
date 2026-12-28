#!/usr/bin/env python3
"""A page with nothing to show yet has a low glow along its foot, and only
such a page, in a hidden probe (Hearth.swift).

Build first (`./build.sh`), then `python3 Tests/hearth.py`. It uses the split
suite's harness in a world of its own: started hidden, its window staged off
every screen so that pages are drawn, everything removed afterwards.

A local server holds its answers back. Bench `hearth` writes down, at every
display frame, how much of the glow and how much of the page Core Animation
shows. Checked:

- a server that says nothing for a while, and one that sends its headers and
  no body: the glow comes a quarter of a second in and no sooner, lies under
  the page and fills its place, stays until the page is all there over it,
  and is gone right after; no frame in between shows neither;
- a quick page never has it;
- nor a page that has something to show: one drawn and still loading, a
  reload, a link followed in it, a sleeping tab's picture;
- nor a new tab, a page of Lun's own, or one that never came;
- stopped with Escape, it goes;
- a tab from last time, a small window, each page of a split and a peek
  have it, and a peek kept as a tab takes it along;
- it breathes where it is looked at, and holds still under Reduce Motion.
"""
import json
import os
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

if os.environ.get("LUN_APP"): sv.APP = os.environ["LUN_APP"]
sv.use("hearth")
t = sv.T()
WORDS = "<p>" + "Words enough for WebKit to call this page something to see. " * 8
HELD = 1.4


class Held(BaseHTTPRequestHandler):
    """/silent: nothing for HELD seconds. /headers: the headers, then as long
    without a body. /quick: a tenth of a second. /drawn: a page at once, its
    end as late. /now: at once, the first time; /again…: silent from the
    second time on."""
    seen = set()

    def do_GET(self):
        path = self.path.split("?")[0]
        ground = "#101418;color:#eee" if "dark" in path else "#fff"
        page = f"<!doctype html><title>{path[1:]}</title><body style='background:{ground}'>{WORDS}".encode()
        again = path in self.seen
        self.seen.add(path)
        if path.startswith("/silent") or (path.startswith("/again") and again): time.sleep(HELD)
        if path == "/quick": time.sleep(0.1)
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.flush()
        if path.startswith("/headers"): time.sleep(HELD)
        try:
            # A short beginning of a page WebKit keeps to itself until the
            # rest has come: this one is long enough to be drawn at once.
            self.wfile.write(page + (WORDS * 60).encode() if path == "/drawn" else page)
            self.wfile.flush()
            if path == "/drawn":
                time.sleep(HELD)
                self.wfile.write(b"<p>and the rest")
        except OSError:
            pass

    def log_message(self, *a): pass


server = ThreadingHTTPServer(("127.0.0.1", 0), Held)
threading.Thread(target=server.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{server.server_port}"


def hearth(**f): return sv.cmd({"do": "hearth", **f})


def watched(seconds, act):
    """Every frame of what `act` leads to in `seconds`, by the page's path."""
    hearth(watch=True)
    act()
    time.sleep(seconds)
    by = {}
    for frame in hearth(stop=True)["frames"]:
        for page in frame["pages"]:
            by.setdefault(page["path"], []).append({"t": frame["t"], **page})
    return by


def came(frames):
    """How long after the page was first there, loading, the glow came, in ms."""
    first = next((f["t"] for f in frames if f["loading"]), None)
    up = next((f["t"] for f in frames if f["up"]), None)
    return None if first is None or up is None else up - first


def whole(what, frames):
    """The glow of one slow page, from nothing to the page drawn."""
    after = came(frames)
    t.ok(f"{what}: it comes a quarter of a second in, no sooner", after is not None and 235 <= after <= 700, after)
    if after is None: return
    lit = [f for f in frames if f["up"]]
    t.ok(f"{what}: under the page, and filling its place", all(f["under"] and f["fills"] for f in lit),
         [f for f in lit if not (f["under"] and f["fills"])][:2])
    full = next((i for i, f in enumerate(frames) if f["up"] and f["glow"] >= 0.99), None)
    there = next((i for i, f in enumerate(frames) if f["page"] >= 0.999), None)
    if full is None or there is None:
        t.ok(f"{what}: the glow all there, and then the page", False, (full, there, frames[-1]))
        return
    bare = [f for f in frames[full:there] if f["glow"] < 0.99]
    t.ok(f"{what}: all of it under the page until the page is all there", full < there and not bare, (full, there, bare[:3]))
    gone = next((f["t"] for f in frames[there:] if not f["up"]), None)
    t.ok(f"{what}: and gone once it is", gone is not None and gone - frames[there]["t"] < 120 and not any(f["up"] for f in frames[-10:]),
         gone and gone - frames[there]["t"])


def never(what, frames):
    t.ok(f"{what}: none", bool(frames) and not any(f["up"] for f in frames), came(frames) if frames else "no page seen")


def opened(path):
    """A link opened in a new tab, in front."""
    return lambda: sv.sp("open", url=BASE + path)


def js(id, code): return lambda: sv.cmd({"do": "eval", "id": id, "js": code + "; 1"})


def lit(by): return {path: came(frames) for path, frames in by.items() if any(f["up"] for f in frames)}


def slow_pages():
    whole("nothing sent", watched(HELD + 1, opened("/silent")).get("/silent", []))
    whole("headers and no body, a dark page", watched(HELD + 1, opened("/headers-dark")).get("/headers-dark", []))
    never("a quick page", watched(1, opened("/quick")).get("/quick", []))


def something_to_show():
    never("a page drawn and still loading", watched(HELD + 0.6, opened("/drawn")).get("/drawn", []))
    id = sv.sp("open", url=BASE + "/again")["resultID"]
    time.sleep(0.8)
    never("a reload", watched(HELD + 0.6, js(id, "location.reload()")).get("/again", []))
    by = watched(HELD + 0.6, js(id, "location.href = '/silent-next'"))
    t.ok("a link followed in a page: none", "/silent-next" in by and not lit(by), (list(by), lit(by)))
    nap = sv.sp("open", url=BASE + "/again-nap")["resultID"]
    time.sleep(1)
    sv.sp("open", url=BASE + "/now")
    time.sleep(0.8)
    slept = sv.cmd({"do": "sleep", "id": nap})
    pictured = []
    by = watched(0.9, lambda: (sv.sp("select", id=nap), time.sleep(0.5), pictured.append(sv.cmd({"do": "kept", "id": nap}).get("cover"))))
    t.ok("a tab waking behind its picture: none", slept.get("asleep") is True and pictured[0] and not lit(by), (slept, pictured, lit(by)))


def nothing_of_the_web():
    by = watched(0.8, lambda: sv.cmd({"do": "press", "code": 17, "chars": "t", "mods": ["cmd"]}))
    t.ok("a new tab: none", not lit(by), lit(by))
    by = watched(0.8, lambda: sv.cmd({"do": "press", "code": 16, "chars": "y", "mods": ["cmd"]}))
    t.ok("a page of Lun's own: none", any((x["internal"] or "").endswith("history") for x in sv.sp("state")["tabs"]) and not lit(by), lit(by))
    by = watched(1, lambda: sv.sp("open", url="http://127.0.0.1:9/refused"))
    t.ok("a page that never came: none", not lit(by), lit(by))


def stopped():
    id = sv.sp("open", url=BASE + "/silent-stopped")["resultID"]
    time.sleep(0.8)
    up = [p["up"] for p in hearth()["pages"]]
    sv.cmd({"do": "key", "id": id, "code": 53, "text": "\x1b"})
    time.sleep(0.4)
    after = hearth()["pages"]
    t.ok("stopped with Escape: up, then gone", up == [True] and not any(p["up"] for p in after), (up, after))


def side_by_side():
    a = sv.sp("open", url=BASE + "/now")["resultID"]
    time.sleep(0.5)
    b = sv.sp("open", url=BASE + "/silent-left", foreground=False)["resultID"]
    by = watched(HELD + 1, lambda: sv.sp("pair", id=b, **{"with": a}, side="right"))
    whole("half of a split", by.get("/silent-left", []))
    never("the other half, drawn", by.get("/now", []))


def small_window():
    def act():
        sv.cmd({"do": "little", "what": BASE + "/silent-small"})
        sv.cmd({"do": "little", "what": "stage"})
    whole("a small window", [f for f in watched(HELD + 1, act).get("/silent-small", []) if f["in"] == "little"])
    sv.cmd({"do": "little", "what": "close"})


def peek():
    # Over a page of its own, so that only the peek's can glow.
    sv.sp("open", url=BASE + "/now")
    time.sleep(0.6)
    by = watched(HELD + 1, lambda: sv.cmd({"do": "peek", "url": BASE + "/silent-peek"}))
    whole("a peek", by.get("/silent-peek", []))
    never("the page behind it", by.get("/now", []))
    sv.cmd({"do": "peek", "url": "close"})
    time.sleep(0.4)
    sv.cmd({"do": "peek", "url": BASE + "/silent-kept"})
    time.sleep(0.6)
    kept = watched(HELD, lambda: sv.cmd({"do": "ui", "peeklink": "keep"})).get("/silent-kept", [])
    there = next((i for i, f in enumerate(kept) if f["page"] >= 0.999), None)
    t.ok("kept as a tab: it never goes until the page is all there", bool(there) and all(f["glow"] >= 0.99 for f in kept[:there]),
         (there, len(kept), [f for f in kept[:there] if f["glow"] < 0.99][:3]))


def breath():
    def breathes():
        """Of the page in front, once its glow is up."""
        until = time.time() + 1.2
        while time.time() < until:
            up = [p["breathes"] for p in hearth()["pages"] if p["up"]]
            if up: return up
            time.sleep(0.05)
        return []
    sv.sp("open", url=BASE + "/silent-behind")
    now = breathes()
    t.ok("in a window nobody looks at, it holds still", now == [False], now)
    hearth(looked=True)
    sv.sp("open", url=BASE + "/silent-looked")
    now = breathes()
    t.ok("looked at, it breathes", now == [True], now)
    hearth(reduceMotion=True)
    sv.sp("open", url=BASE + "/silent-still")
    now = breathes()
    t.ok("under Reduce Motion it is there and still", now == [False], now)


def from_last_time():
    """A tab the app came back with, not loaded until it is opened."""
    os.makedirs(sv.SUPPORT, exist_ok=True)
    tabs = [{"url": BASE + path, "title": path[1:]} for path in ("/now", "/silent-last")]
    json.dump({"tabs": tabs, "active": 0}, open(f"{sv.SUPPORT}/session.json", "w"))
    sv.launch()
    hearth(stage=True)
    last = next(x["id"] for x in sv.sp("state")["tabs"] if x["url"].endswith("/silent-last"))
    whole("a tab from last time", watched(HELD + 1, lambda: sv.sp("select", id=last)).get("/silent-last", []))


def main():
    try:
        sv.setup(sidebar=True, splitView=True)
        from_last_time()
        slow_pages()
        something_to_show()
        nothing_of_the_web()
        stopped()
        side_by_side()
        small_window()
        peek()
        breath()
    finally:
        t.done()
        sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
