#!/usr/bin/env python3
"""Closing another tab by its cross leaves the video in front where it is
(#308).

Build first (`./build.sh`), then `python3 Tests/close_other_tab_video.py`.
In a hidden probe, a local page's video plays in the tab in front, two other
tabs beside it, with the tabs across the top and then down the column, and
with Lun's own floating window and then picture in picture. The bench's
`cross` draws the row in a window far off every screen (`pages on`, so the
app takes events and nothing shows) and clicks another tab's cross through
the app's event queue, as a hand's click comes, the tab's own gestures
watching. That tab closes, and the video stays in its page, in front.
Before, the tab under the cross came to the front too, first: the video
floated on leaving its tab and was still on its way out when the close came
back to it, so it stayed out. Then, as before: going to another tab floats
the video, and closing the video's own tab floats nothing.
"""
import functools
import shutil
import subprocess
import sys
import tempfile
import threading
import time
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("close-other-tab-video")

PAGE = """<!doctype html><meta charset=utf-8><title>video</title>
<style>body{margin:0}video{width:640px;height:360px;display:block;background:#000}</style>
<video playsinline></video><canvas width=320 height=180 style="display:none"></canvas>
<script>
var c=document.querySelector('canvas'),g=c.getContext('2d'),n=0;
setInterval(function(){g.fillStyle='hsl('+(n++*7%360)+',70%,50%)';g.fillRect(0,0,320,180);},40);
var v=document.querySelector('video'); v.srcObject=c.captureStream(25); v.play();
</script>"""
PLAYING = "(function(){var v=document.querySelector('video');return !!v&&!v.paused&&v.readyState>=2})()"


def order():
    return [t["id"] for t in sv.cmd({"do": "tabs"})["tabs"]]


def run(t, base, layout, style):
    name = f"{layout}, {style}"
    sv.setup(**{"float.leave": True, "float.away": False, "sidebar": layout == "column"})
    subprocess.run(["defaults", "write", sv.SUITE, "float.style", "-string", style])
    sv.launch()
    sv.cmd({"do": "window"}); time.sleep(1)
    first = sv.sp("open", url=f"{base}/other.html?1")["resultID"]
    second = sv.sp("open", url=f"{base}/other.html?2")["resultID"]
    video = sv.sp("open", url=f"{base}/video.html")["resultID"]
    sv.cmd({"do": "select", "id": video})
    for _ in range(40):
        if sv.ev(video, PLAYING) is True: break
        time.sleep(0.25)
    t.ok(f"{name}: the video plays", sv.ev(video, PLAYING) is True)
    sv.cmd({"do": "pages", "on": True})
    try:
        spots = sv.cmd({"do": "cross", "where": layout})["spots"]
        t.ok(f"{name}: a cross for every tab", len(spots) == len(order()), (spots, order()))

        def cross(tab):
            return sv.cmd({"do": "cross", "where": layout, "n": order().index(tab) + 1})

        # Another tab's cross, clicked while the video plays in front.
        for other in [second, first]:
            r = cross(other)
            print("     ", name, r)
            t.ok(f"{name}: the other tab closed", r.get("closed") == other and other not in order(), r)
            t.ok(f"{name}: the video's tab still in front", r.get("front") == video, r)
            t.ok(f"{name}: the video stays in its page", r.get("showing") is False and r.get("floating") == "" and r.get("pictured") == "", r)
            t.ok(f"{name}: and plays on", sv.ev(video, PLAYING) is True)

        # Going to another tab still floats it, as before.
        third = sv.sp("open", url=f"{base}/other.html?3", foreground=False)["resultID"]
        left = sv.cmd({"do": "float", "action": "leave", "to": third, "wait": 2})
        if style == "search":
            t.ok(f"{name}: going to another tab still floats the video", left.get("showing") is True, left)
        sv.cmd({"do": "select", "id": video}); time.sleep(1.5)
        shown = sv.cmd({"do": "float", "action": "showing"})
        t.ok(f"{name}: back on its tab, the video is home", shown.get("showing") is False, shown)

        # The video's own cross: its tab closes, and nothing floats.
        r = cross(video)
        print("     ", name, r)
        t.ok(f"{name}: the video's own tab closes", r.get("closed") == video and video not in order(), r)
        t.ok(f"{name}: and nothing floats", r.get("showing") is False and r.get("floating") == "" and r.get("pictured") == "", r)
    finally:
        sv.cmd({"do": "pages", "on": False})
    sv.quit()


def main():
    pages = tempfile.mkdtemp(prefix="search-close-other-")
    Path(pages, "video.html").write_text(PAGE)
    Path(pages, "other.html").write_text("<!doctype html><meta charset=utf-8><title>other</title><p>another page")

    class Quiet(SimpleHTTPRequestHandler):
        def log_message(self, *args):
            pass
    server = ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(Quiet, directory=pages))
    threading.Thread(target=server.serve_forever, daemon=True).start()
    base = f"http://127.0.0.1:{server.server_port}"
    t = sv.T()
    try:
        for layout in ["strip", "column"]:
            for style in ["search", "system"]:
                run(t, base, layout, style)
    finally:
        t.done(); sv.finish()
        server.shutdown()
        shutil.rmtree(pages, ignore_errors=True)
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
