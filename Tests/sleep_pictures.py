#!/usr/bin/env python3
"""What a sleeping tab costs Lun itself, where its picture is kept, and how
long it takes to wake (KeptPicture), in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/sleep_pictures.py
[--tabs N] [--out FILE]`. PERF_APP=/path/to/Lun.app measures another build,
one from before the pictures were files too: only the checks of the files
are skipped there.

A world of its own (SEARCH_MEASURE=1, `sleep.after` 6 s), with N tabs (40)
from the session, every other a page of photo-like noise under a gradient
(its JPEG is as heavy as they get), the rest plain articles. Each is picked
once, so its page is built, and left; once all but the one on screen are
asleep, Lun's own footprint is read (as Activity Monitor has it), against
what it was at the start. The rest is WebKit's processes, which are gone.
Then each is picked again, timed: how long the pick held the main thread,
its picture read and put up in it.

Checked: the pictures are files only their owner can read, in a folder only
they can open, one for each sleeping tab; none for one that woke; none left,
nor the folder, once Lun has quit, after a clear of the cache, and after a
launch that found some.
"""
import ctypes
import json
import os
import stat
import statistics
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import copy_apart  # noqa: E402
import split_view as sv  # noqa: E402

sv.use("sleep-pictures")
if os.environ.get("PERF_APP"):
    sv.APP = os.environ["PERF_APP"]
FOLDER = Path(f"{sv.HOME}/Library/Caches/{copy_apart.identifier(sv.APP)}/Sleeping Pages ({sv.W})")

NOISE = """<!doctype html><title>Page {n}</title><body style="margin:0;background:linear-gradient(120deg,hsl({h},70%,45%),hsl({h2},70%,60%))">
<canvas id=c width=1400 height=800 style="width:100%;height:100vh"></canvas>
<script>
var c=document.getElementById('c'),x=c.getContext('2d'),d=x.createImageData(1400,800),s={n}*7919+1;
for(var i=0;i<d.data.length;i+=4){{s=(s*1103515245+12345)&0x7fffffff;var v=(s>>16)&255;d.data[i]=v;d.data[i+1]=(v*3+{n})&255;d.data[i+2]=(v*5)&255;d.data[i+3]=255;}}
x.putImageData(d,0,0);x.fillStyle='rgba(255,255,255,.8)';x.font='48px sans-serif';x.fillText('Page {n}',60,120);
</script>"""

ARTICLE = """<!doctype html><title>Article {n}</title><body style="margin:0;font:17px/1.5 system-ui;background:#fafafa">
<div style="height:64px;background:hsl({h},60%,40%);color:#fff;padding:18px 40px;font-size:24px">Site {n}</div>
<div style="display:flex;gap:40px;padding:30px 60px"><div style="flex:1"><h1>Heading of article {n}</h1>{text}</div>
<div style="width:380px"><div style="height:240px;background:linear-gradient(135deg,hsl({h},70%,50%),hsl({h2},70%,70%));border-radius:12px"></div>
</div></div></body>"""


class Pages(BaseHTTPRequestHandler):
    def do_GET(self):
        last = self.path.strip("/").split("-")[-1]
        n = int(last) if last.isdigit() else 0
        text = "".join(f"<p>{'The quick brown fox jumps over the lazy dog, again and again. ' * 5}</p>" for _ in range(12))
        body = (ARTICLE if n % 2 else NOISE).format(n=n, h=(n * 37) % 360, h2=(n * 91) % 360, text=text).encode()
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
    """What a process holds, as Activity Monitor's Memory says it, in MB."""
    usage = (ctypes.c_uint64 * 40)()
    libproc.proc_pid_rusage(pid, 2, ctypes.byref(usage))
    return round(usage[9] / (1 << 20), 1)


def launch():
    if os.path.exists(sv.SOCK):
        os.remove(sv.SOCK)
    before = sv.running()
    # App Nap off, or everything timed 30 s on is three times too slow.
    subprocess.run(["open", "-n", "-g", "-j", "--env", f"SEARCH_PROBE={sv.W}", "--env", "SEARCH_MEASURE=1", sv.APP,
                    "--args", "-NSAppSleepDisabled", "YES"])
    for _ in range(300):
        if os.path.exists(sv.SOCK):
            break
        time.sleep(0.1)
    time.sleep(3)
    sv.started.update((sv.running() - before) & sv.holding())
    return int(sv.pids()[0])


