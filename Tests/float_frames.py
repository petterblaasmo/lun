#!/usr/bin/env python3
"""The floating video finds a video wherever the page keeps it, and floats
it when you go to another of Lun's windows (#1193).

Build first (`./build.sh`), then `python3 Tests/float_frames.py`. In a
hidden probe, on local pages: a video inside a web component's open shadow
root, and one in an embedded player from another site (a frame served from
a second port). Picture in picture is never really entered, as that puts a
system window on screen: in Lun's own script world, and in each frame's,
the video's presentation mode is stood in for, and what it was asked for is
read back.

Checked: ⇧⌘P with Lun's window chosen hands the shadow root's video, and
then the frame's, to picture in picture (Lun's window can't take either),
and brings it back on the second press. With picture in picture chosen, a
page that refuses it floats in Lun's own window instead. And going to
another of Lun's windows floats the video once its window is out of sight,
not while it is still in view, and it lands when the window is back.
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

sv.use("float-frames")

PLAY = """<canvas width=320 height=180 style="display:none"></canvas>
<script>
var c=document.querySelector('canvas'),g=c.getContext('2d'),n=0;
setInterval(function(){g.fillStyle='hsl('+(n++*7%360)+',70%,50%)';g.fillRect(0,0,320,180);},40);
function stream(v){v.srcObject=c.captureStream(25); v.play();}
</script>"""

VIDEO = """<!doctype html><meta charset=utf-8><title>video</title>
<style>body{margin:0}video{width:640px;height:360px;display:block;background:#000}</style>
<video playsinline></video>""" + PLAY + "<script>stream(document.querySelector('video'))</script>"

SHADOW = """<!doctype html><meta charset=utf-8><title>shadow</title>
<style>body{margin:0}</style><x-player></x-player>""" + PLAY + """<script>
var root=document.querySelector('x-player').attachShadow({mode:'open'});
root.innerHTML='<style>video{width:640px;height:360px;display:block;background:#000}</style><video playsinline></video>';
stream(root.querySelector('video'));
</script>"""

EMBED = """<!doctype html><meta charset=utf-8><title>embed</title>
<style>body{margin:0}iframe{width:660px;height:380px;border:0}</style>
<p>An article with a player from elsewhere.</p><iframe src="{src}" allow="autoplay; picture-in-picture"></iframe>"""

# In Search's world: picture in picture stood in for, the mode asked for kept
# on the element, and the deepest videos read back.
STAND = """(function(refuse){
  var P = HTMLVideoElement.prototype;
  Object.defineProperty(P, 'webkitPresentationMode', {configurable: true, get: function(){ return this.__mode || 'inline'; }});
  Object.defineProperty(P, 'webkitSupportsPresentationMode', {configurable: true, value: function(){ return !refuse; }});
  Object.defineProperty(P, 'webkitSetPresentationMode', {configurable: true, value: function(m){ this.__mode = m; }});
  return true;
})(%s)"""
MODES = """(function(){
  function all(r){var f=Array.prototype.slice.call(r.querySelectorAll('video'));
    r.querySelectorAll('*').forEach(function(e){ if(e.shadowRoot) f=f.concat(all(e.shadowRoot)); }); return f;}
  return all(document).map(function(v){ return v.__mode || 'inline'; }).join(',');
})()"""
SHADOW_PLAYING = "(function(){var v=document.querySelector('x-player').shadowRoot.querySelector('video');return !v.paused&&v.readyState>=2})()"
PLAYING = "(function(){var v=document.querySelector('video');return !!v&&!v.paused&&v.readyState>=2})()"


def serve(folder):
    class Quiet(SimpleHTTPRequestHandler):
        def log_message(self, *args):
            pass
    server = ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(Quiet, directory=folder))
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server


def wait(check, within=10):
    end = time.time() + within
    while time.time() < end:
        try:
            if check():
                return True
        except RuntimeError:
            pass  # not loaded yet
        time.sleep(0.25)
    return False


def lift():
    return sv.cmd({"do": "float", "action": "lift", "wait": 1.5})


def search(tab, js, frames=False):
    return sv.cmd({"do": "eval", "id": tab, "js": js, "world": "search", "frames": frames}).get("value")


def open_tab(url):
    tab = sv.sp("open", url=url)["resultID"]
    sv.cmd({"do": "select", "id": tab})
    return tab


def launch(style):
    sv.setup(**{"float.leave": True, "float.away": False})
    subprocess.run(["defaults", "write", sv.SUITE, "float.style", "-string", style])
    sv.launch()
    sv.cmd({"do": "window"}); time.sleep(1)


def main():
    here, there = tempfile.mkdtemp(prefix="lun-float-a-"), tempfile.mkdtemp(prefix="lun-float-b-")
    a, b = serve(here), serve(there)
    base, other = f"http://127.0.0.1:{a.server_port}", f"http://localhost:{b.server_port}"
    Path(here, "video.html").write_text(VIDEO)
    Path(here, "shadow.html").write_text(SHADOW)
    Path(here, "embed.html").write_text(EMBED.replace("{src}", f"{other}/video.html"))
    Path(there, "video.html").write_text(VIDEO)
    t = sv.T()
    try:
        launch("search")

        # A video in a shadow root.
        tab = open_tab(f"{base}/shadow.html")
        t.ok("shadow: the video plays", wait(lambda: sv.ev(tab, SHADOW_PLAYING) is True))
        search(tab, STAND % "false")
        r = lift()
        t.ok("shadow: ⇧⌘P sends it to picture in picture", r.get("pictured") != "" and r.get("showing") is False, r)
        t.ok("shadow: the video in the shadow root is the one", search(tab, MODES) == "picture-in-picture", search(tab, MODES))
        r = lift()
        t.ok("shadow: ⇧⌘P again brings it back", r.get("pictured") == "", r)
        t.ok("shadow: back in its page", search(tab, MODES) == "inline", search(tab, MODES))

        # A video in another site's frame.
        tab = open_tab(f"{base}/embed.html")
        t.ok("embed: the frame said it plays", wait(lambda: len(search(tab, "1", frames=True) or []) > 0), search(tab, "1", frames=True))
        search(tab, STAND % "false", frames=True)
        r = lift()
        t.ok("embed: ⇧⌘P sends the frame's video to picture in picture", r.get("pictured") != "" and r.get("showing") is False, r)
        t.ok("embed: the frame's video is the one", search(tab, MODES, frames=True) == ["picture-in-picture"], search(tab, MODES, frames=True))
        r = lift()
        t.ok("embed: ⇧⌘P again brings it back", r.get("pictured") == "", r)
        t.ok("embed: back in its frame", search(tab, MODES, frames=True) == ["inline"], search(tab, MODES, frames=True))

        # Picture in picture chosen, and refused by the page.
        launch("system")
        tab = open_tab(f"{base}/video.html")
        t.ok("refused: the video plays", wait(lambda: sv.ev(tab, PLAYING) is True))
        search(tab, STAND % "true")
        r = lift()
        t.ok("refused: it floats in Lun's own window instead", r.get("showing") is True and r.get("pictured") == "", r)
        lift()

        # Another of Lun's windows.
        launch("search")
        tab = open_tab(f"{base}/video.html")
        t.ok("window: the video plays", wait(lambda: sv.ev(tab, PLAYING) is True))
        sv.cmd({"do": "windows", "action": "new"}); time.sleep(1)
        sv.cmd({"do": "seam", "window": 1, "visible": True})
        s = sv.cmd({"do": "seam", "window": 1, "app": "left", "to": "window", "wait": 1.5})
        t.ok("window: still in view, the video stays in its page", s.get("showing") is False, s)
        s = sv.cmd({"do": "seam", "window": 1, "visible": False, "wait": 2})
        t.ok("window: out of sight under the other, the video floats", s.get("showing") is True, s)
        s = sv.cmd({"do": "seam", "window": 1, "app": "back", "wait": 2})
        t.ok("window: back to it, the video lands", s.get("showing") is False, s)
        sv.cmd({"do": "seam", "window": 1, "real": True})
    finally:
        t.done(); sv.finish()
        a.shutdown(); b.shutdown()
        shutil.rmtree(here, ignore_errors=True); shutil.rmtree(there, ignore_errors=True)
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
