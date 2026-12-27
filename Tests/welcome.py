#!/usr/bin/env python3
"""The welcome walked through as VoiceOver meets it, in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/welcome.py [PICTURES_DIR]`.

It brings things over from two made-up browsers in this world's own Import/
folder (see Chromium.base), never a real one's files: Chrome gives all three
kinds, Arc's key is not handed over. Chrome's key waits as it does while macOS's
question about it is up ("Safe Storage asks"), so the rows are seen while
passwords are still to come. What lands in the keychain is
under this world's label, and forgotten at the end. The default browser is
never asked for: that question would be the real Mac's.

With PICTURES_DIR, every page is pictured, light and dark, and with
LUN_FILM=1 the walk is filmed there instead, frame by frame (LUN_REDUCE=1: with
Reduce Motion on). No window is shown.
"""
import json
import os
import sqlite3
import subprocess
import sys
import threading
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402
import imported_autofill as made  # noqa: E402

sv.use("welcome")
PICTURES = sys.argv[1] if len(sys.argv) > 1 else None
FILM = os.environ.get("LUN_FILM") == "1"
STILL = os.environ.get("LUN_REDUCE") == "1"
SIZE = (int(os.environ.get("LUN_WIDTH", 1180)), int(os.environ.get("LUN_HEIGHT", 780)))
KEY = "made-up-key"
PASSWORDS, BOOKMARKS, PLACES = 42, 86, 1240


def browser_folder(folder, passwords, bookmarks, places):
    root = Path(sv.SUPPORT) / "Import" / folder
    made.chromium_profile(root, KEY, [(f"https://site{i}.example/", f"https://site{i}.example/", "ada@post.example", f"word-{i}")
                                      for i in range(passwords)])
    kids = [{"type": "url", "name": f"Page {i}", "url": f"https://page{i}.example/"} for i in range(bookmarks)]
    (root / "Default/Bookmarks").write_text(json.dumps({"roots": {"bookmark_bar": {"children": kids}, "other": {"children": []}}}))
    db = sqlite3.connect(root / "Default/History")
    db.execute("CREATE TABLE urls (id INTEGER PRIMARY KEY, url TEXT, title TEXT, visit_count INTEGER, typed_count INTEGER, last_visit_time INTEGER, hidden INTEGER)")
    db.executemany("INSERT INTO urls (url, title, visit_count, typed_count, last_visit_time, hidden) VALUES (?, ?, 3, 1, 13370000000000000, 0)",
                   [(f"https://read{i}.example/", f"Read {i}") for i in range(places)])
    db.commit(); db.close()
    return root


def heard(): return sv.cmd({"do": "welcome"})["heard"]
def labels(): return [e["label"] or e["value"] for e in heard()]
def press(label): sv.cmd({"do": "welcome", "press": label})
def has(text): return any(text in l for l in labels())


def shot(name):
    if not PICTURES or FILM: return
    for look in ("light", "dark"):
        sv.cmd({"do": "ui", "look": look}); time.sleep(0.7)
        # Twice: the window's appearance is told with the first, and drawn
        # by the second.
        for _ in range(2):
            sv.cmd({"do": "layershot", "path": f"{PICTURES}/{name}-{look}", "frames": 1, "stage": True, "wide": True, "appearance": look}); time.sleep(0.5)
        os.replace(f"{PICTURES}/{name}-{look}-00.png", f"{PICTURES}/{name}-{look}.png")
    sv.cmd({"do": "ui", "look": "light"}); time.sleep(0.4)


def film(name, act, frames=45):
    """What `act` does, filmed as it happens."""
    if not PICTURES or not FILM: return act()
    out = {}
    def roll(): out.update(sv.cmd({"do": "layershot", "path": f"{PICTURES}/{name}", "frames": frames, "every": 0.005,
                                   "stage": True, "wide": True, "scale": 1, "appearance": "light", "reduceMotion": STILL}))
    reel = threading.Thread(target=roll); reel.start(); time.sleep(0.12); act(); reel.join()
    json.dump(out["frames"], open(f"{PICTURES}/{name}.json", "w"))


