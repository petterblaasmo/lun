#!/usr/bin/env python3
"""⇧⌘O in Little Lun: Open in's menu of spaces, by its key (#1658), as
Arc's More Spaces has one.

Build first (`./build.sh`), then `python3 Tests/little_spaces_key.py`. It
uses the split suite's harness in a world of its own (little-spaces-key):
started hidden, no window shown, everything removed afterwards. A test run
never puts the menu up; it is kept for the bench to read and pick from
(LittleWindow.spacesForTest). The key is pressed where this Mac's keyboard
layout has O (keyboard.py).

- With two spaces, ⇧⌘O in a small window lists both, in Open in's order,
  the one it goes to ticked; the window stays open.
- Picking the other space keeps the page there, as picking it in the
  button's menu does: the small window goes, and the tab is in that space's
  row, on screen.
- With spaces off there is no menu: ⇧⌘O makes none, and the small window
  is left as it was.
"""
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import keyboard  # noqa: E402
import split_view as sv  # noqa: E402

sv.use("little-spaces-key")
t = sv.T()
O = keyboard.code("o")


def little(what, **f): return sv.cmd({"do": "little", "what": what, **f})
def spaces(): return sv.cmd({"do": "space"})


try:
    if O is None:
        print("  skip  no key types o on this keyboard layout")
        sys.exit(0)

    sv.setup(**{"spaces": True, "links.little": True}); sv.launch()
    sv.cmd({"do": "space", "action": "new", "name": "Two", "fresh": True}); time.sleep(0.5)
    sv.cmd({"do": "space", "action": "go", "index": 1}); time.sleep(0.8)
    on = spaces()
    names = {x["id"]: x["name"] for x in on["spaces"]}
    page = f"{sv.BASE}/elsewhere"
    little(page); time.sleep(1.5)
    st = little("key", chars="o", code=O, mods=["shift"])
    menu, offered = st["spacesMenu"], [names.get(x, x) for x in st["openInChoices"][-1]]
    t.ok("⇧⌘O: Open in's menu of every space, in its order, the one it goes to ticked",
         len(offered) == 2 and menu == [("✓ " if n == on["current"] else "") + n for n in offered], (menu, offered, on["current"]))
    t.ok("…and the small window is still there", st["littles"] == [page], st["littles"])

    little("pickSpace", index=offered.index("Two") if "Two" in offered else 0); time.sleep(1)
    st = little("state")
    t.ok("picking the other space keeps the page there: the small window goes", st["littles"] == [], st["littles"])
    now = spaces()["current"]
    row = [x.get("url") for x in sv.cmd({"do": "tabs"})["tabs"]]
    t.ok("…and the tab is in that space's row, on screen", now == "Two" and page in row, (now, row))
    sv.quit()

    sv.setup(**{"links.little": True}); sv.launch()
    alone = f"{sv.BASE}/alone"
    little(alone); time.sleep(1.5)
    st = little("key", chars="o", code=O, mods=["shift"])
    t.ok("spaces off: ⇧⌘O makes no menu", st["spacesMenu"] == [] and st["openInChoices"][-1] == [], st)
    t.ok("…and the small window is left as it was", st["littles"] == [alone], st["littles"])
finally:
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
