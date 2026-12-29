#!/usr/bin/env python3
"""What a tab says to VoiceOver, and what it lets VoiceOver do (TabSpoken),
in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/tab_spoken.py`. It uses the
split suite's harness in a world of its own: started hidden, no window
shown or brought forward, everything removed afterwards. VoiceOver is never
turned on: the bench's `spoken` reads the window's elements inside the app,
as VoiceOver would meet them, and presses them the way it does. A tab's menu
is only asked after, never opened: it would come up on the screen.

In the column with titles, as icons only and with the tabs across the top:
an ordinary tab, the one in front, one muted, one asleep, a pin's square, a
group open and folded and the two halves of a split are each one button by
name, with their state in words and their actions; the actions are done,
and what came of them read back. In the column also a pinned row, a folder of
them, a tab whose address is being typed, and another space's tabs, which
are drawn in the map between spaces and must not be heard. Run on a build
from before all this, it fails with one line saying so.
"""
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("tab-spoken")
t = sv.T()
NOTHING = {"role": "", "label": "", "value": "", "selected": None, "enabled": None, "actions": []}


def heard(): return sv.cmd({"do": "spoken"})["heard"]
def tabs(): return sv.cmd({"do": "tabs"})["tabs"]


def tab(id):
    """The tab as the model has it, {} once it is gone."""
    return next((x for x in tabs() if x["id"] == id), {})


def close(*ids):
    for id in ids:
        if tab(id): sv.sp("close", id=id)


def named(name, seen=None): return [e for e in (heard() if seen is None else seen) if e["label"] == name]


def one(name, seen=None):
    """The one button by this name; nothing when there is none, or two."""
    found = [e for e in named(name, seen) if e["role"] == "AXButton"]
    return found[0] if len(found) == 1 else NOTHING


def says(e):
    """Its state, word for word, less the address: the tab in front shows
    it, and icons only say it of every tab."""
    return [w for w in e["value"].split(", ") if w and not w.startswith("127.0.0.1")]


def press(name, action=None):
    """Pressed as VoiceOver presses it, or one of its actions done. With no
    such button or action it says so, and the rest is still looked at."""
    try:
        sv.cmd({"do": "spoken", "press": name, **({"action": action} if action else {})})
    except RuntimeError as wrong:
        print("       ", str(wrong)[:300])


def comes(ask, within=5):
    """The first true answer to `ask`, or the last one there was."""
    until = time.time() + within
    while True:
        got = ask()
        if got or time.time() > until: return got
        time.sleep(0.2)


def meet(*names):
    """The whole window, once each of these is one button in it, or as it is
    when they never are."""
    seen = []
    def look():
        seen[:] = heard()
        return each(names, seen)
    comes(look)
    return seen


def each(names, seen): return all(one(name, seen) is not NOTHING for name in names)
def has(e, *actions): return all(a in e["actions"] for a in actions)
def lacks(e, *actions): return not any(a in e["actions"] for a in actions)


def ordinary(where):
    """Tabs in no group and not pinned."""
    names = [f"{where}-{fruit}" for fruit in ("apple", "pear", "plum")]
    apple, pear, plum = (sv.page(name) for name in names)
    seen = meet(*names)
    t.ok(f"{where}: each tab is one button by its title", each(names, seen),
         [(e["role"], e["label"], e["value"]) for name in names for e in named(name, seen)])
    e = one(names[0], seen)
    t.ok(f"{where}: an ordinary tab says nothing but its title", e is not NOTHING and says(e) == [] and e["enabled"], e)
    t.ok(f"{where}: …can be pressed, closed and pinned", has(e, "AXPress", "Close Tab", "Pin"), e["actions"])
    t.ok(f"{where}: …and still has its menu", has(e, "AXShowMenu"), e["actions"])
    t.ok(f"{where}: …with nothing to mute", lacks(e, "Mute Tab", "Unmute Tab", "Unpin", "Put Away"), e["actions"])
    t.ok(f"{where}: only the tab in front is selected", [n for n in names if one(n, seen)["selected"]] == [names[2]],
         [(n, one(n, seen)["selected"]) for n in names])
    t.ok(f"{where}: a menu is said only of what has one", any(e["role"] == "AXButton" and lacks(e, "AXShowMenu") for e in seen),
         "every button in the window says it has a menu, so the checks for one above say nothing")

    press(names[0])
    t.ok(f"{where}: pressed, a tab comes in front", comes(lambda: tab(apple).get("active")), tabs())
    t.ok(f"{where}: …and is the one selected", comes(lambda: one(names[0])["selected"] and one(names[2])["selected"] is False))

    sv.cmd({"do": "mute", "id": pear})
    t.ok(f"{where}: a muted tab says so", comes(lambda: "Muted" in says(one(names[1]))), one(names[1]))
    e = one(names[1])
    t.ok(f"{where}: …and offers to be heard again", has(e, "Unmute Tab") and lacks(e, "Mute Tab"), e["actions"])
    press(names[1], "Unmute Tab")
    t.ok(f"{where}: …which it then is", comes(lambda: tab(pear).get("muted") is False) and comes(lambda: "Muted" not in says(one(names[1]))),
         one(names[1]))

    slept = sv.cmd({"do": "sleep", "id": pear, "hand": True})
    t.ok(f"{where}: a sleeping tab says so", comes(lambda: "Asleep" in says(one(names[1]))), (slept, one(names[1])))

    press(names[1], "Close Tab")
    t.ok(f"{where}: Close Tab closes it", comes(lambda: not tab(pear)) and comes(lambda: not named(names[1])), tabs())
    close(apple, plum)


