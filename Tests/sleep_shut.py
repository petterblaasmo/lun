#!/usr/bin/env python3
"""The last window closed over many loaded tabs, in a hidden probe: how long
the app stops answering, how much memory it takes before any comes back, and
how long until every page is let go (Browser.sleepShut, #1411).

Build first (`./build.sh`), then `python3 Tests/sleep_shut.py [--tabs N]
[--rounds R] [--width W] [--height H]`. PERF_APP=/path/to/Lun.app measures
another build (a copy kept for before/after).

Checked: every page is let go, within ten seconds; on the way there the app
and its pages take little more than they had; the window back half way stops
the rest at once and has the tab in front loaded; quitting half way keeps
every tab.

A stall is read from outside, so any build can be measured: the bench's
socket is answered on the main thread, and one short question is asked of it
straight after another. The longest wait for an answer is the longest the
main thread was held. Memory is the footprint Activity Monitor shows, read
every few milliseconds from the kernel: the app's own, its drawing
process's, and everything together with the pages'.

Started with SEARCH_MEASURE, in a world of its own, removed afterwards. No
window is ever made or brought forward.
"""
import ctypes
import json
import os
import socket
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("sleep-shut")
if os.environ.get("PERF_APP"):
    sv.APP = os.environ["PERF_APP"]
MB = 1024 * 1024


def option(name, otherwise):
    return int(sys.argv[sys.argv.index(name) + 1]) if name in sys.argv else otherwise


TEXT = ("Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor incididunt ut labore "
        "et dolore magna aliqua. Ut enim ad minim veniam, quis nostrud exercitation ullamco laboris. ")


class Page(BaseHTTPRequestHandler):
    """A page the size of a usual article: text, cards in colour, a drawn
    picture, and about 20 MB of its own."""

    def do_GET(self):
        n = int(self.path.rsplit("/", 1)[-1]) if self.path.rsplit("/", 1)[-1].isdigit() else 0
        cards = "".join(f"<div class=c style='background:linear-gradient(90deg,hsl({(n * 37 + i * 11) % 360},70%,50%),"
                        f"hsl({i * 29 % 360},70%,60%))'>{i}</div>" for i in range(60))
        body = f"""<!doctype html><meta charset=utf-8><title>page {n}</title>
<style>.c{{display:inline-block;width:180px;height:120px;margin:6px;border-radius:12px;box-shadow:0 4px 14px #0006}}</style>
<canvas id=c width=1200 height=500></canvas>{cards}{"".join(f"<h2>{s}</h2><p>{TEXT * 6}</p>" for s in range(30))}
<script>window.keep = new Float64Array(2.5e6).fill({n} + .5);
const g = document.getElementById('c').getContext('2d');
for (let i = 0; i < 900; i++) {{ g.fillStyle = `hsl(${{i * 7 % 360}},70%,50%)`; g.fillRect(i * 37 % 1200, i * 53 % 500, 40, 40) }}
sessionStorage.setItem('draft', 'kept {n}')</script>""".encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), Page)
threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{srv.server_port}"

libproc = ctypes.CDLL("/usr/lib/libproc.dylib")


def footprint(pid):
    """phys_footprint in bytes (rusage_info_v0's 8th number after its UUID), 0 once the process is gone."""
    info = (ctypes.c_uint64 * 64)()
    return info[9] if libproc.proc_pid_rusage(int(pid), 0, ctypes.byref(info)) == 0 else 0


class Watch:
    """Asks and weighs from its own threads until stopped."""

    def __init__(self, app, gpu, web):
        self.app, self.gpu, self.web = app, gpu, web
        self.waits, self.weights, self.going = [], [], True
        self.threads = [threading.Thread(target=f, daemon=True) for f in (self.ask, self.weigh)]
        for t in self.threads:
            t.start()

    def ask(self):
        while self.going:
            at = time.perf_counter()
            with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as c:
                c.settimeout(30)
                c.connect(sv.SOCK)
                # Not a command: turned away on the main thread, with nothing
                # else done for it.
                c.sendall(b"-\n")
                while c.recv(4096):
                    pass
            self.waits.append((at, time.perf_counter() - at))
            time.sleep(0.001)

    def weigh(self):
        while self.going:
            at = time.perf_counter()
            app, gpu = footprint(self.app), footprint(self.gpu)
            self.weights.append((at, app, gpu, app + gpu + sum(footprint(p) for p in self.web)))
            time.sleep(0.004)

    def stop(self):
        self.going = False
        for t in self.threads:
            t.join()

    def between(self, a, b):
        waits = [w * 1000 for at, w in self.waits if a <= at < b]
        weights = [w for w in self.weights if a <= w[0] < b]
        return waits, weights


