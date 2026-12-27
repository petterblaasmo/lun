#!/usr/bin/env python3
"""Your own page scripts (UserScripts.swift), in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/user_scripts.py`.

A script in the test world's Scripts folder runs on the page its @match
names, in a world of its own: what it writes on the page is there, what it
leaves on its own window isn't. A page it doesn't match gets nothing, and
off, no page does. With PICTURES=folder, Settings › Agents & Developer is
pictured in light and dark, the switch on with the script listed (and with BEFORE=1,
as a build without the row has it), never from the screen.
"""
import os
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("user-scripts")
if os.environ.get("APP"):
    sv.APP = os.environ["APP"]
PICTURES = os.environ.get("PICTURES")
BEFORE = os.environ.get("BEFORE") == "1"

SCRIPT = """// ==UserScript==
// @name        Mark the page
// @description Leaves a mark where the page can see it
// @match       http://127.0.0.1/a*
// @run-at      document-end
// ==/UserScript==
document.documentElement.dataset.marked = 'yes';
window.__ownWorld = true;
"""


def place_script():
    folder = Path(sv.SUPPORT) / "Scripts"
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "mark.js").write_text(SCRIPT)


def marked(id):
    return sv.ev(id, "document.documentElement.dataset.marked || ''")


def own_world_seen(id):
    return sv.ev(id, "window.__ownWorld === true")


def picture(name):
    """Settings › Agents & Developer (in a build before that page, About), in
    each look: the window's own drawing, cut to Settings' column."""
    sv.cmd({"do": "resize", "width": 1100, "height": 1500, "steps": 1}); time.sleep(1)
    sv.cmd({"do": "ui", "show": f"search://settings/{'about' if BEFORE else 'developer'}"}); time.sleep(1.5)
    for look in ("light", "dark"):
        sv.cmd({"do": "ui", "look": look}); time.sleep(1.2)
        path = f"{PICTURES}/{name}-{look}.png"
        sv.cmd({"do": "picture", "path": path, "page": False}); time.sleep(0.5)
        print("  picture", path)


def main():
    t = sv.T()
    if BEFORE:
        sv.setup()
        sv.launch()
        picture("user-scripts-before")
        sv.finish()
        return 0

    # Off: the script is in the folder, and nothing runs.
    sv.setup()
    place_script()
    sv.launch()
    a = sv.page("a"); time.sleep(1)
    t.ok("off: the script doesn't run", marked(a) == "", marked(a))
    sv.quit()

    # On.
    sv.setup(**{"sites.scripts": True})
    place_script()
    sv.launch()
    time.sleep(1)
    a = sv.page("a"); time.sleep(1.5)
    t.ok("on: the script runs on the page it matches", marked(a) == "yes", marked(a))
    t.ok("on: in a world of its own, apart from the page's", own_world_seen(a) is False, own_world_seen(a))
    b = sv.page("b"); time.sleep(1.5)
    t.ok("on: a page it doesn't match gets nothing", marked(b) == "", marked(b))
    found = sv.cmd({"do": "settings", "find": "tampermonkey"}).get("found", [])
    t.ok("Settings finds it", any("sites.scripts" in str(row) for row in found), found)
    if PICTURES:
        picture("user-scripts-after")
    sv.finish()
    t.done()
    return 1 if t.failed else 0


if __name__ == "__main__":
    sys.exit(main())
