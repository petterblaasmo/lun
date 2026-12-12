#!/usr/bin/env python3
"""Put Group Away and Put-Away Groups (#1407), in a hidden probe.

Build first, then `python3 Tests/put_away_group.py [SHOTS_DIR]` from a
worktree. Two pages go into a group, one stays out. The group is put away
as its menu puts it: it and its tabs leave the row, nothing is left for
⇧⌘T, and the column's menu offers it under Put-Away Groups. A relaunch
keeps it there. Picked from that menu, it comes back with its two pages,
in their order, asleep but the one in front, and leaves the list. With
SHOTS_DIR, the column is pictured at each step in light and dark, staged
off every screen (bench layershot); nothing is put on screen.
"""
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("put-away-group")
SHOTS = Path(sys.argv[1]) if len(sys.argv) > 1 else None


def groups():
    return sv.cmd({"do": "group"})


def shoot(name):
    if not SHOTS:
        return
    SHOTS.mkdir(parents=True, exist_ok=True)
    time.sleep(0.8)
    for appearance in ("light", "dark"):
        sv.cmd({"do": "layershot", "path": str(SHOTS / f"{name}-{appearance}.png"), "frames": 1,
                "stage": True, "column": True, "scale": 2, "appearance": appearance})


def under_tabs():
    pane = sv.sp("state")["paneFrames"][0]
    return 60, pane["y"] + pane["height"] - 120


def main():
    t = sv.T()
    try:
        sv.setup(**{"tabs.groups": True}); sv.launch()
        a, b, c = (sv.page(n) for n in ("a", "b", "c"))
        sv.cmd({"do": "group", "id": a, "new": True, "name": "Trip"})
        sv.cmd({"do": "group", "id": b, "name": "Trip"})
        sv.sp("select", id=c)
        shoot("1-grouped")

        ghosts = sv.sp("state")["ghosts"]
        after = sv.cmd({"do": "group", "putAway": True, "name": "Trip"})
        t.ok("the group leaves the row", all(g["name"] != "Trip" for g in after["groups"]), after["groups"])
        t.ok("…and is listed put away", after["putAway"] == ["Trip"], after["putAway"])
        st = sv.sp("state")
        left = [x["id"] for x in st["tabs"]]
        t.ok("its tabs are gone, the one outside stays", c in left and not ({a, b} & set(left)), left)
        t.ok("nothing for ⇧⌘T", st["ghosts"] == ghosts, (ghosts, st["ghosts"]))
        shoot("2-put-away")

        x, y = under_tabs()
        m = sv.cmd({"do": "columnmenu", "x": x, "y": y})
        t.ok("the column's menu offers Put-Away Groups", "Put-Away Groups" in m["items"], m["items"])

        sv.quit(); sv.launch()
        t.ok("a relaunch keeps it put away", groups()["putAway"] == ["Trip"], groups())

        back = sv.cmd({"do": "group", "bringBack": True, "name": "Trip"})
        trip = next((g for g in back["groups"] if g["name"] == "Trip"), None)
        t.ok("brought back: Trip with its two tabs", trip is not None and len(trip["tabs"]) == 2, back["groups"])
        t.ok("…open", trip is not None and not trip["collapsed"], trip)
        t.ok("…and off the list", back["putAway"] == [], back["putAway"])
        st = sv.sp("state")
        urls = [x["url"].rsplit("/", 1)[-1] for x in st["tabs"] if x["id"] in (trip or {}).get("tabs", [])]
        t.ok("the same pages, in their order", urls == ["a", "b"], urls)
        t.ok("its first tab is in front", trip is not None and st["activeID"] == trip["tabs"][0], st["activeID"])
        m = sv.cmd({"do": "columnmenu", "x": x, "y": y})
        t.ok("nothing left under Put-Away Groups", "Put-Away Groups" not in m["items"], m["items"])
        shoot("3-brought-back")
    finally:
        t.done(); sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
