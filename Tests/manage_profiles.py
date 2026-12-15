#!/usr/bin/env python3
"""Profiles' Rename… and Delete… found from Find a setting (#1489), in a
hidden probe.

Build first (`./build.sh`), then `python3 Tests/manage_profiles.py`. It uses
split_view.py's harness in a world of its own: started hidden, driven
through ./bench's socket, everything removed afterwards. Nothing here makes,
shows or brings forward a window.

- "delete profile", "rename profile" and "manage profiles" find Profiles;
- search://settings/profiles opens Tabs & Spaces.
With PICTURES=folder, Settings is pictured with "delete profile" in Find a
setting, two made-up profiles beside Personal, in light and dark: the
window's own drawing, never the screen. With BEFORE=1 only the pictures are
taken, as a build without the change has them.
"""
import os
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("manage-profiles")
if os.environ.get("APP"):
    sv.APP = os.environ["APP"]
PICTURES = os.environ.get("PICTURES")
BEFORE = os.environ.get("BEFORE") == "1"
WORDS = "delete profile"


def picture(name):
    sv.cmd({"do": "resize", "width": 1100, "height": 900, "steps": 1}); time.sleep(1)
    sv.cmd({"do": "ui", "show": "search://settings/tabs"}); time.sleep(1.2)
    sv.cmd({"do": "settings", "query": WORDS})
    # The words are taken up as the Settings tab is drawn again: away to a
    # page, and back.
    sv.cmd({"do": "ui", "show": "about:blank"}); time.sleep(1)
    sv.cmd({"do": "ui", "show": "search://settings/tabs"}); time.sleep(1.5)
    for look in ("light", "dark"):
        sv.cmd({"do": "ui", "look": look}); time.sleep(1.2)
        path = f"{PICTURES}/{name}-{look}.png"
        sv.cmd({"do": "picture", "path": path, "page": False}); time.sleep(0.5)
        print("  picture", path)


def main():
    t = sv.T()
    sv.setup()
    sv.launch()
    try:
        for name in ("Work", "Family"):
            sv.cmd({"do": "profile", "action": "new", "name": name})
        time.sleep(0.8)
        if not BEFORE:
            for words in (WORDS, "rename profile", "manage profiles"):
                found = sv.cmd({"do": "settings", "find": words})["found"]
                t.ok(f"“{words}” finds Profiles", any(i["id"] == "profiles" for i in found), [i["id"] for i in found])
            sv.cmd({"do": "ui", "show": "search://settings/profiles"}); time.sleep(1)
            page = sv.cmd({"do": "settings"})["settingsPage"]
            t.ok("search://settings/profiles opens Tabs & Spaces", page == "tabs", page)
        if PICTURES:
            Path(PICTURES).mkdir(parents=True, exist_ok=True)
            picture("manage-profiles-before" if BEFORE else "manage-profiles")
    finally:
        sv.finish()
    t.done()
    return 1 if t.failed else 0


if __name__ == "__main__":
    sys.exit(main())
