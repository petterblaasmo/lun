#!/usr/bin/env python3
"""The scene's view made as it joins its window (#1370), checked in a hidden probe.

On macOS 14, and on 15.0, the scene's live view can't be made with its
slot, while SwiftUI builds the App's scenes: launch trapped. Before macOS 26
it is made as the slot joins its window (SceneSlot.viewsAtOnce).
SEARCH_SCENE_VIEW_LATE takes that path on any macOS; this probe runs once
with it and once without, on macOS 26 or later.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/scene_view_late.py`
from a worktree. It uses split_view.py's harness: started hidden, in a world
of its own, driven through ./bench's socket, everything removed afterwards.
Nothing is ever ordered onto a screen.

Checked each time, with profiles in one window on:
- the app opens, and the scene's window holds its browser's view, one;
- a page opens and loads in it;
- ⌘N's window gets its own view, the scene's keeps its one;
- another profile's space swaps the windows, and back, each window
  showing its own browser alone;
- the scene's window closed with another open, then ⇧⌘T: one view each;
- a relaunch opens again, one view in each window.
"""
import os
import subprocess
import sys
import threading
import time
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("scene-late")
hits = {}


class Site(BaseHTTPRequestHandler):
    def do_GET(self):
        hits[self.path] = hits.get(self.path, 0) + 1
        body = f"<!doctype html><title>page {self.path}</title><p>{self.path}".encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


srv = ThreadingHTTPServer(("127.0.0.1", 0), Site)
threading.Thread(target=srv.serve_forever, daemon=True).start()
SITE = f"http://127.0.0.1:{srv.server_port}"


def launch(late):
    """sv.launch, with SEARCH_SCENE_VIEW_LATE when `late`."""
    if os.path.exists(sv.SOCK):
        os.remove(sv.SOCK)
    before = sv.running()
    extra = ["--env", "SEARCH_SCENE_VIEW_LATE=1"] if late else []
    subprocess.run(["open", "-n", "-g", "-j", "--env", f"SEARCH_PROBE={sv.W}", *extra, sv.APP])
    for _ in range(150):
        if os.path.exists(sv.SOCK):
            break
        time.sleep(0.1)
    time.sleep(2)
    sv.started.update((sv.running() - before) & sv.holding())


def c(req, window=None):
    if window:
        req = {**req, "window": window}
    return sv.cmd(req)


def state():
    return c({"do": "windows"})


def windows():
    return state()["windows"]


def off_screen(t, label):
    shown = [w for w in windows() if w["shown"]]
    t.ok(f"no window on screen ({label})", not shown, shown)
    if shown:
        sv.quit()
        sys.exit("a window reached the screen: stopped")


def one_view_each(t, label, ws=None):
    ws = ws or windows()
    t.ok(f"each window shows its own browser's view, one ({label})",
         all(w["views"] == ["own"] for w in ws if not w["shut"]),
         [(w["n"], w["profile"], w["scene"], w["views"]) for w in ws])


def by_profile(ws, name):
    return next((w for w in ws if w["profile"] == name), None)


def run(t, late):
    name = "late (the way before macOS 26)" if late else "at once (macOS 26 and later)"
    print(f"— the scene's view made {name}")
    hits.clear()
    sv.setup(spaces=True, **{"profiles.oneWindow": True})
    launch(late)
    s = state()
    t.ok(f"took the path asked for ({name})", s["sceneViewsAtOnce"] is (not late), s["sceneViewsAtOnce"])
    ws = s["windows"]
    off_screen(t, "launch")
    t.ok("opened: one window, the scene's", len(ws) == 1 and ws[0]["scene"], [(w["n"], w["scene"]) for w in ws])
    one_view_each(t, "launch", ws)

    sv.sp("open", url=f"{SITE}/first")
    time.sleep(1.2)
    t.ok("a page opens and loads in it", hits.get("/first") == 1
         and any("/first" in u for u in windows()[0]["tabs"]), (hits, windows()[0]["tabs"]))

    c({"do": "windows", "action": "new"})
    time.sleep(1.2)
    off_screen(t, "⌘N")
    ws = windows()
    t.ok("⌘N: a second window", len(ws) == 2, len(ws))
    one_view_each(t, "⌘N", ws)
    c({"do": "windows", "action": "close", "n": 2})
    time.sleep(1)

    c({"do": "profile", "action": "new", "name": "Raycast"})
    time.sleep(0.8)
    c({"do": "space", "action": "go", "index": 2})  # ⌃2
    time.sleep(1.5)
    off_screen(t, "another profile")
    ws = windows()
    p, r = by_profile(ws, "Personal"), by_profile(ws, "Raycast")
    t.ok("another profile's space: its window in front, the scene's tucked",
         p and r and p["tucked"] and not r["tucked"] and r["front"], [(w["profile"], w["tucked"], w["front"]) for w in ws])
    one_view_each(t, "another profile", ws)
    c({"do": "split", "action": "open", "url": f"{SITE}/raycast"}, window=2)
    time.sleep(1.2)
    t.ok("a page loads in the other profile's window", hits.get("/raycast") == 1, hits)
    c({"do": "space", "action": "menu", "title": "Personal"}, window=2)
    time.sleep(1.2)
    ws = windows()
    p, r = by_profile(ws, "Personal"), by_profile(ws, "Raycast")
    t.ok("and back", p and r and not p["tucked"] and p["front"] and r["tucked"], [(w["profile"], w["tucked"]) for w in ws])
    one_view_each(t, "back", ws)
    t.ok("the scene's page never reloaded", hits.get("/first") == 1, hits)

    c({"do": "settings", "set": "profiles.oneWindow", "value": False})
    time.sleep(0.8)
    c({"do": "windows", "action": "new"})
    time.sleep(1.2)
    ws = windows()
    scene = next((w for w in ws if w["scene"]), None)
    t.ok("three windows", len(ws) == 3 and scene, [(w["profile"], w["scene"]) for w in ws])
    c({"do": "windows", "action": "close", "n": scene["n"]})
    time.sleep(1.2)
    c({"do": "windows", "action": "reopen"})
    time.sleep(1.5)
    off_screen(t, "⇧⌘T")
    ws = windows()
    t.ok("⇧⌘T: the scene's window's tabs back", any(any("/first" in u for u in w["tabs"]) for w in ws),
         [(w["profile"], w["tabs"]) for w in ws])
    one_view_each(t, "⇧⌘T", ws)

    sv.quit()
    time.sleep(1)
    launch(late)
    off_screen(t, "relaunch")
    ws = windows()
    t.ok("a relaunch opens again", len(ws) >= 1 and any(w["scene"] for w in ws), [(w["profile"], w["scene"]) for w in ws])
    one_view_each(t, "relaunch", ws)
    sv.quit()


def main():
    t = sv.T()
    try:
        run(t, late=True)
        run(t, late=False)
    except Exception as error:
        t.ok("the scene's view ran to the end", False, repr(error))
    finally:
        sv.finish()
    t.done()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
