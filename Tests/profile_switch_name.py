"""Switching profiles with tabs across the top: no name popping up (idea 1114).

Build first (`./build.sh debug`), then, hidden and under the probe lock:
`lockf -t 900 /private/tmp/claude-501/search-probe.lock python3 Tests/profile_switch_name.py`.
Started hidden in a world of its own, never ordered onto a screen. With
spaces on and tabs across the top, a second profile is made (its first
space takes its name, as every new profile's does) and gone to and back,
from the badge's menu, in windows of their own and with profiles in one
window. A space's name is said for a moment after you switch spaces, in the
line at the foot of the window; this looks at that line in every window for a
second after each switch, and at what a space's dot showed (SpaceDot.name).
"""
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("profile-switch-name")


SPACES = {"Personal", "Work", "Errands"}
said = []


def switch(what, seconds=1.2):
    """`what` done, and every space named in a line for `seconds` after."""
    sv.cmd(what)
    end, last = time.time() + seconds, {}
    while time.time() < end:
        for n in [w["n"] for w in sv.cmd({"do": "windows"})["windows"] if w.get("open")]:
            line = sv.sp("state", window=n).get("announced")
            if line != last.get(n) and line in SPACES: said.append(line)
            last[n] = line
        time.sleep(0.05)


def shown():
    return (sv.cmd({"do": "profile"}).get("namesShown") or []) + said


def head():
    """The merged window's one that isn't tucked: the one a key goes to."""
    return next(w["n"] for w in sv.cmd({"do": "windows"})["windows"] if not w.get("tucked") and w.get("open"))


def off_screen(t, label):
    up = [w for w in sv.cmd({"do": "windows"})["windows"] if w.get("shown")]
    t.ok(f"no window on screen ({label})", not up, up)
    if up:
        sv.quit()
        sys.exit("a window reached the screen: stopped")


def case(t, one_window):
    label = "one window" if one_window else "own windows"
    print(f"-- profiles in {label}")
    sv.quit()
    sv.setup(**{"spaces": True, "sidebar": False, "profiles.oneWindow": one_window})
    said.clear()
    sv.launch()
    first = sv.cmd({"do": "profile"})["window"]
    sv.cmd({"do": "profile", "action": "new", "name": "Work"})
    switch({"do": "space", "action": "new", "name": "Errands"})
    t.ok(f"[{label}] a space switch still names the space", "Errands" in shown(), shown())

    before = len(shown())
    switch({"do": "profile", "action": "window", "name": "Work"})
    off_screen(t, f"{label}, to Work")
    switch({"do": "profile", "action": "window", "name": first})
    off_screen(t, f"{label}, back")
    switch({"do": "profile", "action": "window", "name": "Work"})
    after = shown()[before:]
    t.ok(f"[{label}] switching profiles pops up no name", after == [], after)
    if one_window:
        # ⌃1–⌃9 through every profile's spaces: the first profile's home,
        # Work's (a profile's first space wears its name), and back.
        before = len(shown())
        for index in [1, 3, 2, 3, 1]:
            switch({"do": "space", "action": "go", "index": index, "window": head()})
        off_screen(t, f"{label}, by ⌃N")
        across = shown()[before:]
        t.ok(f"[{label}] ⌃N to another profile's space pops up no name", across == [], across)
        before = len(shown())
        switch({"do": "space", "action": "go", "index": 2, "window": head()})
        t.ok(f"[{label}] then ⌃N within the profile names the space", shown()[before:] == ["Errands"], shown()[before:])


def main():
    t = sv.T()
    try:
        case(t, False)
        case(t, True)
    finally:
        t.done()
        sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
