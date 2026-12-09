#!/usr/bin/env python3
"""Thousands of Arc pins brought in, and the browser still quick after (#1190).

Build first (`./build.sh`), then `python3 Tests/arc_many_pins.py [rounds]
[--pins N] [--loose] [--out FILE]`. PERF_APP=<path to Lun.app> times another
build (a copy kept for before/after).

A hidden probe (SEARCH_MEASURE=1, as shipped) is given a made-up Arc: two
profiles, eight spaces, N pinned tabs in all (3,600 by default, the report's
size; one space holds a third of them), a third of each space's in folders
among the rest. With Pinned rows on, they come in as pinned rows in
folders; with --loose (Pinned rows off) as tabs asleep. It is brought in
through the import, then timed:

- import: how long the import held the main thread, and its longest pass.
- after: 5 s idle once it is in: CPU, memory, how many tabs are rows and
  how many have a page built (none should: they come in asleep).
- select: pins picked in the big space, first visits and again.
- space: ⌃2 / ⌃1 between the big space and the next.
- scroll: the column scrolled (not staged).
- relaunch: quit and start again on what was brought in.

Prints one JSON line a round, and checks loose bounds (see BOUNDS) so a
return of the slowness fails. Nothing here makes, shows or brings forward a
window.
"""
import json
import os
import statistics
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("arc-many-pins")
if os.environ.get("PERF_APP"):
    sv.APP = os.environ["PERF_APP"]

ARGS = sys.argv[1:]
ROUNDS = int(ARGS[0]) if ARGS and ARGS[0].isdigit() else 1
PINS = int(ARGS[ARGS.index("--pins") + 1]) if "--pins" in ARGS else 3600
OUT = ARGS[ARGS.index("--out") + 1] if "--out" in ARGS else None
# --loose: Pinned rows off, as Lun starts, so Arc's pinned list comes in as
# tabs asleep at the end of each row. Without it, Pinned rows on (Set Up
# Like Arc): every page a pinned row, in Arc's folders.
LOOSE = "--loose" in ARGS
# Each space's share of the pins: the first a third of them, as one big
# space of everything tends to be.
SHARE = [12, 6, 4, 3, 4, 3, 2, 2]
# Generous, for a loaded Mac. Before the fixes, with pinned rows: the
# import held the main thread 8.6 s, a space switch 14.8 s, a scroll
# frame 1.5 s, a pick through its whole window; after, 0.7 s, 0.8 s, 70 ms
# and 0.3 s.
BOUNDS = {"importLongestMs": 2500, "selectLongestMs": 800, "spaceLongestMs": 2000, "scrollLongestMs": 300,
          "relaunchSpaceLongestMs": 1500, "idleAppCpuPct": 15, "built": 3}


