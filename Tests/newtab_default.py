#!/usr/bin/env python3
"""What Return takes in ⌘T's field with Arc-style tab popup and Return takes
the top suggestion both on, as Firefox's address bar decides it: the words
typed, or the address they are the start of. A site found only by forgiving
a typo ("smootify" for Spotify) sits under the search and is never picked;
an open tab is picked only when its name or address starts with the words,
and one with them further in is listed under the places, unpicked. The
start of a site you have been to still finishes in grey.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/newtab_default.py
[PICTURES]`. It uses the split suite's harness: started hidden in a world of
its own. With PICTURES, the window is pictured in light and dark from its
own drawing, never the screen. Nothing is asked of the engine.
"""
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("newtab-default")
PICTURES = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else None


def cmd_t():
    sv.cmd({"do": "press", "code": 17, "chars": "t", "mods": ["cmd"], "letgo": True})
    time.sleep(0.8)


def type_in(text):
    sv.cmd({"do": "field", "text": text, "type": True})
    time.sleep(0.6)
    return sv.cmd({"do": "suggest"})


def esc():
    sv.cmd({"do": "suggest", "action": "esc"})
    time.sleep(0.4)


def urls():
    return [t.get("url", "") for t in sv.cmd({"do": "tabs"})["tabs"]]


def picture(name, text):
    """The field with `text` typed, in light and dark: the look is set
    before ⌘T, since changing it, or putting the window away for the page's
    picture, puts the field away too."""
    if PICTURES is None:
        return
    PICTURES.mkdir(parents=True, exist_ok=True)
    for look in ("light", "dark"):
        sv.cmd({"do": "ui", "look": look})
        time.sleep(0.8)
        cmd_t()
        type_in(text)
        sv.cmd({"do": "picture", "path": str(PICTURES / f"{name}-{look}.png"), "page": False})
        esc()
    sv.cmd({"do": "ui", "look": "light"})


def main():
    t = sv.T()
    try:
        sv.setup(**{"newtab.floating": True, "newtab.arc": True, "field.top": True})
        sv.launch()
        sv.cmd({"do": "suggest", "on": False})
        sv.cmd({"do": "history", "take": "https://open.spotify.com/", "count": 5,
                "title": "Spotify - Web Player: Listen to Music, Podcasts, and Audiobooks Online"})
        sv.cmd({"do": "history", "take": "https://spotify.com/", "count": 2, "title": "Spotify"})
        sv.page("meeting-notes")
        front = sv.page("front")
        sv.sp("select", id=front); time.sleep(0.5)

        cmd_t()
        s = type_in("smootify")
        kinds = [o[1] for o in s["offers"]]
        t.ok("smootify: the search on top", kinds[:1] == ["search"], s["offers"])
        t.ok("Spotify, if listed at all, only under it", "search" not in kinds[1:], s["offers"])
        t.ok("and nothing picked: Return searches the words", s["picked"] == -1 and s["completed"] == "smootify",
             (s["picked"], s["completed"]))
        esc()
        picture("smootify", "smootify")

        cmd_t()
        s = type_in("spo")
        t.ok("spo still finishes as spotify.com", s["completed"] == "spotify.com", (s["completed"], s["offers"][:2]))
        t.ok("with no row picked over it", s["picked"] == -1, s["picked"])
        esc()

        cmd_t()
        s = type_in("notes")
        rows = [(o[1], o[2].rsplit("/", 1)[-1]) for o in s["offers"]]
        t.ok("a tab with the words further in its name is listed", ("open", "meeting-notes") in rows, rows)
        t.ok("not picked: Return searches the words", s["picked"] == -1 and s["completed"] == "notes", (s["picked"], s["completed"]))
        esc()
        picture("notes", "notes")

        cmd_t()
        s = type_in("meet")
        t.ok("the start of its name: on top and picked",
             s["picked"] == 0 and s["offers"][0][1] == "open" and s["offers"][0][2].endswith("/meeting-notes"),
             (s["picked"], s["offers"][:2]))
        count = len(urls())
        s = sv.cmd({"do": "suggest", "action": "go"})
        t.ok("Return switches to it, with no new tab",
             s["address"].endswith("/meeting-notes") and len(urls()) == count, (s["address"], urls()))
    finally:
        t.done()
        sv.finish()
    return 1 if t.failed else 0


if __name__ == "__main__":
    sys.exit(main())