def square(where):
    """A pin's square, or its pill across the top: a picture, no title."""
    name = f"{where}-fig"
    fig, front = sv.page(name), sv.page(f"{where}-kiwi")
    sv.cmd({"do": "pin", "id": fig, "listed": False})
    t.ok(f"{where}: a pin is a button by its page's title, and says it is one", comes(lambda: says(one(name)) == ["Pinned"]), named(name))
    e = one(name)
    t.ok(f"{where}: …to put away or unpin, not to pin or close", has(e, "AXPress", "AXShowMenu", "Put Away", "Unpin") and lacks(e, "Pin", "Close Tab"),
         e["actions"])
    press(name)
    t.ok(f"{where}: …pressed, it is in front and selected", comes(lambda: tab(fig).get("active")) and comes(lambda: one(name)["selected"]), one(name))
    sv.sp("select", id=front)
    press(name, "Put Away")
    t.ok(f"{where}: Put Away puts it to sleep, still pinned", comes(lambda: says(one(name)) == ["Pinned", "Asleep"]), one(name))
    t.ok(f"{where}: …with nothing left to put away", one(name) is not NOTHING and lacks(one(name), "Put Away"), one(name)["actions"])
    press(name, "Unpin")
    t.ok(f"{where}: Unpin makes it a tab again", comes(lambda: one(name) is not NOTHING and "Pinned" not in says(one(name))), one(name))
    close(fig, front)


def group(where):
    name, inside = f"{where} work", f"{where}-lime"
    lime, front = sv.page(inside), sv.page(f"{where}-mango")
    sv.cmd({"do": "group", "id": lime, "new": True, "name": name})
    t.ok(f"{where}: a group's heading is a button, and says it is open", comes(lambda: one(name)["value"] == "Group, Expanded"), named(name))
    t.ok(f"{where}: …with its menu", has(one(name), "AXPress", "AXShowMenu"), one(name)["actions"])
    press(name)
    t.ok(f"{where}: pressed, it folds and says so", comes(lambda: one(name)["value"] == "Group, Collapsed"), named(name))
    t.ok(f"{where}: …and its tab is no longer met", comes(lambda: not named(inside)), named(inside))
    press(name)
    t.ok(f"{where}: pressed again, it opens and its tab is back",
         comes(lambda: one(name)["value"] == "Group, Expanded") and comes(lambda: one(inside) is not NOTHING), (named(name), named(inside)))
    press(inside, "Put Away")
    t.ok(f"{where}: a tab in it is put away rather than closed", comes(lambda: says(one(inside)) == ["Asleep"]), one(inside))
    t.ok(f"{where}: …and then closes", has(one(inside), "Close Tab") and lacks(one(inside), "Put Away"), one(inside)["actions"])
    close(lime, front)


def split(where):
    names = [f"{where}-left", f"{where}-right"]
    left, right = (sv.page(name) for name in names)
    sv.sp("pair", id=right, side="right", **{"with": left})
    seen = meet(*names)
    t.ok(f"{where}: the halves of a split are a button each", each(names, seen), [named(n, seen) for n in names])
    t.ok(f"{where}: …in one thing that says what it is", len(named("Split tabs", seen)) == 1, named("Split tabs", seen))
    ids = dict(zip(names, (left, right)))
    front = next((n for n in names if tab(ids[n]).get("active")), names[1])
    other = names[1 - names.index(front)]
    t.ok(f"{where}: …the page the keys go to selected, the other not", one(front, seen)["selected"] is True and one(other, seen)["selected"] is False,
         [(n, one(n, seen)["selected"]) for n in names])
    t.ok(f"{where}: …each with its menu and its close",
         all(has(one(n, seen), "AXPress", "AXShowMenu", "Close Tab", "Pin Split View") for n in names), [one(n, seen)["actions"] for n in names])
    press(other)
    t.ok(f"{where}: pressed, the other page has the keys", comes(lambda: tab(ids[other]).get("active")) and comes(lambda: one(other)["selected"]), one(other))
    t.ok(f"{where}: …and the split still stands", len(sv.sp("state")["splits"]) == 1, sv.sp("state")["splits"])
    press(front, "Close Tab")
    t.ok(f"{where}: Close Tab closes that half alone", comes(lambda: not tab(ids[front])) and bool(tab(ids[other])), tabs())
    close(ids[other])


