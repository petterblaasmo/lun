#!/usr/bin/env python3
"""The line at the foot of the page, when two things are said at once, and
the ⌘Z it offers (dia-18), in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/said_lines.py` from a
worktree. It uses the split suite's harness: started hidden, no window made
or shown, everything removed afterwards. ⌘Z goes through the window's own
key handling with the page holding the keyboard (`keyeq`).

Checked here: tabs closed together say how many and the key, and ⌘Z brings
back every one of them, on a page that takes ⌘Z for itself too; the page has
its key back once the line is gone; Close Other Tabs says the same, and is
taken back the same way; a second line waits until the first has been up for
0.8 s, and stays its own 1.7 s; one more that names ⌘Z takes the place of the
one up at once, since the key now undoes that, and stays 3 s. The rule itself
is SaidLinesTests'.
"""
import json
import sys
import time

import keyboard
import split_view as sv

sv.use("said-lines")


def said(): return sv.sp("state")["announced"]


def rows(): return [x["id"] for x in sv.sp("state")["tabs"]]


def urls(): return sorted(x["url"].rsplit("/", 1)[1] for x in sv.sp("state")["tabs"])


def watch(until):
    """Every line up from now, with when it was first seen, for `until` s."""
    start, seen = time.time(), []
    while time.time() - start < until:
        line = said()
        if not seen or seen[-1][1] != line: seen.append((round(time.time() - start, 2), line))
        time.sleep(0.01)
    return seen


def main():
    t = sv.T()
    z = keyboard.code("z")
    if z is None: raise RuntimeError("No key types z on the active keyboard layout")
    undo = {"do": "keyeq", "code": z, "chars": "z"}
    try:
        sv.setup(sidebar=True, **{"tabs.undoReopens": True}); sv.launch()
        for name in ("one", "two", "three", "four"): sv.page(name)
        for x in sv.sp("state")["tabs"]:
            if x["blank"]: sv.sp("close", id=x["id"])
        # The top one, whichever way new tabs go into the row.
        top = rows()[0]
        sv.sp("select", id=top); time.sleep(0.5)
        sv.ev(top, """window.__keys = [];
            addEventListener('keydown', e => { if (e.metaKey && e.key === 'z') { __keys.push('z'); e.preventDefault(); } }, true); true""")
        before = urls()

        sv.sp("closeBelow", id=top)
        line = said()
        t.ok("three closed at once: how many, and the key", line == "3 tabs closed · ⌘Z", line)
        a = sv.cmd(undo)
        t.ok("⌘Z is Lun's while the line says so, on a page with an undo of its own",
             a["firstPass"] == "search" and json.loads(a["pageSaw"]) == [], a)
        t.ok("…and all three are back", urls() == before, (before, urls()))
        t.ok("…with the line gone", said() == "", said())

        sv.sp("select", id=top); time.sleep(0.5)
        sv.sp("closeBelow", id=top); time.sleep(3.5)
        t.ok("the line is gone in its time", said() == "", said())
        a = sv.cmd(undo)
        t.ok("⌘Z is the page's again", a["firstPass"] == "page" and json.loads(a["pageSaw"]) == ["z"] and len(rows()) == 1, a)
        sv.sp("reopen"); time.sleep(0.8)
        t.ok("⇧⌘T still has all three", urls() == before, urls())

        sv.sp("select", id=top); time.sleep(0.5)
        sv.sp("closeOthers", id=top)
        line = said()
        t.ok("Close Other Tabs: how many, and the key", line == "3 tabs closed · ⌘Z", line)
        a = sv.cmd(undo)
        t.ok("…and ⌘Z brings back every one", a["firstPass"] == "search" and urls() == before, (a, urls()))
        sv.sp("select", id=top); time.sleep(0.5)
        sv.sp("closeOthers", id=top); time.sleep(3.5)

        # Two things done at once: tabs closed, then the page copied.
        sv.page("seven"); sv.page("eight")
        sv.sp("select", id=top); time.sleep(2)
        start = time.time()
        sv.sp("closeOthers", id=top)
        sv.cmd({"do": "pagemarkdown", "by": "front"})
        late = time.time() - start
        seen = [(at + late, line) for at, line in watch(5)]
        t.ok("the first is up, the second after it, then nothing",
             [line for _, line in seen] == ["2 tabs closed · ⌘Z", "Page copied as Markdown", ""], seen)
        if len(seen) == 3:
            t.ok("the first has 0.8 s to itself", 0.78 <= seen[1][0] <= 1.1, seen)
            t.ok("the second its 1.7 s", 1.65 <= seen[2][0] - seen[1][0] <= 2.1, seen)
            print("      up", round(seen[1][0], 2), "s, then", round(seen[2][0] - seen[1][0], 2), "s")

        # Both with the key: tabs closed, then a pin taken away.
        pin = sv.page("pin"); sv.page("five"); sv.page("six")
        sv.cmd({"do": "pinfolder", "action": "on"}); sv.cmd({"do": "pinfolder", "action": "pin", "id": pin})
        sv.sp("select", id=top); time.sleep(0.4)
        sv.sp("close", id=pin); time.sleep(2)
        start = time.time()
        sv.sp("closeOthers", id=top)
        sv.sp("rowEnd", id=pin, press=True)
        late = time.time() - start
        seen = [(at + late, line) for at, line in watch(5)]
        t.ok("only what ⌘Z undoes now is said, for its 3 s",
             [line for _, line in seen] == ["Pin removed · ⌘Z", ""] and 2.9 <= seen[-1][0] <= 3.5, seen)
    finally:
        t.done(); sv.finish()
    return 1 if t.failed else 0


if __name__ == "__main__":
    sys.exit(main())
