#!/usr/bin/env python3
"""What scrolling a page costs, in a hidden probe: CPU time, not time on the clock.

Build first (`./build.sh`), then, with the display awake (`caffeinate -d -u -t 900 &`):

    python3 Tests/scroll_cost.py [--page article.html] [--out raw.json]
    python3 Tests/scroll_cost.py --before /path/to/older/Lun.app …
    python3 Tests/scroll_cost.py --glide …

- Strokes of two fingers up and down a long plain page, and a saved page of
  your own with `--page` (what lies beside the file is served with it): the
  processor time of the page's process, the GPU process and Lun, a stroke.
  With `--before`, the two builds run side by side and take turns, before,
  after, after, before, so whatever else the Mac is doing meets both.
- `--glide`: a plain mouse wheel's notches instead, one after another and in
  a spin, with the glide on and off (WheelGlide.swift), in the same page of
  this build, in the same turns.

The windows are staged far off every screen and drawn as if seen, with App
Nap off: hidden, a page hardly draws, and after half a minute macOS slows it
to a third. The processors' own count of instructions is read beside the
time: how fast a core runs changes the one, hardly the other. The numbers
said are medians of all turns, with the spread of the middle half.
"""
import argparse
import ctypes
import json
import os
import statistics
import subprocess
import sys
import threading
import time
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import copy_apart  # noqa: E402
import split_view as sv  # noqa: E402

libc = ctypes.CDLL("/usr/lib/libSystem.dylib")
timebase = (ctypes.c_uint32 * 2)()
libc.mach_timebase_info(ctypes.byref(timebase))
MS = timebase[0] / timebase[1] / 1e6


def used(pid):
    """(CPU ms, millions of instructions) the process has used so far: from
    rusage_info_v4, whose ten and more numbers follow a 16-byte UUID."""
    info = (ctypes.c_uint64 * 64)()
    if libc.proc_pid_rusage(int(pid), 4, ctypes.byref(info)) != 0:
        sys.exit(f"process {pid} is gone")
    return (info[2] + info[3]) * MS, info[31] / 1e6


PLAIN = ("<!doctype html><meta charset=utf-8><title>plain</title><style>body{margin:0;font:16px system-ui}p{margin:0;padding:10px}</style>"
         + "".join(f"<p>line {n}</p>" for n in range(3000))).encode()
SAVED = None


class H(BaseHTTPRequestHandler):
    def do_GET(self):
        name = self.path.split("?")[0].strip("/")
        body, kind = b"<!doctype html><title>start</title><p>start", "text/html"
        if name == "plain":
            body = PLAIN
        elif SAVED and name == "saved":
            body = SAVED.read_bytes()
        elif SAVED and name and "/" not in name and (SAVED.parent / name).is_file():
            body = (SAVED.parent / name).read_bytes()
            kind = {".svg": "image/svg+xml", ".png": "image/png", ".jpg": "image/jpeg", ".css": "text/css"}.get(Path(name).suffix, "application/octet-stream")
        self.send_response(200); self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)

    def log_message(self, *a): pass


class Lun:
    """One build, in a world of its own, beside the other."""
    def __init__(self, name, app):
        self.name, self.app = name, app
        self.here()
        sv.setup()
        before = sv.running()
        subprocess.run(["open", "-n", "-g", "-j", "--env", f"SEARCH_PROBE={sv.W}", app, "--args", "-NSAppSleepDisabled", "YES"])
        for _ in range(300):
            if os.path.exists(sv.SOCK): break
            time.sleep(0.1)
        time.sleep(2)
        self.pids = (sv.running() - before) & sv.holding()
        self.pid = int(next(iter(self.pids)))
        self.cmd({"do": "ui", "swipepages": True})

    def here(self):
        """split_view drives one probe: this one, from now on."""
        sv.APP, sv.WEBKIT = self.app, copy_apart.webkit(self.app)
        sv.use(f"scroll-cost-{self.name}")
        sv.started.clear(); sv.started.update(getattr(self, "pids", ()))

    def cmd(self, request):
        self.here()
        return sv.cmd(request)

    def load(self, url):
        # A page with one behind it: a swipe back could go somewhere.
        tab = self.cmd({"do": "split", "action": "open", "url": url.rsplit("/", 1)[0] + "/start"})["resultID"]
        self.cmd({"do": "wait", "id": tab, "seconds": 10})
        self.cmd({"do": "go", "id": tab, "url": url})
        self.cmd({"do": "wait", "id": tab, "seconds": 20})
        self.cmd({"do": "select", "id": tab})
        self.cmd({"do": "fullscreen", "id": tab, "stage": True})
        self.tab = tab
        time.sleep(1.5)
        # Seen, and drawing: a page nobody sees gets a frame a second.
        self.ev("window.__n = 0; (function f() { if (++__n < 1000 && !window.__stop) requestAnimationFrame(f) })(); 0")
        time.sleep(1)
        frames = self.ev("window.__stop = true; __n")
        if self.ev("document.visibilityState") != "visible" or frames < 40:
            sys.exit(f"{self.name}: the page isn't drawn as if seen ({frames} frames in a second)")
        self.web = next(t["process"] for t in self.cmd({"do": "tabs"})["tabs"] if t["id"] == tab)
        self.gpu = self.cmd({"do": "alive"})["gpu"]
        return frames

    def ev(self, js): return self.cmd({"do": "eval", "id": self.tab, "js": js}).get("value")

    def turn(self, does, count):
        """What `does` used of each process, for each of `count`."""
        pids = {"page": self.web, "gpu": self.gpu, "lun": self.pid}
        before = {k: used(p) for k, p in pids.items()}
        does()
        after = {k: used(p) for k, p in pids.items()}
        cost = {k: [(b - a) / count for a, b in zip(before[k], after[k])] for k in pids}
        cost["all"] = [sum(cost[k][n] for k in pids) for n in (0, 1)]
        return cost

    def strokes(self, count):
        """Fingers down the page and up it again: 600 points in 0.3 s, and the glide after."""
        moved = []
        def does():
            for n in range(count):
                was = self.ev("scrollY")
                self.cmd({"do": "wheel", "id": self.tab, "dx": 0, "dy": -600 if n % 4 < 2 else 600, "steps": 36, "ms": 300, "glide": 40})
                moved.append(abs(self.ev("scrollY") - was))
        cost = self.turn(does, count)
        if min(moved) < 300: sys.exit(f"{self.name}: a stroke didn't scroll ({moved})")
        cost["moved"] = statistics.median(moved)
        return cost

    def notches(self, smooth, gap, count=50):
        """A wheel's notches, `gap` ms apart, down the page and up again."""
        self.down = not getattr(self, "down", False)
        was = self.ev("scrollY")
        steps = []
        def does():
            steps.append(self.cmd({"do": "notches", "id": self.tab, "smooth": smooth, "notches": count, "gap": gap,
                                   "lines": -1 if self.down else 1, "look": False})["steps"])
        cost = self.turn(does, count)
        moved = abs(self.ev("scrollY") - was)
        if moved != 40 * count: sys.exit(f"{count} notches went {moved} points")
        cost["steps"] = steps[0]
        return cost

    def finish(self):
        self.here()
        sv.finish()


