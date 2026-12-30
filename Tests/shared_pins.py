#!/usr/bin/env python3
"""Settings › Tabs › Pins in every space, in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/shared_pins.py`. It uses the
split suite's harness: started hidden, no window made or shown, everything
removed afterwards. The order in the column is checked by hand.
"""
import json
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

# A world of its own, its socket included: launch() waits on SOCK.
sv.W = "shared-pins"
sv.SUPPORT = f"{sv.HOME}/Library/Application Support/Lun ({sv.W})"
sv.SUITE = f"com.lunbrowser.lun.test.{sv.W}"
sv.SOCK = f"{sv.SUPPORT}/bench.sock"

t = sv.T()
def state(): return sv.sp("state")
def names(st, ids): m = {x["id"]: x["url"].rsplit("/", 1)[-1] for x in st["tabs"]}; return [m[i] for i in ids]
def pins(st): return names(st, st["pins"])
def shared(st): return names(st, st["everywhere"])
def tab_of(st, name): return next(x["id"] for x in st["tabs"] if x["url"].endswith("/" + name))
def front(st): return next(x for x in st["tabs"] if x["id"] == st["activeID"])
def go(n): sv.cmd({"do": "space", "action": "go", "index": n}); time.sleep(0.8)
def pin(id, **f): return sv.cmd({"do": "pin", "id": id, **f})
def ui(**f): sv.cmd({"do": "ui", **f}); time.sleep(0.8)

