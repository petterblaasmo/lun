#!/usr/bin/env python3
"""A key a page takes, pressed again at once, is Lun's (#683, #744).

Build with `./build.sh`, then run `python3 Tests/press_again.py` from a
worktree. It runs in a hidden probe world of its own. The page takes ⌘S and
⌘Z for itself, as Google Docs does: a keydown listener calls preventDefault
on both. The first ⌘S is the page's and a line says the second is Lun's;
the second folds the column and never reaches the page; one after the line
has gone is the page's again. ⌘Z, pressed again and again on purpose, stays
the page's every time.
"""
import json
import sys
import time

import keyboard
import split_view as sv


sv.use("press-again")


def take_keys(tab):
    return sv.ev(tab, """
        window.__keys = [];
        window.addEventListener('keydown', event => {
            if (event.metaKey && !event.altKey && !event.ctrlKey && !event.shiftKey
                && (event.key === 's' || event.key === 'z')) {
                window.__keys.push(event.key);
                event.preventDefault();
            }
        }, true);
        true
    """)


def main():
    t = sv.T()
    s, z = keyboard.code("s"), keyboard.code("z")
    if s is None or z is None:
        raise RuntimeError("No key types s or z on the active keyboard layout")
    save = {"do": "keyeq", "code": s, "chars": "s"}
    undo = {"do": "keyeq", "code": z, "chars": "z"}
    try:
        sv.setup(**{"privacy.httpsFirst": False}); sv.launch()
        tab = sv.page("press-again")
        t.ok("the page is ready to take ⌘S and ⌘Z", take_keys(tab) is True)

        first = sv.cmd(save)
        t.ok("the first ⌘S is the page's", first.get("firstPass") == "page", first)
        t.ok("the page has it", json.loads(first.get("pageSaw") or "[]") == ["s"], first)
        t.ok("the column stays as it was", first["folded"][0] == first["folded"][1], first)
        t.ok("a line says the second press is Lun's",
             "uses ⌘S. Press again for Hide Sidebar or Tab Bar" in first.get("announced", ""), first)

        second = sv.cmd(save)
        t.ok("the second ⌘S is Lun's", second.get("firstPass") == "search", second)
        t.ok("the column folds", second["folded"][0] != second["folded"][1], second)
        t.ok("the page never has the second", json.loads(second.get("pageSaw") or "[]") == ["s"], second)
        t.ok("the line is taken down", second.get("announced") == "", second)

        time.sleep(2)
        third = sv.cmd(save)
        t.ok("a press after the line has gone is the page's again", third.get("firstPass") == "page", third)
        t.ok("the column stays as the second left it", third["folded"][0] == third["folded"][1], third)

        for n in (1, 2):
            pressed = sv.cmd(undo)
            t.ok(f"⌘Z press {n} is the page's", pressed.get("firstPass") == "page", pressed)
        t.ok("the page had both ⌘Z", json.loads(pressed.get("pageSaw") or "[]") == ["s", "s", "z", "z"], pressed)
    finally:
        t.done(); sv.finish()
    return 1 if t.failed else 0


if __name__ == "__main__":
    sys.exit(main())
