#!/usr/bin/env python3
"""The address field, ⌘L and ⌘T take the keys at once in a very full window,
with AppKit's look for a field to offer a code in left on (#1450).

Build first (`./build.sh`), then `python3 Tests/field_full_window.py [rounds]
[--pins N] [--all] [--out FILE]`. PERF_APP=<path to Lun.app> times another
build.

AppKit's guess at password fields walks the window's views each time a
native field takes the keys; App.swift turns it off, and turns back on the
look for one-time codes that goes off with it on macOS 26. A hidden probe is
given arc_many_pins.py's made-up Arc, 3,600 pages by default and all but a
few in the space on show, and times each field taking the keys: how long the
main thread was held at most and in all, and the app's CPU (the number to
compare on a loaded Mac). Twice: as pinned rows in the
column, which makes only the rows in sight, and as tabs across the top,
which makes them all and is where the walk costs the most.

With --all the same build is also run with AppKit's defaults set on its
command line, which win over what the app registers:

- today: the guess off, nothing else (up to 0.4.8).
- neither: the guess on, as AppKit has it, and the walk back with it.

Nothing here makes, shows or brings forward a window.
"""
import itertools
import json
import os
import socket
import statistics
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import arc_many_pins as pins  # noqa: E402
import split_view as sv  # noqa: E402

sv.use("field-full-window")

ARGS = sys.argv[1:]
ROUNDS = int(ARGS[0]) if ARGS and ARGS[0].isdigit() else 1
GUESS, CODES = "-NSAutoFillHeuristicsEnabled", "-_NSEnableTextInputContextBasedAutoFill"
CASES = {"as built": []}
if "--all" in ARGS:
    CASES = {"today": [GUESS, "NO", CODES, "NO"], "as built": [], "neither": [GUESS, "YES"]}
SHAPES = ("column", "top")
# Held at most, in ms, by a field taking the keys. Generous, for a loaded Mac:
# thousands of tabs across the top are slow to lay out by themselves.
BOUND = {"column": 1500, "top": 4000}
# All but a few in one space, the one on show.
pins.SHARE = [400, 1, 1, 1, 1, 1, 1, 1]


def cmd(req, within=240):
    """sv.cmd with the patience a frozen window needs."""
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as c:
        c.settimeout(within)
        c.connect(sv.SOCK)
        c.sendall(json.dumps(req).encode() + b"\n")
        data = b""
        while chunk := c.recv(65536):
            data += chunk
            if data.endswith(b"\n"):
                break
    return json.loads(data)


def launch(arguments):
    if os.path.exists(sv.SOCK):
        os.remove(sv.SOCK)
    before = sv.running()
    subprocess.run(["open", "-n", "-g", "-j", "--env", f"SEARCH_PROBE={sv.W}", "--env", "SEARCH_MEASURE=1",
                    sv.APP, *(["--args", *arguments] if arguments else [])])
    for _ in range(600):
        if os.path.exists(sv.SOCK):
            break
        time.sleep(0.05)
    time.sleep(2)
    sv.started.update((sv.running() - before) & sv.holding())


def timed(inner, seconds=2):
    r = cmd({"do": "perftimed", "seconds": seconds, "inner": inner})
    return {"longestMs": r["longestMs"], "busyMs": r["busyMs"], "cpuMs": r["cpuMs"]}


def typing():
    return cmd({"do": "probe"}).get("responder")


def press(code, chars, *mods):
    return {"do": "press", "code": code, "chars": chars, "mods": list(mods)}


def escape():
    for _ in range(2):
        cmd(press(53, "\u001b"))
    time.sleep(0.5)


def measure(shape, arguments):
    sv.setup(sidebar=shape == "column", **{"start.fresh": False, "tabs.groups": True, "pins.list": shape == "column",
                                           "newtab.floating": True})
    pins.arc(pins.PINS)
    launch(arguments)
    cmd({"do": "resize", "width": 1280, "height": 820, "steps": 1})
    cmd({"do": "import", "from": "Arc", "what": ["spaces"], "profile": "all"})
    time.sleep(3)
    cmd({"do": "spacetime", "index": 1})
    cmd({"do": "perfselect", "index": 5, "seconds": 0.8})
    time.sleep(1)
    out = {"tabs": len(cmd({"do": "tabs"})["tabs"])}
    for name, inner in (("address", {"do": "field", "text": "a", "inline": True}),
                        ("cmdL", press(37, "l", "cmd")), ("cmdT", press(17, "t", "cmd"))):
        takes = []
        for _ in range(4):
            takes.append(timed(inner) | {"keys": typing()})
            escape()
        out[name] = {"longestMs": statistics.median(t["longestMs"] for t in takes),
                     "busyMs": statistics.median(t["busyMs"] for t in takes),
                     "cpuMs": statistics.median(t["cpuMs"] for t in takes),
                     "worstMs": max(t["longestMs"] for t in takes), "keys": sorted({str(t["keys"]) for t in takes})}
    sv.quit()
    return out


def main():
    if os.environ.get("PERF_APP"):
        sv.APP = os.environ["PERF_APP"]
    t = sv.T()
    try:
        for n in range(ROUNDS):
            for shape, (case, arguments) in itertools.product(SHAPES, CASES.items()):
                got = measure(shape, arguments)
                line = json.dumps({"round": n, "shape": shape, "case": case} | got)
                print(line, flush=True)
                if "--out" in ARGS:
                    with open(ARGS[ARGS.index("--out") + 1], "a") as f:
                        f.write(line + "\n")
                if case == "neither":
                    continue
                for field in ("address", "cmdL", "cmdT"):
                    t.ok(f"{shape}, {case}: {field} has the keys", got[field]["keys"] == ["AddressEditor"], got[field]["keys"])
                    t.ok(f"{shape}, {case}: {field} holds the window {got[field]['worstMs']} ms ≤ {BOUND[shape]}",
                         got[field]["worstMs"] <= BOUND[shape])
    finally:
        t.done()
        sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
