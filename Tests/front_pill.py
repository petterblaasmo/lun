#!/usr/bin/env python3
"""The tab you're on, scrolled out of the column's list, leaves a pill with
its icon at the end it went past; a click on it brings the row back.

Build first (`./build.sh`), then `python3 Tests/front_pill.py`. A hidden probe
in a world of its own. The column is scrolled by a wheel handed to it and read
through the bench's `columnscroll`: where the tab in front's row is drawn
("live"), the scroll's room, and the pill. The pill has to be there exactly
when none of the row is in sight, wherever in the list the tab is: in a group,
among the pinned rows, among the loose tabs, in the column of icons; and
never for a pinned square, which stands over the list.
"""
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("front-pill")
t = sv.T()


def col(**f): return sv.cmd({"do": "columnscroll", **f})
def edge(c): return c.get("pill", {}).get("edge")
def select(id): sv.sp("select", id=id); time.sleep(0.9)


def top():
    """The list at its top, in one turn of the wheel."""
    col(wheel=-1500); time.sleep(0.3)


def where(c):
    """Past which end of the room the row is, as drawn: None in sight,
    "?" too close to its edge to say."""
    live, room = c.get("live"), c["room"]
    if not live: return "away"
    if min(abs(live[1] - room[0]), abs(live[0] - room[1])) < 2: return "?"
    return "top" if live[1] < room[0] else "bottom" if live[0] > room[1] else None


def walk(label, id, by=90, drawn=True, order=("bottom", None, "top")):
    """Down the whole list from its top, the pill held to the row; without
    `drawn`, where the bench can't say where the row is, only its order."""
    select(id); top()
    wrong, seen, last = [], [], -1
    for step in range(60):
        if step: col(wheel=by); time.sleep(0.12)
        c = col()
        is_, want = edge(c), where(c)
        if want == "away": want = is_ if is_ else "a pill"
        if drawn and want != "?" and is_ != want: wrong.append((round(c["offset"]), is_, want))
        if is_ not in seen: seen.append(is_)
        if c.get("pill"):
            y, x = c["pill"]["y"], c["pill"]["x"]
            if y[0] < c["room"][0] or y[1] > c["room"][1]: wrong.append(("outside the list", y, c["room"]))
        if c["offset"] == last: break
        last = c["offset"]
    t.ok(f"{label}: the pill is " + ("there exactly while the row isn't" if drawn else "never out of the list"), not wrong, wrong[:4])
    t.ok(f"{label}: …and comes in the list's order", seen == list(order), seen)


def click(label, by, id):
    select(id); top(); col(wheel=by); time.sleep(0.8)
    c = col()
    t.ok(f"{label}: a pill to click", edge(c) is not None, c.get("pill"))
    c = col(pill=True); time.sleep(0.4); c = col()
    t.ok(f"{label}: a click brings the row back in sight", where(c) is None and edge(c) is None, (c.get("live"), c["room"], edge(c)))


def lift(label, front, id, down=420):
    """Another row taken in the hand with the pill there: the pill makes way,
    and the row stays in the hand. In the column hosted by itself, the only
    one a hidden probe's hand can carry a row in (layershot)."""
    select(front); top(); time.sleep(0.8)
    out = Path(sv.SUPPORT) / "frames"; out.mkdir(parents=True, exist_ok=True)
    # Lifted, held for half a second, and let go where it was.
    hand = [[60, 15 + min(3 * n, 18)] for n in range(40)] + [[60, 15]]
    frames = sv.cmd({"do": "layershot", "path": str(out / "lift"), "frames": 170, "stage": True, "scale": 1, "column": True,
                     "down": down, "at": 90, "action": "carry", "row": id, "hand": hand})["frames"]
    before, after = frames[:90], frames[90:]
    t.ok(f"{label}: the pill is there before", before[-1].get("pill") == "top", before[-1])
    held = [n for n, f in enumerate(after) if f["carries"]]
    t.ok(f"{label}: it is in the hand, and stays there", len(held) > 20 and held == list(range(held[0], held[-1] + 1)), held)
    t.ok(f"{label}: the pill is gone meanwhile", held and "pill" not in after[held[-1]], after[held[-1]] if held else None)
    t.ok(f"{label}: nothing is held once let go", after[-1]["carries"] == 0, after[-1])


def main():
    try:
        sv.setup(**{"tabs.groups": True, "sidebar": True, "spaces": True, "pins.list": True}); sv.launch()
        sv.cmd({"do": "resize", "width": 1000, "height": 560, "steps": 1})
        ids = [sv.page(f"t{n}") for n in range(30)]
        for n in range(4): sv.cmd({"do": "pin", "id": ids[n], "listed": True})
        for n in range(4, 8): sv.cmd({"do": "group", "id": ids[n], "name": "Trip", **({"new": True} if n == 4 else {})})
        time.sleep(0.6)
        walk("a loose tab", ids[14])
        click("a loose tab", 3000, ids[10])
        walk("a pinned row", ids[1], order=(None, "top"))
        walk("in a group", ids[5], order=(None, "top"))
        click("in a group", 700, ids[5])
        # A square stands over the list and never scrolls away.
        sv.cmd({"do": "pin", "id": ids[0], "listed": False}); time.sleep(0.5)
        walk("a pinned square", ids[0], drawn=False, order=(None,))
        sv.cmd({"do": "settings", "set": "tabs.layout", "value": "icons"}); time.sleep(0.8)
        walk("icons only", ids[14], drawn=False)
        sv.cmd({"do": "settings", "set": "tabs.layout", "value": "left"}); time.sleep(0.8)

        select(ids[10]); top(); col(wheel=3000); time.sleep(0.8)
        t.ok("away before the space changes", edge(col()) == "top", col().get("pill"))
        sv.cmd({"do": "space", "action": "new", "name": "Work"}); time.sleep(1)
        sv.cmd({"do": "space", "action": "go", "index": 1}); time.sleep(1.2)
        c = col()
        t.ok("back in the space: on its tab, and no pill", where(c) is None and edge(c) is None, (where(c), c.get("pill")))
        select(ids[28]); c = col()
        t.ok("a tab gone to: scrolled there with no pill", where(c) is None and edge(c) is None, (where(c), c.get("pill")))
        # Last: the column hosted for it is the one the bench hears of then.
        lift("a row picked up", ids[8], ids[20])
    finally:
        t.done(); sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
