#!/usr/bin/env python3
"""Previous and Next Visited Tab, and typos by the letter, in a hidden probe.

Build first (`./build.sh debug`), then `python3 Tests/visited_tabs.py`. Uses
the split suite's harness: started hidden, no window made or shown,
everything removed afterwards.

- the commands are in the Tabs menu, and offered in the address field only
  with somewhere to go;
- each press goes one tab further back, a closed one is passed over, and
  forward comes again;
- "paske" and "kobenhavn" find pages named with å and ø.

LUN_PICTURES=<folder> keeps the field with the command in it, light and dark.
"""
import os
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("visited-tabs")
t = sv.T()
PICTURES = os.environ.get("LUN_PICTURES")


def offers(text):
    sv.cmd({"do": "field", "text": text, "type": True}); time.sleep(0.4)
    return sv.cmd({"do": "suggest"})["offers"]


def let_go():
    sv.cmd({"do": "suggest", "action": "esc"}); time.sleep(0.3)


def command(title):
    """The row of that command's place in the field's list, or None."""
    for n, row in enumerate(offers(title.lower())):
        if row[1] == "command" and title in " ".join(row): return n
    return None


def run(title):
    row = command(title)
    if row is None: let_go(); return None
    sv.cmd({"do": "suggest", "action": "take", "index": row}); time.sleep(0.6)
    return front()


def front(): return sv.sp("state")["activeID"]


try:
    sv.setup(commandbar=True); sv.launch()
    tabs = [sv.page(name) for name in ("alpha", "beta", "gamma", "delta")]
    menu = sv.cmd({"do": "menus"})["menus"]["Tabs"]
    t.ok("both are in the Tabs menu", {"Previous Visited Tab", "Next Visited Tab"} <= set(menu), menu)
    for n in (0, 2, 1, 3): sv.sp("select", id=tabs[n]); time.sleep(0.3)

    t.ok("nowhere ahead: Next isn't offered", command("Next Visited Tab") is None)
    let_go()
    if PICTURES:
        os.makedirs(PICTURES, exist_ok=True)
        for look in ("light", "dark"):
            sv.cmd({"do": "ui", "look": look}); offers("visited tab"); time.sleep(0.5)
            sv.cmd({"do": "picture", "path": f"{PICTURES}/visited-{look}.png", "page": False}); let_go()
        sv.cmd({"do": "ui", "look": "light"}); time.sleep(0.4)
    t.ok("back: the tab before", run("Previous Visited Tab") == tabs[1], front())
    t.ok("again: one further, not back where it began", run("Previous Visited Tab") == tabs[2], front())
    t.ok("forward comes again", run("Next Visited Tab") == tabs[1], front())
    sv.cmd({"do": "close", "id": tabs[2]}); time.sleep(0.4)
    t.ok("a closed tab is passed over", run("Previous Visited Tab") == tabs[0], front())
    # Whatever the launch began on is further back still.
    seen = [front()]
    while len(seen) < 8 and (back := run("Previous Visited Tab")): seen.append(back)
    t.ok("then to the start, no tab twice, and Previous isn't offered there", len(seen) < 8 and len(set(seen)) == len(seen), seen)

    for url, title in (("https://hytte.example/tur", "Påske på hytta"), ("https://reise.example/by", "København på en helg")):
        sv.cmd({"do": "history", "take": url, "title": title})
    found = offers("paske"); let_go()
    t.ok("paske finds Påske", any("hytte.example/tur" in row[2] for row in found), found)
    found = offers("kobenhavn"); let_go()
    t.ok("kobenhavn finds København", any("reise.example/by" in row[2] for row in found), found)
finally:
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
