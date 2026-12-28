#!/usr/bin/env python3
"""A pin folder keeps its place among the pins past this window and this run
(#539), in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/pin_folder_places.py`. A folder
is put below two pins; then a second window, a relaunch and an import from a
made-up Arc have to lay the rows out in the same order. The place was saved
by the tabs' ids, new in every window and every run, so each of them drew the
folder above every pin. Nothing is shown.
"""
import json
import os
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("pin-folder-places")
t = sv.T()
ROWS = {"sidebar": True, "pins.list": True}


def pf(window=1, **f): return sv.cmd({"do": "pinfolder", "window": window, **f})


def lines(window=1): return [f"{x[1]} {x[2]}{'/' if x[0] == 'folder' else ''}" for x in pf(window, action="state")["lines"]]


def told(name, got, want):
    print("  drawn:", got)
    t.ok(name, got == want, f"wanted {want}")


def strangers():
    """The ids pin-folders.json places folders by that no pin of the space has."""
    time.sleep(0.5)
    pins = json.load(open(f"{sv.SUPPORT}/pins.json"))
    folders = json.load(open(f"{sv.SUPPORT}/pin-folders.json"))
    return [id for space, kept in folders.items() for f in kept for id in f.get("pinsAbove") or []
            if id not in {p["id"] for p in pins.get(space, [])}]


def arc():
    """Arc with one space: a page, a folder of one, a page."""
    root = f"{sv.SUPPORT}/Import/Arc"
    os.makedirs(f"{root}/User Data/Default", exist_ok=True)
    page = lambda name: {"id": name, "title": name, "data": {"tab": {"savedURL": f"{sv.BASE}/{name}", "savedTitle": name}}}
    items = [{"id": "pinnedBox", "childrenIds": ["first", "box", "last"]}, page("first"),
             {"id": "box", "title": "Arc", "data": {"list": {}}, "childrenIds": ["inside"]}, page("inside"), page("last")]
    Path(f"{root}/StorableSidebar.json").write_text(json.dumps({"sidebar": {"containers": [{
        "spaces": [{"title": "Fixture", "profile": {"default": {}}, "containerIDs": ["pinned", "pinnedBox"]}],
        "items": items}]}}))
    Path(f"{root}/User Data/Default/History").write_bytes(b"")


try:
    sv.setup(**ROWS); sv.launch()
    pins = {name: sv.page(name) for name in "abcd"}
    sv.page("front")
    for name in "abcd": pf(action="pin", id=pins[name])
    pf(action="new", name="Work", id=pins["d"])
    pf(action="carry", name="Work", over=pins["b"])
    placed = ["0 a", "0 b", "0 Work/", "1 d", "0 c"]
    told("put below a and b", lines(), placed)
    t.ok("saved by the pins' own ids", strangers() == [], strangers())
    sv.cmd({"do": "windows", "action": "new"})
    told("a second window has it there", lines(2), placed)
    sv.quit(); sv.launch(); time.sleep(1)
    told("so does a relaunch", lines(), placed)
    # Moved in this run, where every tab is new.
    c = next(o[0] for o in pf(action="state")["order"] if o[1] == "c")
    pf(action="carry", name="Work", over=c)
    moved = ["0 a", "0 b", "0 c", "0 Work/", "1 d"]
    told("put below c after it", lines(), moved)
    told("the second window follows", lines(2), moved)
    sv.quit(); sv.launch(); time.sleep(1)
    told("and a relaunch again", lines(), moved)
    sv.finish()

    sv.setup(**ROWS); arc(); sv.launch()
    sv.cmd({"do": "import", "from": "Arc", "what": ["spaces"]}); time.sleep(1)
    told("Arc's folder between its two pages", lines(), ["0 first", "0 Arc/", "1 inside", "0 last"])
finally:
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
