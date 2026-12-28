#!/usr/bin/env python3
"""The loading line is always on its way, and gone once there is something
to read (LoadingCourse, PageArrival), in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/loading_line_moves.py` from a
worktree. A server says nothing for three seconds: the line moves on all
through the silence, never back. A page has an image that takes five: the
line is gone while it is still coming, and the tab's ring isn't. Then what
no one signal of WebKit's gets right: an app's empty page, a script waited
for under text already up, a style sheet waited for on a white page. Then
what never draws, or isn't a web page, and nobody looking.

Read off the line's presentation layer ("drawn" in the bench's loadingline),
the window staged off every screen and told it is in sight, as nothing runs
where nobody sees it. `LUN_APP` runs another build, one from before
included (it says only where WebKit is); `LUN_READINGS` is a file for the
readings, as JSON.
"""
import json
import os
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

if os.environ.get("LUN_APP"):
    sv.APP = os.environ["LUN_APP"]
sv.use("loading-line-moves")

TEXT = "".join("<p>" + "The harbour lay quiet under a low grey sky and the boats turned slowly. " * 5 + "</p>" for _ in range(12))
PDF = (b"%PDF-1.4\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj\n"
       b"3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 300 300]>>endobj\ntrailer<</Root 1 0 R>>\n%%EOF")


# Set when "/held" may answer: a busy Mac takes longer over the steps of a
# check than a silence of so many seconds lasts.
held = threading.Event()


class Pages(BaseHTTPRequestHandler):
    def give(self, body, kind="text/html; charset=utf-8", **head):
        body = body if isinstance(body, bytes) else body.encode()
        self.send_response(200)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        for name, value in head.items():
            self.send_header(name.replace("_", "-"), value)
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        path = self.path.split("?")[0]
        top = f"<!doctype html><title>{path}</title>"
        try:
            if path == "/late.png":
                time.sleep(5)
                self.send_response(404); self.end_headers()
            elif path == "/late.css":
                time.sleep(2.5); self.give("p { color: #222 }", "text/css")
            elif path == "/late.js":
                time.sleep(2.5); self.give("window.late = 1", "text/javascript")
            elif path == "/app.js":
                time.sleep(2.5); self.give(f"document.getElementById('app').innerHTML = {TEXT!r}", "text/javascript")
            elif path == "/silent":
                time.sleep(3); self.give(top + TEXT)
            elif path == "/held":
                held.wait(20); self.give(top + TEXT)
            elif path == "/image":
                self.give(f"{top}{TEXT}<img src='/late.png?{time.time()}'>")
            elif path == "/app":
                self.give(top + "<script type=module src=/app.js></script><noscript>This app needs JavaScript.</noscript><div id=app></div>")
            elif path == "/script":
                self.give(top + TEXT + "<script src=/late.js></script>")
            elif path == "/style":
                self.give(top + "<link rel=stylesheet href=/late.css>" + TEXT)
            elif path == "/paper.pdf":
                self.give(PDF, "application/pdf")
            elif path == "/file.bin":
                self.give(b"0" * 2000, "application/octet-stream", Content_Disposition="attachment; filename=file.bin")
            elif path == "/nothing":
                self.send_response(204); self.end_headers()
            else:
                self.give(top + TEXT)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def log_message(self, *a): pass


