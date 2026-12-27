#!/usr/bin/env python3
"""The ceiling on what open pages hold together (PageLimit), in a hidden
probe: past it the pages used longest ago sleep, and macOS has their memory
back.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/memory_limit.py`; it
takes about four minutes, most of it waiting for the look Lun takes once a
minute. It uses the split suite's harness: started hidden, in a world of its
own, everything removed afterwards. No window is ever brought forward.

Four pages of about 215 MB each, with `sleep.limit` at 500 MB in place of the
share of this Mac's memory. Each page's process is watched by its pid, not
through the pages still open: a process kept after its page went would show.

Checked here: under the ceiling (3000 MB) nothing sleeps; past it, the pin in
the space on screen and the tab used longest ago sleep, no other, and their
processes end; the pass stops once the rest are under it; the page on screen
stays, and so does an old page whose process a page used just now shares.

`--many N` measures instead: N pages (40), three quarters of them pins on
screen, each used longer ago than the last, the rest tabs used just now, under
`--limit MB` (700). Prints pages awake, page processes, what they hold and
what Lun's own process holds, before and after two looks. PERF_APP=/path/to/
Lun.app measures another build.

What should stay awake is a pin on screen or used just now, here and there:
those are what macOS's own warning that memory is short leaves alone (Pressure
in Heavy.swift). It puts any other tab to sleep after five minutes, and on a
Mac that is building something it comes and goes.
"""
import ctypes
import json
import os
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("memory-limit")
if os.environ.get("PERF_APP"):
    sv.APP = os.environ["PERF_APP"]

MB = 1024 * 1024
LIMIT = 500


class Pages(BaseHTTPRequestHandler):
    def do_GET(self):
        name = self.path.strip("/")
        size = 200 if name.startswith("heavy") else int(name.split("-")[1]) if name.startswith("many") else 0
        # Random bytes, so none of it is compressed away.
        body = f"""<!doctype html><title>{name}</title><a id=link href="/child" target=_blank rel=opener>open</a>
<script>
window.keep = [];
for (let i = 0; i < {size}; i++) {{
  const a = new Uint8Array(1048576);
  for (let j = 0; j < 16; j++) crypto.getRandomValues(a.subarray(j * 65536, (j + 1) * 65536));
  keep.push(a);
}}
</script>""".encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), Pages)
threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{srv.server_port}"
libproc = ctypes.CDLL("/usr/lib/libproc.dylib")


def footprint(pid):
    """phys_footprint in MB, or None once the process is gone."""
    usage = (ctypes.c_uint64 * 40)()
    if libproc.proc_pid_rusage(int(pid), 2, ctypes.byref(usage)) != 0:
        return None
    return round(usage[9] / MB)


def processes():
    return set(sv.cmd({"do": "alive"})["processes"])


def tabs():
    return {x["id"]: x for x in sv.sp("state")["tabs"]}


def opened(name, wait=3.5):
    """A page opened in front, and the process it came with."""
    before = processes()
    id = sv.sp("open", url=f"{BASE}/{name}")["resultID"]
    time.sleep(wait)
    return id, processes() - before


def world(limit):
    sv.setup()
    subprocess.run(["defaults", "write", sv.SUITE, "sleep.limit", "-int", str(limit)])
    subprocess.run(["defaults", "write", sv.SUITE, "privacy.popupSites", "-array", "127.0.0.1"])
    sv.launch(measure=True)


def pages(limit, pinned=("heavy-pin", "heavy-newer", "parent")):
    world(limit)
    ids, pids = {}, {}
    for name in ["heavy-pin", "heavy-old", "heavy-newer", "heavy-recent", "parent"]:
        ids[name], pids[name] = opened(name)
    before = set(tabs())
    sv.cmd({"do": "click", "id": ids["parent"], "selector": "#link"})
    time.sleep(3)
    ids["child"] = next(iter(set(tabs()) - before), None)
    ids["front"], pids["front"] = opened("front")
    for name in pinned:
        sv.cmd({"do": "pin", "id": ids[name]})
    # Short of the half hour after which the clock alone puts a tab to sleep.
    for name, minutes in {"parent": 24, "child": 1, "heavy-pin": 22, "heavy-old": 20, "heavy-newer": 10, "heavy-recent": 2}.items():
        sv.sp("age", id=ids[name], seconds=minutes * 60)
    return ids, pids


