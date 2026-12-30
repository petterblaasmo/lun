#!/usr/bin/env python3
"""Close Tab on a tab in a group closes it, in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/close_in_group.py`. It uses the
split suite's harness: started hidden in a world of its own, no window shown
or brought forward, everything removed afterwards. ⌘W and the row's cross on
a tab in a group close it as they close any other tab, whether its page is
open, asleep or gone back to, and ⇧⌘T brings it back into the group, at its
place; the group's last tab takes the group with it and brings it back, by
name and colour. (It was put away first, its row left dimmed, and closed only
when asked again.) Put to Sleep still keeps the row. A page of a pair closes
out of its pair, the other in front.
"""
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("close-in-group")

t = sv.T()
def st(): return sv.sp("state")
def by(s, id): return next((x for x in s["tabs"] if x["id"] == id), None)
def group(name): return next((g for g in sv.cmd({"do": "group"})["groups"] if g["name"] == name), None)
def name(x): return x.get("url", "").rsplit("/", 1)[-1]
def inside(s, of="Work"):
    """The pages in the group, in the row's order."""
    held = (group(of) or {}).get("tabs", [])
    return [name(x) for x in s["tabs"] if x["id"] in held]
def front(s): return name(by(s, s["activeID"]) or {})
def cross(id): sv.sp("rowEnd", id=id, press=True); time.sleep(0.4); return st()
def cmd_w(): sv.cmd({"do": "press", "code": 13, "chars": "w", "mods": ["cmd"]}); time.sleep(0.6); return st()
def back(): sv.sp("reopen"); time.sleep(0.8); return st()
def go(id): sv.sp("select", id=id); time.sleep(0.8)


def main():
    try:
        # Back to the tab looked at before, as everyone's Lun does (RetiredSettings).
        sv.setup(**{"tabs.groups": True, "sidebar": True, "splitView": True, "tabs.closeGoesBack": True}); sv.launch()
        c = sv.page("c")
        a, b, d = (sv.page(n) for n in ("a", "b", "d"))
        go(c)
        for x in (a, b, d):
            sv.cmd({"do": "group", "id": x, **({"new": True} if x == a else {}), "name": "Work"})
        sv.cmd({"do": "group", "name": "Work", "colour": 3})
        t.ok("a, b and d in Work", inside(st()) == ["a", "b", "d"], inside(st()))

        # ⌘W on the tab on screen, in the group: it goes, and comes back.
        go(b); s = st(); ghosts = s["ghosts"]
        t.ok("b's cross is a cross", sv.sp("rowEnd", id=b)["symbol"] == "xmark", sv.sp("rowEnd", id=b)["symbol"])
        s = cmd_w()
        t.ok("⌘W: b is gone from the row", by(s, b) is None and inside(s) == ["a", "d"], inside(s))
        t.ok("…on the tab looked at before it", s["activeID"] == c, front(s))
        t.ok("…remembered for ⇧⌘T", s["ghosts"] == ghosts + 1, (ghosts, s["ghosts"]))
        s = back()
        t.ok("⇧⌘T: b back in Work, at its place, in front", inside(s) == ["a", "b", "d"] and front(s) == "b", (inside(s), front(s)))

        # The row's cross on a tab not on screen, awake and then asleep: one
        # press each, and you stay where you are.
        go(c)
        s = cross(a)
        t.ok("the cross on a, behind: closed", inside(s) == ["b", "d"] and s["activeID"] == c, (inside(s), front(s)))
        said = sv.cmd({"do": "sleep", "id": d, "hand": True})
        t.ok("Put to Sleep keeps d's row", said["asleep"] and inside(st()) == ["b", "d"], (said, inside(st())))
        s = cross(d)
        t.ok("the cross on d, asleep: closed", inside(s) == ["b"], inside(s))
        s = back()
        d = s["activeID"]
        t.ok("⇧⌘T: d back", inside(s) == ["b", "d"], inside(s))

        # Slept, gone back to, on the same page: ⌘W closes it (idea 1189).
        go(c); sv.cmd({"do": "sleep", "id": d, "hand": True}); go(d)
        s = cmd_w()
        t.ok("slept, gone back to, ⌘W: closed", inside(s) == ["b"], inside(s))

        # The last one takes the group with it, and brings it back.
        s = cross(next(x["id"] for x in s["tabs"] if name(x) == "b"))
        t.ok("Work's last tab closed: Work goes", group("Work") is None and not s["groups"], s["groups"])
        s = back(); work = group("Work")
        t.ok("⇧⌘T: Work is back with it, its colour too", inside(s) == ["b"] and work["colour"] == 3, work)
        back(); s = back()
        t.ok("⇧⌘T twice more: all three, in their order", inside(s) == ["a", "b", "d"], inside(s))

        # A pair in the group: the page closed leaves the other in front.
        a, d = (next(x["id"] for x in s["tabs"] if name(x) == n) for n in ("a", "d"))
        sv.sp("pair", id=d, **{"with": a}, side="right"); time.sleep(0.6); s = st()
        t.ok("a and d side by side", len(s["splits"]) == 1, s["splits"])
        go(d); s = cmd_w()
        t.ok("⌘W on d in its pair: closed, a in front", not s["splits"] and by(s, d) is None and s["activeID"] == a, (s["splits"], front(s)))
        s = back()
        t.ok("⇧⌘T: a pair again, in Work", len(s["splits"]) == 1 and sorted(inside(s)) == ["a", "b", "d"], (s["splits"], inside(s)))

        # A pin is as it was: put down, its place kept.
        p = sv.page("p"); sv.cmd({"do": "pin", "id": p}); go(p); s = cmd_w()
        t.ok("⌘W on a pin: put down, not closed", (by(s, p) or {}).get("asleep") is True, by(s, p))
    finally:
        t.done(); sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
