#!/usr/bin/env python3
"""Four small things about opening and tidying tabs, in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/open_and_tidy.py`. It uses
the split suite's harness in a world of its own: started hidden, no window
shown or brought forward, no menu put on screen, no other app started, the
Mac's clipboard left alone, everything removed afterwards.

- "new doc", "new issue" in the address field (NewDocuments.swift): there
  only for a service in the history, first when typed whole, lower down when
  only part of it is. The history is written before the launch; nothing of
  those services is loaded.
- several links pasted in ⌘T's field and in ⌘L's (PastedLinks.swift): a row
  that opens them, which Return first goes to and then runs, the first in
  front and the rest asleep after it.
- Open in Another Browser (OtherBrowsers.swift): in the File menu and in a
  link's, not in a private tab's, and what is chosen written down only.
- the column's menu: Close Duplicate Tabs and Group Tabs by Site
  (TidyTabs.swift), each undone in one step.
"""
import json
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("open-and-tidy")
t = sv.T()


def do(action="state", **f): return sv.cmd({"do": "openandtidy", "action": action, **f})
def keys(st): return [o["key"] for o in st["offers"]]
def paths(st): return [x["url"].removeprefix(sv.BASE) for x in st["tabs"]]
def sentence(st): return [(o["key"], o["service"]) for o in st["offers"]]


def typed(text):
    """Typed in the window's field, over the page."""
    sv.cmd({"do": "field", "text": text})
    st = do()
    do("away")
    return st


def visited(*addresses):
    """The history as it is before the launch."""
    folder = Path(sv.SUPPORT)
    folder.mkdir(parents=True, exist_ok=True)
    last = datetime.now(timezone.utc).timestamp() - 978307200 - 3600  # an hour ago, from 2001
    (folder / "history.json").write_text(json.dumps(
        [{"url": a, "key": a, "title": "A Page", "count": 3, "last": last} for a in addresses]))


def new_documents():
    st = typed("new doc")
    t.ok("new doc, with Google Docs visited: first, and says where", sentence(st)[:1] == [("New Doc", "Google Docs")], sentence(st))
    t.ok("…once", keys(st).count("New Doc") == 1, keys(st))
    st = typed("new issue")
    t.ok("new issue, with Linear visited: first", sentence(st)[:1] == [("New Issue", "Linear")], sentence(st))
    st = typed("new page")
    t.ok("new page, with Notion never visited: a search, as before", "New Page" not in keys(st) and st["offers"][0]["kind"] == "search", sentence(st))
    st = typed("sheet")
    t.ok("part of the words: offered, never first", "New Sheet" in keys(st)[1:], sentence(st))
    st = typed("new document rules")
    t.ok("words that only start so: a search", not any(o["service"] for o in st["offers"]) and st["offers"][0]["kind"] == "search", sentence(st))


def pasted_links():
    a = sv.page("start")
    links = [f"{sv.BASE}/one", f"{sv.BASE}/two", f"{sv.BASE}/one", f"{sv.BASE}/three"]
    do("newtab")
    st = do("paste", text="\n".join(links) + "\n")
    t.ok("lines pasted in ⌘T's field: one row, doubles once", st["launching"] and keys(st) == ["Open 3 Links"], (st["launching"], keys(st)))
    t.ok("…nothing chosen by itself", st["picked"] == -1, st["picked"])
    before = len(st["tabs"])
    st = do("return")
    t.ok("Return: goes to the row, opens nothing, searches for nothing",
         st["picked"] == 0 and len(st["tabs"]) == before and st["shown"] == st["typed"] != "", (st["picked"], len(st["tabs"]), st["shown"]))
    st = do("return")
    new = st["tabs"][before:]
    t.ok("Return again: all three, in order", paths(st)[before:] == ["/one", "/two", "/three"], paths(st))
    t.ok("…the first in front, the rest asleep", [x["front"] for x in new] == [True, False, False] and [x["asleep"] for x in new] == [False, True, True], new)
    t.ok("…the page there was still there, the field away", st["tabs"][before - 1]["id"] == a and st["typed"] == "" and not st["launching"], st["tabs"])

    # Over the page, with ⌘L and ⌘Return.
    do("edit")
    st = do("paste", text=f"{sv.BASE}/four {sv.BASE}/five")
    t.ok("parted by a space, in ⌘L's field: the same", keys(st) == ["Open 2 Links"], keys(st))
    count = len(st["tabs"])
    do("return", aside=True)
    st = do("return", aside=True)
    t.ok("⌘Return is no way round it: two presses, two tabs", len(st["tabs"]) == count + 2 and "/four" in paths(st), paths(st))
    t.ok("…and /one keeps its page", "/one" in paths(st), paths(st))

    do("edit")
    st = do("paste", text="\n".join(f"https://a.example/{n}" for n in range(73)))
    t.ok("73 of them: the row says 50", keys(st) == ["Open the First 50 of 73 Links"], keys(st))
    st = do("paste", text="first.example\nsecond.example")
    t.ok("bare names pasted: the row, and the search under it", keys(st)[0] == "Open 2 Links" and [o["kind"] for o in st["offers"]] == ["command", "search"], st["offers"])
    st = do("paste", text="look at https://a.example/1 and https://a.example/2")
    t.ok("links in a sentence: no row", not any(k.startswith("Open ") for k in keys(st)), keys(st))
    do("away")
    st = typed("third.example fourth.example")
    t.ok("bare names typed by hand: a search", not any(k.startswith("Open ") for k in keys(st)), keys(st))

    # The field from any app, in its model alone.
    sv.cmd({"do": "launcher", "action": "on"})
    sv.cmd({"do": "launcher", "action": "fire"})
    count = len(do()["tabs"])
    up = sv.cmd({"do": "launcher", "action": "type", "text": f"{sv.BASE}/six {sv.BASE}/seven"})
    t.ok("the field from any app: the row", len(up["offers"]) == 1 and "links" in up["offers"][0]["kind"], up["offers"])
    sv.cmd({"do": "launcher", "action": "submit"})
    t.ok("…Return goes to it first", len(do()["tabs"]) == count, paths(do()))
    sv.cmd({"do": "launcher", "action": "submit"})
    st = do()
    t.ok("…and then opens them, side by side", len(st["tabs"]) == count + 2 and "/six /seven" in " ".join(paths(st)), paths(st))


