#!/usr/bin/env python3
"""The first pins, offered in the welcome (FirstPins.swift), in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/first_pins.py [PICTURES_DIR]`.

A made-up Chrome in this world's own Import/ folder (Chromium.base), never a
real one's files: sites gone to every day, a week's, one long evening's, a
search engine, a sign-in and a server on this Mac. Brought over, the welcome
offers the first of them as pins; a tile is turned on and off as VoiceOver
presses it, Continue pins the ones left on, asleep and in their order.
Nothing is offered with history switched off, nor where there are pins.

With PICTURES_DIR the page is pictured, light and dark; LUN_BEFORE=1 only
pictures it, for a build from before the row. No window is shown.
"""
import json
import os
import sqlite3
import struct
import subprocess
import sys
import time
import zlib
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402
import imported_autofill as made  # noqa: E402

sv.use("first-pins")
PICTURES = sys.argv[1] if len(sys.argv) > 1 else None
BEFORE = os.environ.get("LUN_BEFORE") == "1"
SIZE = (int(os.environ.get("LUN_WIDTH", 1180)), int(os.environ.get("LUN_HEIGHT", 780)))
DAY, END = 86400, 0x20000000 | 1

# Address, days gone to, visits each day, and the icon's colour and shape.
SITES = [
    ("https://mail.google.com/mail/u/0/#inbox", 60, 6, (234, 67, 53), "envelope"),
    ("https://calendar.google.com/calendar/u/0/r/week", 48, 3, (66, 133, 244), "page"),
    ("https://github.com/", 45, 5, (36, 41, 47), "disc"),
    ("https://linear.app/", 40, 4, (94, 106, 210), "slash"),
    ("https://www.notion.so/", 33, 3, (25, 25, 25), "page"),
    ("https://figma.com/", 26, 3, (162, 89, 255), "disc"),
    ("https://news.ycombinator.com/", 21, 2, (255, 102, 0), "slash"),
    ("https://wiki.example.com/", 14, 2, (52, 168, 83), "page"),
    ("https://weekly.example.org/", 9, 2, (120, 120, 120), "disc"),
]
OTHERS = [
    ("https://www.google.com/search?q=lun", 70, 9), ("https://accounts.google.com/signin", 50, 2), ("http://localhost:3000/", 60, 9),
    ("https://checkout.example.com/", 30, 2), ("https://story.example.com/", 1, 300), ("https://seldom.example.com/", 5, 9),
]


def png(rgb, shape, size=64):
    """A small drawn icon: a white shape on a colour, the corners cut."""
    rows = b""
    for y in range(size):
        rows += b"\0"
        for x in range(size):
            u, v = (x + .5) / size - .5, (y + .5) / size - .5
            white = {"disc": u * u + v * v < .075,
                     "slash": abs(u + v) < .11 and max(abs(u), abs(v)) < .3,
                     "page": max(abs(u), abs(v)) < .27 and not (v > -.14 and max(abs(u), abs(v - .06)) < .17),
                     "envelope": abs(u) < .3 and abs(v) < .21 and abs(v + .21 - (.3 - abs(u)) * .9) > .045}[shape]
            corner = max(abs(u) - .28, 0) ** 2 + max(abs(v) - .28, 0) ** 2 > .22 ** 2
            rows += bytes((255, 255, 255, 255) if white else (*rgb, 0 if corner else 255))
    def chunk(kind, data): return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")


def chrome():
    root = Path(sv.SUPPORT) / "Import/Google/Chrome"
    made.chromium_profile(root, "made-up-key", [(f"https://site{i}.example/", f"https://site{i}.example/", "ada@post.example", f"word-{i}") for i in range(42)])
    kids = [{"type": "url", "name": f"Page {i}", "url": f"https://page{i}.example/"} for i in range(86)]
    (root / "Default/Bookmarks").write_text(json.dumps({"roots": {"bookmark_bar": {"children": kids}, "other": {"children": []}}}))
    db = sqlite3.connect(root / "Default/History")
    db.execute("CREATE TABLE urls (id INTEGER PRIMARY KEY, url TEXT, title TEXT, visit_count INTEGER, typed_count INTEGER, last_visit_time INTEGER, hidden INTEGER)")
    db.execute("CREATE TABLE visits (id INTEGER PRIMARY KEY, url INTEGER, visit_time INTEGER, from_visit INTEGER, transition INTEGER)")
    noon = int(time.mktime(time.localtime()[:3] + (12, 0, 0, 0, 0, -1)))
    stamp = lambda when: int((when + 11644473600) * 1000000)
    for url, days, each in [s[:3] for s in SITES] + OTHERS:
        at = db.execute("INSERT INTO urls (url, title, visit_count, typed_count, last_visit_time, hidden) VALUES (?, 'ada@post.example - Inbox', ?, 1, ?, 0)",
                        (url, days * each, stamp(noon - DAY))).lastrowid
        db.executemany("INSERT INTO visits (url, visit_time, from_visit, transition) VALUES (?, ?, 0, ?)",
                       [(at, stamp(noon - DAY * (d + 1) + n * 40), END) for d in range(days) for n in range(each)])
    db.executemany("INSERT INTO urls (url, title, visit_count, typed_count, last_visit_time, hidden) VALUES (?, 'Read', 1, 0, ?, 0)",
                   [(f"https://read{i}.example/", stamp(noon - DAY)) for i in range(1200)])
    db.commit(); db.close()
    db = sqlite3.connect(root / "Default/Favicons")
    db.execute("CREATE TABLE icon_mapping (id INTEGER PRIMARY KEY, page_url TEXT, icon_id INTEGER)")
    db.execute("CREATE TABLE favicon_bitmaps (id INTEGER PRIMARY KEY, icon_id INTEGER, image_data BLOB, width INTEGER, height INTEGER)")
    for n, (url, _, _, rgb, shape) in enumerate(SITES, 1):
        db.execute("INSERT INTO icon_mapping (page_url, icon_id) VALUES (?, ?)", (url.split("#")[0], n))
        db.execute("INSERT INTO favicon_bitmaps (icon_id, image_data, width, height) VALUES (?, ?, 64, 64)", (n, sqlite3.Binary(png(rgb, shape))))
    db.commit(); db.close()


