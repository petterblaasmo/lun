#!/usr/bin/env python3
"""⌘Return in ⌘T's floating field opens exactly what is in the field in a new
tab in front (#1355, upstream Search #2308): an address typed out, or finished
with Tab or →, is opened, not the open tab the row on top switches to;
anything else is searched for. Plain Return still takes the top row. With nothing
typed, ⌘Return still takes the New Tab row (#1353). Before, ⌘Return opened
the row on top in a tab behind the page.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/newtab_command_return.py`.
It uses the split suite's harness: started hidden in a world of its own, keys
pressed through the app's own event queue.
"""
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("newtab-command-return")


def cmd_t():
    sv.cmd({"do": "press", "code": 17, "chars": "t", "mods": ["cmd"], "letgo": True})
    time.sleep(0.8)


def type_in(text):
    sv.cmd({"do": "field", "text": text, "type": True})
    time.sleep(0.6)
    return sv.cmd({"do": "suggest"})


def key(code, chars, mods=()):
    sv.cmd({"do": "press", "code": code, "chars": chars, "mods": list(mods)})
    time.sleep(0.8)


def launching():
    return sv.cmd({"do": "group"})["launching"]


def state():
    st = sv.sp("state")
    front = next((x for x in st["tabs"] if x["id"] == st["activeID"]), {})
    return front, st["tabs"]


def main():
    t = sv.T()
    try:
        sv.setup(**{"newtab.floating": True, "newtab.arc": True})
        sv.launch()
        kettle = sv.page("kettle")
        b = sv.page("bravo")
        sv.sp("select", id=b); time.sleep(0.5)

        # Plain Return is as it was: the open tab on top is switched to.
        cmd_t()
        s = type_in("127")
        t.ok("the open tab is the row on top, its address in grey",
             s["picked"] == 0 and s["offers"][0][1] == "open" and s["completed"].endswith("/kettle"),
             (s["picked"], s["offers"][:1], s["completed"]))
        _, tabs = state()
        key(36, "\r")
        front, after = state()
        t.ok("Return switches to the open tab", front.get("id") == kettle and len(after) == len(tabs),
             (front.get("id"), len(tabs), len(after)))

        def command_return(name, ends, words=False):
            """⌘Return on the field now up: a new tab in front at `ends`."""
            _, tabs = state()
            key(36, "\r", ["cmd"])
            front, after = state()
            url = front.get("url") or ""
            t.ok(f"{name}: a new tab in front",
                 len(after) == len(tabs) + 1 and front.get("id") not in [x["id"] for x in tabs],
                 (len(tabs), len(after), front.get("id")))
            t.ok(f"{name}: at what the field says", ends in url if words else url.endswith(ends), url)
            t.ok(f"{name}: the field is put away", not launching())
            # Closed again, so the next search finds the same tabs.
            if front.get("id") not in [x["id"] for x in tabs]:
                sv.sp("close", id=front["id"]); time.sleep(0.4)
            sv.sp("select", id=b); time.sleep(0.5)

        sv.sp("select", id=b); time.sleep(0.5)
        cmd_t()
        type_in(f"{sv.BASE}/kettle")
        command_return("the open tab's address typed out", "/kettle")

        cmd_t()
        type_in("127")
        key(124, "\uf703", ["arrow"])
        command_return("the grey ending taken with →", "/kettle")

        cmd_t()
        type_in("127")
        key(48, "\t")
        s = sv.cmd({"do": "suggest"})
        shown = s["offers"][s["picked"]][2] if s["picked"] > 0 else "no row"
        t.ok("Tab puts the next address in the field", s["picked"] > 0 and "127.0.0.1" in shown, (s["picked"], s["offers"]))
        command_return("an address taken with Tab", shown)

        cmd_t()
        type_in("127")
        command_return("the grey ending not taken", "q=127", words=True)

        cmd_t()
        type_in("kettle recipes")
        command_return("words", "recipes", words=True)

        # Nothing typed: the New Tab row, as #1353 made it.
        cmd_t()
        _, tabs = state()
        key(36, "\r", ["cmd"])
        front, after = state()
        t.ok("empty field, ⌘Return: a blank tab in front",
             len(after) == len(tabs) + 1 and front.get("blank") is True, (len(tabs), len(after), front))
        t.ok("and the field is put away", not launching())
    finally:
        t.done()
        sv.finish()
    return 1 if t.failed else 0


if __name__ == "__main__":
    sys.exit(main())