def rows():
    """What only the column has: pinned rows, and folders of them."""
    name = "column-cherry"
    cherry, front = sv.page(name), sv.page("column-date")
    sv.cmd({"do": "pinfolder", "action": "on"})
    sv.cmd({"do": "pin", "id": cherry, "listed": True})
    t.ok("column: a pinned row says it is pinned", comes(lambda: says(one(name)) == ["Pinned"]), named(name))
    t.ok("column: …and is put away or unpinned", has(one(name), "AXShowMenu", "Put Away", "Unpin"), one(name)["actions"])
    sv.cmd({"do": "pinfolder", "action": "new", "name": "Reading", "id": cherry})
    t.ok("column: a folder of pins is a button, and says it is open", comes(lambda: one("Reading")["value"] == "Folder, Expanded"), named("Reading"))
    t.ok("column: …with its menu", has(one("Reading"), "AXPress", "AXShowMenu"), one("Reading")["actions"])
    # Put away first: a pin holding its page is drawn in a folded folder too.
    press(name, "Put Away")
    t.ok("column: put away, the pinned row offers to be removed", comes(lambda: has(one(name), "Remove Pin")), one(name))
    press("Reading")
    t.ok("column: pressed, it folds and says so", comes(lambda: one("Reading")["value"] == "Folder, Collapsed"), named("Reading"))
    t.ok("column: …and its pin is no longer met", comes(lambda: not named(name)), named(name))
    press("Reading")
    t.ok("column: pressed again, it opens", comes(lambda: one("Reading")["value"] == "Folder, Expanded") and comes(lambda: one(name) is not NOTHING), named(name))
    press(name, "Remove Pin")
    t.ok("column: Remove Pin takes it away", comes(lambda: not tab(cherry)) and comes(lambda: not named(name)), tabs())
    close(front)


def typing():
    """The field in a tab must be there to be typed in, not swallowed."""
    name = "column-elder"
    elder = sv.page(name)
    sv.sp("select", id=elder)
    row = (one(name, meet(name)).get("frame") or [0, 0, 0, 0])
    sv.cmd({"do": "ui", "edittab": "typed-in-the-tab"})
    def fields(): return [e for e in heard() if "typed-in-the-tab" in e["value"] and e["role"] != "AXButton" and e["frame"]]
    # Where the row was, or nearly: a floating field would say it too.
    def there(e): return e["frame"][0] < row[0] + row[2] and abs(e["frame"][1] + e["frame"][3] / 2 - row[1] - row[3] / 2) < row[3]
    t.ok("column: the address typed in a tab is a field to be met", comes(lambda: any(there(e) for e in fields())), (row, fields()))
    t.ok("column: …and no button says it in the tab's place", not any("typed-in-the-tab" in e["value"] for e in heard() if e["role"] == "AXButton"))
    # Emptied before it is let go of, which goes nowhere: the typed words
    # would be searched for, and the tab have another title.
    sv.cmd({"do": "ui", "edittab": ""}); sv.cmd({"do": "ui", "finishedit": True})
    t.ok("column: let go of, the tab is a button again", comes(lambda: one(name) is not NOTHING), named(name))
    close(elder)


def spaces():
    """Another space's rows are drawn in the map between spaces, and are
    only its picture."""
    here = sv.page("column-here")
    sv.cmd({"do": "space", "action": "new", "name": "Other"}); time.sleep(1)
    sv.page("column-there")
    t.ok("spaces: the space on screen's tab is heard, the other's isn't",
         comes(lambda: one("column-there") is not NOTHING) and comes(lambda: not named("column-here")), named("column-here"))
    sv.cmd({"do": "space", "action": "go", "index": 1})
    t.ok("spaces: …and the other way about", comes(lambda: one("column-here") is not NOTHING) and comes(lambda: not named("column-there")),
         named("column-there"))
    sv.cmd({"do": "space", "action": "hold", "dx": -80}); time.sleep(0.4)
    met = named("column-there")
    sv.cmd({"do": "space", "action": "release"}); time.sleep(1)
    t.ok("spaces: …nor while the two are drawn side by side", not met, met)
    sv.cmd({"do": "space", "action": "go", "index": 1}); time.sleep(1)
    close(here)


SETUP = {"splitView": True, "spaces": True}
try:
    sv.setup(sidebar=True, **SETUP); sv.launch()
    try:
        heard()
    except RuntimeError as wrong:
        if "unknown command" not in str(wrong): raise
        t.ok("this build can say what VoiceOver meets", False, "— it has no bench verb `spoken`: a build from before tabs were told to VoiceOver")
    else:
        ordinary("column"); square("column"); group("column"); split("column")
        rows(); typing(); spaces()
        sv.cmd({"do": "icons", "on": True})
        ordinary("icons"); square("icons"); group("icons"); split("icons")
        sv.quit()
        sv.setup(sidebar=False, **SETUP); sv.launch()
        ordinary("strip"); square("strip"); group("strip"); split("strip")
finally:
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
