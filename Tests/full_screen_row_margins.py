#!/usr/bin/env python3
"""A press between the buttons of a bar never lands on the page under it, in a
hidden probe.

Build first (`./build.sh`), then `python3 Tests/full_screen_row_margins.py`.
In full screen, macOS's menu bar brought down pushes the bars down over the
page, which stays where it is (full_screen_reveal.py). The bars were seen
there, but between and round their buttons, in the row of tabs, the address row and
the bookmarks bar, they took no press, and it went on to the page beneath: a link in it was followed
by a click beside Reload.

Nothing goes full screen: the window is told so, as in full_screen_reveal.py.
With the tabs across the top and in the column under the address above the
page, each with the bookmarks bar off and on, every point of the bars' height
is asked what a press there would land on (bench `hit`), up where they
belong, brought down, and up again: never the page. The buttons and the
address still take theirs, and the page under the bars takes its own.
"""
import json
import os
import subprocess
import sys
import time
import uuid
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("full-row-margins")
TREE = [{"id": str(uuid.uuid4()).upper(), "title": "Alpha", "url": "https://alpha.example/"}]
REVEAL = 60
WIDTH = 1180


def at(x, y):
    return sv.cmd({"do": "hit", "x": x, "y": y})["view"]


def through(left, top, bottom):
    """Every point between two heights where a press would be the page's."""
    return [(x, y) for y in range(top, bottom, 4) for x in range(left, WIDTH - 10, 5) if at(x, y) == "PageView"]


def main():
    t = sv.T()
    try:
        for sidebar in (False, True):
            for marks in (False, True):
                name = ("column" if sidebar else "tabs on top") + (", bookmarks bar" if marks else "")
                sv.setup(sidebar=sidebar, **{"bookmarks.bar": marks, "address.shown": True})
                if sidebar: subprocess.run(["defaults", "write", sv.SUITE, "address.place", "-string", "page"])
                os.makedirs(sv.SUPPORT, exist_ok=True)
                json.dump(TREE, open(f"{sv.SUPPORT}/bookmarks.json", "w"))
                sv.launch()
                sv.cmd({"do": "select", "id": sv.page("long")}); time.sleep(1)
                sv.cmd({"do": "ui", "fullscreen": True}); time.sleep(0.8)
                left = 260 if sidebar else 10
                page = next(y for y in range(2, 300) if at(700, y) == "PageView")
                t.ok(f"{name}: there is a bar over the page", page > 30, page)
                up = through(left, 2, page - 2)
                t.ok(f"{name}: nothing brought down, no press on the page", not up, (len(up), up[:8]))
                sv.cmd({"do": "ui", "reveal": float(REVEAL)}); time.sleep(1.5)
                down = through(left, REVEAL + 2, REVEAL + page - 2)
                t.ok(f"{name}: brought down over the page, none either", not down, (len(down), down[:8]))
                t.ok(f"{name}: the page takes its own right under them", at(700, REVEAL + page + 8) == "PageView",
                     at(700, REVEAL + page + 8))
                sv.cmd({"do": "ui", "reveal": 0.0}); time.sleep(1.5)
                t.ok(f"{name}: up again, the page takes a press where they were", at(700, page + 8) == "PageView",
                     at(700, page + 8))
                sv.quit()
    finally:
        t.done(); sv.finish()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