def show(label, pids):
    held = {name: [footprint(p) for p in found] for name, found in pids.items()}
    total = sum(mb or 0 for found in held.values() for mb in found)
    print(f"  [{label}] {total} MB · " + " · ".join(
        f"{n} {'+'.join('gone' if mb is None else str(mb) for mb in found) or '-'}" for n, found in held.items()))
    return total


def asleep(ids):
    now = tabs()
    return {name for name, id in ids.items() if now[id]["asleep"]}


def under(t):
    ids, pids = pages(3000, ("heavy-pin", "heavy-old", "heavy-newer", "parent"))
    full = show("under it, before", pids)
    t.ok(f"under: the pages hold more than {LIMIT} MB, and less than 3000", LIMIT < full < 3000, full)
    time.sleep(80)
    show("under it, 80 s on", pids)
    t.ok("under: nothing sleeps", asleep(ids) == set(), asleep(ids))


def over(t):
    ids, pids = pages(LIMIT)
    full = show("over it, before", pids)
    t.ok(f"over: the pages hold more than {LIMIT} MB", full > LIMIT, full)
    t.ok("over: the page a link opened shares its opener's process", ids["child"] is not None and len(pids["parent"]) == 1
         and processes() == set().union(*pids.values()), (ids, pids, processes()))
    gone = set().union(pids["heavy-pin"], pids["heavy-old"])
    start = time.time()
    while time.time() - start < 90 and any(footprint(p) is not None for p in gone):
        time.sleep(0.5)
    print(f"  both gone {time.time() - start:.0f} s on")
    time.sleep(3)
    left = show("over it, after the look", pids)
    t.ok("over: the pin and the tab used longest ago sleep, no other", asleep(ids) == {"heavy-pin", "heavy-old"}, asleep(ids))
    t.ok("over: their processes end", all(footprint(p) is None for p in gone), gone)
    t.ok(f"over: what is left is under {LIMIT} MB", left <= LIMIT, left)
    st = sv.sp("state")
    t.ok("over: the pin keeps its place", st["tabs"][0]["id"] == ids["heavy-pin"] and ids["heavy-pin"] in st["pins"], st["pins"])
    time.sleep(65)
    t.ok("over: under it now, the next look leaves the rest alone", asleep(ids) == {"heavy-pin", "heavy-old"}, asleep(ids))
    back = sv.sp("select", id=ids["heavy-pin"])
    time.sleep(4)
    t.ok("over: the pin wakes when gone to", not tabs()[ids["heavy-pin"]]["asleep"], back.get("activeID"))


def many(n, limit, each):
    """N pages of `each` MB beside their own fifty or so, and the front one."""
    world(limit)
    ids, pids = [], set()
    for i in range(n):
        id, new = opened(f"many-{each}-{i}", wait=0.9)
        ids.append(id)
        pids |= new
    front, new = opened("front")
    pins = ids[: n * 3 // 4]
    for id in pins:
        sv.cmd({"do": "pin", "id": id})
    for i, id in enumerate(ids):
        # 26 minutes ago for the first pin, 6 for the last.
        sv.sp("age", id=id, seconds=60 * (26 - 20 * i / max(1, len(pins) - 1)) if id in pins else 30)
    app = sv.pids()[0]

    def state(when):
        now = tabs()
        alive = [p for p in processes() if footprint(p) is not None]
        row = {"when": when, "tabs": len(now), "awake": sum(1 for x in now.values() if x["built"]),
               "pinsAwake": sum(1 for id in pins if now[id]["built"]), "processes": len(alive),
               "pagesMB": sum(footprint(p) or 0 for p in alive), "appMB": footprint(app), "frontAwake": now[front]["built"]}
        # In the order they were used, which are asleep: the oldest, unbroken.
        order = [now[id]["asleep"] for id in ids]
        row["oldestFirst"] = order == sorted(order, reverse=True)
        print(json.dumps(row), flush=True)

    state("before")
    # Two looks, and time for the first to put them all to sleep. Those used
    # just now are still short of five minutes then.
    time.sleep(150)
    state("after")


def main():
    args = sys.argv[1:]
    val = lambda k, d: int(args[args.index(k) + 1]) if k in args else d
    if "--many" in args:
        try:
            many(val("--many", 40), val("--limit", 700), val("--each", 20))
        finally:
            sv.finish()
        return
    t = sv.T()
    try:
        under(t)
        over(t)
    finally:
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
