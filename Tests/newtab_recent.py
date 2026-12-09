#!/usr/bin/env python3
"""With Recent places in the new tab on, ⌘T's floating field offers the last
few places from history before anything is typed, never a page already open
and never in a private tab, under the New Tab row that Return on the empty
field takes (#1315); ↓ picks the first place. With it off, the field lists
New Tab alone. It ships on: retired at its default (RetiredSettings).

Build first (`./build.sh` or `./build.sh debug`), then
`python3 Tests/newtab_recent.py`. It uses the split suite's harness: started
hidden in a world of its own, keys pressed through the app's own event queue.
"""
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("newtab-recent")


def cmd_t():
    sv.cmd({"do": "press", "code": 17, "chars": "t", "mods": ["cmd"], "letgo": True})
    time.sleep(0.8)


def bare(code, chars):
    sv.cmd({"do": "press", "code": code, "chars": chars, "mods": []})
    time.sleep(0.8)


def urls():
    return [t.get("url", "") for t in sv.cmd({"do": "tabs"})["tabs"]]


def world():
    b = sv.page("bravo")
    for name in ("echo", "foxtrot", "golf", "hotel", "bravo"):
        sv.cmd({"do": "history", "take": f"{sv.BASE}/{name}"})
        time.sleep(0.05)
    sv.sp("select", id=b); time.sleep(0.5)
    return b


def main():
    t = sv.T()
    try:
        sv.setup(**{"newtab.floating": True, "newtab.recent": False})
        sv.launch()
        b = world()
        cmd_t()
        s = sv.cmd({"do": "suggest"})
        t.ok("switch off: ⌘T lists New Tab alone",
             s["editing"] and [o[:2] for o in s["offers"]] == [["New Tab", "command"]], s["offers"])
        sv.quit()

        sv.setup(**{"newtab.floating": True, "newtab.recent": True})
        sv.launch()
        b = world()
        cmd_t()
        s = sv.cmd({"do": "suggest"})
        t.ok("New Tab on top, picked", s["offers"][:1] and s["offers"][0][1] == "command" and s["picked"] == 0, s)
        offered = [o[2] for o in s["offers"] if o[1] != "command"]
        t.ok("⌘T, nothing typed: the four recent places not open", len(offered) == 4, offered)
        t.ok("newest first, and not Bravo, which is open",
             offered and offered[0].endswith("/hotel") and not any(u.endswith("/bravo") for u in offered), offered)

        bare(125, "")
        bare(36, "\r")
        time.sleep(0.8)
        s = sv.cmd({"do": "suggest"})
        t.ok("↓ then Return: the place in a new tab, Bravo still open",
             s["address"].endswith("/hotel") and any(u.endswith("/bravo") for u in urls()), (s["address"], urls()))

        shy = sv.cmd({"do": "open", "url": f"{sv.BASE}/india", "private": True})
        time.sleep(0.8)
        sv.sp("select", id=shy["id"]); time.sleep(0.5)
        cmd_t()
        s = sv.cmd({"do": "suggest"})
        t.ok("from a private tab: no places offered", all(o[1] == "command" for o in s["offers"]), s["offers"])
    finally:
        t.done()
        sv.finish()
    return 1 if t.failed else 0


if __name__ == "__main__":
    sys.exit(main())
