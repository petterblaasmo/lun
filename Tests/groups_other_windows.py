#!/usr/bin/env python3
"""Tab groups in every window come back at launch (#1368), in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/groups_other_windows.py`
from a worktree. A fresh start (Browsers.startFresh) kept only the first
line of windows.json, so a second window went, with the group in it. The
switch for it, Start with a fresh window (`start.fresh`), is retired at off
(RetiredSettings.swift), but App.init reads it before a choice stored from
before is put aside, so that Mac's next launch is still a fresh one.

Each case: two windows, each with a named group of two pages and a loose
page beside it; quit; launch again; read every window's tabs and groups.

- shipped: the switch off, as Lun ships: everything comes back.
- settled: the retired settings applied (LUN_SETTLE=1), a stored "on" put
  aside by an earlier launch: everything comes back.
- upgrade: the same, with the "on" still stored at the second launch: a
  fresh start, the groups kept in both windows and the loose pages gone.
- forced: the switch on, in the test world where it isn't retired: the same.

Nothing here makes, shows or brings forward a window.
"""
import json
import os
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("groups-other-windows")


def launch(settle):
    """sv.launch, with LUN_SETTLE=1 when `settle`: the retired switches as
    the shipped app fixes them (RetiredSettings.applies)."""
    if os.path.exists(sv.SOCK): os.remove(sv.SOCK)
    before = sv.running()
    env = ["--env", "LUN_SETTLE=1"] if settle else []
    subprocess.run(["open", "-n", "-g", "-j", "--env", f"SEARCH_PROBE={sv.W}", *env, sv.APP])
    for _ in range(150):
        if os.path.exists(sv.SOCK): break
        time.sleep(0.1)
    time.sleep(2)
    sv.started.update((sv.running() - before) & sv.holding())


def windows(action=None, **f):
    req = {"do": "windows", **f}
    if action: req["action"] = action
    return sv.cmd(req)["windows"]


def open_in(n, name):
    r = sv.cmd({"do": "split", "action": "open", "url": f"{sv.BASE}/{name}", "window": n})["resultID"]
    time.sleep(0.7)
    return r


def group(n, **f): return sv.cmd({"do": "group", "window": n, **f})


def fill(n, tag):
    """A group "<tag> group" of two pages, and a loose page beside it."""
    a, b = open_in(n, f"{tag}-a"), open_in(n, f"{tag}-b")
    group(n, id=a, new=True, name=f"{tag} group")
    group(n, id=b, name=f"{tag} group")
    loose = open_in(n, f"{tag}-loose")
    group(n, id=loose, name="none")


def read_back():
    """Every window's groups, each as its name and its pages' paths."""
    out = []
    for w in windows():
        n = w["n"]
        urls = dict(zip(w["ids"], w["tabs"]))
        g = group(n)["groups"]
        out.append({
            "groups": {x["name"]: sorted(urls.get(t, "").rsplit("/", 1)[-1] for t in x["tabs"]) for x in g},
            "tabs": sorted(u.rsplit("/", 1)[-1] for u in w["tabs"] if u),
        })
    return out


def saved_groups():
    """The group names windows.json holds, across every window's rows."""
    try:
        records = json.load(open(f"{sv.SUPPORT}/windows.json"))
    except (OSError, ValueError):
        return []
    return sorted(g["name"] for r in records for row in r.get("rows", {}).values() for g in (row.get("groups") or []))


def case(t, name, fresh, settle, again=False, loose=True):
    print(f"-- {name}")
    sv.setup(**{"tabs.groups": True, "start.fresh": fresh})
    launch(settle)
    windows("new")
    fill(1, "one"); fill(2, "two")
    before = read_back()
    t.ok(f"{name}: two windows, a group of two in each",
         len(before) == 2 and [len(next(iter(w["groups"].values()), [])) for w in before] == [2, 2], before)
    sv.quit(); time.sleep(0.5)
    on_disk = saved_groups()
    if again:
        # A Mac that had the switch on and updates straight to this build:
        # its choice is still where it was until Preferences puts it aside.
        subprocess.run(["defaults", "write", sv.SUITE, "start.fresh", "-bool", "true"])
    launch(settle)
    after = read_back()
    groups = sorted(g for w in after for g in w["groups"])
    print(f"   windows {len(before)} -> {len(after)}; groups {sorted(g for w in before for g in w['groups'])} -> {groups}; "
          f"in windows.json at quit {on_disk}")
    t.ok(f"{name}: both windows come back", len(after) == 2, after)
    t.ok(f"{name}: each window's group comes back with its two pages",
         sorted((g, p) for w in after for g, p in w["groups"].items())
         == [("one group", ["one-a", "one-b"]), ("two group", ["two-a", "two-b"])], after)
    t.ok(f"{name}: the loose pages {'come back too' if loose else 'are left behind'}",
         [u for w in after for u in w["tabs"] if u.endswith("-loose")] == (["one-loose", "two-loose"] if loose else []), after)
    return len(after), groups


def main():
    t = sv.T()
    rows = []
    try:
        rows.append(("shipped (start.fresh off)",) + case(t, "shipped", fresh=False, settle=False))
        rows.append(("settled over a stored on",) + case(t, "settled", fresh=True, settle=True))
        rows.append(("settled, on stored again before launch",) + case(t, "upgrade", fresh=True, settle=True, again=True, loose=False))
        rows.append(("forced on (test world only)",) + case(t, "forced", fresh=True, settle=False, loose=False))
    finally:
        print()
        for name, n, groups in rows:
            print(f"   {name:42} windows {n}  groups {groups}")
        t.done(); sv.finish()
    sys.exit(1 if t.failed else 0)


main()