def other_browsers():
    a = sv.page("links")
    sv.ev(a, "document.body.innerHTML = '<a href=\"/target\" style=\"position:absolute;left:20px;top:20px;font-size:30px\">a link</a>'")
    time.sleep(0.4)
    seen = {}
    for _ in range(20):
        seen = do("browsers")
        if seen["names"]: break
        time.sleep(0.25)
    print("       browsers here:", ", ".join(seen["names"]))
    # Told, not judged: this runs beside other checks. OtherBrowsersTests has
    # the kept answer apart from asking macOS each time.
    print(f"       a menu's question {seen['menuMs']:.3f} ms at most, macOS's own answer " + ", ".join(f"{ms:.1f}" for ms in seen["macOSMs"]) + " ms")
    t.ok("Safari is one, Lun is none", "Safari" in seen["names"] and not any(n.startswith("Lun") for n in seen["names"]), seen["names"])
    line = "Open in Another Browser › " + " | ".join(seen["names"])
    t.ok("File: after Share…", line in seen["file"] and seen["file"][seen["file"].index(line) - 1].startswith("Share"), seen["file"])
    t.ok("a bookmark's menu has it", seen["bookmark"] == 1, seen["bookmark"])

    def menu(id, x, y): return sv.cmd({"do": "linkmenu", "id": id, "x": x, "y": y, "pick": "none"})["menu"]
    on = menu(a, 40, 40)
    print("       a link's menu:", on)
    link = [m for m in on if m.startswith("Open Link in Another Browser")]
    t.ok("a link's menu: Open Link in Another Browser, under the lines that open it here",
         link == ["Open Link in Another Browser › " + " | ".join(seen["names"])]
         and on[on.index(link[0]) - 1] == "Open Link in Private Window", on)
    off = menu(a, 300, 300)
    t.ok("beside the link: not there", not any("Another Browser" in m for m in off), off)
    st = do("choose", name="Safari")
    t.ok("one chosen in File gets the page's address, only written down here",
         st["handedOff"][-1:] == [f"browser: com.apple.Safari {sv.BASE}/links"], st["handedOff"])
    sv.ev(a, "location.href = '/after'")
    time.sleep(1)
    st = do("choose", name="Safari")
    t.ok("…and the page the tab has gone on to, once it has",
         st["handedOff"][-1:] == [f"browser: com.apple.Safari {sv.BASE}/after"], st["handedOff"])

    shy = sv.cmd({"do": "open", "url": f"{sv.BASE}/shy", "private": True})["id"]
    time.sleep(0.7)
    sv.ev(shy, "document.body.innerHTML = '<a href=\"/target\" style=\"position:absolute;left:20px;top:20px;font-size:30px\">a link</a>'")
    time.sleep(0.4)
    on = menu(shy, 40, 40)
    t.ok("in a private tab: not there", any("Open Link" in m for m in on) and not any("Another Browser" in m for m in on), on)
    sv.sp("select", id=shy)
    time.sleep(0.6)
    t.ok("…with it in front", [x["private"] for x in do()["tabs"] if x["front"]] == [True], do()["tabs"])
    file = do("browsers")["file"]
    t.ok("…nor in File", "Share…" in file and not any("Open in Another Browser" in m or m.startswith("Open in Safari") for m in file), file)
    sv.cmd({"do": "close", "id": shy})


