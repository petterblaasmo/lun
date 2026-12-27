#!/usr/bin/env python3
"""File › Bring Back a Space, in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/bring_back_space.py`. It uses
the split suite's harness: started hidden in a world of its own, everything
removed afterwards, no window ever on screen.

What is kept and what comes back is BringBackSpaceTests'. This is the menu
itself, which only a running app has: the item is there once a space with
tabs in it is deleted, brings back the tabs of both windows that had it, is
gone again after, and is still there at the next launch.
"""
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("bring-back-space")
t = sv.T()


def windows(): return sv.cmd({"do": "windows"})["windows"]
def tabs(n=0): return [u.rsplit("/", 1)[-1] for u in windows()[n]["tabs"] if u.startswith("http")]
def space(**request): return sv.cmd({"do": "space", **request})
def names(): return [s["name"] for s in space(window=1)["spaces"]]


def menu(want=None, within=5):
    """The menu's lines: read off the main thread, so a moment later."""
    end = time.time() + within
    while True:
        said = space(action="back", window=1)
        if want is None or said["there"] == want or time.time() > end: return said
        time.sleep(0.2)


def main():
    try:
        sv.setup(spaces=True, sidebar=True); sv.launch()
        t.ok("no item with nothing to bring back", not menu(False)["there"], menu())
        space(action="new", name="Work", window=1); time.sleep(0.6)
        sv.page("a"); sv.page("b")
        sv.cmd({"do": "windows", "action": "new"}); time.sleep(1)
        space(action="go", index=2, window=2); time.sleep(0.5)
        sv.sp("open", url=f"{sv.BASE}/c", window=2); time.sleep(0.7)
        t.ok("Work has two tabs in one window and one in the other", (tabs(0), tabs(1)) == (["a", "b"], ["c"]), (tabs(0), tabs(1)))

        space(action="delete", window=1); time.sleep(0.6)
        t.ok("deleted", names() == ["Personal"], names())
        said = menu(True)
        t.ok("the menu has it", said["titles"] == ["Work, deleted today"], said)

        space(action="back", title="Work, deleted today", window=1); time.sleep(1)
        t.ok("brought back, last in the order", names() == ["Personal", "Work"], names())
        t.ok("and on screen", space(window=1)["current"] == "Work", space(window=1)["current"])
        t.ok("with every tab", tabs(0) == ["a", "b", "c"], tabs(0))
        t.ok("and off the menu", not menu(False)["there"], menu())

        space(action="delete", window=1); time.sleep(0.6)
        sv.quit(); sv.launch()
        said = menu(True)
        t.ok("there at the next launch", said["titles"] == ["Work, deleted today"], said)
        space(action="back", title="Work, deleted today", window=1); time.sleep(1)
        t.ok("and brought back then", tabs(0) == ["a", "b", "c"], tabs(0))
        sv.quit(); sv.launch()
        t.ok("where it stays", names() == ["Personal", "Work"] and tabs(0) == ["a", "b", "c"], (names(), tabs(0)))
        t.ok("no window on screen", not any(w["shown"] for w in windows()), windows())
    finally:
        t.done(); sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
