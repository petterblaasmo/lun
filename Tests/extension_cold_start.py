#!/usr/bin/env python3
"""Every extension's worker comes up at a cold start, and how long they take,
in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/extension_cold_start.py
[--starts N] [--against <another Lun.app>]`. A world of its own with
split_view.py's harness, started hidden; everything is removed afterwards.
With --against, the two builds start in turns, for a before and an after.

Extensions start one after another: started all at once, WebKit has failed
some of their workers and never tried them again. Each waits for the worker
before it to be up, where every one used to take a fixed pause. Eight local
extensions with workers (three of half a megabyte, two of them modules) are
installed once, and Lun is quit and started again N times. Checked: at each
start every worker came up by itself, once, and answers a page; Lun never
had to restart one. Printed: when they had all started, from the app's own
start.
"""
import argparse
import json
import os
import shutil
import statistics
import subprocess
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import copy_apart  # noqa: E402
import split_view as sv  # noqa: E402

parser = argparse.ArgumentParser()
parser.add_argument("--starts", type=int, default=5)
parser.add_argument("--against")
args = parser.parse_args()
BUILDS = {"this": sv.APP}
if args.against:
    copy_apart.check(args.against)
    BUILDS["against"] = args.against
COUNT = 8
up = []


class Pages(sv.H):
    def do_GET(self):
        if not self.path.startswith("/up/"): return super().do_GET()
        up.append((time.time(), int(self.path[4:])))
        self.send_response(204)
        self.end_headers()


sv.srv.RequestHandlerClass = Pages


def build(folder, n):
    folder.mkdir()
    heavy = f"const pile = {json.dumps(['x' * 60 + str(i) for i in range(6000)])};\n" if n % 3 == 0 else ""
    # Half of them wait for the browser's start, half for nothing but a message.
    waits = "chrome.runtime.onStartup.addListener(() => {}); chrome.runtime.onInstalled.addListener(() => {});\n" if n % 2 == 0 else ""
    (folder / "manifest.json").write_text(json.dumps({
        "manifest_version": 3, "name": f"Cold {n}", "version": "1.0", "description": "Says when its worker is up.",
        "background": {"service_worker": "bg.js", **({"type": "module"} if n in (2, 5) else {})},
        "permissions": ["storage"], "host_permissions": ["http://127.0.0.1/*"],
        "content_scripts": [{"matches": ["http://127.0.0.1/*"], "js": ["content.js"]}],
    }))
    (folder / "bg.js").write_text(heavy + waits + f"""
chrome.runtime.onMessage.addListener((m, sender, reply) => {{ reply('here'); }});
fetch('{sv.BASE}/up/{n}', {{ credentials: 'omit', mode: 'no-cors' }}).catch(() => {{}});
""")
    (folder / "content.js").write_text(f"""
if (location.pathname === '/ask') chrome.runtime.sendMessage('hi')
  .then((r) => {{ document.documentElement.dataset.e{n} = r || 'nothing'; }}, (e) => {{ document.documentElement.dataset.e{n} = String(e); }});
""")


def use(name):
    sv.APP = BUILDS[name]
    sv.use("ext-cold-start-" + name)


def launch():
    """Started, and how long until its extensions had."""
    if os.path.exists(sv.SOCK): os.remove(sv.SOCK)
    before, begun = sv.running(), time.time()
    subprocess.run(["open", "-n", "-g", "-j", "--env", f"SEARCH_PROBE={sv.W}", sv.APP, "--args", "-NSAppSleepDisabled", "YES"])
    took = None
    while took is None and time.time() - begun < 40:
        try:
            if sv.cmd({"do": "extensions"})["started"]: took = time.time() - begun
        except (OSError, RuntimeError, ValueError):
            pass
        time.sleep(0.03)
    sv.started.update((sv.running() - before) & sv.holding())
    return begun, took


def main():
    t = sv.T()
    work = Path(tempfile.mkdtemp(prefix="lun-cold-start-"))
    took = {name: [] for name in BUILDS}
    wrong = {name: [] for name in BUILDS}
    try:
        for n in range(COUNT): build(work / str(n), n)
        for name in BUILDS:
            use(name)
            sv.setup()
            launch()
            for n in range(COUNT):
                sv.cmd({"do": "ext-folder", "path": str(work / str(n)), "yes": True})
                for _ in range(80):
                    if any(x["name"] == f"Cold {n}" and x["loaded"] for x in sv.cmd({"do": "extensions"})["extensions"]): break
                    time.sleep(0.25)
            time.sleep(3)
            sv.quit()
        for turn in range(args.starts):
            for name in list(BUILDS)[::1 if turn % 2 == 0 else -1]:
                use(name)
                up.clear()
                begun, all_started = launch()
                time.sleep(1.5)
                came = [n for at, n in list(up)]
                page = sv.cmd({"do": "open", "url": f"{sv.BASE}/ask"})["id"]
                answers, end = {}, time.time() + 9
                while time.time() < end and len(answers) < COUNT:
                    answers = json.loads(sv.ev(page, "JSON.stringify(document.documentElement.dataset)") or "{}")
                    time.sleep(0.1)
                restarted = [x["name"] for x in sv.cmd({"do": "extensions"})["extensions"] if any("restarted" in r for r in x["reported"])]
                sv.quit()
                if all_started: took[name].append(all_started)
                found = {"not up": sorted(set(range(COUNT)) - set(came)), "up twice": sorted({n for n in came if came.count(n) > 1}),
                         "no answer": [n for n in range(COUNT) if answers.get(f"e{n}") != "here"], "restarted": restarted}
                if all_started is None or any(found.values()): wrong[name].append((turn, all_started, found))
        for name in BUILDS:
            t.ok(f"{name}: {args.starts} cold starts, {COUNT} workers up and answering at each", not wrong[name], wrong[name])
            if took[name]:
                print(f"       all started {statistics.median(took[name]):.2f} s after the app ({min(took[name]):.2f}–{max(took[name]):.2f})")
    finally:
        for name in BUILDS:
            use(name)
            sv.finish()
        shutil.rmtree(work, ignore_errors=True)
    return t


if __name__ == "__main__":
    result = main()
    result.done()
    sys.exit(1 if result.failed else 0)
