#!/usr/bin/env python3
"""Lun's actions in Shortcuts and Spotlight (LunIntents.swift), in a hidden
probe.

Build first (`./build.sh`), then `python3 Tests/app_intents.py`. It uses the
split suite's harness in a world of its own: started hidden, no window shown
or brought forward, everything removed afterwards. The bench's `intent` runs
each action's own perform(), as macOS does, and says how Lun stands after. A
dev build has no Metadata.appintents, so Shortcuts, Spotlight and Siri never
hear of the copy under test: that they list the actions can only be seen in a
release.

With an app built with SEARCH_INTENTS=1 (never opened here), its path as the
argument has the type names in its metadata looked up in the running app.
"""
import re
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("app-intents")
t = sv.T()


def intent(name="", **f): return sv.cmd({"do": "intent", "name": name, **f})
def space(**f): return sv.cmd({"do": "space", **f})
def windows(**f): return sv.cmd({"do": "windows", **f})["windows"]
def private_in_front():
    """A private window over the ordinary one, and how many tabs each has. A
    hidden app's windows never become key by themselves, so the bench goes on
    calling this one the front one whichever an action brings forward: what
    the action did is looked for in the ordinary window."""
    s = intent("private")
    return s["private"], {w["n"]: len(w["tabs"]) for w in windows() if w["private"]}
def ordinary():
    """How the ordinary window stands, once it is the one in front."""
    windows(action="front", n=next(w["n"] for w in windows() if not w["private"]))
    return intent()
def untouched(before): return before[0] and {w["n"]: len(w["tabs"]) for w in windows() if w["private"]} == before[1]


