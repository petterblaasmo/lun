#!/usr/bin/env python3
"""A pinned split given a name of its own, from its right-click menu, in a
hidden probe.

Build first (`./build.sh debug`), then `python3 Tests/split_name.py`. The
split suite's harness, in a world of its own: the bench's `columnmenu` reads
the menu a right-click at a point would bring up and picks from it, and
`tab-type` types in the row's own field.

Checked: Rename Split… is a pinned split's alone; the name typed is kept on
both pins and with the session, and the row is one line, so what is under it
moves up; a relaunch has it; unpinned, the split keeps it; emptied, the two
titles are back, and nothing of it is left in the files.
"""
import json
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("split-name")
t = sv.T()
RENAME = "Split View › Rename Split…"


def name():
    st = sv.sp("state")
    return st["splits"][0]["name"] if st["splits"] else None


def menu(y, **f): return sv.cmd({"do": "columnmenu", "x": 60, "y": y, **f})


def titles(lines, above=""):
    """Every line of a menu, one in a submenu as "Split View › Rotate Split"."""
    return [t for line in lines for t in [above + line["title"], *titles(line.get("lines", []), above + line["title"] + " › ")]]


def offering(title):
    """The points down the column whose right-click offers `title`."""
    return [y for y in range(30, 400, 4) if title in titles(menu(y, deep=True)["lines"])]


def pin_names():
    """`pairName` of every pin in pins.json that is of a split."""
    found = []

    def walk(value):
        if isinstance(value, dict):
            if "pair" in value: found.append(value.get("pairName"))
            for v in value.values(): walk(v)
        elif isinstance(value, list):
            for v in value: walk(v)
    walk(json.load(open(f"{sv.SUPPORT}/pins.json")))
    return found


try:
    sv.setup(sidebar=True, splitView=True, **{"pins.list": True}); sv.launch()
    a = sv.page("a"); b = sv.page("b"); c = sv.page("c")
    sv.sp("pair", id=b, **{"with": a}, side="right"); time.sleep(0.8)
    t.ok("a split among the tabs has no Rename Split…", offering("Split View › Separate Split Tabs") and not offering(RENAME))
    sv.sp("select", id=c); time.sleep(0.8)
    menu(offering("Pin Split View")[0], pick="Pin Split View"); time.sleep(0.8)
    sv.sp("select", id=a); time.sleep(0.5)
    two = offering(RENAME)
    t.ok("pinned, it does", bool(two))
    menu(two[0], pick=RENAME); time.sleep(0.6)
    typed = sv.cmd({"do": "tab-type", "text": " Money ", "clear": True, "keys": ["return"]})
    time.sleep(0.6)
    t.ok("what is typed is its name, trimmed", name() == "Money", (name(), typed))
    t.ok("…on both its pins", pin_names() == ["Money", "Money"], pin_names())
    one = offering(RENAME)
    t.ok("…and it is one line where it was two", two[-1] - two[0] > 44 > one[-1] - one[0] > 20, (two, one))
    t.ok("under it, a page has no Rename of its own", "Rename" not in menu(one[0])["items"], menu(one[0])["items"])
    sv.quit(); sv.launch(); time.sleep(0.5)
    t.ok("after a relaunch, the same name", name() == "Money", name())
    row = {x["url"].rsplit("/", 1)[-1]: x["id"] for x in sv.sp("state")["tabs"]}
    sv.cmd({"do": "pin", "id": row["a"], "off": True}); time.sleep(0.6)
    t.ok("unpinned, the split keeps it while it stands", name() == "Money", name())
    sv.cmd({"do": "pin", "id": row["a"]}); time.sleep(0.6)
    t.ok("…and pinned again", name() == "Money" and pin_names() == ["Money", "Money"], (name(), pin_names()))
    sv.sp("name", id=row["b"], name="  "); time.sleep(0.6)
    t.ok("emptied, it has none, nor have its pins", name() == "" and pin_names() == [None, None], (name(), pin_names()))
    again = offering(RENAME)
    t.ok("…and its two lines are back", again[-1] - again[0] > 44, again)
finally:
    sv.finish()
t.done()
sys.exit(1 if t.failed else 0)