def said(turns, what, unit):
    """The median of the turns, and how far the middle half of them spreads."""
    values = sorted(t[what][unit] for t in turns)
    quarter = len(values) // 4
    return statistics.median(values), values[-1 - quarter] - values[quarter]


def table(title, raw, one, two):
    print(f"\n{title}\n{'':8}{one:>16}{two:>16}{'ratio':>8}    {'instructions':>12}, M{'ratio':>8}")
    for what in ("page", "gpu", "lun", "all"):
        (a, da), (b, db) = said(raw[one], what, 0), said(raw[two], what, 0)
        (c, _), (d, _) = said(raw[one], what, 1), said(raw[two], what, 1)
        print(f"{what:8}{a:8.1f} ±{da / 2:4.1f} ms{b:8.1f} ±{db / 2:4.1f} ms{b / a if a else 0:8.2f}    {c:6.0f} {d:6.0f}{d / c if c else 0:8.2f}")


def main():
    global SAVED
    ask = argparse.ArgumentParser()
    ask.add_argument("--page"); ask.add_argument("--before"); ask.add_argument("--app", default=sv.APP)
    ask.add_argument("--rounds", type=int, default=3); ask.add_argument("--strokes", type=int, default=8)
    ask.add_argument("--glide", action="store_true"); ask.add_argument("--out")
    given = ask.parse_args()
    for app in filter(None, (given.app, given.before)): copy_apart.check(app)
    SAVED = Path(given.page).resolve() if given.page else None
    srv = ThreadingHTTPServer(("127.0.0.1", 0), H); threading.Thread(target=srv.serve_forever, daemon=True).start()
    pages = ["plain"] + (["saved"] if SAVED else [])
    raw = {page: {} for page in pages}
    builds = {"after": given.app} if given.glide or not given.before else {"before": given.before, "after": given.app}
    for n in range(given.rounds):
        for page in pages:
            up = {}
            try:
                for name, app in builds.items():
                    up[name] = Lun(name, app)
                    up[name].load(f"http://127.0.0.1:{srv.server_port}/{page}")
                if given.glide:
                    lun = up["after"]
                    for gap in (250, 60):
                        for smooth in (False, True): lun.notches(smooth, gap, 10)
                        order = (False, True, True, False) if n % 2 == 0 else (True, False, False, True)
                        for smooth in order:
                            raw[page].setdefault(f"{gap} ms apart", {}).setdefault("glide" if smooth else "jump", []).append(lun.notches(smooth, gap))
                    continue
                for lun in up.values(): lun.strokes(4)
                order = list(up) + list(up)[::-1]
                for name in order if n % 2 == 0 else [x for pair in zip(order[1::2], order[::2]) for x in pair]:
                    raw[page].setdefault(name, []).append(up[name].strokes(given.strokes))
                    if name not in raw.setdefault("still", {}) or len(raw["still"][name]) <= n:
                        # The same time with nothing happening.
                        raw["still"].setdefault(name, []).append(up[name].turn(lambda: time.sleep(1.5 * 4), 4))
            finally:
                for lun in up.values(): lun.finish()
    if given.out: Path(given.out).write_text(json.dumps(raw, indent=1))
    for page in pages:
        if given.glide:
            for gap, kinds in raw[page].items():
                table(f"{page}, notches {gap}, a notch (last one in {kinds['glide'][-1]['steps']} steps)", kinds, "jump", "glide")
        elif len(builds) == 2:
            # Builds before the bench's points were points went eight times as far.
            far = [statistics.median(t["moved"] for t in raw[page][n]) for n in ("before", "after")]
            if max(far) > 1.1 * min(far): sys.exit(f"{page}: not the same strokes, {far} points each")
            table(f"{page}, a stroke", raw[page], "before", "after")
        else:
            print(f"\n{page}, a stroke:", {k: round(said(raw[page]["after"], k, 0)[0], 1) for k in ("page", "gpu", "lun", "all")}, "ms")
    if "still" in raw: print("\nstanding still as long:", {n: {k: round(said(t, k, 0)[0], 1) for k in ("page", "gpu", "lun")} for n, t in raw["still"].items()}, "ms")


if __name__ == "__main__":
    main()
