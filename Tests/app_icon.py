#!/usr/bin/env python3
"""The app icon chosen in Settings, in a hidden probe (AppIcons.swift).

Build first (`./build.sh`), then `python3 Tests/app_icon.py`. It uses
split_view.py's harness in a world of its own, started hidden and driven
through ./bench's socket, everything removed afterwards.

- a chosen icon is what AppKit shows as the app's icon, at once;
- Papir hands back the bundle's own icon (nil to AppKit);
- Romfarge follows the space's colour, and only draws again when it changes;
- nothing is drawn while the app sits idle.
"""
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("app-icon")


def icon(): return sv.cmd({"do": "appicon"})


# AppKit's copy, drawn at 128 pixels, against the picture handed to it.
CLOSE = 0.02


def choose(name):
    sv.cmd({"do": "settings", "set": "app.icon", "value": name})
    # Drawn off the main thread, then handed over.
    for _ in range(40):
        now = icon()
        if now["shown"] == name and (name == "papir" or now["fromDocked"] < CLOSE):
            return now
        time.sleep(0.1)
    return icon()


def main():
    t = sv.T()
    try:
        sv.setup()
        sv.launch()
        first = icon()
        t.ok("a new install shows Papir, the bundle's icon", first["chosen"] == "papir" and not first["docked"]
             and first["fromBundled"] < CLOSE, first)

        kanari = choose("kanari")
        t.ok("Kanari is what AppKit shows, at once", kanari["docked"] and kanari["fromDocked"] < CLOSE and kanari["fromBundled"] > 0.05, kanari)

        papir = choose("papir")
        t.ok("Papir gives back the bundle's own icon", not papir["docked"] and papir["fromBundled"] < CLOSE, papir)

        sv.cmd({"do": "space", "action": "colour", "colour": 1})
        rom = choose("romfarge")
        t.ok("Romfarge is in the Dock", rom["docked"] and rom["fromDocked"] < CLOSE, rom)
        sv.cmd({"do": "space", "action": "colour", "colour": 4})
        time.sleep(0.8)
        other = icon()
        t.ok("…and follows the space's new colour", other["wash"] != rom["wash"] and other["fromDocked"] < CLOSE,
             (rom["wash"][-1:], other["wash"][-1:]))

        before = icon()["drawn"]
        time.sleep(3)
        t.ok("nothing is drawn while it sits", icon()["drawn"] == before, (before, icon()["drawn"]))
        sv.cmd({"do": "space", "action": "colour", "colour": 4})
        time.sleep(0.5)
        t.ok("the same colour again draws nothing", icon()["drawn"] == before, (before, icon()["drawn"]))
    finally:
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
