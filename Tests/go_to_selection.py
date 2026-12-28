#!/usr/bin/env python3
"""Go to a selected address, in the page's right-click menu, in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/go_to_selection.py`. Words
selected that are an address give Go to … right above Search with, and
choosing it opens the address in a new tab in front, a private one from a
private page. Words with an address among them, and a file's name, give no
such item. In a text field and in a frame too. It uses the split suite's
harness: started hidden in a world of its own, no window shown, everything
removed afterwards. `words` or `private` after it runs that part alone, each
in a world of its own so the two can run side by side; `menus` only prints
the menus, to compare two builds.
"""
import json
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

PART = sys.argv[1] if len(sys.argv) > 1 else "all"
sv.use(f"go-to-selection-{PART}")
HOST = sv.BASE.split("://", 1)[1]

# Text on the page, selected, and where to right-click on it.
TEXT = """(function () {{
  document.body.innerHTML = '<p style="font-size:30px;margin:20px"><span id=s></span></p>';
  var s = document.getElementById('s'); s.textContent = {};
  var r = document.createRange(); r.selectNodeContents(s);
  var sel = getSelection(); sel.removeAllRanges(); sel.addRange(r);
  var b = s.getBoundingClientRect(); return [b.left + 10, b.top + b.height / 2]; }})()"""

FIELD = """(function () {{
  document.body.innerHTML = '<textarea id=t style="font-size:30px;margin:20px;width:600px"></textarea>';
  var t = document.getElementById('t'); t.value = {}; t.focus(); t.select();
  var b = t.getBoundingClientRect(); return [b.left + 40, b.top + 20]; }})()"""

# A frame of the same site, so its text can be selected from here.
FRAME = """(function () {{
  document.body.innerHTML = '<iframe id=f src="/framed" style="border:0;margin:0;width:600px;height:200px"></iframe>'; return true; }})()"""
INFRAME = """(function () {{
  var d = document.getElementById('f').contentDocument, w = d.defaultView;
  d.body.innerHTML = '<p style="font-size:30px;margin:20px"><span id=s></span></p>';
  var s = d.getElementById('s'); s.textContent = {};
  var r = d.createRange(); r.selectNodeContents(s);
  var sel = w.getSelection(); sel.removeAllRanges(); sel.addRange(r);
  var o = document.getElementById('f').getBoundingClientRect(), b = s.getBoundingClientRect();
  return [o.left + b.left + 10, o.top + b.top + b.height / 2]; }})()"""


def menu(tab, text, pick="none", make=TEXT, window=None):
    at = {"window": window} if window else {}
    x, y = sv.cmd({"do": "eval", "id": tab, "js": make.format(json.dumps(text)), **at})["value"]
    time.sleep(0.3)
    return sv.cmd({"do": "linkmenu", "id": tab, "x": x, "y": y, "pick": pick, **at})


def go(items): return [i for i in items if i.startswith("Go to ")]


def windows(action="list", **f): return sv.cmd({"do": "windows", "action": action, **f})["windows"]


def menus():
    """The menu's lines over a few selections, to compare two builds."""
    sv.setup(sidebar=True); sv.launch()
    a = sv.page("one"); time.sleep(1)
    for text in ["example.com/docs", "(example.com).", "https://example.com/" + "a" * 60 + "/last",
                 "hello world", "See example.com for more", "README.md"]:
        print(json.dumps({text: menu(a, text).get("menu", [])}, ensure_ascii=False))


def words(t):
    """Which selections have the item, where it is, and what it does."""
    a = sv.page("one"); time.sleep(1)
    items = menu(a, "example.com")["menu"]
    t.ok("example.com: Go to example.com", go(items) == ["Go to example.com"], items)
    search = next((i for i, x in enumerate(items) if x.startswith("Search")), -1)
    there = search > 0 and items[search - 1:search] == ["Go to example.com"]
    t.ok("…right above Search with", there, items)
    items = menu(a, "\u201cexample.com/docs\u201d.")["menu"]
    t.ok("in quotes, with a full stop: Go to it", go(items) == ["Go to example.com/docs"], items)
    items = menu(a, f"{HOST}/two", make=FIELD)["menu"]
    t.ok("in a text field: Go to it", go(items) == [f"Go to {HOST}/two"], items)
    sv.ev(a, FRAME.format()); time.sleep(0.8)
    items = menu(a, f"{HOST}/two", make=INFRAME)["menu"]
    t.ok("in a frame: Go to it", go(items) == [f"Go to {HOST}/two"], items)

    # Says something only in a build whose menu has the item at all.
    for text in ["hello world", "See example.com for more", "README.md", "file.swift", "someone@example.com",
                 "example.com and example.org", "example.com/a-very-lo\u2026"]:
        items = menu(a, text)["menu"]
        t.ok(f"{text}: no Go to, and still a search",
             there and not go(items) and any(x.startswith("Search") for x in items), items if there else "no Go to for an address either")

    r = menu(a, f"{HOST}/two", pick=f"Go to {HOST}/two"); time.sleep(0.8)
    st = sv.sp("state")
    new = [x for x in st["tabs"] if x["url"] == f"{sv.BASE}/two"]
    t.ok("chosen: one new tab at the address", len(new) == 1, r["urls"])
    t.ok("…in front", bool(new) and st["activeID"] == new[0]["id"], st["activeID"])
    t.ok("…and the page it came from is where it was", f"{sv.BASE}/one" in r["urls"], r["urls"])


def private(t):
    """From a private page: private too, in its window."""
    a = sv.page("one"); time.sleep(1)
    before = windows()
    sv.ev(a, f"document.body.innerHTML = '<a href=\"{sv.BASE}/shy\" style=\"font-size:60px;padding:0 20px\">a link</a>'; true")
    time.sleep(0.3)
    sv.cmd({"do": "linkmenu", "id": a, "x": 60, "y": 40, "pick": "Open Link in Private Window"}); time.sleep(1)
    made = windows()[len(before):]
    n = made[0]["n"] if made else None
    t.ok("a private window to start from", bool(made) and made[0]["private"], made)
    if not n: return
    shy = sv.cmd({"do": "split", "action": "state", "window": n})["tabs"][0]["id"]
    items = menu(shy, f"{HOST}/three", pick=f"Go to {HOST}/three", window=n)["menu"]; time.sleep(0.8)
    t.ok("on a private page: Go to it", go(items) == [f"Go to {HOST}/three"], items)
    st = sv.cmd({"do": "split", "action": "state", "window": n})
    new = [x for x in st["tabs"] if x["url"] == f"{sv.BASE}/three"]
    t.ok("chosen: a private tab, in front there",
         len(new) == 1 and new[0]["shy"] and st["activeID"] == new[0]["id"], st["tabs"])
    others = [x["url"] for x in sv.sp("state")["tabs"]]
    t.ok("…and none in the other window", len(new) == 1 and f"{sv.BASE}/three" not in others, others)
    history = sv.cmd({"do": "profile", "action": "history", "typed": ""})["history"]
    t.ok("…nor in History", len(new) == 1 and f"{sv.BASE}/three" not in history, history)
    windows("close", n=n)


def main():
    if PART == "menus":
        try: menus()
        finally: sv.finish()
        return
    parts = {"words": words, "private": private}
    t = sv.T()
    for part in [parts[PART]] if PART in parts else parts.values():
        try:
            sv.setup(sidebar=True); sv.launch(); part(t)
        finally:
            sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