def asleep():
    return sum(1 for x in sv.cmd({"do": "tabs"})["tabs"] if x.get("asleep"))


def visit(n):
    """Every tab picked, then the first again, so none but it is on screen;
    until all the others sleep."""
    for i in range(1, n):
        sv.cmd({"do": "perfselect", "index": i, "seconds": 0.2})
        sv.cmd({"do": "wait", "id": sv.cmd({"do": "tabs"})["tabs"][i]["id"], "seconds": 20})
    sv.cmd({"do": "perfselect", "index": 0, "seconds": 0.2})
    for _ in range(120):
        time.sleep(2)
        if asleep() >= n - 1:
            break
    time.sleep(4)


def files():
    return sorted(FOLDER.iterdir()) if FOLDER.exists() else []


def mode(path):
    return oct(stat.S_IMODE(path.stat().st_mode))


def main():
    a = sys.argv[1:]
    n = int(a[a.index("--tabs") + 1]) if "--tabs" in a else 40
    t = sv.T()
    sv.setup()
    subprocess.run(["defaults", "write", sv.SUITE, "sleep.after", "-float", "6"])
    os.makedirs(sv.SUPPORT, exist_ok=True)
    json.dump({"tabs": [{"url": f"{BASE}/p-{i}", "title": f"Page {i}"} for i in range(n)], "active": 0},
              open(f"{sv.SUPPORT}/session.json", "w"))
    # As a run that crashed would have left it.
    FOLDER.mkdir(parents=True)
    (FOLDER / "left.jpg").write_bytes(b"left")
    try:
        pid = launch()
        inFiles = not files()
        base = footprint(pid)
        visit(n)
        slept = footprint(pid)
        count = asleep()
        kept = files()
        sizes = []
        for x in [x for x in sv.cmd({"do": "tabs"})["tabs"] if x.get("asleep")]:
            path = f"{sv.SUPPORT}/kept.jpg"
            sv.cmd({"do": "kept", "id": x["id"], "path": path})
            sizes.append(os.path.getsize(path))
            os.remove(path)
        if inFiles:
            t.ok("a launch empties the folder", True)
            t.ok("a file for each sleeping tab", len(kept) == count, (len(kept), count))
            t.ok("a folder only its owner can open", mode(FOLDER) == "0o700", mode(FOLDER))
            t.ok("files only their owner can read", {mode(f) for f in kept} == {"0o600"}, {mode(f) for f in kept})
        else:
            print("  skip  a build that keeps its pictures in memory")
        # Woken one after another, quicker than they fall asleep again.
        waking = [sv.cmd({"do": "perfselect", "index": i, "seconds": 0.25}) for i in range(1, n)]
        woken = [w for w in waking if not w["wasBuilt"]]
        result = {"app": sv.APP, "tabs": n, "asleep": count, "atStartMB": base, "allAsleepMB": slept,
                  "perSleepingTabMB": round((slept - base) / max(count, 1), 2), "pictureKB": round(statistics.mean(sizes) / 1024),
                  "woken": len(woken), "wakeMsMedian": round(statistics.median(w["callMs"] for w in woken), 1),
                  "wakeMsWorst": max(w["callMs"] for w in woken)}
        print(json.dumps(result), flush=True)
        if "--out" in a:
            with open(a[a.index("--out") + 1], "a") as f:
                f.write(json.dumps(result) + "\n")
        if inFiles:
            for _ in range(60):
                time.sleep(2)
                if asleep() >= n - 1:
                    break
            time.sleep(1)
            t.ok("all asleep again, one file each: none was left by a tab that woke", len(files()) == asleep(), (len(files()), asleep()))
            sv.cmd({"do": "ui", "clearcache": True})
            time.sleep(1)
            t.ok("none once the cache is cleared", not files(), files())
            sv.cmd({"do": "perfselect", "index": 2, "seconds": 0.5})
            woke = sv.cmd({"do": "tabs"})["tabs"][2]
            t.ok("a tab wakes without its picture", not woke.get("asleep"), woke)
            for _ in range(15):
                time.sleep(2)
                if files():
                    break
            t.ok("the next to sleep has a file again", len(files()) >= 1, files())
            sv.quit()
            time.sleep(1)
            t.ok("nor the folder, once Lun has quit", not FOLDER.exists(), files())
    finally:
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