try:
    # Always there since 24 Oct 2026, an old "off" on disk included: a pin
    # is kept in every space only when asked, so nothing changes by itself.
    sv.setup(spaces=True, **{"pins.shared": False}); sv.launch()
    a = sv.page("a"); pin(a)
    sv.cmd({"do": "space", "action": "new", "name": "Two"}); time.sleep(1)
    t.ok("not asked: another space has none of this space's pins", pins(state()) == [], pins(state()))
    go(1)
    t.ok("an old off: Keep in Every Space works", pin(tab_of(state(), "a"), everywhere=True)["everywhere"] is True)
    go(2)
    t.ok("…and the other space shows it", pins(state()) == ["a"], pins(state()))
    sv.sp("save"); sv.quit()

    # On.
    sv.setup(spaces=True, **{"pins.shared": True}); sv.launch()
    mail = sv.page("mail"); notes = sv.page("notes")
    # Notes pinned first, so sharing mail has to move it ahead.
    pin(notes); pin(mail)
    pin(mail, everywhere=True); time.sleep(0.5)
    st = state(); first = st["spaceID"]; first_store = st["pinStores"][tab_of(st, "mail")]
    t.ok("kept: first in this space, the space's own after", pins(st) == ["mail", "notes"] and shared(st) == ["mail"], (pins(st), shared(st)))

    sv.cmd({"do": "space", "action": "new", "name": "Work", "fresh": True}); time.sleep(1)
    st = state()
    t.ok("kept: a new space shows it", pins(st) == ["mail"] and shared(st) == ["mail"], (pins(st), shared(st)))
    work_mail = tab_of(st, "mail")
    t.ok("kept: asleep there until gone to", next(x for x in st["tabs"] if x["id"] == work_mail)["asleep"])
    t.ok("kept: a space started afresh signs in on its own", st["pinStores"][work_mail] != first_store, (st["pinStores"], first_store))

    # Only in This Space, while the pin is the tab in front in the first space.
    go(1); sv.cmd({"do": "select", "id": tab_of(state(), "mail")}); go(2)
    pin(tab_of(state(), "mail"), everywhere=False); time.sleep(0.5)
    st = state()
    t.ok("only here: kept by this space", pins(st) == ["mail"] and shared(st) == [], (pins(st), shared(st)))
    go(1); st = state()
    t.ok("only here: gone from the other space", pins(st) == ["notes"], pins(st))
    t.ok("only here: the other space lands on a tab", st["activeID"] in [x["id"] for x in st["tabs"]] and front(st)["url"].rsplit("/", 1)[-1] != "mail", front(st))

    # Unpin takes a shared pin out of every space.
    go(2); pin(tab_of(state(), "mail"), everywhere=True); time.sleep(0.5)
    go(1); t.ok("shared again: back in the first space", pins(state()) == ["mail", "notes"], pins(state()))
    pin(tab_of(state(), "mail"), off=True); time.sleep(0.5)
    go(2); t.ok("unpinned: gone from every space", pins(state()) == [], pins(state()))

    # Switch off hides, on brings back, a restart keeps it.
    go(1); cal = sv.page("cal"); pin(cal); pin(cal, everywhere=True); time.sleep(0.5)
    ui(sharedpins=False)
    t.ok("switch off: gone from the row", pins(state()) == ["notes"], pins(state()))
    go(2); t.ok("switch off: gone from the other space", pins(state()) == [], pins(state()))
    ui(sharedpins=True)
    t.ok("switch on: back", pins(state()) == ["cal"], pins(state()))
    sv.sp("save"); sv.quit(); sv.launch()
    st = state(); t.ok("restart: still shared", shared(st) == ["cal"], (pins(st), shared(st)))

    # Spaces off and on.
    ui(spaces=False); t.ok("spaces off: shared pins leave", pins(state()) == ["notes"], pins(state()))
    ui(spaces=True); t.ok("spaces on: back", pins(state()) == ["cal", "notes"], pins(state()))

    # The space you're in deleted: the others keep the shared pins.
    go(2); sv.cmd({"do": "space", "action": "delete"}); time.sleep(1)
    st = state(); t.ok("space deleted: the first space keeps them", pins(st) == ["cal", "notes"] and st["spaceID"] == first, (pins(st), st["spaceID"]))

    # Show as Row on the space's own square: it goes below the shared rows,
    # where pins.json and every other space have it.
    sr = sv.page("sr"); pin(sr, listed=True); pin(sr, everywhere=True); time.sleep(0.5)
    t.ok("blocks: a shared row sits after the squares", pins(state()) == ["cal", "notes", "sr"], pins(state()))
    pin(tab_of(state(), "notes"), listed=True); time.sleep(0.5)
    t.ok("blocks: an own pin made a row goes after the shared rows", pins(state()) == ["cal", "sr", "notes"], pins(state()))

    # A pin moved to a space not on screen survives a change to the shared pins.
    sv.cmd({"do": "space", "action": "new", "name": "Three"}); time.sleep(1); go(1)
    x = sv.page("x"); pin(x); time.sleep(0.5)
    sv.cmd({"do": "tospace", "id": x, "index": 2}); time.sleep(0.8)
    y = sv.page("y"); pin(y); pin(y, everywhere=True); time.sleep(0.8)
    go(2); st = state()
    t.ok("moved: the pin is there in the space it went to", "x" in pins(st), pins(st))
    go(1)

    # Kept in every space from one window: another window showing the space
    # keeps its own tab for the pin, page and all.
    sv.cmd({"do": "windows", "action": "new"}); time.sleep(1.5)
    other = sv.sp("state", window=2)
    kept = tab_of(other, "x") if "x" in pins(other) else None
    z = sv.page("z"); pin(z); time.sleep(0.8)
    other = sv.sp("state", window=2); theirs = tab_of(other, "z")
    sv.cmd({"do": "go", "id": theirs, "url": f"{sv.BASE}/z-thread", "window": 2}); time.sleep(1)
    pin(z, everywhere=True); time.sleep(0.8)
    other = sv.sp("state", window=2)
    same = [x for x in other["tabs"] if x["id"] == theirs]
    t.ok("windows: the other window keeps its tab for the pin", bool(same), [x["url"] for x in other["tabs"]])
    t.ok("windows: and its page", bool(same) and same[0]["url"].endswith("/z-thread"), same)

    # A pin kept in every space, in front as you change space, stays in
    # front (#1959): its page comes along. The space keeps its own tab, for
    # when you come from anything else.
    sv.quit()
    sv.setup(spaces=True, sidebar=True, splitView=True, **{"pins.shared": True, "float.leave": True, "start.fresh": False}); sv.launch()
    def url(st): return front(st)["url"].rsplit("/", 1)[-1]
    def pick(name): sv.cmd({"do": "select", "id": tab_of(state(), name)}); time.sleep(0.4)
    def held(dx, name):
        """The row the space coming in is drawn with, mid-swipe: the tab in
        front by its short id, and its loose tabs."""
        r = sv.cmd({"do": "space", "action": "hold", "dx": dx}); row = r["drawn"][name]
        sv.cmd({"do": "space", "action": "release"}); time.sleep(0.8)
        return row
    mail = sv.page("mail"); pin(mail); pin(mail, everywhere=True)
    sv.page("a-own")
    sv.cmd({"do": "space", "action": "new", "name": "B"}); time.sleep(1)
    t.ok("front: a space just made opens on its empty tab", front(state())["blank"], front(state()))
    sv.page("b-own"); own = tab_of(state(), "b-own")
    go(1); t.ok("front: from a loose tab, the space's own tab", url(state()) == "a-own", url(state()))
    row = held(-20, "B")
    t.ok("front: from a loose tab a swipe draws its own tab in front", own.lower().startswith(row["active"].lower()), row)
    if sv.sp("state")["spaceID"] != state()["spaceIDs"][0]: go(1)
    pick("mail"); web = front(state())["web"]
    row = held(-20, "B")
    t.ok("front: with the shared pin in front a swipe draws the pin in front",
         row["active"] != "" and not own.lower().startswith(row["active"].lower()) and row["active"] not in row["loose"], row)
    if sv.sp("state")["spaceID"] != state()["spaceIDs"][0]: go(1); pick("mail")
    ways = {"⌃2": lambda: go(2),
            "a swipe": lambda: (sv.cmd({"do": "space", "action": "swipe", "dx": -180}), time.sleep(2)),
            "⌃2 slid in": lambda: (sv.cmd({"do": "layershot", "stage": True, "path": f"{sv.SUPPORT}/slid", "frames": 40, "every": 0.03,
                                            "action": "space", "index": 2, "at": 1}), time.sleep(2))}
    for name, way in ways.items():
        go(1); pick("mail"); way(); st = state()
        t.ok(f"front: {name} keeps the shared pin in front", st["spaceID"] == st["spaceIDs"][1] and url(st) == "mail" and front(st)["web"] == web,
             (st["spaceIDs"].index(st["spaceID"]), url(st)))
    go(1); t.ok("front: …and back, still the pin", url(state()) == "mail", url(state()))
    go(2); go(1); pick("a-own"); go(2)
    t.ok("front: from a loose tab, the space is back on its own tab", url(state()) == "b-own", url(state()))
    go(1); t.ok("front: and the first on its own", url(state()) == "a-own", url(state()))
    pick("mail"); go(2); pick("b-own"); go(1)
    t.ok("front: another tab picked there: the first space comes back on the pin it was left on", url(state()) == "mail", url(state()))
    go(2); pick("b-own"); pick("mail"); go(1); pick("a-own"); go(2)
    t.ok("front: the pin picked there itself is that space's own", url(state()) == "mail", url(state()))
    pick("b-own"); go(1)

    # Quit on the pin that came along: it is in front again, and the space's
    # own tab isn't forgotten.
    pick("mail"); go(2); sv.sp("save"); sv.quit(); sv.launch(); time.sleep(0.5)
    st = state()
    t.ok("front: a relaunch opens on the pin", st["spaceID"] == st["spaceIDs"][1] and url(st) == "mail", url(st))
    go(1); pick("a-own"); go(2)
    t.ok("front: …with the space's own tab kept", url(state()) == "b-own", url(state()))

    # Its sign-ins its own: another page, so its own tab, as before.
    sv.cmd({"do": "space", "action": "new", "name": "Apart", "fresh": True}); time.sleep(1); sv.page("c-own")
    go(1); pick("mail"); go(3)
    t.ok("front: a space with its own sign-ins opens on its own tab", url(state()) == "c-own", url(state()))
    # In Split View with a tab of the space (a pin goes in as a copy of its
    # page, beside the pin): the split stays behind, as before.
    go(1); sv.sp("pair", id=tab_of(state(), "a-own"), **{"with": tab_of(state(), "mail")}, side="right"); time.sleep(0.4)
    st = state(); beside = len(st["splits"]) == 1 and st["activeID"] in st["splits"][0]["tabs"]; go(2)
    t.ok("front: a split of the space's own stays with it", beside and url(state()) == "b-own", (beside, url(state())))

    # Two long spaces: the rows come in from their top under a pinned square,
    # as the swipe drew them, not where the last space's were scrolled to.
    sv.quit()
    sv.setup(spaces=True, sidebar=True, **{"pins.shared": True, "start.fresh": False}); sv.launch()
    sv.cmd({"do": "resize", "width": 1000, "height": 520, "steps": 1})
    def fill(name):
        for i in range(20): last = sv.sp("open", url=f"{sv.BASE}/{name}{i}")["resultID"]
        time.sleep(1); return last
    mail = sv.page("mail"); pin(mail); pin(mail, everywhere=True); fill("a")
    sv.cmd({"do": "space", "action": "new", "name": "B"}); time.sleep(1); fill("b")
    go(1); pick("a19"); time.sleep(0.5); down = sv.cmd({"do": "columnscroll"})
    pick("mail"); go(2); time.sleep(0.8); there = sv.cmd({"do": "columnscroll"})
    t.ok("front: long rows, the first space's scrolled down", down["scrolls"] and down["offset"] > 100, down.get("offset"))
    t.ok("front: the next one's come in from their top under the pin", url(state()) == "mail" and there["scrolls"] and abs(there["offset"]) < 1,
         (url(state()), there.get("offset")))

    # A pinned split kept in every space (#1687), from a row's menu: both
    # pins, in their order, one split in the other space with the sizes it
    # had, through a relaunch; Only in This Space takes both back.
    sv.quit()
    sv.setup(spaces=True, sidebar=True, splitView=True, **{"pins.shared": True, "pins.favorites": False}); sv.launch()
    def pairs(st): m = {x["id"]: x["url"].rsplit("/", 1)[-1] for x in st["tabs"]}; return [[m.get(i, "?") for i in p["tabs"]] for p in st["splits"]]
    def size(st): return next((round(p["sizes"][0], 2) for p in st["splits"] if pairs({**st, "splits": [p]}) == [["left", "right"]]), None)
    def offering(title):
        for y in range(30, 600, 3):
            if title in sv.cmd({"do": "columnmenu", "x": 60, "y": y})["items"]: return y
        return None
    left = sv.page("left"); right = sv.page("right")
    sv.sp("pair", id=right, **{"with": left}, side="right")
    pin(left); time.sleep(0.5)
    st = state(); split = next(p["id"] for p in st["splits"] if pairs({**st, "splits": [p]}) == [["left", "right"]])
    sv.sp("sizes", split=split, sizes=[0.3, 0.7]); time.sleep(0.3)
    sv.cmd({"do": "space", "action": "new", "name": "Pair"}); time.sleep(1); go(1)
    y = offering("Keep in Every Space")
    t.ok("pair: the pinned split offers Keep in Every Space", y is not None)
    if y is not None: sv.cmd({"do": "columnmenu", "x": 60, "y": y, "pick": "Keep in Every Space"}); time.sleep(0.8)
    st = state()
    t.ok("pair: both kept, in their order", shared(st) == ["left", "right"], (pins(st), shared(st)))
    t.ok("pair: still one split here", pairs(st) == [["left", "right"]] and size(st) == 0.3, (pairs(st), size(st)))
    go(2); st = state()
    t.ok("pair: the other space has the split, sizes and all", pins(st) == ["left", "right"] and pairs(st) == [["left", "right"]] and size(st) == 0.3,
         (pins(st), pairs(st), size(st)))
    pair_front = [x["url"].rsplit("/", 1)[-1] for x in st["tabs"] if x["id"] == st["activeID"]]
    t.ok("pair: in front there too, whole", pair_front[0] in ("left", "right"), pair_front)
    sv.sp("sizes", split=st["splits"][0]["id"], sizes=[0.6, 0.4]); time.sleep(2)
    go(1); t.ok("pair: resized there, so here", size(state()) == 0.6, size(state()))
    sv.sp("save"); sv.quit(); sv.launch(); time.sleep(0.5)
    st = state()
    t.ok("pair: a relaunch keeps it shared and one split", shared(st) == ["left", "right"] and pairs(st) == [["left", "right"]] and size(st) == 0.6,
         (shared(st), pairs(st), size(st)))
    go(2); st = state()
    t.ok("pair: …in the other space too", pairs(st) == [["left", "right"]] and size(st) == 0.6, (pairs(st), size(st)))
    go(1); pin(tab_of(state(), "right"), everywhere=False); time.sleep(0.5)
    st = state()
    t.ok("pair: Only in This Space takes both back, still a split", shared(st) == [] and pins(st) == ["left", "right"] and pairs(st) == [["left", "right"]],
         (pins(st), shared(st), pairs(st)))
    go(2); st = state()
    t.ok("pair: gone from the other space", pins(st) == [] and pairs(st) == [], (pins(st), pairs(st)))
finally:
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