def filled(n):
    """The probe started, with n tabs loaded: their ids."""
    sv.setup()
    sv.launch(measure=True)
    sv.cmd({"do": "resize", "width": option("--width", 1440), "height": option("--height", 900), "steps": 1})
    ids = []
    for i in range(n):
        ids.append(sv.sp("open", url=f"{BASE}/p/{i}")["resultID"])
        time.sleep(0.35)
    for _ in range(60):
        tabs = {t["id"]: t for t in sv.sp("state")["tabs"]}
        if all(tabs[i]["built"] and tabs[i]["awakeReason"] in ("", "on screen") for i in ids):
            break
        time.sleep(0.5)
    time.sleep(6)
    return ids


def shut():
    """The window closed; when it was asked to. The answer comes 0.6 s later,
    with the sleeping well under way."""
    began = time.perf_counter()
    sv.cmd({"do": "windows", "action": "close", "n": 1})
    return began


def measure(n):
    ids = filled(n)
    here = sv.cmd({"do": "alive"})
    web = here["processes"]
    watch = Watch(sv.pids()[0], here["gpu"], web)
    time.sleep(4)
    began = shut()
    # Seen from the pages' processes, so nothing more is asked of the app.
    let = None
    while let is None and time.perf_counter() - began < 60:
        if not any(footprint(p) for p in web):
            let = time.perf_counter() - began
        time.sleep(0.02)
    time.sleep(3)
    watch.stop()
    end = time.perf_counter()
    still, before = watch.between(began - 3.5, began - 0.1)
    waits, after = watch.between(began, end)
    rest = {k: max(w[k] for w in before) for k in (1, 2, 3)}
    peak = {k: max(w[k] for w in after) for k in (1, 2, 3)}
    tabs = {t["id"]: t for t in sv.sp("state")["tabs"]}
    out = {
        "tabs": n, "loaded": here["built"],
        "stallIdleMs": round(max(still), 1), "stallMs": round(max(waits), 1),
        "over16Ms": sum(1 for w in waits if w > 16), "heldMs": round(sum(w for w in waits if w > 16)),
        "appMB": round(rest[1] / MB), "appPeakMB": round(peak[1] / MB),
        "gpuMB": round(rest[2] / MB), "gpuPeakMB": round(peak[2] / MB),
        "allMB": round(rest[3] / MB), "allPeakMB": round(peak[3] / MB), "allAfterMB": round(after[-1][3] / MB),
        "letGoS": let and round(let, 2), "asleep": sum(tabs[i]["asleep"] for i in ids),
    }
    sv.quit()
    return out


def soon(request, after):
    """Sent without waiting for the answer, which a window's command gives
    0.6 s late: most of a small window's tabs sleep in that time."""
    threading.Thread(target=lambda: sv.cmd(request), daemon=True).start()
    time.sleep(after)


def back(n, t):
    """The window back half way: whatever sleeps then is all that does."""
    ids = filled(n)
    front = next(x["id"] for x in sv.sp("state")["tabs"] if x["awakeReason"] == "on screen")
    soon({"do": "windows", "action": "close", "n": 1}, 0.25)
    soon({"do": "windows", "action": "new"}, 0.03)
    asleep = [x["id"] for x in sv.sp("state")["tabs"] if x["asleep"]]
    time.sleep(6)
    tabs = {x["id"]: x for x in sv.sp("state")["tabs"]}
    after = [i for i in ids if tabs[i]["asleep"]]
    print(f"  window back with {len(asleep)} of {n} asleep; 6 s later {len(after)} are")
    t.ok("back: some still had their page", len(asleep) < n, len(asleep))
    t.ok("back: no tab falls asleep after", set(after) <= set(asleep), sorted(set(after) - set(asleep)))
    t.ok("back: the tab in front has its page", tabs[front]["built"] and not tabs[front]["asleep"], tabs[front])
    sv.quit()


def quitting(n, t):
    """Quit half way: the session on disk still has every tab."""
    filled(n)
    urls = [x["url"] for x in sv.sp("state")["tabs"] if x["url"]]
    soon({"do": "windows", "action": "close", "n": 1}, 0.25)
    asleep = sum(x["asleep"] for x in sv.sp("state")["tabs"])
    sv.quit()
    kept = [x["url"] for x in sv.session()["tabs"] if x.get("url")]
    t.ok(f"quit with {asleep} of {n} asleep: every tab is kept", kept == urls and len(kept) >= n, kept)


def main():
    t = sv.T()
    n, rounds = option("--tabs", 36), option("--rounds", 1)
    try:
        for _ in range(rounds):
            run = measure(n)
            print(" ", json.dumps(run))
            t.ok("every page is let go", run["asleep"] == n and run["letGoS"], run["asleep"])
            t.ok("within ten seconds", run["letGoS"] and run["letGoS"] < 10, run["letGoS"])
            more = run["allPeakMB"] - run["allMB"]
            t.ok(f"on the way, little more memory than before ({more} MB, < 250)", more < 250, more)
        back(n, t)
        quitting(n, t)
    finally:
        t.done()
        sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
