#!/usr/bin/env python3
"""The last tab closed with the floating new tab on (#1659), in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/floating_last_close.py`. It
uses the split suite's harness: started hidden in a world of its own, no
window shown or brought forward, everything removed afterwards. Started with
LUN_SETTLE=1, the retired switches as a person's Lun has them.

With New tab in a floating field on, putting down the only pin, or closing
the only tab, leaves the empty tab a window needs, and its field stands in
the middle of the page as ⌘T's does. It used to have a "New Tab" row of its
own in the column too, a tile beside the field, and that row stayed after
the pin was opened again. Now the column draws no row for it, and it goes
as soon as another tab is in front.

LUN_PICTURES keeps a picture of the window right after each close, light
and dark.
"""
import os
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("floating-last-close")
PICTURES = os.environ.get("LUN_PICTURES")
t = sv.T()


def launch():
    """sv.launch, with the retired switches as the shipped app fixes them."""
    if os.path.exists(sv.SOCK): os.remove(sv.SOCK)
    before = sv.running()
    subprocess.run(["open", "-n", "-g", "-j", "--env", f"SEARCH_PROBE={sv.W}", "--env", "LUN_SETTLE=1", sv.APP])
    for _ in range(150):
        if os.path.exists(sv.SOCK): break
        time.sleep(0.1)
    time.sleep(2)
    sv.started.update((sv.running() - before) & sv.holding())


def active(st):
    return next((x for x in st["tabs"] if x["id"] == st["activeID"]), None)


def loose(st):
    return [x["id"] for x in st["tabs"] if x["id"] not in st["pins"]]


def blanks(st):
    return [x["id"] for x in st["tabs"] if x["blank"] and x["id"] not in st["pins"]]


def column():
    """The tab in front's row in the column, if one is drawn, and the
    "+ New Tab" row's."""
    time.sleep(0.6)
    out = sv.cmd({"do": "columnscroll"})
    return out.get("live"), out.get("newTab")


def picture(name):
    if not PICTURES: return
    os.makedirs(PICTURES, exist_ok=True)
    for look in ("light", "dark"):
        sv.cmd({"do": "ui", "look": look}); time.sleep(0.6)
        sv.cmd({"do": "layershot", "path": f"{PICTURES}/{name}-{look}", "frames": 1, "wide": True, "stage": True})
    sv.cmd({"do": "ui", "look": "light"}); time.sleep(0.3)


def fresh():
    sv.quit()
    sv.setup(sidebar=True, **{"newtab.floating": True})
    launch()
    sv.cmd({"do": "resize", "width": 1000, "height": 600, "steps": 1})


def check_blank(st, what):
    now = active(st)
    t.ok(f"{what}: an empty tab is in front", now is not None and now["blank"], st)
    live, _ = column()
    t.ok(f"{what}: the column draws no row for it", live is None, live)


def main():
    try:
        # The pin put down, as in the report: one pin, no other tab.
        fresh()
        a = sv.page("a")
        sv.cmd({"do": "pin", "id": a})
        for id in loose(sv.sp("state")):
            sv.sp("close", id=id)
        sv.cmd({"do": "select", "id": a})
        st = sv.sp("state")
        t.ok("one pin, on screen, nothing else", st["pins"] == [a] and loose(st) == [] and st["activeID"] == a, st)
        st = sv.sp("closeTab", id=a)
        check_blank(st, "pin put down")
        picture("pin-put-down")
        sv.cmd({"do": "select", "id": a}); time.sleep(0.8)
        st = sv.sp("state")
        t.ok("the pin opened again is in front", st["activeID"] == a, st)
        t.ok("and the empty tab is gone", blanks(st) == [], st["tabs"])

        # The only tab, a page, closed.
        fresh()
        b = sv.page("b")
        for id in loose(sv.sp("state")):
            if id != b: sv.sp("close", id=id)
        st = sv.sp("state")
        t.ok("one tab, a page", loose(st) == [b], st)
        st = sv.sp("closeTab", id=b)
        check_blank(st, "last tab closed")
        picture("last-tab-closed")
        c = sv.page("c")
        st = sv.sp("state")
        t.ok("a page opened after is in front", st["activeID"] == c, st)
        t.ok("and the empty tab is gone", blanks(st) == [], st["tabs"])
        live, _ = column()
        t.ok("the page has its row", live is not None, live)
    finally:
        t.done(); sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
