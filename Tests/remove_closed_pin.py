#!/usr/bin/env python3
"""A pinned row put down takes its pin away with one click on its cross
(#302), at the top of the rows and in a folder, and ⌘Z puts it back as it
was: asleep, in its place, in its folder. An open pin keeps its minus. In a
hidden probe.

Build first (`./build.sh`), then `python3 Tests/remove_closed_pin.py`. It
uses the split suite's harness: started hidden, no window made or shown,
everything removed afterwards. `split rowEnd` reads which button the row
shows and, with "press", does what a click on it does; the click itself
and the drawing are looked at by hand. ⌘Z is pressed as a real key, as
move_picked.py presses it.
"""
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("remove-closed-pin")
t = sv.T()


def pf(**f): return sv.cmd({"do": "pinfolder", **f})
def end(id, press=False): return sv.sp("rowEnd", id=id, press=press)
def order(): return [(row[0], row[2]) for row in pf()["order"]]
def asleep(id): return next((x["asleep"] for x in sv.sp("state")["tabs"] if x["id"] == id), None)
def z_key():
    """The key code that types z on this Mac's keyboard layout, as
    move_picked.py finds it."""
    js = ('ObjC.import("AppKit"); var c = -1; for (var k = 0; k < 51 && c < 0; k++) {'
          ' var e = $.NSEvent.keyEventWithTypeLocationModifierFlagsTimestampWindowNumberContextCharactersCharactersIgnoringModifiersIsARepeatKeyCode('
          '$.NSEventTypeKeyDown, $.NSMakePoint(0, 0), 0, 0, 0, $(), "x", "x", false, k);'
          ' if (ObjC.unwrap(e.charactersByApplyingModifiers(0)) === "z") c = k; } c')
    out = subprocess.run(["osascript", "-l", "JavaScript", "-e", js], capture_output=True, text=True).stdout.strip()
    return int(out) if out.lstrip("-").isdigit() and int(out) >= 0 else 6


Z = z_key()
def cmd_z(): sv.cmd({"do": "keyeq", "code": Z, "chars": "z"}); time.sleep(0.6)


def case_rows(t):
    """a pinned row put down, at the top and in a folder, removed and put back"""
    sv.setup(sidebar=True, **{"tabs.undoReopens": True}); sv.launch()
    a, b, c = sv.page("pin-a"), sv.page("pin-b"), sv.page("pin-c")
    front = sv.page("front")
    pf(action="on")
    for id in (a, b, c): pf(action="pin", id=id)
    pf(action="new", name="Work", id=c)
    sv.sp("select", id=a); time.sleep(0.4)
    got = end(a)
    t.ok("an open pin: a minus that puts it down", (got["end"], got["symbol"]) == ("putDown", "minus"), got)
    sv.sp("select", id=front); time.sleep(0.4)
    for id in (a, b, c): sv.sp("close", id=id); time.sleep(0.3)
    t.ok("all three put down", all(asleep(id) for id in (a, b, c)), sv.sp("state")["tabs"])
    got = end(b)
    t.ok("put down: a cross that takes the pin away", (got["end"], got["symbol"]) == ("removePin", "xmark"), got)

    before = order()
    got = end(b, press=True)
    t.ok("one click: the pin is gone", b not in [x for x, _ in order()], order())
    t.ok("…and says so", got["announcement"] == "Pin removed · ⌘Z", got)
    t.ok("…and can be undone", got["canUndo"], got)
    t.ok("…you stay where you were", got["activeID"] == front, got)
    cmd_z()
    now = order()
    t.ok("⌘Z: back in its place", [f for _, f in now] == [f for _, f in before] and len(now) == len(before), (before, now))
    back = now[[x for x, _ in before].index(b)][0]
    t.ok("⌘Z: back put down, not opened", asleep(back) is True, sv.sp("state")["tabs"])
    t.ok("⌘Z: you stay where you were", sv.sp("state")["activeID"] == front)

    before = order()
    got = end(c, press=True)
    t.ok("in a folder: one click takes it away", c not in [x for x, _ in order()], order())
    cmd_z()
    now = order()
    t.ok("⌘Z: back in its folder", [f for _, f in now] == [f for _, f in before] and "Work" in [f for _, f in now],
         (before, now))

    # Another key pressed since: ⌘Z is the page's again.
    end(a, press=True)
    sv.cmd({"do": "keyeq", "code": 8, "chars": "c"}); time.sleep(0.3)
    got = sv.sp("rowEnd", id=front)
    t.ok("⌘C since: nothing left to undo", not got["canUndo"], got)


def main():
    for case in [case_rows]:
        print(f"— {case.__doc__}")
        try:
            case(t)
        except Exception as error:
            t.ok(f"{case.__name__} ran to the end", False, error)
        finally:
            sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
