#!/usr/bin/env python3
"""A week with Lun as the default browser, in a hidden probe: the welcome's
page, the button, and the card seven days later (DefaultForAWeek.swift).

Build first (`./build.sh`), then `python3 Tests/default_week.py [PICTURES_DIR]`.

The Mac it asks is made up (DefaultBrowserStandIn, told by the bench's
"week"): this one's default browser is never asked for or changed, and
macOS's dialog never comes. The seven days are the note's date set back.

With PICTURES_DIR, the page and the card are pictured there, light and dark.
No window is shown.
"""
import os
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("default-week")
PICTURES = sys.argv[1] if len(sys.argv) > 1 else None


def week(**told): return sv.cmd({"do": "week", **told})
def heard(): return [e["label"] or e["value"] for e in sv.cmd({"do": "welcome"})["heard"]]
def press(label): sv.cmd({"do": "welcome", "press": label}); time.sleep(0.8)
def has(text): return any(text in line for line in heard())


def shot(name):
    if not PICTURES: return
    for look in ("light", "dark"):
        sv.cmd({"do": "ui", "look": look}); time.sleep(0.7)
        # Twice: the window's appearance is told with the first, and drawn
        # by the second.
        for _ in range(2):
            sv.cmd({"do": "layershot", "path": f"{PICTURES}/{name}-{look}", "frames": 1, "stage": True, "wide": True, "appearance": look})
            time.sleep(0.5)
        os.replace(f"{PICTURES}/{name}-{look}-00.png", f"{PICTURES}/{name}-{look}.png")
    sv.cmd({"do": "ui", "look": "light"}); time.sleep(0.4)


def to_the_page():
    """The welcome, at its page about the default browser."""
    sv.cmd({"do": "ui", "welcome": True}); time.sleep(1.2)
    press("Get Started")
    while not has("Page 4 of"): press("Not now" if "Not now" in heard() else "Continue")


def main():
    t = sv.T()
    if PICTURES: os.makedirs(PICTURES, exist_ok=True)
    try:
        sv.setup(sidebar=True)
        subprocess.run(["defaults", "write", sv.SUITE, "look", "-string", "light"])
        sv.launch()
        sv.cmd({"do": "resize", "width": 1180, "height": 780, "steps": 1}); time.sleep(1)

        # A Mac that says nothing of its default browser: the page as it was.
        to_the_page()
        t.ok("no browser to go back to: no word of a week", not has("Try it for a week"), heard())
        press("Not now")
        sv.cmd({"do": "ui", "welcome": False}); time.sleep(0.6)

        week(had="Safari")
        to_the_page()
        t.ok("Safari there: a week is offered", has("Try it for a week. Lun remembers you had Safari."), heard())
        shot("1-page")

        press("Make Lun the Default")
        s = week()
        t.ok("refused by macOS: nothing noted", s["asked"] == ["Lun.app"] and s["had"] == "" and s["opens"] == "Safari", s)
        t.ok("and the button is still there", has("Make Lun the Default") and has("Not now"), heard())

        week(agrees=None)
        press("Make Lun the Default")
        t.ok("macOS's dialog up: nothing noted yet", has("macOS asks in its own dialog.") and week()["had"] == "", heard())
        shot("2-asking")
        s = week(answer=True); time.sleep(0.8)
        t.ok("Lun the default: Safari noted", s["had"] == "Safari" and s["opens"] == "Lun", s)
        t.ok("and what comes is said", has("After a week, Lun asks if you want Safari back.") and has("Lun is your default browser."), heard())
        shot("3-done")
        sv.cmd({"do": "ui", "welcome": False}); time.sleep(0.8)

        s = week(settled=True)
        t.ok("day one: no card", not s["due"], s)
        s = week(days=6.9)
        t.ok("not yet seven days: no card", not s["due"], s)
        shot("4-column-before")
        s = week(days=0.1); time.sleep(0.8)
        t.ok("seven days: the card, in the window", s["due"] and s["shown"] == ["Safari"], s)
        shot("5-card")

        sv.cmd({"do": "update", "action": "stage", "to": "ready"}); time.sleep(0.5)
        t.ok("an update ready: its card first", week()["shown"] == [""], week())
        sv.cmd({"do": "update", "action": "stage", "to": "none"}); time.sleep(0.5)
        t.ok("and back after it", week()["shown"] == ["Safari"], week())

        sv.quit(); sv.launch()
        # The made-up Mac forgets with the app: told again how it was.
        s = week(had="Safari", lun=True)
        t.ok("opened again: the note is kept, no card in a launch's first moments", s["had"] == "Safari" and not s["due"], s)
        s = week(settled=True)
        t.ok("and the card a while later", s["shown"] == ["Safari"], s)
        s = week(lun=False)
        t.ok("changed back to Safari by hand: no card, no note", s["had"] == "" and not s["due"] and not s["over"], s)

        week(agrees=True)
        to_the_page()
        press("Make Lun the Default")
        sv.cmd({"do": "ui", "welcome": False}); time.sleep(0.6)
        s = week(days=8)
        t.ok("a new week, and its card", s["shown"] == ["Safari"], s)
        s = week(press="back"); time.sleep(0.4)
        t.ok("Go Back: macOS asked, and it is said", s["opens"] == "Safari" and s["asked"][-1] == "Safari.app" and s["over"]
             and s["announced"] == "Links open in Safari again. Change it in Settings › General.", s)
        t.ok("no card left", not week()["due"], week())
        shot("6-said")

        to_the_page()
        t.ok("never twice: the page promises nothing now", not has("Try it for a week"), heard())
        press("Make Lun the Default")
        s = week(days=30)
        t.ok("and its button starts no week", s["opens"] == "Lun" and s["had"] == "" and not s["due"], s)
    finally:
        t.done()
        sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