server = ThreadingHTTPServer(("127.0.0.1", 0), Pages)
threading.Thread(target=server.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{server.server_port}"
readings = {}


def line():
    lines = sv.cmd({"do": "loadingline"})["lines"]
    return lines[0] if lines else {"shown": False, "fraction": 0}


def loading(page):
    return next(x["loading"] for x in sv.cmd({"do": "tabs"})["tabs"] if x["id"] == page)


def watch(name, page, seconds, every=0.12):
    """What the line shows from now on: seconds in, how far along, how much
    of it shows, whether it moves, and whether the tab's ring turns."""
    begun, found = time.time(), []
    while (at := time.time() - begun) < seconds:
        now = line()
        drawn = now.get("drawn") or {"at": now["fraction"], "opacity": 0.9 if now["shown"] else 0, "moves": False}
        found.append({"t": round(at, 3), "at": round(drawn["at"], 4), "opacity": round(drawn["opacity"], 3),
                      "moves": drawn["moves"], "shown": now["shown"], "ring": loading(page)})
        time.sleep(max(0, every - (time.time() - begun - at)))
    readings[name] = found
    return found


def go(page, path):
    sv.cmd({"do": "go", "id": page, "url": path if "://" in path else BASE + path})


def between(found, start, end):
    return [x for x in found if start <= x["t"] <= end]


def gone(found):
    return bool(found) and all(x["opacity"] < 0.01 and not x["moves"] for x in found)


def on_its_way(found):
    """Shown, and further along every time it is looked at."""
    return len(found) > 3 and all(x["shown"] for x in found) and all(b["at"] > a["at"] for a, b in zip(found, found[1:]))


def settled(t, name, page, path=None, act=None):
    """Something that never draws a page, or isn't one: no line left over."""
    if act: act()
    else: go(page, path)
    time.sleep(1.5)
    # Asked again: in an idle app Core Animation keeps a finished move until
    # something wakes it, which the asking does, and on a busy Mac the page
    # itself can take seconds.
    for _ in range(40):
        line(); time.sleep(0.2)
        now = line()
        drawn = now.get("drawn") or {"opacity": 0.9 if now["shown"] else 0, "moves": False}
        done = not now["shown"] and drawn["opacity"] < 0.01 and not drawn["moves"]
        if done: break
    t.ok(f"{name}: no line left", done, now)


def main():
    t = sv.T()
    try:
        # "returned.": see loading_line_shown.py.
        sv.setup(sidebar=True, **{"fold.loadingLine": True, "returned.fold.loadingLine": True}); sv.launch()
        page = sv.page("a")
        folder = tempfile.mkdtemp()
        sv.cmd({"do": "layershot", "path": f"{folder}/stage", "frames": 1, "stage": True, "reduceMotion": False})
        sv.cmd({"do": "seam", "visible": True})

        go(page, "/silent")
        found = watch("silent", page, 4.5)
        t.ok("silent server: there at once", found[0]["shown"] and 0 < found[0]["at"] <= 0.2, found[0])
        t.ok("silent server: on its way all through the silence", on_its_way(between(found, 0.3, 2.8)), found)
        t.ok("silent server: gone once the page is there", gone(between(found, 4, 9)), found[-3:])

        go(page, "/image")
        found = watch("image", page, 6.5)
        waiting = between(found, 1.2, 4.5)
        t.ok("one late image: the line is gone while it is still coming", gone(waiting), waiting[:3])
        t.ok("one late image: the ring goes on", all(x["ring"] for x in waiting), waiting[:3])
        t.ok("one late image: and stops with it", not found[-1]["ring"], found[-1])

        sv.ev(page, "location.reload(); true")
        found = watch("reload", page, 2.5)
        t.ok("loaded again: the line comes and goes the same", gone(between(found, 1.2, 9)) and found[-1]["ring"], found)

        # A link pressed while that image is still coming.
        sv.ev(page, f"location.href = '{BASE}/silent?2'; true")
        found = watch("pressed", page, 4.5)
        first = between(found, 0.3, 1)
        t.ok("a link pressed meanwhile: the line starts over", first and all(x["shown"] and x["at"] < 0.3 for x in first), first)
        t.ok("a link pressed meanwhile: on its way", on_its_way(between(found, 0.3, 2.6)), found)

        sv.ev(page, "history.back(); true")
        settled(t, "back", page, act=lambda: None)

        go(page, "/app")
        found = watch("app", page, 4)
        t.ok("an app's empty page: on its way until it has built itself", on_its_way(between(found, 0.5, 2.3)), found)
        t.ok("an app's empty page: gone then", gone(between(found, 3.5, 9)), found[-3:])
        go(page, "/script")
        found = watch("script", page, 3.5)
        t.ok("a script waited for under the text: gone already", gone(between(found, 1.2, 2.3)), found)
        go(page, "/style")
        found = watch("style", page, 4)
        t.ok("a style sheet waited for, the page white: on its way", on_its_way(between(found, 0.5, 2.3)), found)
        t.ok("a style sheet waited for: gone once it is in", gone(between(found, 3.6, 9)), found[-3:])

        paper = Path(folder) / "paper.pdf"
        paper.write_bytes(PDF)
        text = Path(folder) / "page.html"
        text.write_text(f"<!doctype html><title>file</title>{TEXT}")
        settled(t, "a PDF", page, "/paper.pdf")
        settled(t, "a PDF on this Mac", page, paper.as_uri())
        settled(t, "a page on this Mac", page, text.as_uri())
        settled(t, "nothing to show (204)", page, "/nothing")
        settled(t, "a download", page, "/file.bin")
        settled(t, "no server", page, "http://127.0.0.1:9/")
        settled(t, "stopped", page, act=lambda: (go(page, "/silent?3"), time.sleep(0.4), sv.ev(page, "window.stop(); true")))
        settled(t, "History", page, act=lambda: sv.cmd({"do": "ui", "history": True}))
        settled(t, "Settings", page, act=lambda: sv.cmd({"do": "ui", "settings": True}))
        sv.sp("select", id=page); time.sleep(0.5)

        go(page, "/held"); time.sleep(1)
        before = line()["drawn"]
        other = sv.page("b")
        t.ok("another tab in front: nothing runs", not line()["drawn"]["moves"] and not line()["shown"], line())
        sv.sp("select", id=page); time.sleep(0.2)
        t.ok("back to it: on from where it was left", line()["drawn"]["at"] >= before["at"] and line()["drawn"]["moves"], (before, line()))
        sv.cmd({"do": "seam", "visible": False})
        still = line()
        time.sleep(0.5)
        t.ok("out of sight: nothing runs", still["shown"] and not still["drawn"]["moves"] and line()["drawn"]["at"] == still["drawn"]["at"], (still, line()))
        sv.cmd({"do": "seam", "visible": True})
        held.set(); time.sleep(3)

        sv.cmd({"do": "layershot", "path": f"{folder}/stage", "frames": 1, "stage": True, "reduceMotion": True})
        go(page, "/silent?5")
        found = watch("reduced", page, 4)
        quiet = between(found, 0.3, 2.8)
        t.ok("Reduce Motion: the steps alone", len({x["at"] for x in quiet}) == 1 and not any(x["moves"] for x in quiet), quiet)
        t.ok("Reduce Motion: gone once the page is there", gone(between(found, 3.7, 9)), found[-2:])
    finally:
        if os.environ.get("LUN_READINGS"): Path(os.environ["LUN_READINGS"]).write_text(json.dumps(readings))
        t.done(); sv.finish(); server.shutdown()
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