try:
    if (Path(sv.APP) / "Contents/Resources/Metadata.appintents").exists():
        sys.exit("this copy has Metadata.appintents: opened, it is in Shortcuts. Build it without SEARCH_INTENTS.")
    # Words go to a search engine here, never out on the web.
    sv.setup(sidebar=True, spaces=True)
    subprocess.run(["defaults", "write", sv.SUITE, "search.engine", "custom"])
    subprocess.run(["defaults", "write", sv.SUITE, "search.custom", f"{sv.BASE}/found?q=%s"])

    # An action is what starts Lun: it comes before there is a window.
    subprocess.run(["open", "-n", "-g", "-j", "--env", f"SEARCH_PROBE={sv.W}", "--env", f"SEARCH_INTENT={sv.BASE}/early", sv.APP])
    for _ in range(150):
        if Path(sv.SOCK).exists(): break
        time.sleep(0.1)
    time.sleep(3)
    sv.started.update(sv.running() & sv.holding())
    s = intent()
    t.ok("an action that starts Lun comes before the launch is over", s["early"].get("launched") is False, s["early"])
    t.ok("…waits, and is done", s["early"].get("done") is True and s["active"] == f"{sv.BASE}/early", s)
    t.ok("macOS is told nothing from a test world", s["told"] is False)

    space(action="new", name="Work"); time.sleep(1)
    space(action="go", index=1); time.sleep(1)
    s = intent()
    first = s["spaces"][0][0]
    t.ok("both spaces are offered, by name and with their icons", [x[0] for x in s["spaces"]] == [first, "Work"]
         and all(x[1] for x in s["spaces"]), s["spaces"])
    t.ok("on the first space to begin with", s["space"] == first, s["space"])
    s = intent("space", space="work")
    t.ok("Open Space goes there", s["space"] == "Work" and "said" not in s, s)
    s = intent("space", space="gone")
    t.ok("…and says so when it isn't there", s.get("said") == "That space isn't in Lun any more." and s["space"] == "Work", s)

    before = intent()["tabs"]
    s = intent("tab", words=f"{sv.BASE}/one")
    t.ok("New Tab with an address opens it", s["active"] == f"{sv.BASE}/one" and s["space"] == "Work", s)
    s = intent("tab", words="cats and dogs")
    t.ok("New Tab with words searches for them", re.match(rf"{re.escape(sv.BASE)}/found\?q=cats(\+|%20)and(\+|%20)dogs$", s["active"]), s["active"])
    t.ok("…each in a tab of its own", s["tabs"] >= before + 1, (before, s["tabs"]))
    s = intent("tab", words="search://history")
    own = [x["internal"] for x in sv.cmd({"do": "tabs"})["tabs"] if x.get("internal")]
    t.ok("one of Lun's own pages in its own tab", len(own) == 1 and own[0].startswith("search://history"), own)
    intent("tab", words=f"{sv.BASE}/two")
    s = intent("tab")
    t.ok("New Tab with nothing: a new tab, or its field", s["launching"] or s["active"] in ("", "about:blank"), s)
    again = intent("tab")
    t.ok("…and asked for twice it stays", (again["launching"], again["active"]) == (s["launching"], s["active"]), again)

    s = intent("search", words="one")
    t.ok("Search Tabs shows Lun's tab search, filled in", s["searching"] and s["typed"] == "one", s)
    t.ok("…and gives back what it finds", s["found"] == [["one", f"{sv.BASE}/one"]], s["found"])
    s = intent("search")
    t.ok("Search Tabs with nothing: every open page", s["searching"] and len(s["found"]) >= 3, s["found"])

    s = intent("small", words=f"{sv.BASE}/small")
    t.ok("Open in Small Window opens one", s["small"] == [f"{sv.BASE}/small"], s["small"])
    s = intent("small", words="  ")
    t.ok("…and says so when there is nothing to open", s.get("said") == "There is nothing to open." and len(s["small"]) == 1, s)

    n = intent()["windows"]
    s = intent("private")
    t.ok("New Private Window opens one, in front", s["private"] and s["windows"] == n + 1, s)
    t.ok("…that isn't a space to offer", len(s["spaces"]) == 2, s["spaces"])
    before = private_in_front()
    intent("tab", words=f"{sv.BASE}/three")
    same = untouched(before); s = ordinary()
    t.ok("New Tab never goes to a private window", same and s["active"] == f"{sv.BASE}/three", (same, s))
    space(action="go", index=1); time.sleep(1)
    before = private_in_front()
    intent("space", space="Work")
    same = untouched(before); s = ordinary()
    t.ok("Open Space from a private window: the ordinary one goes there", same and s["space"] == "Work", (same, s))
    # Opened over Work it has Work for its space too, and is no place to go for it.
    before = private_in_front(); ordinary()
    space(action="go", index=1); time.sleep(1)
    windows(action="front", n=max(before[1]))
    intent("space", space="Work")
    same = untouched(before); s = ordinary()
    t.ok("…also when the private one was opened over that space", same and s["space"] == "Work", (same, s))
    before = private_in_front()
    found = intent("search", words="three")["found"]
    same = untouched(before); s = ordinary()
    t.ok("Search Tabs never searches a private window", same and s["searching"] and s["typed"] == "three"
         and found == [["three", f"{sv.BASE}/three"]], (same, found, s))

    if len(sys.argv) > 1:
        data = (Path(sys.argv[1]) / "Contents/Resources/Metadata.appintents/extract.actionsdata").read_text()
        names = sorted(set(re.findall(r'"[A-Za-z]*angled[A-Za-z]*Name"\s*:\s*"([^"]+)"', data)))
        s = intent(types=names)
        t.ok(f"all {len(names)} types the metadata names are found in the program", names and sorted(s["types"]) == names, (names, s["types"]))
    else:
        s = intent(types=["6Search15OpenSpaceIntentV", "6Search12LunShortcutsV", "6Search9NoSuchOneV"])
        t.ok("macOS finds the actions by their names in the program", s["types"] == ["6Search15OpenSpaceIntentV", "6Search12LunShortcutsV"], s["types"])
finally:
    sv.finish()
t.done()
sys.exit(1 if t.failed else 0)
