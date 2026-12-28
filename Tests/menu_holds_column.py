#!/usr/bin/env python3
"""The folded sidebar stays out while something opened from it is open.

Build first (`./build.sh`), then `python3 Tests/menu_holds_column.py`. A hidden
probe in a world of its own, its window staged off every screen, the pointer
told where it is (bench `edgepointer`). The site card hung from a pin's square,
and a menu that came up over the column (its beginning and end told as macOS
tells them: a real one would be on the screen): the pointer goes off the column
to them, and the column used to slide away under it. Put away, the column goes
without another move of the pointer. A menu from the page holds nothing.
"""
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import keyboard  # noqa: E402
import split_view as sv  # noqa: E402

sv.use("menu-holds-column")


def point(x, down=300, wait=0.5, **more):
    return sv.cmd({"do": "edgepointer", "x": x, "down": down, "wait": wait, **more})["peeking"]


def run(t, name, side, column, page):
    """`column` and `page`: x of a point on the column, and off it."""
    sv.setup(sidebar=True); sv.launch()
    sv.cmd({"do": "ui", "side": side}); time.sleep(0.4)
    pin = sv.page("pin"); sv.page("other")
    sv.cmd({"do": "resize", "width": 1200, "height": 760, "steps": 1})
    sv.cmd({"do": "layershot", "path": f"{sv.SUPPORT}/staged", "stage": True, "frames": 1, "scale": 1})
    sv.cmd({"do": "pin", "id": pin, "listed": False}); time.sleep(0.5)
    point(600)
    sv.cmd({"do": "keyeq", "code": keyboard.code("s"), "chars": "s"}); time.sleep(0.6)
    edge = 1 if column < 600 else 1199
    t.ok(f"{name}: the edge brings the column out", point(edge))
    t.ok(f"{name}: …it goes with the pointer off it", not point(page))

    point(edge); point(column, down=90)
    sv.cmd({"do": "ui", "siteinfo": True, "siteinfoid": pin[:8]}); time.sleep(0.8)
    t.ok(f"{name}: the pin's site card is up", sv.cmd({"do": "probe"})["siteCard"])
    t.ok(f"{name}: …the column stays with the pointer off it", point(page))
    sv.cmd({"do": "ui", "siteinfo": True, "siteinfoid": pin[:8]}); time.sleep(0.6)
    after = sv.cmd({"do": "probe"})
    t.ok(f"{name}: put away, the column goes by itself", not after["siteCard"] and not after["peeking"],
         (after["siteCard"], after["peeking"]))

    point(edge); point(column)
    t.ok(f"{name}: a menu over the column", point(column, menu=True))
    t.ok(f"{name}: …the column stays with the pointer off it", point(page))
    t.ok(f"{name}: …through a submenu", point(page, menu=True) and point(page, menu=False))
    t.ok(f"{name}: the menu put away, it goes by itself", not point(page, menu=False))

    point(page, menu=True)
    t.ok(f"{name}: a menu from the page: the edge still brings the column", point(edge))
    t.ok(f"{name}: …and the menu doesn't keep it", not point(page))
    point(page, menu=False)
    sv.quit()


def main():
    t = sv.T()
    try:
        run(t, "left", "left", 100, 600)
        run(t, "right", "right", 1100, 600)
    finally:
        t.done(); sv.finish()
    return 1 if t.failed else 0


if __name__ == "__main__":
    sys.exit(main())