def heard(): return sv.cmd({"do": "welcome"})["heard"]
def labels(): return [e["label"] or e["value"] for e in heard()]
def press(label): sv.cmd({"do": "welcome", "press": label})
def tiles(): return {e["label"]: e["value"] for e in heard() if e["label"] in NAMES and e["value"] in ("On", "Off")}
NAMES = ["Gmail", "Google Calendar", "GitHub", "Linear", "Notion", "Figma", "Hacker News", "wiki.example.com", "weekly.example.org",
         "Google", "google.com", "accounts.google.com", "localhost", "checkout.example.com", "story.example.com", "seldom.example.com"]


def until(what, within=8):
    end = time.time() + within
    while time.time() < end:
        if what(): return True
        time.sleep(0.3)
    return False


def shot(name):
    if not PICTURES: return
    for look in ("light", "dark"):
        sv.cmd({"do": "ui", "look": look}); time.sleep(0.8)
        # Twice: the window's appearance is told with the first, and drawn
        # by the second.
        for _ in range(2):
            sv.cmd({"do": "layershot", "path": f"{PICTURES}/{name}-{look}", "frames": 1, "stage": True, "wide": True, "appearance": look}); time.sleep(0.5)
        os.replace(f"{PICTURES}/{name}-{look}-00.png", f"{PICTURES}/{name}-{look}.png")
    sv.cmd({"do": "ui", "look": "light"}); time.sleep(0.5)


def start():
    sv.setup(sidebar=True, spaces=True)
    subprocess.run(["defaults", "delete", sv.SUITE, "welcomed"], capture_output=True)
    subprocess.run(["defaults", "write", sv.SUITE, "look", "-string", "light"])
    chrome()
    sv.launch()
    sv.cmd({"do": "resize", "width": SIZE[0], "height": SIZE[1], "steps": 1}); time.sleep(1.5)
    sv.cmd({"do": "welcome", "return": True}); time.sleep(1.0)


def main():
    t = sv.T()
    if PICTURES: os.makedirs(PICTURES, exist_ok=True)
    try:
        start()
        press("Bring Over from Chrome")
        if BEFORE:
            time.sleep(4); shot("before-brought"); return
        t.ok("history brought over: the first pins are offered", until(lambda: "Pin the sites you use most" in labels()), labels())
        time.sleep(0.8)
        now = tiles()
        t.ok("the eight gone to on most days, in that order, the first four on",
             list(now.items()) == list(zip(["Gmail", "Google Calendar", "GitHub", "Linear", "Notion", "Figma", "Hacker News", "wiki.example.com"], ["On"] * 4 + ["Off"] * 4)), now)
        t.ok("each is a button by its name", all(e["role"] in ("AXButton", "AXCheckBox") for e in heard() if e["label"] in now), heard())
        t.ok("nobody's address is said", not any("ada@" in l for l in labels()), labels())
        shot("after-brought")
        press("GitHub"); press("Hacker News"); time.sleep(0.5)
        now = tiles()
        t.ok("pressed: one off, another on", (now["GitHub"], now["Hacker News"], now["Gmail"]) == ("Off", "On", "On"), now)
        shot("after-chosen")
        st = sv.sp("state")
        t.ok("nothing is pinned yet", st["pins"] == [], st["pins"])
        press("Continue"); time.sleep(1.2)
        st = sv.sp("state")
        pins = [next(x for x in st["tabs"] if x["id"] == i) for i in st["pins"]]
        t.ok("Continue pins them in their order, Gmail and the calendar where they always open",
             [x["url"] for x in pins] == ["https://mail.google.com/mail/u/0/", "https://calendar.google.com/calendar/u/0/r/week",
                                          "https://linear.app/", "https://news.ycombinator.com/"], [x["url"] for x in pins])
        t.ok("asleep", all(x["asleep"] for x in pins), pins)
        t.ok("as squares, not rows", st["listed"] == [], st["listed"])
        press("Back"); time.sleep(1.0)
        t.ok("back on the page: nothing more to offer", "Pin the sites you use most" not in labels(), labels())
        press("Continue"); time.sleep(0.8)
        t.ok("and nothing pinned twice", len(sv.sp("state")["pins"]) == 4)
        press("Continue"); time.sleep(0.8); press("Not now"); time.sleep(0.8)
        # A fifth page, for news by email, only where that is offered (OptIn).
        if sv.cmd({"do": "icloud"})["welcoming"]: press("Start Browsing"); time.sleep(1.2)
        shot("after-in-the-column")
        sv.quit()

        start()
        press("History"); time.sleep(0.4)
        press("Bring Over from Chrome"); time.sleep(4)
        t.ok("history switched off: nothing offered", "Continue" in labels() and "Pin the sites you use most" not in labels(), labels())
        sv.quit()

        start()
        sv.cmd({"do": "pin", "id": sv.page("mine")}); time.sleep(0.5)
        press("Bring Over from Chrome"); time.sleep(4)
        t.ok("a pin there already: nothing offered", "Continue" in labels() and "Pin the sites you use most" not in labels(), labels())
    finally:
        try: made.acc(forget=True)
        except Exception as e: t.ok("this world's logins forgotten", False, e)
        t.done()
        sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
