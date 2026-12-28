#!/usr/bin/env python3
"""The downloads card brought in by resting the pointer on the downloads
button, as Arc's downloads shelf is (#1238), in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/downloads_hover.py`
from a worktree. A hidden probe's window is never key and nothing synthesized
reaches an AppKit tracking area there, so bench `downloads-hover` hands the
button's and the card's views their mouseEntered and mouseExited as AppKit
would. The window is staged off every screen first: the card stands by its
button, so it is off every screen too. With PICTURES=<folder>, the card over
its button is pictured there in light and dark. Once with the tabs across
the top, once with them in the column and once in the column of icons, where
the Library's door has it.
"""
import os
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("downloads-hover")
t = sv.T()
REST = 0.35 + 0.35
GRACE = 0.3 + 0.4


def hover(**f):
    """The bench's answer, or what went wrong as a card that isn't there."""
    try:
        return sv.cmd({"do": "downloads-hover", **f})
    except RuntimeError as e:
        return {"error": str(e), "card": False, "hanging": False, "passing": False}


def suite(where, sidebar, icons=False):
    print(where)
    # As the app has them (RetiredSettings.fixed, not applied on test runs):
    # the button always there, and Downloads opening as its card.
    sv.setup(sidebar=sidebar, **{"downloads.button": True, "sidebar.icons": icons})
    subprocess.run(["defaults", "write", sv.SUITE, "downloads.open", "-string", "popover"])
    sv.launch()
    sv.page("page")
    st = hover(stage=True, clear=True)
    t.ok("the button is there to rest on", "button" in st, st)
    t.ok("no card to begin with", not st["card"], st)

    # Nothing downloaded: resting on the button brings nothing.
    hover(enter="button"); time.sleep(REST)
    st = hover(exit="button")
    t.ok("empty list: no card", not st["card"] and not st["hanging"], st)

    hover(keep="report.pdf"); hover(keep="photo.jpg")

    # A quick pass over the button on the way elsewhere.
    hover(enter="button"); time.sleep(0.12)
    hover(exit="button"); time.sleep(REST)
    st = hover()
    t.ok("a quick pass: no card", not st["card"], st)

    # Resting: in after the delay, beside the button.
    st = hover(enter="button")
    t.ok("not at once", not st["card"], st)
    time.sleep(REST)
    st = hover()
    t.ok("rested: the card is in", st["card"] and st["hanging"] and st["passing"], st)
    if st.get("cardFrame") and st.get("button"):
        cx, cy, cw, ch = st["cardFrame"]; bx, by, bw, bh = st["button"]
        near = cx <= bx + bw + 1 and cx + cw >= bx - 1 or cy <= by + bh + 1 and cy + ch >= by - 1
        t.ok("beside its button", near, (st["cardFrame"], st["button"]))

    # Off the button and nowhere near the card: away after the grace.
    st = hover(exit="button")
    t.ok("just left: still in, for the way across", st["card"], st)
    time.sleep(GRACE)
    st = hover()
    t.ok("left: away after the grace", not st["card"] and not st["hanging"], st)

    # Off the button onto the card: kept, after the pointer leaves it too.
    hover(enter="button"); time.sleep(REST)
    hover(exit="button"); time.sleep(0.1)
    st = hover(enter="card")
    t.ok("onto the card: kept", st["card"] and not st["passing"], st)
    time.sleep(GRACE)
    hover(exit="card"); time.sleep(GRACE)
    st = hover()
    t.ok("kept: still in after the pointer left it", st["card"] and st["hanging"], st)
    st = hover(clear=True); time.sleep(0.5)
    st = hover()
    t.ok("put away", not st["card"], st)

    pictures = os.environ.get("PICTURES")
    if pictures:
        os.makedirs(pictures, exist_ok=True)
        hover(keep="report.pdf"); hover(keep="photo.jpg"); hover(keep="notes.zip")
        for look in ["light", "dark"]:
            hover(appearance=look); time.sleep(0.5)
            hover(enter="button"); time.sleep(REST + 0.6)
            st = hover(picture=f"{pictures}/{where}-{look}.png")
            t.ok(f"pictured in {look}", "picture" in st, st)
            hover(exit="button"); time.sleep(GRACE + 0.3)


try:
    suite("bar", False)
    # On the Library's door, at the foot of the column.
    suite("column", True)
    suite("icons", True, icons=True)
finally:
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
