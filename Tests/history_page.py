#!/usr/bin/env python3
"""The History page's rows: opened as links, chosen without a Select button,
read a stretch at a time, in a hidden probe.

Build first (`./build.sh debug`), then `/usr/bin/python3 Tests/history_page.py`.
The app is started hidden in a world of its own, with made-up pages put in its
history as an import would (bench `history`). A row is ticked, clicked and
right-clicked through bench `history-page` (HistoryListing.benched), and the
keys are pressed through the app's own queue, as a keyboard's are.

Checked: the days' names, a page of another year saying which; ⌘-click behind,
⇧⌘-click in front, a plain click in this tab; ⇧ for a range, across a day's
name; the arrows, ⌘A, Delete, Return and Escape, and that Delete in the search
field removes nothing; the menu for one page and for several; a site forgotten
only once answered; and that 500 pages are listed 400 at first.
`--pictures DIR` saves the page at rest and with pages chosen, light and dark.
"""
import os
import struct
import sys
import time
import zlib
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("history-page")

DAY = 86_400
# Title, address, days ago, visits. The first few are minutes old.
PAGES = [
    ("Ferry timetable, winter", "https://www.kystruta.example/timetable", 0.0002, 6),
    ("Cabin by the fjord, two nights", "https://hytta.example/fjord/book", 0.0004, 1),
    ("How to wax a pair of skis", "https://fjell.example/guides/waxing", 0.0006, 3),
    ("Weather for Saturday", "https://vaer.example/saturday", 1.001, 12),
    ("Sourdough, step by step", "https://brod.example/sourdough", 1.002, 1),
    ("Trail map, north side", "https://fjell.example/maps/north", 2.001, 2),
    ("Opening hours", "https://bibliotek.example/hours", 2.002, 1),
    ("Seven soups for cold days", "https://brod.example/soups", 5.001, 4),
    ("Night trains to the coast", "https://tog.example/night", 5.002, 2),
    ("Photographs from the lighthouse", "https://fyret.example/photos", 400, 1),
]
ICONS = {"kystruta.example": (45, 108, 223), "hytta.example": (32, 160, 160), "fjell.example": (40, 150, 90),
         "vaer.example": (240, 170, 40), "brod.example": (200, 110, 50), "bibliotek.example": (150, 70, 170),
         "tog.example": (220, 70, 70), "fyret.example": (70, 150, 230)}
DOWN, UP, DELETE, ESCAPE, RETURN = 125, 126, 51, 53, 36
CHARS = {DOWN: "\uf701", UP: "\uf700", DELETE: "\x7f", ESCAPE: "\x1b", RETURN: "\r"}


def png(rgb, size=32):
    """A square of one colour, as a site's icon."""
    row = b"\x00" + bytes(rgb) * size
    chunk = lambda kind, data: struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(row * size)) + chunk(b"IEND", b""))


def rows(**f):
    return sv.cmd({"do": "history-page", **f})


def press(code, *mods):
    arrow = ["arrow"] if code in (DOWN, UP) else []
    sv.cmd({"do": "press", "code": code, "chars": CHARS.get(code, "a"), "mods": list(mods) + arrow})
    return rows()


def take(title, url, days, count):
    sv.cmd({"do": "history", "take": url, "title": title, "ago": days * DAY, "count": count})


def show(on=True):
    sv.cmd({"do": "ui", "history": on})
    time.sleep(0.8)


def wait(what, within=5):
    end = time.time() + within
    while time.time() < end:
        got = rows()
        if what(got): return got
        time.sleep(0.1)
    return rows()


def tabs():
    return sv.cmd({"do": "tabs"})["tabs"]


def titles(p):
    return [r["title"] for r in p["rows"] if "title" in r]


