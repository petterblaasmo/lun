#!/usr/bin/env python3
"""⌘T's floating field, raised over a page with nothing typed, offers New Tab
as its first row, already picked: Return opens an ordinary blank tab and
puts the field away (#1315). Before, the empty field listed nothing and
Return left it up.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/newtab_blank_row.py
[PICTURES]`. It uses the split suite's harness: started hidden in a world of
its own, keys pressed through the app's own event queue. With PICTURES, the
empty field is pictured in light and dark from the window's own drawing,
never the screen.
"""
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("newtab-blank-row")
PICTURES = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else None


def cmd_t():
    sv.cmd({"do": "press", "code": 17, "chars": "t", "mods": ["cmd"], "letgo": True})
    time.sleep(0.8)


def bare(code, chars):
    sv.cmd({"do": "press", "code": code, "chars": chars, "mods": []})
    time.sleep(0.8)


def launching():
    return sv.cmd({"do": "group"})["launching"]


def active():
    st = sv.sp("state")
    return next((x for x in st["tabs"] if x["id"] == st["activeID"]), {}), len(st["tabs"])


def picture(name):
    if PICTURES is None:
        return
    PICTURES.mkdir(parents=True, exist_ok=True)
    for look in ("light", "dark"):
        sv.cmd({"do": "ui", "look": look})
        time.sleep(0.8)
        # The app left hidden: with pages on, the page's picture is laid
        # over the window's drawing, and the field over the page with it.
        sv.cmd({"do": "picture", "path": str(PICTURES / f"{name}-{look}.png")})
    sv.cmd({"do": "ui", "look": "light"})


def main():
    t = sv.T()
    try:
        sv.setup(**{"newtab.floating": True})
        sv.launch()
        b = sv.page("bravo")
        sv.sp("select", id=b); time.sleep(0.5)

        cmd_t()
        s = sv.cmd({"do": "suggest"})
        first = s["offers"][0] if s["offers"] else None
        t.ok("⌘T over a page: the field is up", s["editing"] and launching(), s)
        t.ok("nothing typed: New Tab is the first row", first is not None and first[:2] == ["New Tab", "command"], s["offers"])
        t.ok("and it is picked", s["picked"] == 0, s["picked"])
        t.ok("the field stays empty", s["completed"] == "" and s["typed"] == "", s)
        picture("floating-empty")

        before, count = active()
        bare(36, "\r")
        tab, after = active()
        t.ok("Return: a new tab", after == count + 1, (count, after))
        t.ok("the new tab is blank and in front", tab.get("blank") is True and tab.get("id") != b, tab)
        t.ok("the field over the page is put away", not launching())
        t.ok("bravo is still open", any(x["id"] == b for x in sv.sp("state")["tabs"]))

        # Typing replaces the list, as before.
        sv.sp("select", id=b); time.sleep(0.5)
        cmd_t()
        for ch, code in (("b", 11), ("r", 15), ("a", 0)):
            sv.cmd({"do": "press", "code": code, "chars": ch, "mods": []})
            time.sleep(0.3)
        time.sleep(0.5)
        s = sv.cmd({"do": "suggest"})
        t.ok("typing: New Tab goes from the list",
             s["typed"] == "bra" and not any(o[1] == "command" and o[0] == "New Tab" for o in s["offers"]), s)
        bare(53, "\x1b")
    finally:
        t.done()
        sv.finish()
    return 1 if t.failed else 0


if __name__ == "__main__":
    sys.exit(main())
