#!/usr/bin/env python3
"""Clearing history empties Recently Closed (#1391), in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/clear_recently_closed.py`. It
uses the split suite's harness: started hidden in a world of its own,
everything removed afterwards, no window ever on screen.

Clear History took the visits but left History › Recently Closed: the tabs
and windows closed before it still came back with ⇧⌘T. Now what was closed
in every window of the profile goes with the history, and so do its closed
windows. One space's history takes only that space's closed tabs, and its
rows out of a closed window.
"""
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("clear-recently-closed")
t = sv.T()


def windows(): return sv.cmd({"do": "windows"})
def space(**request): return sv.cmd({"do": "space", **request})
def ghosts(): return sv.sp("state", window=1)["ghosts"]
def tabs(n=0): return [u.rsplit("/", 1)[-1] for u in windows()["windows"][n]["tabs"]]
def clear(what): sv.cmd({"do": "history", "clear": what, "window": 1}); time.sleep(0.4)
def reopen(): sv.sp("reopen", window=1); time.sleep(0.8)


def go(index, window=1):
    space(action="go", index=index, window=window)
    time.sleep(0.5)


def shut_window(*names, apart=None):
    """A second window with these pages, and `apart` in the second space,
    closed while the first stays open."""
    sv.cmd({"do": "windows", "action": "new"}); time.sleep(1)
    n = len(windows()["windows"])
    for name in names:
        sv.sp("open", url=f"{sv.BASE}/{name}", window=n); time.sleep(0.5)
    if apart:
        go(2, window=n)
        sv.sp("open", url=f"{sv.BASE}/{apart}", window=n); time.sleep(0.5)
    sv.cmd({"do": "windows", "action": "close", "n": n}); time.sleep(1)


def main():
    try:
        sv.setup(spaces=True, sidebar=True); sv.launch()
        a = sv.page("a"); b = sv.page("b"); sv.page("c")
        sv.sp("closeTab", id=b); time.sleep(0.4)
        shut_window("d")
        t.ok("a closed tab and a closed window are kept for ⇧⌘T", ghosts() == 1 and windows()["closedWindows"], ghosts())

        clear("all")
        t.ok("clearing history empties the closed tabs", ghosts() == 0, ghosts())
        t.ok("and the closed windows", not windows()["closedWindows"])
        before, count = tabs(), len(windows()["windows"])
        reopen()
        t.ok("⇧⌘T brings back no tab", tabs() == before, (tabs(), before))
        t.ok("and no window", len(windows()["windows"]) == count, (len(windows()["windows"]), count))

        sv.sp("closeTab", id=a); time.sleep(0.4)
        reopen()
        t.ok("a tab closed after the clear still comes back", "a" in tabs(), tabs())

        # One space's history: a signed-out one, which keeps its own.
        space(action="new", name="Apart", fresh=True); time.sleep(0.6)
        apart = next(s["id"] for s in space()["spaces"] if s["name"] == "Apart")
        go(2)
        sv.page("secret"); gone = sv.page("secret-closed")
        sv.sp("closeTab", id=gone); time.sleep(0.4)
        go(1)
        c = sv.page("c-closed")
        sv.sp("closeTab", id=c); time.sleep(0.4)
        shut_window("e", apart="secret-window")
        t.ok("a tab closed in each space, and a window with both", ghosts() == 2 and windows()["closedWindows"], ghosts())
        clear(apart)
        t.ok("clearing one space takes its closed tab alone", ghosts() == 1, ghosts())
        t.ok("and leaves the window with the other space's page", windows()["closedWindows"])
        count = len(windows()["windows"])
        reopen()
        n = len(windows()["windows"])
        t.ok("⇧⌘T brings that window back", n == count + 1, n)
        if n > count:
            go(1, window=n)
            t.ok("with the other space's page", "e" in tabs(n - 1), tabs(n - 1))
            go(2, window=n)
            t.ok("and not the cleared one's", "secret-window" not in tabs(n - 1), tabs(n - 1))
        reopen()
        t.ok("and the other space's closed tab", "c-closed" in tabs(), tabs())
        t.ok("no window on screen", not any(w["shown"] for w in windows()["windows"]), windows()["windows"])
    finally:
        t.done(); sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