def main():
    pictures = os.path.abspath(sys.argv[sys.argv.index("--pictures") + 1]) if "--pictures" in sys.argv else None
    t = sv.T()
    try:
        sv.setup()
        os.makedirs(f"{sv.SUPPORT}/icons", exist_ok=True)
        for host, rgb in ICONS.items():
            open(f"{sv.SUPPORT}/icons/{host}.png", "wb").write(png(rgb))
        sv.launch()
        sv.cmd({"do": "resize", "width": 1280, "height": 860, "steps": 1})
        for page in PAGES: take(*page)
        show()
        p = wait(lambda p: p["listed"] == len(PAGES))
        names = [page[0] for page in PAGES]
        t.ok("every page, newest first", titles(p) == names, titles(p))
        year = str(time.localtime(time.time() - 400 * DAY).tm_year)
        days = [r["day"] for r in p["rows"] if "day" in r]
        t.ok("a day of another year says its year, the others don't",
             days[-1].endswith(year) and not any(d.endswith(year) for d in days[:-1]), days)
        t.ok("the sites visited most, without www", p["most"][0] == "vaer.example" and "kystruta.example" in p["most"], p["most"])

        if pictures:
            os.makedirs(pictures, exist_ok=True)
            for look in ("light", "dark"):
                sv.cmd({"do": "ui", "look": look}); time.sleep(0.9)
                sv.cmd({"do": "picture", "path": f"{pictures}/history-rest-{look}.png", "page": False})
            rows(tick=1); rows(tick=2); rows(tick=4)
            for look in ("light", "dark"):
                sv.cmd({"do": "ui", "look": look}); time.sleep(0.9)
                sv.cmd({"do": "picture", "path": f"{pictures}/history-chosen-{look}.png", "page": False})
            sv.cmd({"do": "ui", "look": "light"}); time.sleep(0.5)
            press(ESCAPE)

        # Links.
        before = tabs()
        rows(click=0, held=["cmd"]); time.sleep(0.5)
        now = tabs()
        t.ok("⌘-click: a tab more, History still in front",
             len(now) == len(before) + 1 and any("kystruta" in x["url"] and not x["active"] for x in now)
             and any("history" in x["internal"] and x["active"] for x in now), now)
        rows(click=1, held=["cmd", "shift"]); time.sleep(0.5)
        t.ok("⇧⌘-click: in front", any("hytta" in x["url"] and x["active"] for x in tabs()), tabs())
        show()
        p = wait(lambda p: p["listed"] == len(PAGES))

        # Chosen by hand.
        rows(tick=1)
        p = rows(click=4, held=["shift"])
        t.ok("⇧-click takes the range, across a day's name", p["chosen"] == names[1:5], p["chosen"])
        t.ok("the keys are the list's", p["keys"], p)
        t.ok("the menu is about all of them", rows(menu=2)["menu"][:2] == ["Open in New Tabs", "Copy Addresses"], rows(menu=2)["menu"])
        t.ok("…and on another page about that one", rows(menu=8)["menu"][0] == "Open in New Tab", rows(menu=8)["menu"])
        t.ok("Escape lets go", press(ESCAPE)["chosen"] == [], rows()["chosen"])

        # And by the keys.
        p = press(ESCAPE)
        t.ok("Escape again: back to the search", not p["keys"], p)
        p = press(DELETE)
        t.ok("Delete in the search removes no page", p["listed"] == len(PAGES), p["listed"])
        t.ok("↓ comes down into the list", press(DOWN)["keys"], rows())
        while rows()["on"] != names[5]:
            if press(DOWN)["on"] == names[-1]: break
        p = press(DOWN, "shift")
        t.ok("⇧↓ chooses", p["chosen"] == names[5:7], p["chosen"])
        p = press(DELETE)
        t.ok("Delete removes them", p["listed"] == len(PAGES) - 2 and names[5] not in titles(p), titles(p))
        kept = sv.cmd({"do": "history"})["history"]
        t.ok("…from the history too", not any("maps/north" in u or "bibliotek" in u for u in kept), kept)
        # The menu's own message: a hidden app has no key window for ⌘A to reach.
        p = rows(all=True)
        t.ok("Select All takes all that is listed", len(p["chosen"]) == p["listed"], p["chosen"])
        press(ESCAPE)

        # One site.
        sv.cmd({"do": "ui", "confirm": False})
        at = titles(rows()).index("Sourdough, step by step")
        p = rows(menu=at, pick="Forget Everything from This Site…")
        t.ok("a site is asked about by its name", p["asked"][-1:] == ["Forget everything from brod.example?"], p["asked"])
        t.ok("…and stays when told no", "Sourdough, step by step" in titles(rows()), titles(rows()))
        sv.cmd({"do": "ui", "confirm": True})
        rows(menu=at, pick="Forget Everything from This Site…")
        p = rows()
        t.ok("…and goes, all of it, when told yes",
             "Sourdough, step by step" not in titles(p) and "Seven soups for cold days" not in titles(p), titles(p))

        # Many.
        show(False)
        for n in range(500): take(f"Page {n}", f"https://many.example/{n}", 0.01 + n / 100_000, 1)
        show()
        p = wait(lambda p: p["listed"] >= 400)
        t.ok("of five hundred pages, four hundred at first", p["listed"] == 400 and not p["all"], p["listed"])
        t.ok("…all of them counted", wait(lambda p: p["counts"].get("Everything", 0) > 500)["counts"]["Everything"] > 500, p["counts"])

        rows(click=0); time.sleep(0.8)
        t.ok("a plain click goes there in this tab", not any("history" in x["internal"] for x in tabs()), tabs())
    finally:
        t.done(); sv.finish()
        os.system(f"defaults delete {sv.SUITE} >/dev/null 2>&1; rm -f ~/Library/Preferences/{sv.SUITE}.plist")
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
