#!/usr/bin/env python3
"""Search › What's New… and the About window (idea 968), in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/whats_new.py`. The app is
started hidden in a world of its own. No window is made or shown; the About
window is drawn off screen to a PNG in the world's folder.
"""
import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

# Where the picture goes: SEARCH_SHOTS, or the world's folder (wiped at the end).
SHOTS = os.environ.get("SEARCH_SHOTS")

sv.use("whats-new")

t = sv.T()
sv.setup()
sv.launch()
try:
    # 968: Search › What's New… opens the changelog at this version, in a tab.
    again = sv.cmd({"do": "news", "again": True})
    t.ok("Search menu: About, Check for Updates…, What's New… in that order",
         again["menu"][0] == "About Lun" and again["menu"][1].startswith("Check") and again["menu"][2] == "What's New…", again["menu"])
    t.ok("What's New… is enabled and opens lunbrowser.com/changelog",
         again["enabled"] and (again["opened"] or "").startswith("https://lunbrowser.com/changelog#"), again)
    about = f"{SHOTS or sv.SUPPORT}/about.png"
    t.ok("About window draws, with its What's New button", "saved" in sv.cmd({"do": "news", "path": about}))
finally:
    sv.finish()
t.done()
sys.exit(1 if t.failed else 0)