def tidied():
    ids = {}
    for name in ["same", "alone", "same", "half", "same", "half"]:
        ids.setdefault(name, []).append(sv.page(name))
    # The older half has something typed in it, as a hand types it.
    draft = ids["half"][0]
    sv.ev(draft, "document.body.innerHTML = '<textarea id=box></textarea>'; box.focus()")
    sv.cmd({"do": "key", "id": draft, "text": "a draft"})
    time.sleep(0.8)
    st = do()
    pane = sv.sp("state")["paneFrames"][0]
    spot = {"x": 60, "y": pane["y"] + pane["height"] - 120}
    menu = sv.cmd({"do": "columnmenu", **spot})["items"]
    print("       the column's menu:", menu)
    t.ok("the column's menu: both lines, before the column's own",
         menu[-4:] == ["Close 2 Duplicate Tabs", "Group Tabs by Site", "Hide Sidebar", "Sidebar Settings…"], menu)
    before = [x["id"] for x in st["tabs"]]
    sv.cmd({"do": "columnmenu", **spot, "pick": "Close 2 Duplicate Tabs"})
    st = do()
    left = [x["id"] for x in st["tabs"]]
    t.ok("two of the three closed, the one used last kept", set(before) - set(left) == set(ids["same"][:2]), (before, left))
    t.ok("…the page with something typed kept, both of it", set(ids["half"]) <= set(left), left)
    t.ok("…and nothing more to close", "Duplicate" not in " ".join(st["tidy"]) and st["reopen"] == "Reopen 2 Closed Tabs", (st["tidy"], st["reopen"]))
    was = [x["url"] for x in do()["tabs"]]
    st = do("undo", wait=1)
    t.ok("⌘Z: both back at their places", len(st["tabs"]) == len(before) and paths(st).count("/same") == 3
         and [x["id"] for x in st["tabs"] if x["id"] in left] == left, (was, paths(st)))

    order = [x["id"] for x in st["tabs"]]
    sv.cmd({"do": "columnmenu", **spot, "pick": "Group Tabs by Site"})
    st = do(wait=1)
    site = sv.BASE.removeprefix("http://")
    t.ok("Group Tabs by Site: one group, by its site, its name not left open", st["groups"] == [site] and not st["naming"], (st["groups"], st["naming"]))
    t.ok("…with every loose tab of it", all(x["group"] == site for x in st["tabs"] if x["url"].startswith(sv.BASE)), st["tabs"])
    t.ok("…and the line gone", "Group Tabs by Site" not in st["tidy"], st["tidy"])
    st = do("undo", wait=1)
    t.ok("⌘Z: no group, every tab where it was", st["groups"] == [] and [x["id"] for x in st["tabs"]] == order, (st["groups"], paths(st)))


def kept_in_sight():
    """The groups go above the loose tab in front, in a column that scrolls
    and in one that begins to as they are made."""
    def column(): return sv.cmd({"do": "columnscroll"})
    def seen(c): return c["scrolls"] and c["room"][0] - 1 <= c["live"][0] and c["live"][1] <= c["room"][1] + 1
    c = column()
    t.ok("one tab in front above many: the column scrolls", seen(c) and c["offset"] < 40, c)
    st = do("group", wait=1.2)
    c = column()
    t.ok("Group Tabs by Site: the tab in front is still in sight", len(st["groups"]) == 7 and c["offset"] > 0 and seen(c), (st["groups"], c))
    do("undo", wait=1)
    m = column()["measured"]
    sv.cmd({"do": "resize", "width": 1000, "height": 760 + m["needed"] - m["room"] + 12, "steps": 1})
    time.sleep(1)
    c = column()
    t.ok("the window made just tall enough for them all", not c["scrolls"], (m, c))
    do("group", wait=1.2)
    c = column()
    t.ok("…and with groups they no longer fit: still in sight", seen(c), c)


try:
    # ⌘T brings up the field over the page, as in a new Lun: a test world
    # starts with it opening an empty tab.
    sv.setup(sidebar=True, **{"newtab.floating": True})
    visited("https://docs.google.com/document/d/1/edit", "https://linear.app/acme/inbox")
    sv.launch()
    sv.page("first")
    new_documents()
    pasted_links()
    other_browsers()
    # A world of its own for the row, as tabs opened above are of one site.
    sv.quit(); sv.setup(sidebar=True); sv.launch()
    tidied()
    sv.quit(); sv.setup(sidebar=True)
    folder = Path(sv.SUPPORT); folder.mkdir(parents=True, exist_ok=True)
    row = [{"url": f"{sv.BASE}/front", "title": "In front"}] + [
        {"url": f"https://{site}.example/{n}", "title": f"{site} {n}"} for n in range(3) for site in ("ada", "bo", "cy", "di", "eli", "fay", "gus")]
    (folder / "session.json").write_text(json.dumps({"tabs": row, "active": 0}))
    sv.launch()
    sv.cmd({"do": "resize", "width": 1000, "height": 760, "steps": 1}); time.sleep(1)
    kept_in_sight()
finally:
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
