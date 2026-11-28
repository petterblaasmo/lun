#!/usr/bin/env python3
"""The first window closed while another stays open, then ⌘Q from another
space: the window that stayed comes back with its own tabs (hidden probe).

Build first (`./build.sh debug`), then `python3 Tests/close_first_window_quit.py`.
It uses the split suite's harness: started hidden, in a world of its own,
driven through ./bench's socket, everything removed afterwards. Nothing here
shows or brings forward a window.

SwiftUI's window is the first, and when it closes its scene is given a
browser for the next time it shows. That browser was made before the window
that stayed had the session files, took them for its own, and wrote the
closed window's row of the space back into its file: a moment after the
close, and again whenever the pins every space shows changed. So:

- once the first window is closed, the space's file holds the row of the
  window that stayed, and still does a few seconds on;
- a pin kept in every space from another space leaves that file alone;
- quit there and started again, the space has the tabs of the window that
  stayed, and none of the closed window's.
"""
import json
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("close-first-quit")


def u(path):
    return f"{sv.BASE}/{path}"


def saved():
    """The first space's file: its open tabs' pages, the pins left out."""
    return [e["url"].rsplit("/", 1)[-1] for e in sv.session()["tabs"] if not e.get("pin")]


def shown():
    st = sv.sp("state")
    return [x["url"].rsplit("/", 1)[-1] for x in st["tabs"] if x["url"] and x["id"] not in st["pins"]]


def main():
    t = sv.T()
    try:
        sv.setup(spaces=True); sv.launch()
        sv.cmd({"do": "pin", "id": sv.page("pinned")})
        sv.page("closed-a"); sv.page("closed-b")
        sv.cmd({"do": "space", "action": "new", "name": "Work"}); time.sleep(1)
        sv.cmd({"do": "space", "action": "go", "index": 1}); time.sleep(1)
        sv.cmd({"do": "windows", "action": "new"}); time.sleep(1.5)
        for name in ("kept-a", "kept-b"):
            sv.sp("open", url=u(name), window=2); time.sleep(0.7)
        windows = sv.cmd({"do": "windows", "action": "close", "n": 1})["windows"]
        t.ok("the first window closed, the other has the session files",
             len(windows) == 1 and windows[0]["files"], windows)
        t.ok("the space's file holds the row of the window that stayed", saved() == ["kept-a", "kept-b"], saved())
        # Past the moment a row is saved after it changes (Browser.rememberSession).
        time.sleep(2.5)
        t.ok("…and still does a few seconds on", saved() == ["kept-a", "kept-b"], saved())

        sv.cmd({"do": "space", "action": "go", "index": 2}); time.sleep(1.5)
        everywhere = sv.sp("open", url=u("everywhere"))["resultID"]; time.sleep(1)
        sv.cmd({"do": "pin", "id": everywhere}); time.sleep(0.5)
        sv.cmd({"do": "pin", "id": everywhere, "everywhere": True}); time.sleep(2.5)
        t.ok("a pin kept in every space, from another space: the file is left alone",
             saved() == ["kept-a", "kept-b"], saved())

        sv.quit(); time.sleep(1)
        t.ok("quit from the other space: the file is the same", saved() == ["kept-a", "kept-b"], saved())
        sv.launch(); time.sleep(1)
        sv.cmd({"do": "space", "action": "go", "index": 1}); time.sleep(1)
        t.ok("started again: the space has the tabs of the window that stayed",
             shown() == ["kept-a", "kept-b"], shown())
    except Exception as error:
        t.ok("ran to the end", False, repr(error))
    finally:
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