def main():
    t = sv.T()
    if PICTURES: os.makedirs(PICTURES, exist_ok=True)
    try:
        sv.setup()
        subprocess.run(["defaults", "delete", sv.SUITE, "welcomed"], capture_output=True)
        subprocess.run(["defaults", "write", sv.SUITE, "look", "-string", "light"])
        chrome = browser_folder("Google/Chrome", PASSWORDS, BOOKMARKS, PLACES)
        asks = chrome / "Safe Storage asks"; asks.touch()
        arc = browser_folder("Arc/User Data", 3, 2, 5)
        (arc / "Safe Storage").unlink()
        sv.launch()
        sv.cmd({"do": "resize", "width": SIZE[0], "height": SIZE[1], "steps": 1}); time.sleep(1.5)

        starts = sv.cmd({"do": "icloud"})["starts"]
        pages = lambda n: any(l.startswith(f"Page {n} of ") for l in labels())
        t.ok("it opens on the first page", pages(1) and has("Get Started") and has("Skip"), labels())
        shot("1-welcome")
        film("1-to-2", lambda: sv.cmd({"do": "welcome", "return": True})); time.sleep(0.8)
        t.ok("⏎ presses the page's button", pages(2), labels())
        t.ok("the browsers found are offered", pages(2) and has("Chrome") and has("Arc"), labels())
        shot("2-bring")

        film("2-coming", lambda: press("Bring Over from Chrome")); time.sleep(0.8)
        now = labels()
        t.ok("bookmarks and history are counted while the key is waited for",
             "Bookmarks, 86 bookmarks" in now and any(l.startswith("History, 1") and l.endswith("240 places") for l in now) and "Passwords, bringing" in now, now)
        t.ok("nothing to press twice meanwhile", any(e["label"].startswith("Bringing") and e["enabled"] == "no" for e in heard()), heard())
        shot("2b-bringing")

        film("2-came", asks.unlink); time.sleep(1.5)
        now = labels()
        t.ok("then the passwords", "Passwords, 42 passwords" in now, now)
        t.ok("and the way on", has("Continue"), now)
        shot("2c-brought")

        if not FILM:
            press("Arc"); time.sleep(0.5)
            t.ok("another browser picked: the switches are back", any(e["label"] == "Bookmarks" and e["value"] == "On" for e in heard()), heard())
            press("Bring Over from Arc"); time.sleep(1.5)
            now = labels()
            t.ok("a key not handed over: said so, the rest came", "Passwords, not brought over" in now and "Bookmarks, 2 bookmarks" in now
                 and has("Arc's passwords: macOS didn't hand over the key"), now)
            shot("2d-refused")

        film("2-to-3", lambda: press("Continue")); time.sleep(0.8)
        t.ok("the two ways, one of them chosen", pages(3) and has("Sidebar") and has("Tab strip"), labels())
        shot("3-hold")
        film("3-strip", lambda: press("Tab strip")); time.sleep(0.6)
        film("3-sidebar", lambda: press("Sidebar"), 30); time.sleep(0.6)
        film("3-to-4", lambda: press("Continue")); time.sleep(0.8)
        t.ok("all four things worth knowing", pages(4) and all(has(k) for k in ("⌘S", "Shift-click", "Option-click", "⌘K")), labels())
        shot("4-links")
        film("4-back", lambda: press("Back")); time.sleep(0.8)
        t.ok("Back goes back", pages(3), labels())
        film("3-again", lambda: press("Continue")); time.sleep(0.8)
        s = sv.cmd({"do": "icloud"})
        t.ok("nothing synced or handed off yet", (s["on"], s["handoff"]) == (False, False), s)
        # A fifth page, for news by email, only where that is offered (OptIn).
        early = has("Page 4 of 5")
        film("4-out", lambda: press("Not now")); time.sleep(0.8)
        if early:
            t.ok("the email page, to be skipped", pages(5), labels())
            shot("5-early")
            press("Start Browsing"); time.sleep(0.8)
        s = sv.cmd({"do": "icloud"})
        t.ok("left: sync and Handoff as they stood", (s["on"], s["handoff"], s["welcoming"]) == (starts["sync"], starts["handoff"], False), (starts, s))
    finally:
        try: made.acc(forget=True)
        except Exception as e: t.ok("this world's logins forgotten", False, e)
        t.done()
        sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
