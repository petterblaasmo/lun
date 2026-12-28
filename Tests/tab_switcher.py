#!/usr/bin/env python3
"""The ⌃Tab switcher and the pointer, in a hidden probe (#358, by oddharsh).

Build first (`./build.sh`), then `python3 Tests/tab_switcher.py`. ⌃Tab is
pressed through the app and a click is sent through it too, so the window's
event monitor sees them as it sees a hand's; no window is made or shown.
"""
import sys
import threading
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("tab-switcher")


def switcher():
    return sv.cmd({"do": "switcher"})


def fades(t, a, b):
    """Let go of, the panel and its cover fade over the tab gone to: a click
    there is that page's from the first moment, and ⌃Tab again meanwhile
    brings the switcher up whole. `press` answers a while after the key, so
    the switcher is watched from beside it."""
    tab = {"do": "press", "code": 48, "chars": "\t", "mods": ["ctrl"]}

    def send(*keys):
        for key in keys:
            threading.Thread(target=sv.cmd, args=(key,), daemon=True).start()
            time.sleep(0.004)

    def watch(until, within=1.0):
        s, end = switcher(), time.time() + within
        while not until(s) and time.time() < end: s = switcher()
        return s

    seen, spots = None, []
    for _ in range(5):  # a busy Mac can be past the fade before it is looked at
        sv.cmd(tab); time.sleep(0.6)
        s = switcher()
        px, py, pw, ph = s["panel"]
        spots = [(px + pw / 2, py + ph / 2), (px - 20, py + ph / 2)]
        up = [sv.cmd({"do": "hit", "x": x, "y": y})["view"] for x, y in spots]
        picked = s["selected"]
        send({**tab, "code": 124, "chars": "", "letgo": True})
        s = watch(lambda s: not s["visible"])
        hits = [sv.cmd({"do": "hit", "x": x, "y": y})["view"] for x, y in spots]
        if s["fading"] and switcher()["fading"]:
            seen = (up, hits, s)
            break
        time.sleep(0.6)
    t.ok("let go of: it was seen fading", seen is not None, s)
    if not seen: return
    up, hits, s = seen
    t.ok("up, a click on the panel or beside it isn't the page's", "PageView" not in up, up)
    t.ok("fading, both are the page's", hits == ["PageView"] * 2, hits)
    t.ok("and the tab is already the one gone to", s["active"] != "" and s["selected"] == "", s)
    time.sleep(0.6)
    t.ok("then it is gone", not switcher()["fading"] and not switcher()["visible"], switcher())

    again = None
    for _ in range(5):
        sv.cmd(tab); time.sleep(0.6)
        send({**tab, "code": 124, "chars": "", "letgo": True})
        s = watch(lambda s: not s["visible"])
        send(tab, tab)
        track = [s]
        while not track[-1]["visible"] and len(track) < 400: track.append(switcher())
        if all(x["fading"] for x in track[:-1]) and track[-1]["visible"]:
            again = track[-1]
            break
        time.sleep(0.6); sv.cmd({"do": "press", "code": 53, "chars": "\x1b", "mods": ["ctrl"]}); time.sleep(0.3)
    t.ok("⌃Tab twice while it fades: up again", again is not None, track[-1])
    time.sleep(0.6)
    s = switcher()
    t.ok("still up once the last fade is over, its cards in their places",
         s["visible"] and not s["fading"] and set(s["cards"]) == set(s["candidates"]) and s["panel"][2] > 0, s)
    sv.cmd({"do": "press", "code": 53, "chars": "\x1b", "mods": ["ctrl"]}); time.sleep(0.4)
    sv.sp("select", id=a); time.sleep(0.4)


def main():
    t = sv.T()
    try:
        sv.setup(); sv.launch()
        a = sv.page("a"); b = sv.page("b"); c = sv.page("c")
        sv.sp("select", id=c); time.sleep(0.4)
        sv.cmd({"do": "press", "code": 48, "chars": "\t", "mods": ["ctrl"]}); time.sleep(0.8)
        s = switcher()
        t.ok("⌃Tab: the switcher is up", s["visible"] and len(s["candidates"]) >= 3, s)
        t.ok("its cards have their places", set(s["cards"]) >= {a, b, c} and s["panel"][2] > 0, s["cards"])
        x, y, w, h = s["cards"][a]
        sv.sp("mouse", points=[[x + w / 2, y + h / 2], [x + w / 2, y + h / 2]]); time.sleep(0.6)
        s = switcher()
        t.ok("a click on a card, ⌃ held: that tab", s["active"] == a and not s["visible"], s)
        sv.cmd({"do": "press", "code": 48, "chars": "\t", "mods": ["ctrl"]}); time.sleep(0.8)
        s = switcher()
        px, py, pw, ph = s["panel"]
        sv.sp("mouse", points=[[5, 5], [5, 5]]); time.sleep(0.6)
        s = switcher()
        t.ok("a click outside the panel puts the switcher away, the tab unchanged", not s["visible"] and s["active"] == a, s)
        fades(t, a, b)
        # A split pair is one switcher card, and keeps the page with focus.
        sv.sp("enabled", on=True)
        a = sv.page("pair-left"); b = sv.page("pair-right"); c = sv.page("outside-pair")
        sv.sp("pair", id=b, **{"with": a}, side="right")
        sv.sp("select", id=c)
        sv.cmd({"do": "press", "code": 48, "chars": "\t", "mods": ["ctrl"]})
        time.sleep(0.3)
        s = switcher()
        t.ok("a split pair is one card", s["candidates"].count(a) == 1 and b not in s["candidates"] and s["selected"] == a, s)
        x, y, w, h = s["cards"][a]
        sv.sp("mouse", points=[[x + w / 2, y + h / 2], [x + w / 2, y + h / 2]])
        st = sv.sp("state")
        t.ok("picking the pair restores its focused page", st["activeID"] == b and set(st["visibleIDs"]) == {a, b}, st)
    finally:
        t.done(); sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