def counts(n):
    a = [n * s // sum(SHARE) for s in SHARE]
    a[0] += n - sum(a)
    return a


def arc(n):
    """Two Arc profiles, four spaces each, n pinned tabs in all, a third of
    each space's in folders of six among the rest, a few favourites per
    profile."""
    root = f"{sv.SUPPORT}/Import/Arc"
    for prof in ("Default", "Profile 1"):
        os.makedirs(f"{root}/User Data/{prof}", exist_ok=True)
        Path(f"{root}/User Data/{prof}/History").write_bytes(b"")
    Path(f"{root}/User Data/Local State").write_text(json.dumps({"profile": {"info_cache": {
        "Default": {"name": "Personal"}, "Profile 1": {"name": "Work"}}}}))
    items, spaces, tops = [], [], []
    for s, count in enumerate(counts(n)):
        prof = {"default": {}} if s < 4 else {"custom": {"_0": {"directoryBasename": "Profile 1"}}}
        box = f"pin-{s}"
        kids, folder = [], None
        for i in range(count):
            tid = f"{box}-t{i}"
            # Sites of their own: no two pins one page.
            url = f"https://site{i % 97}.example{s}.com/page/{i}?q={i * 7}"
            items.append({"id": tid, "title": f"Arc page {s}.{i}, a title of a usual length",
                          "data": {"tab": {"savedURL": url, "savedTitle": f"Arc page {s}.{i}"}}})
            # A folder of six after every twelve pages, as Arc's lists
            # mix them: each stands under every page before it.
            if i % 18 >= 12:
                if i % 18 == 12:
                    folder = {"id": f"{box}-f{i}", "title": f"Folder {i // 18}", "data": {"list": {}}, "childrenIds": []}
                    items.append(folder)
                    kids.append(folder["id"])
                folder["childrenIds"].append(tid)
            else:
                kids.append(tid)
        items.append({"id": box, "childrenIds": kids})
        spaces.append({"title": f"Arc {s}", "profile": prof, "containerIDs": ["pinned", box]})
    for p, prof in enumerate(({"default": {}}, {"custom": {"_0": {"directoryBasename": "Profile 1"}}})):
        fav = f"fav-{p}"
        kids = [f"{fav}-{j}" for j in range(4)]
        for j, kid in enumerate(kids):
            items.append({"id": kid, "title": f"fav {p}.{j}",
                          "data": {"tab": {"savedURL": f"https://fav{j}.profile{p}.com/", "savedTitle": f"fav {p}.{j}"}}})
        items.append({"id": fav, "childrenIds": kids})
        tops += [prof, fav]
    sidebar = {"sidebar": {"containers": [{"spaces": spaces, "items": items, "topAppsContainerIDs": tops}]}}
    Path(f"{root}/StorableSidebar.json").write_text(json.dumps(sidebar))


def launch():
    if os.path.exists(sv.SOCK):
        os.remove(sv.SOCK)
    before = sv.running()
    t0 = time.time()
    subprocess.run(["open", "-n", "-g", "-j", "--env", f"SEARCH_PROBE={sv.W}", "--env", "SEARCH_MEASURE=1",
                    "--env", "SEARCH_PERF=1", sv.APP])
    for _ in range(1500):
        if os.path.exists(sv.SOCK):
            break
        time.sleep(0.02)
    sock = time.time() - t0
    time.sleep(0.5)
    sv.started.update((sv.running() - before) & sv.holding())
    return round(sock * 1000)


def rss(pid):
    out = subprocess.run(["ps", "-o", "rss=", "-p", str(pid)], capture_output=True, text=True).stdout.strip()
    return round(int(out) / 1024) if out else 0


def watch(seconds=5.0):
    w = sv.cmd({"do": "perfwatch", "seconds": seconds})
    pid = int(sv.pids()[0])
    return {"appCpuPct": round(w["cpuMs"] / seconds / 10, 1), "longestMs": w["longestMs"], "busyMs": w["busyMs"],
            "appMB": rss(pid), "tabs": w["tabs"], "inRows": w["inRows"], "built": w["built"], "asleep": w["asleep"]}


def med(xs):
    return round(statistics.median(xs), 1) if xs else None


def summ(rs, keys=("callMs", "longestMs", "busyMs")):
    return {k: med([r[k] for r in rs]) for k in keys} | {"maxLongestMs": max(r["longestMs"] for r in rs)}


def pick(index):
    """A pin picked, timed; held through the whole window (no pass ended
    in it), as long as the call took."""
    t0 = time.time()
    r = sv.cmd({"do": "perfselect", "index": index, "seconds": 0.8})
    if not r.get("passes"):
        r["longestMs"] = r["busyMs"] = round((time.time() - t0) * 1000)
    return r


def spacetimes(n=5):
    sw = []
    for j in range(n):
        t0 = time.time()
        r = sv.cmd({"do": "spacetime", "index": 2 if j % 2 == 0 else 1})
        # No pass ended in its 1.8 s: one held the main thread all along.
        ps_ = [p["ms"] for p in r["passes"]] or [round((time.time() - t0) * 1000)]
        sw.append({"callMs": r["callMs"], "longestMs": max(ps_), "busyMs": round(sum(ps_), 1)})
        time.sleep(0.3)
    return summ(sw[1:])


def measure(rnd):
    out = {"pins": PINS, "round": rnd, "rows": not LOOSE}
    sv.setup(sidebar=True, **{"start.fresh": False, "tabs.groups": True, "pins.list": not LOOSE})
    arc(PINS)
    launch()
    sv.cmd({"do": "resize", "width": 1280, "height": 820, "steps": 1})
    time.sleep(3)
    t0 = time.time()
    r = sv.cmd({"do": "perftimed", "seconds": 6, "inner": {"do": "import", "from": "Arc", "what": ["spaces"], "profile": "all"}})
    a = r["reply"].get("arc") or {}
    out["import"] = {"callMs": r["callMs"], "longestMs": r["longestMs"], "busyMs": r["busyMs"], "cpuMs": r["cpuMs"],
                     "wallMs": round((time.time() - t0) * 1000), "spaces": a.get("spaces"), "pins": a.get("pins"),
                     "tabs": a.get("tabs")}
    time.sleep(2)
    out["after"] = watch(5)
    # The big space: the first, whose row holds a third of every pin.
    sv.cmd({"do": "spacetime", "index": 1})
    time.sleep(1)
    count = len(sv.cmd({"do": "tabs"})["tabs"])
    picks = [i for i in (5, 40, 160, 400, 900, count - 3) if 0 <= i < count]
    first = [pick(i) for i in picks]
    again = [pick(i) for i in picks]
    out["selectFirst"] = summ(first)
    out["selectAgain"] = summ(again)
    out["space"] = spacetimes()
    sc = []
    for j in range(4):
        r = sv.cmd({"do": "paceframes", "kind": "scroll", "stage": False, "dy": -14 if j % 2 == 0 else 14,
                    "steps": 40, "glide": 50})
        sc.append({"callMs": r["stepMedianMs"], "longestMs": r["longestPass"], "busyMs": r["busyMs"]})
        time.sleep(0.3)
    out["scroll"] = summ(sc)
    sv.quit()
    time.sleep(1)
    sock = launch()
    sv.cmd({"do": "resize", "width": 1280, "height": 820, "steps": 1})
    time.sleep(3)
    log = sv.cmd({"do": "perfwatch", "seconds": 0.05})["log"]
    marks = log["marks"]
    out["relaunch"] = {"socketMs": sock, "restoreMs": round(marks.get("restored", 0) - marks.get("restoreStart", 0), 1),
                       "launchLongestMs": max((l[1] for l in log["long"]), default=0), "launchBusyMs": log["busyMs"]}
    out["relaunchIdle"] = watch(5)
    out["relaunchSpace"] = spacetimes()
    sv.quit()
    return out


def main():
    t = sv.T()
    rows = []
    try:
        for rnd in range(ROUNDS):
            res = measure(rnd)
            rows.append(res)
            line = json.dumps(res)
            print(line, flush=True)
            if OUT:
                with open(OUT, "a") as f:
                    f.write(line + "\n")
        got = {"importLongestMs": med([r["import"]["longestMs"] for r in rows]),
               "selectLongestMs": med([r["selectFirst"]["longestMs"] for r in rows]),
               "spaceLongestMs": med([r["space"]["longestMs"] for r in rows]),
               "scrollLongestMs": med([r["scroll"]["longestMs"] for r in rows]),
               "relaunchSpaceLongestMs": med([r["relaunchSpace"]["longestMs"] for r in rows]),
               "idleAppCpuPct": med([r["after"]["appCpuPct"] for r in rows]),
               "built": max(r["after"]["built"] for r in rows)}
        a = rows[0]["import"]
        t.ok("every pin came in", (a["pins"] or 0) + (a["tabs"] or 0) >= PINS, a)
        for k, bound in BOUNDS.items():
            t.ok(f"{k} {got[k]} ≤ {bound}", got[k] is not None and got[k] <= bound)
    finally:
        t.done()
        sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
